import XCTest
@testable import R50Core

final class CanonEventParserTests: XCTestCase {
    func testObjectAddedEx() {
        var blob = CanonEventParser.encodeObjectAddedEx(
            handle: 0x0000_00A1,
            storageID: 0x0001_0001,
            format: PTPObjectFormat.exifJPEG.rawValue,
            size: 4_200_000,
            parent: 0,
            filename: "IMG_0123.JPG",
            rating: 4
        )
        blob.append(CanonEventParser.terminator())
        let events = CanonEventParser.parse(blob)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].code, CanonEventCode.objectAddedEx.rawValue)
        XCTAssertEqual(events[0].objectHandle, 0xA1)
        XCTAssertEqual(events[0].filename, "IMG_0123.JPG")
        XCTAssertEqual(events[0].compressedSize, 4_200_000)
        XCTAssertEqual(events[0].objectFormat, PTPObjectFormat.exifJPEG.rawValue)
        XCTAssertTrue(events[0].isNewObject)
        XCTAssertEqual(events[0].rating, 4)
    }

    func testObjectAddedEx64AndRequestObjectTransfer() {
        var blob = CanonEventParser.encodeObjectAddedEx64(
            handle: 0x55,
            storageID: 0x0001_0001,
            format: PTPObjectFormat.mp4.rawValue,
            size: 5_000_000_000,
            parent: 1,
            filename: "MVI_0001.MP4"
        )
        blob.append(
            CanonEventParser.encodeRequestObjectTransfer(
                handle: 0x56,
                format: PTPObjectFormat.canonCR3.rawValue,
                size: 28_000_000,
                filename: "IMG_0124.CR3"
            )
        )
        blob.append(CanonEventParser.terminator())

        let events = CanonEventParser.parse(blob)
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events[0].code, CanonEventCode.objectAddedEx64.rawValue)
        XCTAssertEqual(events[0].filename, "MVI_0001.MP4")
        XCTAssertEqual(events[0].compressedSize, 5_000_000_000)
        XCTAssertTrue(events[0].isNewObject)

        XCTAssertEqual(events[1].code, CanonEventCode.requestObjectTransfer.rawValue)
        XCTAssertEqual(events[1].objectHandle, 0x56)
        XCTAssertEqual(events[1].filename, "IMG_0124.CR3")
        XCTAssertEqual(events[1].compressedSize, 28_000_000)
        XCTAssertTrue(events[1].isNewObject)
    }

    func testAutoPullFilters() {
        let jpeg = CameraObject(handle: 1, filename: "A.JPG", kind: .jpeg, formatCode: 0x3801, size: 10, rating: 0)
        let raw = CameraObject(handle: 2, filename: "A.CR3", kind: .raw, formatCode: 0xB108, size: 10, rating: 5)
        let video = CameraObject(handle: 3, filename: "A.MP4", kind: .video, formatCode: 0xB982, size: 10, rating: 0)
        XCTAssertTrue(AutoPullFilter.all.matches(jpeg))
        XCTAssertTrue(AutoPullFilter.photosOnly.matches(raw))
        XCTAssertFalse(AutoPullFilter.photosOnly.matches(video))
        XCTAssertTrue(AutoPullFilter.videosOnly.matches(video))
        XCTAssertTrue(AutoPullFilter.jpegOnly.matches(jpeg))
        XCTAssertFalse(AutoPullFilter.jpegOnly.matches(raw))
        XCTAssertTrue(AutoPullFilter.rawOnly.matches(raw))
        XCTAssertTrue(AutoPullFilter.ratedOnly.matches(raw))
        XCTAssertFalse(AutoPullFilter.ratedOnly.matches(jpeg))
    }
}
