import Foundation

public struct PTPTransactionResult: Equatable {
    public var response: OperationResponse
    public var data: Data
}

/// Command + event channel PTP/IP session. Transport-agnostic so unit tests can run on Linux.
public final class PTPIPSession {
    public let command: PTPByteTransport
    public let event: PTPByteTransport
    public private(set) var handshake = HandshakeStateMachine()
    public private(set) var cameraName: String = ""
    public private(set) var connectionNumber: UInt32 = 0

    private var commandBuffer = PTPIPStreamBuffer()
    private var eventBuffer = PTPIPStreamBuffer()
    private var transactionID: UInt32 = 0
    private let lock = NSLock()

    public init(command: PTPByteTransport, event: PTPByteTransport) {
        self.command = command
        self.event = event
    }

    public func connect(guid: Data, friendlyName: String) async throws {
        try await command.connect()
        let startActions = try handshake.start(guid: guid, friendlyName: friendlyName)
        try await perform(startActions)

        while true {
            let packet = try await readPacket(from: command, buffer: commandBuffer)
            _ = try handshake.handleCommandPacket(packet)
            if case .awaitingEventAck = handshake.state {
                break
            }
            if case .failed = handshake.state {
                throw R50Error.handshakeFailed("command handshake failed")
            }
        }

        try await event.connect()
        if let number = handshake.connectionNumber {
            let request = PTPIPFactory.initEventRequest(connectionNumber: number)
            try await event.send(request.encoded)
        }

        while true {
            let packet = try await readPacket(from: event, buffer: eventBuffer)
            let actions = try handshake.handleEventPacket(packet)
            try await perform(actions)
            if case .awaitingOpenSession = handshake.state {
                break
            }
        }

        try await runSessionSetup()
        cameraName = handshake.cameraName
        connectionNumber = handshake.connectionNumber ?? 0
    }

    public func close() {
        command.close()
        event.close()
    }

    public func keepDeviceOn() async throws {
        _ = try await runOperation(opcode: PTPOperation.eosKeepDeviceOn.rawValue)
    }

    public func getEvent() async throws -> [CanonCameraEvent] {
        let result = try await runDataIn(opcode: PTPOperation.eosGetEvent.rawValue)
        return CanonEventParser.parse(result.data)
    }

    public func getStorageIDs() async throws -> [UInt32] {
        let result = try await runDataIn(opcode: PTPOperation.getStorageIDs.rawValue)
        return try PTPStorageIDs.parse(result.data).ids
    }

    public func getObjectHandles(storageID: UInt32) async throws -> [UInt32] {
        let result = try await runDataIn(
            opcode: PTPOperation.getObjectHandles.rawValue,
            parameters: [storageID, 0, 0xFFFF_FFFF]
        )
        return try PTPObjectHandles.parse(result.data).handles
    }

    public func getObjectInfo(handle: UInt32) async throws -> PTPObjectInfo {
        do {
            let result = try await runDataIn(opcode: PTPOperation.getObjectInfo.rawValue, parameters: [handle])
            return try PTPObjectInfo.parse(result.data)
        } catch {
            let result = try await runDataIn(opcode: PTPOperation.eosGetObjectInfo.rawValue, parameters: [handle])
            return try PTPObjectInfo.parse(result.data)
        }
    }

    public func getThumb(handle: UInt32) async throws -> Data {
        do {
            let result = try await runDataIn(opcode: PTPOperation.eosGetThumbEx.rawValue, parameters: [handle])
            if !result.data.isEmpty { return result.data }
        } catch {
            // Fall through to the standard thumbnail opcode.
        }
        let result = try await runDataIn(opcode: PTPOperation.getThumb.rawValue, parameters: [handle])
        return result.data
    }

