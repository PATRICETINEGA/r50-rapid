import Foundation

public enum SampleMedia {
    /// Minimal valid 1×1 JPEG used by Demo mode and unit tests.
    public static let tinyJPEG: Data = Data(base64Encoded:
        "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/wAALCAABAAEBAREA/8QAFAABAAAAAAAAAAAAAAAAAAAAA//EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AN//Z"
    ) ?? Data([0xFF, 0xD8, 0xFF, 0xD9])

    public static func jpeg(named seed: String, size: Int = 48_000) -> Data {
        var data = tinyJPEG
        if data.count >= 2, data[data.startIndex] == 0xFF, data[data.startIndex + 1] == 0xD8 {
            // Keep SOI/EOI intact while padding the payload so transfers have measurable size.
            if data.suffix(2) != Data([0xFF, 0xD9]) {
                data.append(contentsOf: [0xFF, 0xD9])
            }
            let eoi = data.suffix(2)
            data.removeLast(2)
            var pad = Data(count: max(0, size - data.count - 2))
            for i in 0..<pad.count {
                pad[i] = UInt8((i + seed.utf8.count) & 0xFF)
            }
            data.append(pad)
            data.append(eoi)
        }
        return data
    }

    public static func cr3(named seed: String, previewSize: Int = 80_000) -> Data {
        let thumb = jpeg(named: seed + "-thumb", size: 4_000)
        let preview = jpeg(named: seed + "-preview", size: previewSize)
        var file = CR3PreviewExtractor.makeSampleCR3(thumbnailJPEG: thumb, previewJPEG: preview)
        // Pad so the RAW file is larger than the embedded preview.
        file.append(Data(count: 120_000))
        return file
    }

    public static func mp4(named seed: String, size: Int = 350_000) -> Data {
        var data = Data()
        // Minimal ftyp + free payload so the demo file looks like an MP4 container.
        var ftyp = Data()
        ByteCodec.appendBEU32(24, to: &ftyp)
        ftyp.append(contentsOf: Array("ftyp".utf8))
        ftyp.append(contentsOf: Array("isom".utf8))
        ByteCodec.appendBEU32(0, to: &ftyp)
        ftyp.append(contentsOf: Array("isom".utf8))
        data.append(ftyp)
        var payload = Data(count: max(0, size - data.count))
        for i in 0..<payload.count {
            payload[i] = UInt8((i &* 31 &+ seed.utf8.count) & 0xFF)
        }
        data.append(payload)
        return data
    }
}
