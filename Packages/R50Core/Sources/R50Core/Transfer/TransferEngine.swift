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

public final class TransferEngine {
    public var chunkSize: UInt32
    private let lock = NSLock()
    private var paused = false
    private var cancelled = false
    private var pauseWaiters: [CheckedContinuation<Void, Never>] = []

    public init(chunkSize: UInt32 = R50Defaults.defaultChunkSize) {
        self.chunkSize = max(16 * 1024, chunkSize)
    }

    public func pause() {
        lock.lock()
        paused = true
        lock.unlock()
    }

    public func resume() {
        lock.lock()
        paused = false
        let waiters = pauseWaiters
        pauseWaiters.removeAll()
        lock.unlock()
        waiters.forEach { $0.resume() }
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        paused = false
        let waiters = pauseWaiters
        pauseWaiters.removeAll()
        lock.unlock()
        waiters.forEach { $0.resume() }
    }

    public func resetControlFlags() {
        lock.lock()
        paused = false
        cancelled = false
        lock.unlock()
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
        if !fileManager.fileExists(atPath: partURL.path) {
            fileManager.createFile(atPath: partURL.path, contents: nil)
        }

        var offset = fileSize(at: partURL)
        if offset > totalBytes {
            try fileManager.removeItem(at: partURL)
            fileManager.createFile(atPath: partURL.path, contents: nil)
            offset = 0
        }

        let handleWriter = try FileHandle(forWritingTo: partURL)
        defer { closeFile(handleWriter) }
        seekFile(handleWriter, offset: offset)

        var windowStart = Date()
        var windowBytes: UInt64 = 0
        var lastSpeed: Double = 0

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
            windowBytes += UInt64(chunk.count)

            let elapsed = Date().timeIntervalSince(windowStart)
            if elapsed >= 0.25 {
                lastSpeed = Double(windowBytes) / elapsed
                windowStart = Date()
                windowBytes = 0
            } else if lastSpeed == 0, elapsed > 0 {
                lastSpeed = Double(windowBytes) / elapsed
            }

            let remainingBytes = totalBytes > offset ? totalBytes - offset : 0
            let eta = lastSpeed > 0 ? Double(remainingBytes) / lastSpeed : nil
            progress?(
                TransferProgress(
                    handle: handle,
                    filename: filename,
                    bytesReceived: offset,
                    totalBytes: totalBytes,
                    bytesPerSecond: lastSpeed,
                    etaSeconds: eta
                )
            )
        }

        syncFile(handleWriter)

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
                bytesPerSecond: lastSpeed,
                etaSeconds: 0
            )
        )
        return destination
    }

    public static func resumeOffset(for destination: URL) -> UInt64 {
        let partURL = destination.appendingPathExtension("part")
        return fileSizeStatic(at: partURL)
    }

    private func waitIfPaused() async throws {
        while true {
            lock.lock()
            let isPaused = paused
            let isCancelled = cancelled
            lock.unlock()
            if isCancelled { throw R50Error.cancelled }
            if !isPaused { return }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                lock.lock()
                if !paused {
                    lock.unlock()
                    continuation.resume()
                } else {
                    pauseWaiters.append(continuation)
                    lock.unlock()
                }
            }
        }
    }

    private func throwIfCancelled() throws {
        lock.lock()
        let isCancelled = cancelled
        lock.unlock()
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
        if #available(iOS 13.4, macOS 10.15.4, *) {
            try? handle.seek(toOffset: offset)
        } else {
            handle.seek(toFileOffset: offset)
        }
        #endif
    }

    private func writeFile(_ handle: FileHandle, _ data: Data) {
        #if os(Linux)
        handle.write(data)
        #else
        if #available(iOS 13.4, macOS 10.15.4, *) {
            try? handle.write(contentsOf: data)
        } else {
            handle.write(data)
        }
        #endif
    }

    private func syncFile(_ handle: FileHandle) {
        #if os(Linux)
        handle.synchronizeFile()
        #else
        if #available(iOS 13.4, macOS 10.15.4, *) {
            try? handle.synchronize()
        } else {
            handle.synchronizeFile()
        }
        #endif
    }

    private func closeFile(_ handle: FileHandle) {
        #if os(Linux)
        handle.closeFile()
        #else
        if #available(iOS 13.4, macOS 10.15.4, *) {
            try? handle.close()
        } else {
            handle.closeFile()
        }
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
        if size > UInt64(UInt32.max) || offset > UInt64(UInt32.max) {
            return [
                PTPOperation.eosGetPartialObject64.rawValue,
                PTPOperation.eosGetPartialObjectEx64.rawValue,
                PTPOperation.eosGetPartialObjectEx.rawValue
            ]
        }
        return [
            PTPOperation.getPartialObject.rawValue,
            PTPOperation.eosGetPartialObject.rawValue,
            PTPOperation.eosGetPartialObjectEx.rawValue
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
