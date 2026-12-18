import Foundation

public protocol PTPByteTransport: AnyObject, Sendable {
    func connect() async throws
    func send(_ data: Data) async throws
    func receive(maxLength: Int) async throws -> Data
    func close()
}

public protocol PTPTransportFactory {
    func makeCommandTransport(host: String, port: UInt16) -> PTPByteTransport
    func makeEventTransport(host: String, port: UInt16) -> PTPByteTransport
}

/// In-memory duplex pipe used by unit tests and the mock PTP camera.
public final class MemoryByteTransport: PTPByteTransport, @unchecked Sendable {
    private let inbound: MemoryPipe
    private let outbound: MemoryPipe
    private let lock = SyncLock()
    private var connected = false

    public init(inbound: MemoryPipe, outbound: MemoryPipe) {
        self.inbound = inbound
        self.outbound = outbound
    }

    public func connect() async throws {
        lock.withLock { connected = true }
    }

    public func send(_ data: Data) async throws {
        let isConnected = lock.withLock { connected }
        guard isConnected else { throw R50Error.notConnected }
        outbound.write(data)
    }

    public func receive(maxLength: Int) async throws -> Data {
        let isConnected = lock.withLock { connected }
        guard isConnected else { throw R50Error.notConnected }
        return try await inbound.read(maxLength: maxLength)
    }

    public func close() {
        lock.withLock { connected = false }
        inbound.close()
        outbound.close()
    }
}

public final class MemoryPipe: @unchecked Sendable {
    private let lock = SyncLock()
    private var buffer = Data()
    private var closed = false
    private var waiters: [CheckedContinuation<Data, Error>] = []

    public init() {}

    public func write(_ data: Data) {
        let waiter: CheckedContinuation<Data, Error>? = lock.withLock {
            if closed { return nil }
            if let waiter = waiters.first {
                waiters.removeFirst()
                return waiter
            }
            buffer.append(data)
            return nil
        }
        waiter?.resume(returning: data)
    }

    public func read(maxLength: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            enum Action {
                case fail
                case data(Data)
                case wait
            }
            let action: Action = lock.withLock {
                if closed && buffer.isEmpty { return .fail }
                if !buffer.isEmpty {
                    let count = min(maxLength, buffer.count)
                    let chunk = buffer.subdata(in: 0..<count)
                    buffer.removeSubrange(0..<count)
                    return .data(chunk)
                }
                waiters.append(continuation)
                return .wait
            }
            switch action {
            case .fail:
                continuation.resume(throwing: R50Error.notConnected)
            case .data(let chunk):
                continuation.resume(returning: chunk)
            case .wait:
                break
            }
        }
    }

    public func close() {
        let pending: [CheckedContinuation<Data, Error>] = lock.withLock {
            closed = true
            let waiters = self.waiters
            self.waiters.removeAll()
            return waiters
        }
        for waiter in pending {
            waiter.resume(throwing: R50Error.notConnected)
        }
    }
}

public enum MemoryTransportPair {
    public static func make() -> (client: MemoryByteTransport, server: MemoryByteTransport) {
        let clientToServer = MemoryPipe()
        let serverToClient = MemoryPipe()
        let client = MemoryByteTransport(inbound: serverToClient, outbound: clientToServer)
        let server = MemoryByteTransport(inbound: clientToServer, outbound: serverToClient)
        return (client, server)
    }
}

/// Feeds a scripted byte stream so tests can simulate TCP fragmentation and coalescing.
public final class ScriptedByteTransport: PTPByteTransport, @unchecked Sendable {
    private let lock = SyncLock()
    private var inbound: Data
    private var outbound = Data()
    private var connected = false
    public var fragmentSize: Int

    public init(inbound: Data = Data(), fragmentSize: Int = 3) {
        self.inbound = inbound
        self.fragmentSize = max(1, fragmentSize)
    }

    public func appendInbound(_ data: Data) {
        lock.withLock { inbound.append(data) }
    }

    public var written: Data {
        lock.withLock { outbound }
    }

    public func connect() async throws {
        lock.withLock { connected = true }
    }

    public func send(_ data: Data) async throws {
        let isConnected = lock.withLock { connected }
        guard isConnected else { throw R50Error.notConnected }
        lock.withLock { outbound.append(data) }
    }

    public func receive(maxLength: Int) async throws -> Data {
        let result: Data? = lock.withLock {
            guard connected else { return nil }
            guard !inbound.isEmpty else { return Data() }
            let count = min(maxLength, fragmentSize, inbound.count)
            let chunk = inbound.subdata(in: 0..<count)
            inbound.removeSubrange(0..<count)
            return chunk
        }
        guard let result else { throw R50Error.notConnected }
        if result.isEmpty {
            throw R50Error.notConnected
        }
        return result
    }

    public func close() {
        lock.withLock { connected = false }
    }
}
