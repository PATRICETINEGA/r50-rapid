import Foundation

public protocol PartialObjectSource: AnyObject {
    func readPartial(handle: UInt32, offset: UInt64, maxBytes: UInt32) async throws -> Data
}

public struct ResumeRecord: Codable, Equatable {
    public var handle: UInt32
    public var filename: String
    public var totalBytes: UInt64
    public var bytesReceived: UInt64
}

public enum DiskSpace {
    public static func availableBytes(at url: URL) -> UInt64? {
        let directory = url.hasDirectoryPath ? url : url.deletingLastPathComponent()
        #if os(Linux)
        return nil
        #else
        let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let important = values?.volumeAvailableCapacityForImportantUsage {
            return UInt64(max(0, important))
        }
        if let capacity = values?.volumeAvailableCapacity {
            return UInt64(max(0, capacity))
        }
        return nil
        #endif
    }

    public static func ensureAvailable(needed: UInt64, at url: URL, reserve: UInt64 = 64 * 1024 * 1024) throws {
        guard let available = availableBytes(at: url) else { return }
        if available < needed + reserve {
            throw R50Error.io("Not enough free space on this iPhone for a \(needed) byte file.")
        }
    }
}

public final class TransferEngine {
    public var chunkSize: UInt32
    private let lock = SyncLock()
    private var paused = false
    private var cancelled = false
    private var pauseWaiters: [CheckedContinuation<Void, Never>] = []

    public init(chunkSize: UInt32 = R50Defaults.defaultChunkSize) {
        self.chunkSize = max(16 * 1024, chunkSize)
    }

    public func pause() {
        lock.withLock { paused = true }
    }

    public func resume() {
        let waiters: [CheckedContinuation<Void, Never>] = lock.withLock {
            paused = false
            let waiters = pauseWaiters
            pauseWaiters.removeAll()
            return waiters
        }
        waiters.forEach { $0.resume() }
    }

    public func cancel() {
        let waiters: [CheckedContinuation<Void, Never>] = lock.withLock {
            cancelled = true
            paused = false
            let waiters = pauseWaiters
            pauseWaiters.removeAll()
            return waiters
        }
        waiters.forEach { $0.resume() }
    }

    public func resetControlFlags() {
        lock.withLock {
            paused = false
            cancelled = false
        }
    }

    /// Stream an object to `destination` using `.part` files. Never holds the whole object in RAM.
    /// If a previous `.part` exists, the download resumes from its current size.
    @discardableResult
    public func download(
        handle: UInt32,
        filename: String,
        totalBytes: UInt64,
        destination: URL,
        source: PartialObjectSource,
        progress: ((TransferProgress) -> Void)? = nil
    ) async throws -> URL {
        resetControlFlags()
        let fileManager = FileManager.default
        let directory = destination.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        let partURL = destination.appendingPathExtension("part")
        var offset = fileSize(at: partURL)
        let remainingNeeded = totalBytes > offset ? totalBytes - offset : 0
        try DiskSpace.ensureAvailable(needed: remainingNeeded, at: destination)

        if !fileManager.fileExists(atPath: partURL.path) {
            fileManager.createFile(atPath: partURL.path, contents: nil)
        }
        if offset > totalBytes {
            try fileManager.removeItem(at: partURL)
            fileManager.createFile(atPath: partURL.path, contents: nil)
            offset = 0
        }

        let handleWriter = try FileHandle(forWritingTo: partURL)
        defer { closeFile(handleWriter) }
        seekFile(handleWriter, offset: offset)

        var lastSample = Date()
        var lastOffset = offset
        var ewma: Double = 0

        do {
            while offset < totalBytes {
                try await waitIfPaused()
                try throwIfCancelled()

                let remaining = totalBytes - offset
                let request = UInt32(min(UInt64(chunkSize), remaining))
                let chunk: Data
                do {
                    chunk = try await source.readPartial(handle: handle, offset: offset, maxBytes: request)
                } catch {
                    try persistResume(handle: handle, filename: filename, totalBytes: totalBytes, offset: offset, partURL: partURL)
                    throw error
                }
                if chunk.isEmpty {
                    try persistResume(handle: handle, filename: filename, totalBytes: totalBytes, offset: offset, partURL: partURL)
                    throw R50Error.io("Camera returned an empty chunk at offset \(offset)")
                }

                writeFile(handleWriter, chunk)
                offset += UInt64(chunk.count)

                let now = Date()
                let elapsed = now.timeIntervalSince(lastSample)
                if elapsed >= 0.2 {
                    let instant = Double(offset - lastOffset) / elapsed
                    ewma = ewma == 0 ? instant : (0.28 * instant) + (0.72 * ewma)
                    lastSample = now
                    lastOffset = offset
                } else if ewma == 0, elapsed > 0 {
                    ewma = Double(offset - lastOffset) / max(elapsed, 0.001)
                }

                let remainingBytes = totalBytes > offset ? totalBytes - offset : 0
                let eta = ewma > 0 ? Double(remainingBytes) / ewma : nil
                progress?(
                    TransferProgress(
                        handle: handle,
                        filename: filename,
                        bytesReceived: offset,
                        totalBytes: totalBytes,
                        bytesPerSecond: ewma,
                        etaSeconds: eta
                    )
                )
            }

            syncFile(handleWriter)
            closeFile(handleWriter)

            let written = fileSize(at: partURL)
            guard written == totalBytes else {
                throw R50Error.io("Downloaded \(written) bytes but expected \(totalBytes)")
            }

            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.moveItem(at: partURL, to: destination)
            try? fileManager.removeItem(at: resumeURL(for: partURL))
            progress?(
                TransferProgress(
                    handle: handle,
                    filename: filename,
                    bytesReceived: totalBytes,
                    totalBytes: totalBytes,
                    bytesPerSecond: ewma,
                    etaSeconds: 0
                )
            )
            return destination
        } catch {
            if isCancelled {
                try? fileManager.removeItem(at: partURL)
                try? fileManager.removeItem(at: resumeURL(for: partURL))
            }
            throw error
        }
    }

