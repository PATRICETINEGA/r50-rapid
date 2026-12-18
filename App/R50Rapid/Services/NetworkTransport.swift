import Foundation
import Darwin
import Network
import R50Core

final class NWConnectionTransport: PTPByteTransport, @unchecked Sendable {
    private let host: String
    private let port: UInt16
    private let queue = DispatchQueue(label: "r50rapid.ptp.transport")
    private var connection: NWConnection
    private var usedFallback = false
    private(set) var boundToWiFi = false

    init(host: String, port: UInt16) {
        self.host = host
        self.port = port
        self.connection = Self.makeConnection(host: host, port: port, requireWiFi: true)
    }

    func connect() async throws {
        do {
            try await connectOnce(timeout: 8)
            boundToWiFi = true
        } catch {
            guard !usedFallback else { throw error }
            usedFallback = true
            connection.cancel()
            connection = Self.makeConnection(host: host, port: port, requireWiFi: false)
            try await connectOnce(timeout: 8)
            boundToWiFi = true
        }
    }

    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }

    func receive(maxLength: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: maxLength) { content, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                if let content, !content.isEmpty {
                    continuation.resume(returning: content)
                    return
                }
                if isComplete {
                    continuation.resume(throwing: R50Error.notConnected)
                    return
                }
                continuation.resume(returning: Data())
            }
        }
    }

    func close() {
        connection.cancel()
    }

    private func connectOnce(timeout: TimeInterval) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let lock = SyncLock()
            var resumed = false
            func finish(_ result: Result<Void, Error>) {
                let shouldResume: Bool = lock.withLock {
                    if resumed { return false }
                    resumed = true
                    return true
                }
                guard shouldResume else { return }
                continuation.resume(with: result)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(.success(()))
                case .failed(let error):
                    finish(.failure(error))
                case .cancelled:
                    finish(.failure(R50Error.notConnected))
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                finish(.failure(R50Error.timeout))
                self?.connection.cancel()
            }
        }
    }

    private static func makeConnection(host: String, port: UInt16, requireWiFi: Bool) -> NWConnection {
        let nwHost = NWEndpoint.Host(host)
        let nwPort = NWEndpoint.Port(rawValue: port) ?? 15740
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        // The R50 access point has no internet. Keep PTP/IP on Wi-Fi even if Cellular Data is on.
        parameters.prohibitedInterfaceTypes = [.cellular]
        if requireWiFi {
            parameters.requiredInterfaceType = .wifi
        }
        return NWConnection(host: nwHost, port: nwPort, using: parameters)
    }
}

enum SSDPDiscovery {
    static func search(timeout: TimeInterval = 2.0) async -> [SSDPDiscoveryResult] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: searchBlocking(timeout: timeout))
            }
        }
    }

    private static func searchBlocking(timeout: TimeInterval) -> [SSDPDiscoveryResult] {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return [] }
        defer { close(fd) }

        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var ttl: UInt8 = 2
        setsockopt(fd, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, socklen_t(MemoryLayout<UInt8>.size))

        var timeoutVal = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeoutVal, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(R50Defaults.ssdpPort).bigEndian
        inet_pton(AF_INET, R50Defaults.ssdpAddress, &addr.sin_addr)

        let payload = SSDPParser.searchRequest
        payload.withCString { ptr in
            _ = withUnsafePointer(to: &addr) { addrPtr in
                addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    sendto(fd, ptr, strlen(ptr), 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }

        var results: [SSDPDiscoveryResult] = []
        let deadline = Date().addingTimeInterval(timeout)
        var buffer = [UInt8](repeating: 0, count: 2048)
        while Date() < deadline {
            let received = recv(fd, &buffer, buffer.count, 0)
            if received <= 0 { break }
            let data = Data(buffer.prefix(Int(received)))
            if let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii),
               let parsed = SSDPParser.parseResponse(text) {
                results.append(parsed)
            }
        }
        return results
    }
}
