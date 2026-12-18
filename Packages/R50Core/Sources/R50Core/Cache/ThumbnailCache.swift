import Foundation

/// Memory + disk LRU tuned for iPhone X (3 GB RAM). Defaults stay well under 32 MB of decoded thumbs.
public final class ThumbnailCache {
    private let lock = SyncLock()
    private var memory: [UInt32: Data] = [:]
    private var order: [UInt32] = []
    private var memoryBytes = 0
    public let memoryLimitBytes: Int
    public let diskLimitBytes: Int
    public let diskDirectory: URL?

    public init(
        memoryLimitBytes: Int = 24 * 1024 * 1024,
        diskLimitBytes: Int = 80 * 1024 * 1024,
        diskDirectory: URL? = nil
    ) {
        self.memoryLimitBytes = memoryLimitBytes
        self.diskLimitBytes = diskLimitBytes
        self.diskDirectory = diskDirectory
        if let diskDirectory {
            try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
        }
    }

    public func data(for handle: UInt32) -> Data? {
        if let data = lock.withLock({ () -> Data? in
            if let data = memory[handle] {
                touch(handle)
                return data
            }
            return nil
        }) {
            return data
        }
        if let diskDirectory {
            let url = diskDirectory.appendingPathComponent("\(handle).thumb")
            if let data = try? Data(contentsOf: url) {
                storeMemory(handle: handle, data: data)
                return data
            }
        }
        return nil
    }

    public func store(handle: UInt32, data: Data) {
        storeMemory(handle: handle, data: data)
        if let diskDirectory {
            let url = diskDirectory.appendingPathComponent("\(handle).thumb")
            try? data.write(to: url, options: .atomic)
            trimDiskIfNeeded()
        }
    }

    public func removeAll() {
        lock.withLock {
            memory.removeAll()
            order.removeAll()
            memoryBytes = 0
        }
        if let diskDirectory {
            try? FileManager.default.removeItem(at: diskDirectory)
            try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
        }
    }

    public func clearMemory() {
        lock.withLock {
            memory.removeAll()
            order.removeAll()
            memoryBytes = 0
        }
    }

    private func storeMemory(handle: UInt32, data: Data) {
        lock.withLock {
            if let existing = memory[handle] {
                memoryBytes -= existing.count
            }
            memory[handle] = data
            memoryBytes += data.count
            touch(handle)
            evictIfNeeded()
        }
    }

    private func touch(_ handle: UInt32) {
        order.removeAll { $0 == handle }
        order.append(handle)
    }

    private func evictIfNeeded() {
        while memoryBytes > memoryLimitBytes, let oldest = order.first {
            order.removeFirst()
            if let data = memory.removeValue(forKey: oldest) {
                memoryBytes -= data.count
            }
        }
    }

    private func trimDiskIfNeeded() {
        guard let diskDirectory else { return }
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: diskDirectory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else {
            return
        }
        var total = 0
        var entries: [(URL, Int, Date)] = []
        for file in files {
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = values?.fileSize ?? 0
            let date = values?.contentModificationDate ?? Date.distantPast
            total += size
            entries.append((file, size, date))
        }
        guard total > diskLimitBytes else { return }
        for entry in entries.sorted(by: { $0.2 < $1.2 }) {
            try? fm.removeItem(at: entry.0)
            total -= entry.1
            if total <= diskLimitBytes { break }
        }
    }
}

public actor ThumbnailPrefetchQueue {
    private var pending: [UInt32] = []
    private var inFlight = 0
    public let maxConcurrent: Int

    public init(maxConcurrent: Int = 3) {
        self.maxConcurrent = max(1, maxConcurrent)
    }

    public func enqueue(_ handles: [UInt32]) {
        for handle in handles where !pending.contains(handle) {
            pending.append(handle)
        }
    }

    public func nextBatch() -> [UInt32] {
        let available = max(0, maxConcurrent - inFlight)
        guard available > 0, !pending.isEmpty else { return [] }
        let count = min(available, pending.count)
        let batch = Array(pending.prefix(count))
        pending.removeFirst(count)
        inFlight += batch.count
        return batch
    }

    public func finish(_ count: Int) {
        inFlight = max(0, inFlight - count)
    }
}
