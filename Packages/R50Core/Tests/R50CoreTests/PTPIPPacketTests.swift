import XCTest
@testable import R50Core

final class PTPIPPacketTests: XCTestCase {
    func testInitCommandRequestEncodingMatchesCanonLayout() throws {
        let guid = Data((0..<16).map { UInt8($0) })
        let packet = try PTPIPFactory.initCommandRequest(guid: guid, friendlyName: "iPhone")
        let encoded = packet.encoded

        XCTAssertEqual(ByteCodec.u32(encoded, 0), 42)
        XCTAssertEqual(ByteCodec.u32(encoded, 4), 1)
        XCTAssertEqual(encoded.subdata(in: 8..<24), guid)
        XCTAssertEqual(Array(encoded[24..<36]), [0x69, 0x00, 0x50, 0x00, 0x68, 0x00, 0x6F, 0x00, 0x6E, 0x00, 0x65, 0x00])
        XCTAssertEqual(ByteCodec.u16(encoded, 36), 0)
        XCTAssertEqual(ByteCodec.u32(encoded, 38), 0x0001_0000)

        let decoded = try PTPIPPacket.decode(encoded)
        XCTAssertEqual(decoded.type, .initCommandRequest)
        XCTAssertEqual(decoded.payload.prefix(16), guid)
    }

    func testInitCommandAckRoundTrip() throws {
        var payload = Data()
        ByteCodec.appendU32(7, to: &payload)
        payload.append(Data(repeating: 0xAB, count: 16))
        payload.append(ByteCodec.utf16LENullTerminated("EOS R50"))
        ByteCodec.appendU32(0x0001_0000, to: &payload)
        let packet = PTPIPPacket(type: .initCommandAck, payload: payload)
        let decoded = try PTPIPPacket.decode(packet.encoded)
        let ack = try PTPIPFactory.parseInitCommandAck(decoded)
        XCTAssertEqual(ack.connectionNumber, 7)
        XCTAssertEqual(ack.cameraName, "EOS R50")
        XCTAssertEqual(ack.cameraGUID, Data(repeating: 0xAB, count: 16))
    }

    func testInitEventRequestAndAck() throws {
        let request = PTPIPFactory.initEventRequest(connectionNumber: 3)
        XCTAssertEqual(ByteCodec.u32(request.encoded, 0), 12)
        XCTAssertEqual(ByteCodec.u32(request.encoded, 4), 3)
        XCTAssertEqual(ByteCodec.u32(request.encoded, 8), 3)

        let ack = PTPIPPacket(type: .initEventAck)
        let decoded = try PTPIPPacket.decode(ack.encoded)
        XCTAssertEqual(decoded.type, .initEventAck)
        XCTAssertTrue(decoded.payload.isEmpty)
    }

    func testOperationRequestAndResponse() throws {
        let request = PTPIPFactory.operationRequest(
            opcode: PTPOperation.openSession.rawValue,
            transactionID: 0,
            parameters: [1]
        )
        let parsed = try PTPIPFactory.parseOperationRequest(try PTPIPPacket.decode(request.encoded))
        XCTAssertEqual(parsed.opcode, 0x1002)
        XCTAssertEqual(parsed.transactionID, 0)
        XCTAssertEqual(parsed.parameters, [1])

        let response = PTPIPFactory.operationResponse(code: 0x2001, transactionID: 4, parameters: [9])
        let parsedResponse = try PTPIPFactory.parseOperationResponse(try PTPIPPacket.decode(response.encoded))
        XCTAssertEqual(parsedResponse.code, 0x2001)
        XCTAssertEqual(parsedResponse.transactionID, 4)
        XCTAssertEqual(parsedResponse.parameters, [9])
    }

    func testDataPhasePacketsAndStreamBuffer() throws {
        let start = PTPIPFactory.startData(transactionID: 11, totalLength: 5)
        let data = PTPIPFactory.dataPacket(transactionID: 11, chunk: Data([1, 2]), end: false)
        let end = PTPIPFactory.dataPacket(transactionID: 11, chunk: Data([3, 4, 5]), end: true)

        let buffer = PTPIPStreamBuffer()
        var blob = Data()
        blob.append(start.encoded)
        blob.append(data.encoded)
        blob.append(end.encoded)
        buffer.append(blob.prefix(5))
        XCTAssertNil(try buffer.nextPacket())
        buffer.append(blob.dropFirst(5))

        let p1 = try XCTUnwrap(buffer.nextPacket())
        let p2 = try XCTUnwrap(buffer.nextPacket())
        let p3 = try XCTUnwrap(buffer.nextPacket())
        XCTAssertEqual(p1.type, .startData)
        XCTAssertEqual(try PTPIPFactory.parseDataPayload(p2).1, Data([1, 2]))
        XCTAssertEqual(try PTPIPFactory.parseDataPayload(p3).1, Data([3, 4, 5]))
        XCTAssertNil(try buffer.nextPacket())
    }

    func testRejectsShortPackets() {
        XCTAssertThrowsError(try PTPIPPacket.decode(Data([1, 2, 3])))
    }
}
