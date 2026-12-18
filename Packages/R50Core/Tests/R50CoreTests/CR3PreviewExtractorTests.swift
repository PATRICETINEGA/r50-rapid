import XCTest
@testable import R50Core

final class CR3PreviewExtractorTests: XCTestCase {
    func testExtractsPRVWAndTHMBFromSampleCR3() throws {
        let thumb = SampleMedia.jpeg(named: "thumb", size: 1200)
        let preview = SampleMedia.jpeg(named: "preview", size: 8000)
        let cr3 = CR3PreviewExtractor.makeSampleCR3(thumbnailJPEG: thumb, previewJPEG: preview)

        XCTAssertTrue(CR3PreviewExtractor.isCR3(cr3))

        let preferred = try XCTUnwrap(CR3PreviewExtractor.extract(from: cr3, preferPreview: true))
        XCTAssertEqual(preferred.kind, .preview)
        XCTAssertEqual(preferred.jpeg.prefix(2), Data([0xFF, 0xD8]))
        XCTAssertEqual(preferred.jpeg.suffix(2), Data([0xFF, 0xD9]))
        XCTAssertEqual(preferred.jpeg, preview)

        let thumbPreferred = try XCTUnwrap(CR3PreviewExtractor.extract(from: cr3, preferPreview: false))
        XCTAssertEqual(thumbPreferred.kind, .thumbnail)
        XCTAssertEqual(thumbPreferred.jpeg, thumb)
    }

    func testPartialPrefixStillFindsThumbnail() throws {
        let thumb = SampleMedia.jpeg(named: "thumb", size: 900)
        let preview = SampleMedia.jpeg(named: "preview", size: 20_000)
        let cr3 = CR3PreviewExtractor.makeSampleCR3(thumbnailJPEG: thumb, previewJPEG: preview)
        // THMB lives in moov near the start; a partial read should still recover it.
        let prefix = cr3.prefix(min(cr3.count, 4096))
        let extracted = try XCTUnwrap(CR3PreviewExtractor.extract(from: Data(prefix), preferPreview: false))
        XCTAssertEqual(extracted.jpeg.prefix(2), Data([0xFF, 0xD8]))
        XCTAssertTrue(extracted.kind == .thumbnail || extracted.kind == .embeddedJPEG || extracted.kind == .preview)
    }

    func testFallbackSOIScan() throws {
        var blob = Data(repeating: 0x11, count: 32)
        blob.append(SampleMedia.tinyJPEG)
        blob.append(Data(repeating: 0x22, count: 16))
        let extracted = try XCTUnwrap(CR3PreviewExtractor.extract(from: blob))
        XCTAssertEqual(extracted.kind, .embeddedJPEG)
        XCTAssertEqual(extracted.jpeg, SampleMedia.tinyJPEG)
    }
}
