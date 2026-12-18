import XCTest
@testable import R50Core

final class TransferEngineTests: XCTestCase {
    func testChunkedDownloadWritesWholeFile() async throws {
        let payload = Data((0..<50_000).map { UInt8($0 % 251) })
        let source = MemoryObjectSource(payload: payload)
        let engine = TransferEngine(chunkSize: 4096)
        let destination = temporaryFile("full.bin")
        let url = try await engine.download(
            handle: 1,
            filename: "full.bin",
            totalBytes: UInt64(payload.count),
            destination: destination,
            source: source
        )
        XCTAssertEqual(try Data(contentsOf: url), payload)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathExtension("part").path))
    }

    func testMidTransferDropThenResume() async throws {
        let payload = Data((0..<40_000).map { UInt8(($0 * 3) % 255) })
        let source = MemoryObjectSource(payload: payload, dropAfterBytes: 12_000)
        let engine = TransferEngine(chunkSize: 2048)
        let destination = temporaryFile("resume.bin")

        do {
            _ = try await engine.download(
                handle: 9,
                filename: "resume.bin",
                totalBytes: UInt64(payload.count),
                destination: destination,
                source: source
            )
            XCTFail("expected simulated drop")
        } catch {
            // expected
        }

        let partURL = destination.appendingPathExtension("part")
        XCTAssertTrue(FileManager.default.fileExists(atPath: partURL.path))
        let partialSize = TransferEngine.resumeOffset(for: destination)
        XCTAssertGreaterThan(partialSize, 0)
        XCTAssertLessThan(partialSize, UInt64(payload.count))

        source.dropAfterBytes = nil
        let url = try await engine.download(
            handle: 9,
            filename: "resume.bin",
            totalBytes: UInt64(payload.count),
            destination: destination,
            source: source
        )
        XCTAssertEqual(try Data(contentsOf: url), payload)
        XCTAssertGreaterThanOrEqual(source.lowestOffsetRequestedAfterDrop, partialSize)
    }

    func testPauseAndResume() async throws {
        let payload = Data(repeating: 0x5A, count: 30_000)
        let source = MemoryObjectSource(payload: payload, delayNanoseconds: 2_000_000)
        let engine = TransferEngine(chunkSize: 2048)
        let destination = temporaryFile("pause.bin")

        let task = Task {
            try await engine.download(
                handle: 3,
                filename: "pause.bin",
                totalBytes: UInt64(payload.count),
                destination: destination,
                source: source
            )
        }
        try await Task.sleep(nanoseconds: 20_000_000)
        engine.pause()
        try await Task.sleep(nanoseconds: 30_000_000)
        let pausedSize = TransferEngine.resumeOffset(for: destination)
        try await Task.sleep(nanoseconds: 30_000_000)
        let stillPaused = TransferEngine.resumeOffset(for: destination)
        XCTAssertEqual(pausedSize, stillPaused)
        engine.resume()
        let url = try await task.value
        XCTAssertEqual(try Data(contentsOf: url), payload)
    }

    func testPartialOpcodeSelectionForLargeVideos() {
        XCTAssertEqual(PartialObjectOpcode.opcode(for: 1000, offset: 0), PTPOperation.getPartialObject.rawValue)
        XCTAssertEqual(
            PartialObjectOpcode.opcode(for: 5_000_000_000, offset: 0),
            PTPOperation.eosGetPartialObject64.rawValue
        )
        XCTAssertTrue(PartialObjectOpcode.fallbacks(for: 100, offset: 0).contains(PTPOperation.eosGetPartialObject.rawValue))
        XCTAssertTrue(PartialObjectOpcode.fallbacks(for: 100, offset: 0).contains(PTPOperation.eosGetPartialObjectEx.rawValue))
    }

    private func temporaryFile(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("r50rapid-tests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent(name)
    }
}

final class MemoryObjectSource: PartialObjectSource {
    let payload: Data
    var dropAfterBytes: UInt64?
    var delayNanoseconds: UInt64
    var lowestOffsetRequestedAfterDrop: UInt64 = .max
    private var dropped = false

    init(payload: Data, dropAfterBytes: UInt64? = nil, delayNanoseconds: UInt64 = 0) {
        self.payload = payload
        self.dropAfterBytes = dropAfterBytes
        self.delayNanoseconds = delayNanoseconds
    }

    func readPartial(handle: UInt32, offset: UInt64, maxBytes: UInt32) async throws -> Data {
        if delayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: delayNanoseconds)
        }
        if let dropAfterBytes, offset >= dropAfterBytes {
            dropped = true
            throw R50Error.io("simulated drop")
        }
        if dropped {
            lowestOffsetRequestedAfterDrop = min(lowestOffsetRequestedAfterDrop, offset)
        }
        let start = Int(offset)
        let end = min(payload.count, start + Int(maxBytes))
        guard start < payload.count else { return Data() }
        return payload.subdata(in: start..<end)
    }
}
