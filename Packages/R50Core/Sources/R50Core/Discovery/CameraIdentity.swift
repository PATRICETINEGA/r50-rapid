import Foundation

public protocol KeyValueStore: AnyObject {
    func data(forKey key: String) -> Data?
    func string(forKey key: String) -> String?
    func set(_ data: Data?, forKey key: String)
    func set(_ string: String?, forKey key: String)
    func removeObject(forKey key: String)
}

extension UserDefaults: KeyValueStore {
    public func set(_ data: Data?, forKey key: String) {
        set(data as Any?, forKey: key)
    }

    public func set(_ string: String?, forKey key: String) {
        set(string as Any?, forKey: key)
    }
}

public final class InMemoryKeyValueStore: KeyValueStore {
    private var storage: [String: Any] = [:]
    private let lock = NSLock()

    public init() {}

    public func data(forKey key: String) -> Data? {
        lock.lock(); defer { lock.unlock() }
        return storage[key] as? Data
    }

    public func string(forKey key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return storage[key] as? String
    }

    public func set(_ data: Data?, forKey key: String) {
        lock.lock(); defer { lock.unlock() }
        storage[key] = data
    }

    public func set(_ string: String?, forKey key: String) {
        lock.lock(); defer { lock.unlock() }
        storage[key] = string
    }

    public func removeObject(forKey key: String) {
        lock.lock(); defer { lock.unlock() }
        storage.removeValue(forKey: key)
    }
}

public struct CameraIdentity: Equatable {
    public var guid: Data
    public var friendlyName: String
    public var lastKnownIP: String?

    public var guidHex: String {
        guid.map { String(format: "%02x", $0) }.joined()
    }
}

public final class CameraIdentityStore {
    public static let guidKey = "r50rapid.clientGUID"
    public static let nameKey = "r50rapid.clientName"
    public static let ipKey = "r50rapid.lastKnownIP"

    private let store: KeyValueStore

    public init(store: KeyValueStore = UserDefaults.standard) {
        self.store = store
    }

    public func loadOrCreate(friendlyName: String = R50Defaults.clientName) -> CameraIdentity {
        let guid: Data
        if let existing = store.data(forKey: Self.guidKey), existing.count == 16 {
            guid = existing
        } else {
            guid = Self.randomGUID()
            store.set(guid, forKey: Self.guidKey)
        }
        let name = store.string(forKey: Self.nameKey) ?? friendlyName
        if store.string(forKey: Self.nameKey) == nil {
            store.set(name, forKey: Self.nameKey)
        }
        return CameraIdentity(guid: guid, friendlyName: name, lastKnownIP: store.string(forKey: Self.ipKey))
    }

    public func saveLastKnownIP(_ ip: String) {
        store.set(ip, forKey: Self.ipKey)
    }

    public func resetPairing() {
        store.removeObject(forKey: Self.guidKey)
        store.removeObject(forKey: Self.nameKey)
        store.removeObject(forKey: Self.ipKey)
    }

    public static func randomGUID() -> Data {
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<16 {
            bytes[i] = UInt8.random(in: 0...255)
        }
        // RFC 4122 variant bits so the GUID looks like a real UUID.
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return Data(bytes)
    }
}

public enum SSDPParser {
    public static let searchRequest: String = {
        [
            "M-SEARCH * HTTP/1.1",
            "HOST: 239.255.255.250:1900",
            "MAN: \"ssdp:discover\"",
            "MX: 2",
            "ST: ssdp:all",
            "",
            ""
        ].joined(separator: "\r\n")
    }()

    public static func parseResponse(_ text: String) -> SSDPDiscoveryResult? {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).uppercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }
        let location = headers["LOCATION"] ?? headers["AL"]
        let server = headers["SERVER"] ?? ""
        let st = headers["ST"] ?? headers["NT"] ?? ""
        let usn = headers["USN"] ?? ""
        let looksLikeCanon = server.localizedCaseInsensitiveContains("canon")
            || st.localizedCaseInsensitiveContains("canon")
            || usn.localizedCaseInsensitiveContains("canon")
            || (location?.contains("15740") ?? false)
            || st.localizedCaseInsensitiveContains("ICPO")
        guard looksLikeCanon || location != nil else { return nil }
        let ip = ipAddress(from: location) ?? ipAddress(from: headers["HOST"])
        return SSDPDiscoveryResult(
            ipAddress: ip,
            location: location,
            server: server,
            searchTarget: st,
            isCanon: looksLikeCanon
        )
    }

    public static func ipAddress(from location: String?) -> String? {
        guard let location, !location.isEmpty else { return nil }
        if let url = URL(string: location), let host = url.host, !host.isEmpty {
            return host
        }
        // Fallback for bare IPv4.
        let pattern = #"(\d{1,3}\.){3}\d{1,3}"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: location, range: NSRange(location.startIndex..., in: location)),
           let range = Range(match.range, in: location) {
            return String(location[range])
        }
        return nil
    }
}

public struct SSDPDiscoveryResult: Equatable {
    public var ipAddress: String?
    public var location: String?
    public var server: String
    public var searchTarget: String
    public var isCanon: Bool
}

public struct ReconnectPolicy: Equatable {
    public var initialDelay: TimeInterval
    public var maxDelay: TimeInterval
    public var multiplier: Double
    public var maxAttempts: Int

    public init(
        initialDelay: TimeInterval = 0.4,
        maxDelay: TimeInterval = 8,
        multiplier: Double = 2,
        maxAttempts: Int = 12
    ) {
        self.initialDelay = initialDelay
        self.maxDelay = maxDelay
        self.multiplier = multiplier
        self.maxAttempts = maxAttempts
    }

    public func delay(forAttempt attempt: Int) -> TimeInterval {
        let raw = initialDelay * pow(multiplier, Double(max(0, attempt)))
        return min(maxDelay, raw)
    }
}
