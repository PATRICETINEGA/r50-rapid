import Foundation

enum ByteCodec {
    static func u16(_ data: Data, _ offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= data.count else { return nil }
        return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    static func u32(_ data: Data, _ offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        return UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    static func u64(_ data: Data, _ offset: Int) -> UInt64? {
        guard let lo = u32(data, offset), let hi = u32(data, offset + 4) else { return nil }
        return UInt64(lo) | (UInt64(hi) << 32)
    }

    static func beU16(_ data: Data, _ offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= data.count else { return nil }
        return (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
    }

    static func beU32(_ data: Data, _ offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        return (UInt32(data[offset]) << 24)
            | (UInt32(data[offset + 1]) << 16)
            | (UInt32(data[offset + 2]) << 8)
            | UInt32(data[offset + 3])
    }

    static func appendU16(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }

    static func appendU32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }

    static func appendU64(_ value: UInt64, to data: inout Data) {
        appendU32(UInt32(value & 0xFFFF_FFFF), to: &data)
        appendU32(UInt32(value >> 32), to: &data)
    }

    static func appendBEU32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8((value >> 24) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8(value & 0xFF))
    }

    static func utf16LENullTerminated(_ string: String) -> Data {
        var data = Data()
        for unit in string.utf16 {
            appendU16(unit, to: &data)
        }
        appendU16(0, to: &data)
        return data
    }

    static func decodeUTF16LENullTerminated(_ data: Data, offset: Int) -> (String, Int)? {
        var units: [UInt16] = []
        var cursor = offset
        while cursor + 2 <= data.count {
            guard let unit = u16(data, cursor) else { return nil }
            cursor += 2
            if unit == 0 {
                return (String(utf16CodeUnits: units, count: units.count), cursor)
            }
            units.append(unit)
        }
        return nil
    }

    /// PTP string: UINT8 character count including the terminating NUL, then UTF-16LE units.
    static func decodePTPString(_ data: Data, offset: Int) -> (String, Int)? {
        guard offset < data.count else { return nil }
        let count = Int(data[offset])
        var cursor = offset + 1
        if count == 0 {
            return ("", cursor)
        }
        let byteCount = count * 2
        guard cursor + byteCount <= data.count else { return nil }
        var units: [UInt16] = []
        for _ in 0..<count {
            guard let unit = u16(data, cursor) else { return nil }
            cursor += 2
            if unit != 0 {
                units.append(unit)
            }
        }
        return (String(utf16CodeUnits: units, count: units.count), cursor)
    }

    static func encodePTPString(_ string: String) -> Data {
        var data = Data()
        let units = Array(string.utf16)
        let count = min(units.count + 1, 255)
        data.append(UInt8(count))
        for unit in units.prefix(count - 1) {
            appendU16(unit, to: &data)
        }
        appendU16(0, to: &data)
        return data
    }

    static func asciiCString(_ data: Data, offset: Int) -> String {
        guard offset < data.count else { return "" }
        var bytes: [UInt8] = []
        var cursor = offset
        while cursor < data.count {
            let byte = data[cursor]
            if byte == 0 { break }
            bytes.append(byte)
            cursor += 1
        }
        return String(bytes: bytes, encoding: .ascii) ?? String(bytes: bytes, encoding: .utf8) ?? ""
    }
}

public enum R50Error: Error, Equatable, LocalizedError {
    case invalidPacket(String)
    case handshakeFailed(String)
    case notConnected
    case operationFailed(code: UInt16)
    case timeout
    case cancelled
    case io(String)
    case unsupported(String)
    case cameraBusy
    case pairingRequired

    public var errorDescription: String? {
        switch self {
        case .invalidPacket(let message): return "Invalid PTP/IP packet: \(message)"
        case .handshakeFailed(let message): return "Handshake failed: \(message)"
        case .notConnected: return "Camera is not connected"
        case .operationFailed(let code): return String(format: "Camera operation failed (0x%04X)", code)
        case .timeout: return "The camera did not respond in time"
        case .cancelled: return "Transfer cancelled"
        case .io(let message): return message
        case .unsupported(let message): return message
        case .cameraBusy: return "Camera is busy"
        case .pairingRequired: return "Confirm pairing on the Canon EOS R50 screen"
        }
    }
}
