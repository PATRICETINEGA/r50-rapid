import Foundation

public struct PTPIPPacket: Equatable {
    public var type: PTPIPPacketType
    public var payload: Data

    public init(type: PTPIPPacketType, payload: Data = Data()) {
        self.type = type
        self.payload = payload
    }

    public var encoded: Data {
        var data = Data()
        let length = UInt32(8 + payload.count)
        ByteCodec.appendU32(length, to: &data)
        ByteCodec.appendU32(type.rawValue, to: &data)
        data.append(payload)
        return data
    }

    public static func decode(_ data: Data) throws -> PTPIPPacket {
        guard data.count >= 8 else {
            throw R50Error.invalidPacket("shorter than 8-byte header")
        }
        guard let length = ByteCodec.u32(data, 0), let rawType = ByteCodec.u32(data, 4) else {
            throw R50Error.invalidPacket("missing header fields")
        }
        guard length >= 8 else {
            throw R50Error.invalidPacket("length \(length) is less than 8")
        }
        guard Int(length) <= data.count else {
            throw R50Error.invalidPacket("truncated packet")
        }
        guard let type = PTPIPPacketType(rawValue: rawType) else {
            throw R50Error.invalidPacket(String(format: "unknown type 0x%08X", rawType))
        }
        let payload = data.subdata(in: 8..<Int(length))
        return PTPIPPacket(type: type, payload: payload)
    }

    public static func peekLength(_ data: Data) -> UInt32? {
        ByteCodec.u32(data, 0)
    }
}

public enum PTPIPFactory {
    public static let protocolVersion: UInt32 = 0x0001_0000

    public static func initCommandRequest(guid: Data, friendlyName: String) throws -> PTPIPPacket {
        guard guid.count == 16 else {
            throw R50Error.invalidPacket("client GUID must be 16 bytes")
        }
        var payload = Data()
        payload.append(guid)
        payload.append(ByteCodec.utf16LENullTerminated(friendlyName))
        ByteCodec.appendU32(protocolVersion, to: &payload)
        return PTPIPPacket(type: .initCommandRequest, payload: payload)
    }

    public static func parseInitCommandAck(_ packet: PTPIPPacket) throws -> InitCommandAck {
        guard packet.type == .initCommandAck else {
            throw R50Error.invalidPacket("expected Init_Command_Ack")
        }
        guard packet.payload.count >= 20 else {
            throw R50Error.invalidPacket("Init_Command_Ack payload too short")
        }
        guard let connectionNumber = ByteCodec.u32(packet.payload, 0) else {
            throw R50Error.invalidPacket("missing connection number")
        }
        let guid = packet.payload.subdata(in: 4..<20)
        var cameraName = ""
        if packet.payload.count > 20 {
            if let decoded = ByteCodec.decodeUTF16LENullTerminated(packet.payload, offset: 20) {
                cameraName = decoded.0
            }
        }
        return InitCommandAck(connectionNumber: connectionNumber, cameraGUID: guid, cameraName: cameraName)
    }

    public static func initEventRequest(connectionNumber: UInt32) -> PTPIPPacket {
        var payload = Data()
        ByteCodec.appendU32(connectionNumber, to: &payload)
        return PTPIPPacket(type: .initEventRequest, payload: payload)
    }

    public static func parseInitFail(_ packet: PTPIPPacket) -> UInt32 {
        ByteCodec.u32(packet.payload, 0) ?? 0
    }

    public static func operationRequest(
        opcode: UInt16,
        transactionID: UInt32,
        parameters: [UInt32] = [],
        dataPhase: PTPDataPhase = .noneOrIn
    ) -> PTPIPPacket {
        var payload = Data()
        ByteCodec.appendU32(dataPhase.rawValue, to: &payload)
        ByteCodec.appendU16(opcode, to: &payload)
        ByteCodec.appendU32(transactionID, to: &payload)
        for parameter in parameters.prefix(5) {
            ByteCodec.appendU32(parameter, to: &payload)
        }
        return PTPIPPacket(type: .operationRequest, payload: payload)
    }

    public static func parseOperationRequest(_ packet: PTPIPPacket) throws -> OperationRequest {
        guard packet.type == .operationRequest else {
            throw R50Error.invalidPacket("expected Operation_Request")
        }
        guard packet.payload.count >= 10 else {
            throw R50Error.invalidPacket("Operation_Request too short")
        }
        guard
            let phase = ByteCodec.u32(packet.payload, 0),
            let opcode = ByteCodec.u16(packet.payload, 4),
            let transactionID = ByteCodec.u32(packet.payload, 6)
        else {
            throw R50Error.invalidPacket("Operation_Request fields missing")
        }
        var parameters: [UInt32] = []
        var offset = 10
        while offset + 4 <= packet.payload.count {
            if let value = ByteCodec.u32(packet.payload, offset) {
                parameters.append(value)
            }
            offset += 4
        }
        return OperationRequest(
            dataPhase: phase,
            opcode: opcode,
            transactionID: transactionID,
            parameters: parameters
        )
    }

