import Foundation

/// Tracks object handles that are already downloaded or currently in flight so
/// Auto-Pull never enqueues the same shot twice, including across reconnects.
public final class HandleLedger: @unchecked Sendable {
    private let lock = SyncLock()
    private var downloaded: Set<UInt32>
    private var inFlight: Set<UInt32> = []
    private let store: KeyValueStore?
    private let persistKey: String

    public init(store: KeyValueStore? = nil, persistKey: String = "r50rapid.downloadedHandles") {
        self.store = store
        self.persistKey = persistKey
        if let raw = store?.string(forKey: persistKey), !raw.isEmpty {
            let values = raw.split(separator: ",").compactMap { UInt32($0) }
            self.downloaded = Set(values)
        } else {
            self.downloaded = []
        }
    }

    public func contains(_ handle: UInt32) -> Bool {
        lock.withLock { downloaded.contains(handle) || inFlight.contains(handle) }
    }

    public func markInFlight(_ handle: UInt32) {
        lock.withLock { _ = inFlight.insert(handle) }
    }

    public func markDownloaded(_ handle: UInt32) {
        lock.withLock {
            inFlight.remove(handle)
            downloaded.insert(handle)
            persistLocked()
        }
    }

    public func markFailed(_ handle: UInt32) {
        lock.withLock { _ = inFlight.remove(handle) }
    }

    public func reset() {
        lock.withLock {
            downloaded.removeAll()
            inFlight.removeAll()
            persistLocked()
        }
    }

    public var downloadedCount: Int {
        lock.withLock { downloaded.count }
    }

    private func persistLocked() {
        guard let store else { return }
        let raw = downloaded.sorted().map(String.init).joined(separator: ",")
        store.set(raw, forKey: persistKey)
    }
}
