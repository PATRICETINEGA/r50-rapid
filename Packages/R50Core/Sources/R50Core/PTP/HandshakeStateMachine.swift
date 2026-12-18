import Foundation

public enum HandshakeState: Equatable {
    case idle
    case awaitingCommandAck
    case awaitingEventAck
    case awaitingOpenSession
    case awaitingRemoteMode
    case awaitingEventMode
    case established(connectionNumber: UInt32)
    case failed(String)
}

public enum HandshakeAction: Equatable {
    case sendOnCommand(Data)
    case sendOnEvent(Data)
    case openEventChannel
    case sendOpenSession
    case sendSetRemoteMode
    case sendSetEventMode
    case ready(connectionNumber: UInt32, cameraName: String)
}

public struct HandshakeStateMachine: Equatable {
    public private(set) var state: HandshakeState = .idle
    public private(set) var connectionNumber: UInt32?
    public private(set) var cameraName: String = ""
    public var sessionID: UInt32 = 1

    public init() {}

    public mutating func start(guid: Data, friendlyName: String) throws -> [HandshakeAction] {
        let packet = try PTPIPFactory.initCommandRequest(guid: guid, friendlyName: friendlyName)
        state = .awaitingCommandAck
        return [.sendOnCommand(packet.encoded)]
    }

    public mutating func handleCommandPacket(_ packet: PTPIPPacket) throws -> [HandshakeAction] {
        switch state {
        case .awaitingCommandAck:
            if packet.type == .initFail {
                let reason = PTPIPFactory.parseInitFail(packet)
                let message = failMessage(reason)
                state = .failed(message)
                throw R50Error.handshakeFailed(message)
            }
            let ack = try PTPIPFactory.parseInitCommandAck(packet)
            connectionNumber = ack.connectionNumber
            cameraName = ack.cameraName
            state = .awaitingEventAck
            let eventRequest = PTPIPFactory.initEventRequest(connectionNumber: ack.connectionNumber)
            return [.openEventChannel, .sendOnEvent(eventRequest.encoded)]
        case .awaitingOpenSession, .awaitingRemoteMode, .awaitingEventMode:
            if packet.type == .operationResponse {
                let response = try PTPIPFactory.parseOperationResponse(packet)
                return try handleOperationResponse(response)
            }
            return []
        default:
            return []
        }
    }

    public mutating func handleEventPacket(_ packet: PTPIPPacket) throws -> [HandshakeAction] {
        switch state {
        case .awaitingEventAck:
            if packet.type == .initFail {
                let reason = PTPIPFactory.parseInitFail(packet)
                let message = failMessage(reason)
                state = .failed(message)
                throw R50Error.handshakeFailed(message)
            }
            guard packet.type == .initEventAck else {
                throw R50Error.handshakeFailed("expected Init_Event_Ack")
            }
            state = .awaitingOpenSession
            return [.sendOpenSession]
        case .established:
            if packet.type == .probeRequest {
                return [.sendOnEvent(PTPIPFactory.probeResponse().encoded)]
            }
            return []
        default:
            if packet.type == .probeRequest {
                return [.sendOnEvent(PTPIPFactory.probeResponse().encoded)]
            }
            return []
        }
    }

    public mutating func handleOperationResponse(_ response: OperationResponse) throws -> [HandshakeAction] {
        let ok = response.code == PTPResponseCode.ok.rawValue
            || response.code == PTPResponseCode.sessionAlreadyOpen.rawValue
        guard ok else {
            let message = String(format: "operation failed with 0x%04X", response.code)
            state = .failed(message)
            throw R50Error.operationFailed(code: response.code)
        }
        switch state {
        case .awaitingOpenSession:
            state = .awaitingRemoteMode
            return [.sendSetRemoteMode]
        case .awaitingRemoteMode:
            state = .awaitingEventMode
            return [.sendSetEventMode]
        case .awaitingEventMode:
            let number = connectionNumber ?? 0
            state = .established(connectionNumber: number)
            return [.ready(connectionNumber: number, cameraName: cameraName)]
        default:
            return []
        }
    }

    public func openSessionRequest(transactionID: UInt32 = 0) -> PTPIPPacket {
        PTPIPFactory.operationRequest(
            opcode: PTPOperation.openSession.rawValue,
            transactionID: transactionID,
            parameters: [sessionID]
        )
    }

    public func setRemoteModeRequest(transactionID: UInt32) -> PTPIPPacket {
        PTPIPFactory.operationRequest(
            opcode: PTPOperation.eosSetRemoteMode.rawValue,
            transactionID: transactionID,
            parameters: [1]
        )
    }

    public func setEventModeRequest(transactionID: UInt32) -> PTPIPPacket {
        PTPIPFactory.operationRequest(
            opcode: PTPOperation.eosSetEventMode.rawValue,
            transactionID: transactionID,
            parameters: [1]
        )
    }

    private func failMessage(_ reason: UInt32) -> String {
        switch reason {
        case 1: return "Camera rejected this initiator. Put the R50 in pairing mode and confirm the connection."
        case 2: return "Camera is busy with another host."
        default: return "Camera refused the PTP/IP handshake."
        }
    }
}
