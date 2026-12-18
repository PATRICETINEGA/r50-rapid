import XCTest
@testable import R50Core

final class DemoCameraProviderTests: XCTestCase {
    func testConnectBrowsePreviewAndDownload() async throws {
        let camera = DemoCameraProvider(shotInterval: 60, simulatedBytesPerSecond: 0)
        try await camera.connect()
        let objects = try await camera.listObjects()
        XCTAssertGreaterThanOrEqual(objects.count, 4)
        XCTAssertTrue(objects.contains { $0.kind == .jpeg })
        XCTAssertTrue(objects.contains { $0.kind == .raw })
        XCTAssertTrue(objects.contains { $0.kind == .video })

        let raw = try XCTUnwrap(objects.first { $0.kind == .raw })
        let preview = try await camera.previewJPEG(for: raw)
        XCTAssertEqual(preview?.prefix(2), Data([0xFF, 0xD8]))

        let jpeg = try XCTUnwrap(objects.first { $0.kind == .jpeg })
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("demo-\(UUID().uuidString).JPG")
        var lastProgress: TransferProgress?
        let url = try await camera.download(object: jpeg, to: destination) { progress in
            lastProgress = progress
        }
        let data = try Data(contentsOf: url)
        XCTAssertEqual(UInt64(data.count), jpeg.size)
        XCTAssertEqual(lastProgress?.bytesReceived, jpeg.size)
        await camera.disconnect()
    }

    func testSimulatedShotAppearsInEventPoll() async throws {
        let camera = DemoCameraProvider(shotInterval: 60, simulatedBytesPerSecond: 0)
        try await camera.connect()
        _ = try await camera.listObjects()
        let shot = camera.captureShot(kind: .jpeg, rating: 2)
        let events = try await camera.pollNewObjects()
        XCTAssertEqual(events.map(\.handle), [shot.handle])
        XCTAssertEqual(events.first?.rating, 2)
        await camera.disconnect()
    }

    func testDemoDropAndResume() async throws {
        let camera = DemoCameraProvider(shotInterval: 60, simulatedBytesPerSecond: 0)
        try await camera.connect()
        let objects = try await camera.listObjects()
        let video = try XCTUnwrap(objects.first { $0.kind == .video })
        camera.dropAfterBytes = 20_000
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("demo-drop-\(UUID().uuidString).MP4")
        do {
            _ = try await camera.download(object: video, to: destination) { _ in }
            XCTFail("expected drop")
        } catch {
            // expected
        }
        XCTAssertGreaterThan(TransferEngine.resumeOffset(for: destination), 0)
        let url = try await camera.download(object: video, to: destination) { _ in }
        XCTAssertEqual(UInt64(try Data(contentsOf: url).count), video.size)
        await camera.disconnect()
    }

    func testIdentityStorePersistsGUID() {
        let store = InMemoryKeyValueStore()
        let identityStore = CameraIdentityStore(store: store)
        let first = identityStore.loadOrCreate()
        let second = identityStore.loadOrCreate()
        XCTAssertEqual(first.guid, second.guid)
        XCTAssertEqual(first.guid.count, 16)
        XCTAssertEqual(first.friendlyName, R50Defaults.clientName)
        identityStore.saveLastKnownIP("192.168.1.2")
        XCTAssertEqual(identityStore.loadOrCreate().lastKnownIP, "192.168.1.2")
        identityStore.resetPairing()
        let reset = identityStore.loadOrCreate()
        XCTAssertNotEqual(reset.guid, first.guid)
    }

    func testSSDPParserReadsCanonLocation() {
        let response = """
        HTTP/1.1 200 OK\r
        CACHE-CONTROL: max-age=1800\r
        LOCATION: http://192.168.1.2:49152/upnp/desc.xml\r
        SERVER: Canon EOS R50 UPnP/1.0\r
        ST: urn:schemas-canon-com:service:ICPO-CameraControlService:1\r
        USN: uuid:canon-r50\r
        \r

        """
        let parsed = SSDPParser.parseResponse(response)
        XCTAssertEqual(parsed?.ipAddress, "192.168.1.2")
        XCTAssertEqual(parsed?.isCanon, true)
    }

    func testReconnectBackoffCapsAtMaxDelay() {
        let policy = ReconnectPolicy(initialDelay: 0.4, maxDelay: 8, multiplier: 2, maxAttempts: 12)
        XCTAssertEqual(policy.delay(forAttempt: 0), 0.4, accuracy: 0.0001)
        XCTAssertEqual(policy.delay(forAttempt: 1), 0.8, accuracy: 0.0001)
        XCTAssertEqual(policy.delay(forAttempt: 10), 8, accuracy: 0.0001)
    }
}