    public func getPartialObject(handle: UInt32, offset: UInt64, maxBytes: UInt32, objectSize: UInt64) async throws -> Data {
        let opcodes = PartialObjectOpcode.fallbacks(for: objectSize, offset: offset)
        var lastError: Error = R50Error.operationFailed(code: PTPResponseCode.operationNotSupported.rawValue)
        for opcode in opcodes {
            do {
                let parameters = PartialObjectOpcode.parameters(handle: handle, offset: offset, maxBytes: maxBytes, opcode: opcode)
                let result = try await runDataIn(opcode: opcode, parameters: parameters)
                return result.data
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    public func transferComplete(handle: UInt32) async {
        _ = try? await runOperation(opcode: PTPOperation.eosTransferComplete.rawValue, parameters: [handle])
    }

    public func pollEventChannelOnce() async {
        do {
            let packet = try await readPacket(from: event, buffer: eventBuffer)
            let actions = try handshake.handleEventPacket(packet)
            try await perform(actions)
        } catch {
            // Event-channel timeouts are normal; Canon EOS cameras report events via GetEvent.
        }
    }

    private func runSessionSetup() async throws {
        transactionID = 0
        let open = handshake.openSessionRequest(transactionID: 0)
        try await command.send(open.encoded)
        try await waitForSetupResponse()

        transactionID = 1
        let remote = handshake.setRemoteModeRequest(transactionID: transactionID)
        try await command.send(remote.encoded)
        try await waitForSetupResponse()

        transactionID = 2
        let eventMode = handshake.setEventModeRequest(transactionID: transactionID)
        try await command.send(eventMode.encoded)
        try await waitForSetupResponse()
    }

    private func waitForSetupResponse() async throws {
        while true {
            let packet = try await readPacket(from: command, buffer: commandBuffer)
            if packet.type == .operationResponse {
                let response = try PTPIPFactory.parseOperationResponse(packet)
                let actions = try handshake.handleOperationResponse(response)
                try await perform(actions)
                return
            }
        }
    }

    @discardableResult
    public func runOperation(opcode: UInt16, parameters: [UInt32] = []) async throws -> OperationResponse {
        let tx = nextTransactionID()
        let request = PTPIPFactory.operationRequest(opcode: opcode, transactionID: tx, parameters: parameters, dataPhase: .noneOrIn)
        try await command.send(request.encoded)
        while true {
            let packet = try await readPacket(from: command, buffer: commandBuffer)
            if packet.type == .operationResponse {
                let response = try PTPIPFactory.parseOperationResponse(packet)
                if response.code != PTPResponseCode.ok.rawValue {
                    throw R50Error.operationFailed(code: response.code)
                }
                return response
            }
        }
    }

    public func runDataIn(opcode: UInt16, parameters: [UInt32] = []) async throws -> PTPTransactionResult {
        let tx = nextTransactionID()
        let request = PTPIPFactory.operationRequest(opcode: opcode, transactionID: tx, parameters: parameters, dataPhase: .dataIn)
        try await command.send(request.encoded)

        var collected = Data()
        var response: OperationResponse?
        while response == nil {
            let packet = try await readPacket(from: command, buffer: commandBuffer)
            switch packet.type {
            case .startData:
                continue
            case .data, .endData:
                let parsed = try PTPIPFactory.parseDataPayload(packet)
                collected.append(parsed.1)
            case .operationResponse:
                let parsed = try PTPIPFactory.parseOperationResponse(packet)
                if parsed.code != PTPResponseCode.ok.rawValue {
                    throw R50Error.operationFailed(code: parsed.code)
                }
                response = parsed
            default:
                continue
            }
        }
        return PTPTransactionResult(response: response!, data: collected)
    }

    private func nextTransactionID() -> UInt32 {
        lock.lock()
        transactionID += 1
        if transactionID == 0 { transactionID = 1 }
        let value = transactionID
        lock.unlock()
        return value
    }

    private func perform(_ actions: [HandshakeAction]) async throws {
        for action in actions {
            switch action {
            case .sendOnCommand(let data):
                try await command.send(data)
            case .sendOnEvent(let data):
                // Event channel may not be connected yet during command ack handling.
                try? await event.send(data)
            case .openEventChannel:
                break
            case .sendOpenSession, .sendSetRemoteMode, .sendSetEventMode, .ready:
                break
            }
        }
    }

    private func readPacket(from transport: PTPByteTransport, buffer: PTPIPStreamBuffer) async throws -> PTPIPPacket {
        while true {
            if let packet = try buffer.nextPacket() {
                return packet
            }
            let chunk = try await transport.receive(maxLength: 64 * 1024)
            if chunk.isEmpty {
                throw R50Error.notConnected
            }
            buffer.append(chunk)
        }
    }
}

extension PTPIPSession: PartialObjectSource {
    public func readPartial(handle: UInt32, offset: UInt64, maxBytes: UInt32) async throws -> Data {
        try await getPartialObject(handle: handle, offset: offset, maxBytes: maxBytes, objectSize: UInt64(UInt32.max))
    }
}
