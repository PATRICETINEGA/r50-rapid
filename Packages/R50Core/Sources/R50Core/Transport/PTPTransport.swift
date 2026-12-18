import Foundation

public protocol PTPByteTransport: AnyObject {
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
public final class MemoryByteTransport: PTPByteTransport {
    private let inbound: MemoryPipe
    private let outbound: MemoryPipe
    private var connected = false

    public init(inbound: MemoryPipe, outbound: MemoryPipe) {
        self.inbound = inbound
        self.outbound = outbound
    }

    public func connect() async throws {
        connected = true
    }

    public func send(_ data: Data) async throws {
        guard connected else { throw R50Error.notConnected }
        outbound.write(data)
    }

    public func receive(maxLength: Int) async throws -> Data {
        guard connected else { throw R50Error.notConnected }
        return try await inbound.read(maxLength: maxLength)
    }

    public func close() {
        connected = false
        inbound.close()
        outbound.close()
    }
}

public final class MemoryPipe {
    private let lock = NSLock()
    private var buffer = Data()
    private var closed = false
    private var waiters: [CheckedContinuation<Data, Error>] = []

    public init() {}

    public func write(_ data: Data) {
        lock.lock()
        if closed {
            lock.unlock()
            return
        }
        if let waiter = waiters.first {
            waiters.removeFirst()
            lock.unlock()
            waiter.resume(returning: data)
            return
        }
        buffer.append(data)
        lock.unlock()
    }

    public func read(maxLength: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if closed && buffer.isEmpty {
                lock.unlock()
                continuation.resume(throwing: R50Error.notConnected)
                return
            }
            if !buffer.isEmpty {
                let count = min(maxLength, buffer.count)
                let chunk = buffer.subdata(in: 0..<count)
                buffer.removeSubrange(0..<count)
                lock.unlock()
                continuation.resume(returning: chunk)
                return
            }
            waiters.append(continuation)
            lock.unlock()
        }
    }

    public func close() {
        lock.lock()
        closed = true
        let pending = waiters
        waiters.removeAll()
        lock.unlock()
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