    public static func resumeOffset(for destination: URL) -> UInt64 {
        let partURL = destination.appendingPathExtension("part")
        return fileSizeStatic(at: partURL)
    }

    public static func cleanupOrphans(in directory: URL) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else {
            return
        }
        let cutoff = Date().addingTimeInterval(-7 * 24 * 60 * 60)
        for file in files where file.pathExtension == "part" || file.lastPathComponent.hasSuffix(".part.json") {
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if date < cutoff {
                try? fm.removeItem(at: file)
            }
        }
    }

    private var isCancelled: Bool {
        lock.withLock { cancelled }
    }

    private func waitIfPaused() async throws {
        while true {
            let snapshot = lock.withLock { (paused, cancelled) }
            if snapshot.1 { throw R50Error.cancelled }
            if !snapshot.0 { return }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let shouldResume: Bool = lock.withLock {
                    if !paused { return true }
                    pauseWaiters.append(continuation)
                    return false
                }
                if shouldResume {
                    continuation.resume()
                }
            }
        }
    }

    private func throwIfCancelled() throws {
        if isCancelled { throw R50Error.cancelled }
    }

    private func persistResume(handle: UInt32, filename: String, totalBytes: UInt64, offset: UInt64, partURL: URL) throws {
        let record = ResumeRecord(handle: handle, filename: filename, totalBytes: totalBytes, bytesReceived: offset)
        let data = try JSONEncoder().encode(record)
        try data.write(to: resumeURL(for: partURL), options: .atomic)
    }

    private func resumeURL(for partURL: URL) -> URL {
        partURL.appendingPathExtension("json")
    }

    private func fileSize(at url: URL) -> UInt64 {
        Self.fileSizeStatic(at: url)
    }

    private func seekFile(_ handle: FileHandle, offset: UInt64) {
        #if os(Linux)
        handle.seek(toFileOffset: offset)
        #else
        try? handle.seek(toOffset: offset)
        #endif
    }

    private func writeFile(_ handle: FileHandle, _ data: Data) {
        #if os(Linux)
        handle.write(data)
        #else
        try? handle.write(contentsOf: data)
        #endif
    }

    private func syncFile(_ handle: FileHandle) {
        #if os(Linux)
        handle.synchronizeFile()
        #else
        try? handle.synchronize()
        #endif
    }

    private func closeFile(_ handle: FileHandle) {
        #if os(Linux)
        handle.closeFile()
        #else
        try? handle.close()
        #endif
    }

    private static func fileSizeStatic(at url: URL) -> UInt64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber else {
            return 0
        }
        return size.uint64Value
    }
}

public enum PartialObjectOpcode {
    /// Choose a Canon/PTP partial-read opcode. Files larger than 4 GB use the 64-bit family.
    public static func opcode(for size: UInt64, offset: UInt64) -> UInt16 {
        if size > UInt64(UInt32.max) || offset > UInt64(UInt32.max) {
            return PTPOperation.eosGetPartialObject64.rawValue
        }
        return PTPOperation.getPartialObject.rawValue
    }

    public static func fallbacks(for size: UInt64, offset: UInt64) -> [UInt16] {
        if offset > UInt64(UInt32.max) {
            return [
                PTPOperation.eosGetPartialObjectEx64.rawValue,
                PTPOperation.eosGetPartialObject64.rawValue
            ]
        }
        if size > UInt64(UInt32.max) {
            return [
                PTPOperation.eosGetPartialObject64.rawValue,
                PTPOperation.eosGetPartialObjectEx64.rawValue,
                PTPOperation.eosGetPartialObjectEx.rawValue,
                PTPOperation.eosGetPartialObject.rawValue,
                PTPOperation.getPartialObject.rawValue
            ]
        }
        return [
            PTPOperation.getPartialObject.rawValue,
            PTPOperation.eosGetPartialObject.rawValue,
            PTPOperation.eosGetPartialObjectEx.rawValue,
            PTPOperation.eosGetPartialObject64.rawValue
        ]
    }

    public static func parameters(handle: UInt32, offset: UInt64, maxBytes: UInt32, opcode: UInt16) -> [UInt32] {
        if opcode == PTPOperation.eosGetPartialObjectEx64.rawValue {
            let low = UInt32(offset & 0xFFFF_FFFF)
            let high = UInt32(offset >> 32)
            return [handle, low, high, maxBytes]
        }
        let clamped = UInt32(min(offset, UInt64(UInt32.max)))
        return [handle, clamped, maxBytes]
    }
}
