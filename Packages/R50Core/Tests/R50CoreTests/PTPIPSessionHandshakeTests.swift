import XCTest
@testable import R50Core

final class PTPIPSessionHandshakeTests: XCTestCase {
    func testTwoSocketHandshakeAgainstMockCamera() async throws {
        let commandPair = MemoryTransportPair.make()
        let eventPair = MemoryTransportPair.make()
        let session = PTPIPSession(command: commandPair.client, event: eventPair.client)

        let cameraTask = Task {
            try await Self.runMockCamera(command: commandPair.server, event: eventPair.server)
        }

        try await session.connect(guid: Data(repeating: 0x42, count: 16), friendlyName: R50Defaults.clientName)
        let connectionNumber = await session.connectionNumber
        let cameraName = await session.cameraName
        XCTAssertEqual(connectionNumber, 1)
        XCTAssertEqual(cameraName, "EOS R50")
        await session.close()
        cameraTask.cancel()
    }

    private static func runMockCamera(command: MemoryByteTransport, event: MemoryByteTransport) async throws {
        try await command.connect()
        let commandBuffer = PTPIPStreamBuffer()
        let eventBuffer = PTPIPStreamBuffer()

        let initCommand = try await readPacket(command, commandBuffer)
        XCTAssertEqual(initCommand.type, .initCommandRequest)

        var ack = Data()
        ByteCodec.appendU32(1, to: &ack)
        ack.append(Data(repeating: 0x24, count: 16))
        ack.append(ByteCodec.utf16LENullTerminated("EOS R50"))
        ByteCodec.appendU32(0x0001_0000, to: &ack)
        try await command.send(PTPIPPacket(type: .initCommandAck, payload: ack).encoded)

        try await event.connect()
        let initEvent = try await readPacket(event, eventBuffer)
        XCTAssertEqual(initEvent.type, .initEventRequest)
        XCTAssertEqual(ByteCodec.u32(initEvent.payload, 0), 1)
        try await event.send(PTPIPPacket(type: .initEventAck).encoded)

        for expectedOpcode: UInt16 in [0x1002, 0x9114, 0x9115] {
            let requestPacket = try await readPacket(command, commandBuffer)
            let request = try PTPIPFactory.parseOperationRequest(requestPacket)
            XCTAssertEqual(request.opcode, expectedOpcode)
            try await command.send(
                PTPIPFactory.operationResponse(code: 0x2001, transactionID: request.transactionID).encoded
            )
        }
    }

    private static func readPacket(_ transport: MemoryByteTransport, _ buffer: PTPIPStreamBuffer) async throws -> PTPIPPacket {
        while true {
            if let packet = try buffer.nextPacket() {
                return packet
            }
            let chunk = try await transport.receive(maxLength: 4096)
            buffer.append(chunk)
        }
    }
}