    public static func operationResponse(
        code: UInt16,
        transactionID: UInt32,
        parameters: [UInt32] = []
    ) -> PTPIPPacket {
        var payload = Data()
        ByteCodec.appendU16(code, to: &payload)
        ByteCodec.appendU32(transactionID, to: &payload)
        for parameter in parameters.prefix(5) {
            ByteCodec.appendU32(parameter, to: &payload)
        }
        return PTPIPPacket(type: .operationResponse, payload: payload)
    }

    public static func parseOperationResponse(_ packet: PTPIPPacket) throws -> OperationResponse {
        guard packet.type == .operationResponse else {
            throw R50Error.invalidPacket("expected Operation_Response")
        }
        guard packet.payload.count >= 6 else {
            throw R50Error.invalidPacket("Operation_Response too short")
        }
        guard let code = ByteCodec.u16(packet.payload, 0), let transactionID = ByteCodec.u32(packet.payload, 2) else {
            throw R50Error.invalidPacket("Operation_Response fields missing")
        }
        var parameters: [UInt32] = []
        var offset = 6
        while offset + 4 <= packet.payload.count {
            if let value = ByteCodec.u32(packet.payload, offset) {
                parameters.append(value)
            }
            offset += 4
        }
        return OperationResponse(code: code, transactionID: transactionID, parameters: parameters)
    }

    public static func startData(transactionID: UInt32, totalLength: UInt64) -> PTPIPPacket {
        var payload = Data()
        ByteCodec.appendU32(transactionID, to: &payload)
        ByteCodec.appendU64(totalLength, to: &payload)
        return PTPIPPacket(type: .startData, payload: payload)
    }

    public static func dataPacket(transactionID: UInt32, chunk: Data, end: Bool) -> PTPIPPacket {
        var payload = Data()
        ByteCodec.appendU32(transactionID, to: &payload)
        payload.append(chunk)
        return PTPIPPacket(type: end ? .endData : .data, payload: payload)
    }

    public static func parseDataPayload(_ packet: PTPIPPacket) throws -> (UInt32, Data) {
        guard packet.type == .data || packet.type == .endData || packet.type == .startData else {
            throw R50Error.invalidPacket("expected data-phase packet")
        }
        guard packet.payload.count >= 4, let transactionID = ByteCodec.u32(packet.payload, 0) else {
            throw R50Error.invalidPacket("data packet missing transaction ID")
        }
        if packet.type == .startData {
            return (transactionID, Data())
        }
        let chunk = packet.payload.count > 4 ? packet.payload.subdata(in: 4..<packet.payload.count) : Data()
        return (transactionID, chunk)
    }

    /// Returns the declared data-phase length, or `nil` when the camera reports the
    /// PTP/IP unknown-length sentinel `0xFFFFFFFFFFFFFFFF`.
    public static func parseStartDataLength(_ packet: PTPIPPacket) -> UInt64? {
        guard packet.type == .startData, let length = ByteCodec.u64(packet.payload, 4) else {
            return nil
        }
        if length == R50Defaults.unknownDataLength {
            return nil
        }
        return length
    }

    public static func probeResponse() -> PTPIPPacket {
        PTPIPPacket(type: .probeResponse)
    }
}

public struct InitCommandAck: Equatable {
    public var connectionNumber: UInt32
    public var cameraGUID: Data
    public var cameraName: String
}

public struct OperationRequest: Equatable {
    public var dataPhase: UInt32
    public var opcode: UInt16
    public var transactionID: UInt32
    public var parameters: [UInt32]
}

public struct OperationResponse: Equatable {
    public var code: UInt16
    public var transactionID: UInt32
    public var parameters: [UInt32]
}

public final class PTPIPStreamBuffer: @unchecked Sendable {
    private var buffer = Data()

    public init() {}

    public func append(_ data: Data) {
        buffer.append(data)
    }

    public func nextPacket() throws -> PTPIPPacket? {
        guard buffer.count >= 8 else { return nil }
        guard let length = PTPIPPacket.peekLength(buffer) else { return nil }
        if length < 8 {
            throw R50Error.invalidPacket("length \(length) is less than 8")
        }
        if length > 64 * 1024 * 1024 {
            throw R50Error.invalidPacket("packet length \(length) exceeds 64 MB")
        }
        guard buffer.count >= Int(length) else { return nil }
        let packetData = buffer.subdata(in: 0..<Int(length))
        buffer.removeSubrange(0..<Int(length))
        let rawType = ByteCodec.u32(packetData, 4) ?? 0
        if PTPIPPacketType(rawValue: rawType) == nil {
            // Skip vendor packets we do not understand instead of dropping the session.
            return try nextPacket()
        }
        return try PTPIPPacket.decode(packetData)
    }
}
