import Foundation

/// Synchronous lock wrapper. `NSLock.lock()` is unavailable from async contexts on
/// current Apple SDKs, so every call site goes through this helper.
public final class SyncLock: @unchecked Sendable {
    private let lock = NSLock()

    public init() {}

    public func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }
}
