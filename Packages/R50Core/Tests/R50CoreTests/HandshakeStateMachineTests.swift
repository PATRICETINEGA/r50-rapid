import XCTest
@testable import R50Core

final class HandshakeStateMachineTests: XCTestCase {
    func testFullHandshakeSequence() throws {
        var machine = HandshakeStateMachine()
        let guid = Data(repeating: 0x11, count: 16)
        let start = try machine.start(guid: guid, friendlyName: R50Defaults.clientName)
        XCTAssertEqual(machine.state, .awaitingCommandAck)
        XCTAssertEqual(start.count, 1)

        var ackPayload = Data()
        ByteCodec.appendU32(1, to: &ackPayload)
        ackPayload.append(Data(repeating: 0x22, count: 16))
        ackPayload.append(ByteCodec.utf16LENullTerminated("EOS R50"))
        ByteCodec.appendU32(0x0001_0000, to: &ackPayload)
        let afterAck = try machine.handleCommandPacket(PTPIPPacket(type: .initCommandAck, payload: ackPayload))
        XCTAssertEqual(machine.state, .awaitingEventAck)
        XCTAssertEqual(machine.connectionNumber, 1)
        XCTAssertEqual(machine.cameraName, "EOS R50")
        XCTAssertTrue(afterAck.contains(.openEventChannel))

        let afterEvent = try machine.handleEventPacket(PTPIPPacket(type: .initEventAck))
        XCTAssertEqual(machine.state, .awaitingOpenSession)
        XCTAssertEqual(afterEvent, [.sendOpenSession])

        let afterOpen = try machine.handleOperationResponse(OperationResponse(code: 0x2001, transactionID: 0, parameters: []))
        XCTAssertEqual(machine.state, .awaitingRemoteMode)
        XCTAssertEqual(afterOpen, [.sendSetRemoteMode])

        let afterRemote = try machine.handleOperationResponse(OperationResponse(code: 0x2001, transactionID: 1, parameters: []))
        XCTAssertEqual(machine.state, .awaitingEventMode)
        XCTAssertEqual(afterRemote, [.sendSetEventMode])

        let afterEventMode = try machine.handleOperationResponse(OperationResponse(code: 0x2001, transactionID: 2, parameters: []))
        XCTAssertEqual(machine.state, .established(connectionNumber: 1))
        XCTAssertEqual(afterEventMode, [.ready(connectionNumber: 1, cameraName: "EOS R50")])
    }

    func testInitFailRejectedInitiator() {
        var machine = HandshakeStateMachine()
        _ = try? machine.start(guid: Data(repeating: 1, count: 16), friendlyName: "R50 Rapid iPhone X")
        var payload = Data()
        ByteCodec.appendU32(1, to: &payload)
        XCTAssertThrowsError(try machine.handleCommandPacket(PTPIPPacket(type: .initFail, payload: payload)))
        if case .failed(let message) = machine.state {
            XCTAssertTrue(message.contains("pairing") || message.contains("rejected"))
        } else {
            XCTFail("expected failed state")
        }
    }

    func testProbeRequestIsAnswered() throws {
        var machine = try establishedMachine()
        let actions = try machine.handleEventPacket(PTPIPPacket(type: .probeRequest))
        XCTAssertEqual(actions.count, 1)
        if case .sendOnEvent(let data) = actions[0] {
            let packet = try PTPIPPacket.decode(data)
            XCTAssertEqual(packet.type, .probeResponse)
        } else {
            XCTFail("expected probe response")
        }
    }

    func testSessionSetupPacketsUseCanonOpcodes() throws {
        let machine = HandshakeStateMachine()
        let open = try PTPIPFactory.parseOperationRequest(machine.openSessionRequest())
        XCTAssertEqual(open.opcode, 0x1002)
        XCTAssertEqual(open.parameters, [1])
        let remote = try PTPIPFactory.parseOperationRequest(machine.setRemoteModeRequest(transactionID: 1))
        XCTAssertEqual(remote.opcode, 0x9114)
        XCTAssertEqual(remote.parameters, [1])
        let eventMode = try PTPIPFactory.parseOperationRequest(machine.setEventModeRequest(transactionID: 2))
        XCTAssertEqual(eventMode.opcode, 0x9115)
        XCTAssertEqual(eventMode.parameters, [1])
    }

    private func establishedMachine() throws -> HandshakeStateMachine {
        var machine = HandshakeStateMachine()
        _ = try machine.start(guid: Data(repeating: 0x11, count: 16), friendlyName: "R50 Rapid iPhone X")
        var ackPayload = Data()
        ByteCodec.appendU32(1, to: &ackPayload)
        ackPayload.append(Data(repeating: 0x22, count: 16))
        ackPayload.append(ByteCodec.utf16LENullTerminated("EOS R50"))
        _ = try machine.handleCommandPacket(PTPIPPacket(type: .initCommandAck, payload: ackPayload))
        _ = try machine.handleEventPacket(PTPIPPacket(type: .initEventAck))
        _ = try machine.handleOperationResponse(OperationResponse(code: 0x2001, transactionID: 0, parameters: []))
        _ = try machine.handleOperationResponse(OperationResponse(code: 0x2001, transactionID: 1, parameters: []))
        _ = try machine.handleOperationResponse(OperationResponse(code: 0x2001, transactionID: 2, parameters: []))
        return machine
    }
}
