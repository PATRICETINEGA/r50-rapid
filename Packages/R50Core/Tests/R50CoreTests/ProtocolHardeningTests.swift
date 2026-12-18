import XCTest
@testable import R50Core

final class ProtocolHardeningTests: XCTestCase {
    func testStreamBufferReassemblesFragmentedAndCoalescedPackets() async throws {
        let start = PTPIPFactory.startData(transactionID: 9, totalLength: 6)
        let data = PTPIPFactory.dataPacket(transactionID: 9, chunk: Data([1, 2, 3]), end: false)
        let end = PTPIPFactory.dataPacket(transactionID: 9, chunk: Data([4, 5, 6]), end: true)
        var blob = Data()
        blob.append(start.encoded)
        blob.append(data.encoded)
        blob.append(end.encoded)

        let transport = ScriptedByteTransport(inbound: blob, fragmentSize: 3)
        try await transport.connect()

        let buffer = PTPIPStreamBuffer()
        var packets: [PTPIPPacket] = []
        while packets.count < 3 {
            if let packet = try buffer.nextPacket() {
                packets.append(packet)
                continue
            }
            let chunk = try await transport.receive(maxLength: 64)
            buffer.append(chunk)
        }
        XCTAssertEqual(packets.map(\.type), [.startData, .data, .endData])
        XCTAssertEqual(try PTPIPFactory.parseDataPayload(packets[2]).1, Data([4, 5, 6]))
    }

    func testUnknownStartDataLengthIsTreatedAsOpenEnded() {
        let known = PTPIPFactory.startData(transactionID: 1, totalLength: 4096)
        XCTAssertEqual(PTPIPFactory.parseStartDataLength(known), 4096)

        let unknown = PTPIPFactory.startData(transactionID: 1, totalLength: R50Defaults.unknownDataLength)
        XCTAssertNil(PTPIPFactory.parseStartDataLength(unknown))
    }

    func testStreamBufferSkipsUnknownPacketTypes() throws {
        var unknown = Data()
        ByteCodec.appendU32(8, to: &unknown)
        ByteCodec.appendU32(0x0000_00FF, to: &unknown)
        let probe = PTPIPFactory.probeResponse()
        let buffer = PTPIPStreamBuffer()
        buffer.append(unknown + probe.encoded)
        let packet = try XCTUnwrap(buffer.nextPacket())
        XCTAssertEqual(packet.type, .probeResponse)
    }

    func testEmptyAndMalformedEventsNeverCrash() {
        XCTAssertTrue(CanonEventParser.parse(Data()).isEmpty)
        XCTAssertTrue(CanonEventParser.parse(Data([0x01, 0x02, 0x03])).isEmpty)

        var truncated = Data()
        ByteCodec.appendU32(64, to: &truncated)
        ByteCodec.appendU32(CanonEventCode.objectAddedEx.rawValue, to: &truncated)
        truncated.append(Data(repeating: 0x11, count: 8))
        XCTAssertTrue(CanonEventParser.parse(truncated).isEmpty)

        var unknown = Data()
        ByteCodec.appendU32(16, to: &unknown)
        ByteCodec.appendU32(0xC1FF, to: &unknown)
        ByteCodec.appendU32(0x42, to: &unknown)
        ByteCodec.appendU32(0, to: &unknown)
        unknown.append(CanonEventParser.terminator())
        let events = CanonEventParser.parse(unknown)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].objectHandle, 0x42)
        XCTAssertFalse(events[0].isNewObject)
    }

    func testStandardPTPObjectAddedIsANewObject() {
        var record = Data()
        ByteCodec.appendU32(12, to: &record)
        ByteCodec.appendU32(PTPEventCode.objectAdded.rawValue, to: &record)
        ByteCodec.appendU32(0x77, to: &record)
        record.append(CanonEventParser.terminator())
        let events = CanonEventParser.parse(record)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].objectHandle, 0x77)
        XCTAssertTrue(events[0].isNewObject)
    }

    func testHandleLedgerDeduplicatesDownloadedAndInFlightHandles() {
        let store = InMemoryKeyValueStore()
        let ledger = HandleLedger(store: store)
        XCTAssertFalse(ledger.contains(10))
        ledger.markInFlight(10)
        XCTAssertTrue(ledger.contains(10))
        ledger.markDownloaded(10)
        XCTAssertTrue(ledger.contains(10))
        ledger.markInFlight(11)
        ledger.markFailed(11)
        XCTAssertFalse(ledger.contains(11))

        let restored = HandleLedger(store: store)
        XCTAssertTrue(restored.contains(10))
        XCTAssertFalse(restored.contains(11))
    }

    func testSixtyFourBitPartialObjectParameters() {
        let offset: UInt64 = 5_000_000_000
        XCTAssertEqual(
            PartialObjectOpcode.opcode(for: offset + 10, offset: offset),
            PTPOperation.eosGetPartialObject64.rawValue
        )
        let fallbacks = PartialObjectOpcode.fallbacks(for: offset + 10, offset: offset)
        XCTAssertEqual(fallbacks.first, PTPOperation.eosGetPartialObjectEx64.rawValue)
        let params = PartialObjectOpcode.parameters(
            handle: 9,
            offset: offset,
            maxBytes: 2048,
            opcode: PTPOperation.eosGetPartialObjectEx64.rawValue
        )
        XCTAssertEqual(params[0], 9)
        XCTAssertEqual(params[1], UInt32(offset & 0xFFFF_FFFF))
        XCTAssertEqual(params[2], UInt32(offset >> 32))
        XCTAssertEqual(params[3], 2048)
        XCTAssertGreaterThan(params[2], 0)
    }

    func testCancelRemovesPartialFile() async throws {
        let payload = Data(repeating: 0x11, count: 200_000)
        let source = MemoryObjectSource(payload: payload, delayNanoseconds: 20_000_000)
        let engine = TransferEngine(chunkSize: 4096)
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("r50rapid-cancel-\(UUID().uuidString).bin")
        do {
            _ = try await engine.download(
                handle: 4,
                filename: "cancel.bin",
                totalBytes: UInt64(payload.count),
                destination: destination,
                source: source
            ) { progress in
                if progress.bytesReceived > 0 {
                    engine.cancel()
                }
            }
            XCTFail("expected cancellation")
        } catch {
            // expected
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathExtension("part").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testIconGeneratorProduces1024PNG() throws {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let script = repo.appendingPathComponent("scripts/generate-icon.py")
        XCTAssertTrue(FileManager.default.fileExists(atPath: script.path), "missing \(script.path)")

        let output = FileManager.default.temporaryDirectory.appendingPathComponent("r50-icon-\(UUID().uuidString).png")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [script.path, output.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "")

        let data = try Data(contentsOf: output)
        XCTAssertGreaterThan(data.count, 8_000)
        XCTAssertEqual(Array(data.prefix(8)), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        // IHDR width/height sit at bytes 16..<24, big-endian.
        XCTAssertEqual(data[16], 0)
        XCTAssertEqual(data[17], 0)
        XCTAssertEqual(data[18], 0x04)
        XCTAssertEqual(data[19], 0x00)
        XCTAssertEqual(data[20], 0)
        XCTAssertEqual(data[21], 0)
        XCTAssertEqual(data[22], 0x04)
        XCTAssertEqual(data[23], 0x00)
    }
}
