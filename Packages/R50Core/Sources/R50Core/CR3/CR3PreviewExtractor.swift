import Foundation

public struct CR3Preview: Equatable {
    public enum Kind: String, Equatable {
        case preview
        case thumbnail
        case embeddedJPEG
    }

    public var kind: Kind
    public var width: Int
    public var height: Int
    public var jpeg: Data
}

public enum CR3PreviewExtractor {
    /// Walk ISO BMFF boxes looking for Canon `PRVW` / `THMB`, then fall back to JPEG SOI/EOI scans.
    /// Safe to call on a partial prefix of a CR3 file.
    public static func extract(from data: Data, preferPreview: Bool = true) -> CR3Preview? {
        let boxes = findNamedBoxes(in: data)
        let preview = boxes.first(where: { $0.name == "PRVW" }).flatMap { parsePRVW(data, box: $0) }
        let thumb = boxes.first(where: { $0.name == "THMB" }).flatMap { parseTHMB(data, box: $0) }
        if preferPreview {
            if let preview { return preview }
            if let thumb { return thumb }
        } else {
            if let thumb { return thumb }
            if let preview { return preview }
        }
        return scanEmbeddedJPEG(in: data)
    }

    public static func isCR3(_ data: Data) -> Bool {
        guard data.count >= 12 else { return false }
        let type = String(bytes: data.subdata(in: 4..<8), encoding: .ascii)
        guard type == "ftyp" else { return false }
        let brand = String(bytes: data.subdata(in: 8..<12), encoding: .ascii) ?? ""
        return brand.hasPrefix("crx")
    }

    /// Build a tiny CR3-like buffer with THMB + PRVW JPEGs for tests and Demo mode.
    public static func makeSampleCR3(thumbnailJPEG: Data, previewJPEG: Data) -> Data {
        let thmb = makeTHMB(jpeg: thumbnailJPEG, width: 160, height: 120)
        let prvw = makePRVW(jpeg: previewJPEG, width: 1620, height: 1080)

        var canonMeta = Data()
        canonMeta.append(thmb)

        var moov = Data()
        moov.append(uuidBox(uuid: uuidCanonMeta, payload: canonMeta))

        var file = Data()
        file.append(ftypBox())
        file.append(box(type: "moov", payload: moov))
        file.append(uuidBox(uuid: uuidCanonPreview, payload: prvw))
        return file
    }

    private struct NamedBox {
        var name: String
        var offset: Int
        var size: Int
        var headerSize: Int
    }

    private static let uuidCanonMeta: [UInt8] = [
        0x85, 0xC0, 0xB6, 0x87, 0x82, 0x0F, 0x11, 0xE0,
        0x81, 0x11, 0xF4, 0xCE, 0x46, 0x2B, 0x6A, 0x48
    ]
    private static let uuidCanonPreview: [UInt8] = [
        0xEA, 0xF4, 0x2B, 0x5E, 0x1C, 0x98, 0x4B, 0x88,
        0xB9, 0xFB, 0xB7, 0xDC, 0x40, 0x6E, 0x4D, 0x16
    ]

    private static func findNamedBoxes(in data: Data) -> [NamedBox] {
        var found: [NamedBox] = []
        walk(data: data, start: 0, end: data.count, found: &found)
        // Partial reads may start mid-file; also scan for the fourcc markers.
        scanFourCC(data: data, name: "PRVW", found: &found)
        scanFourCC(data: data, name: "THMB", found: &found)
        return found
    }

    private static func walk(data: Data, start: Int, end: Int, found: inout [NamedBox]) {
        var offset = start
        while offset + 8 <= end {
            guard let size32 = ByteCodec.beU32(data, offset) else { break }
            let typeData = data.subdata(in: (offset + 4)..<(offset + 8))
            let type = String(bytes: typeData, encoding: .ascii) ?? ""
            var header = 8
            var boxSize = Int(size32)
            if size32 == 1 {
                guard offset + 16 <= end, let high = ByteCodec.beU32(data, offset + 8), let low = ByteCodec.beU32(data, offset + 12) else { break }
                boxSize = Int((UInt64(high) << 32) | UInt64(low))
                header = 16
            } else if size32 == 0 {
                boxSize = end - offset
            }
            if boxSize < header || offset + boxSize > end {
                break
            }
            if type == "PRVW" || type == "THMB" {
                found.append(NamedBox(name: type, offset: offset, size: boxSize, headerSize: header))
            }
            let containerTypes: Set<String> = ["moov", "trak", "mdia", "minf", "stbl", "uuid", "dinf"]
            if containerTypes.contains(type) {
                var childStart = offset + header
                if type == "uuid" {
                    childStart += 16
                }
                if childStart < offset + boxSize {
                    walk(data: data, start: childStart, end: offset + boxSize, found: &found)
                }
            }
            offset += boxSize
        }
    }

    private static func scanFourCC(data: Data, name: String, found: inout [NamedBox]) {
        let needle = Array(name.utf8)
        guard data.count >= 8 else { return }
        var i = 4
        while i + 4 <= data.count {
            if data[data.startIndex + i] == needle[0],
               data[data.startIndex + i + 1] == needle[1],
               data[data.startIndex + i + 2] == needle[2],
               data[data.startIndex + i + 3] == needle[3] {
                let boxOffset = i - 4
                if let size = ByteCodec.beU32(data, boxOffset), size >= 8 {
                    let already = found.contains { $0.name == name && $0.offset == boxOffset }
                    if !already {
                        found.append(NamedBox(name: name, offset: boxOffset, size: Int(size), headerSize: 8))
                    }
                }
            }
            i += 1
        }
    }

    private static func parsePRVW(_ data: Data, box: NamedBox) -> CR3Preview? {
        let payload = box.offset + box.headerSize
        guard payload + 16 <= data.count else { return nil }
        let width = Int(ByteCodec.beU16(data, payload + 6) ?? 0)
        let height = Int(ByteCodec.beU16(data, payload + 8) ?? 0)
        let jpegSize = Int(ByteCodec.beU32(data, payload + 12) ?? 0)
        let jpegStart = payload + 16
        if jpegSize > 0, jpegStart + jpegSize <= data.count {
            let jpeg = data.subdata(in: jpegStart..<(jpegStart + jpegSize))
            if isJPEG(jpeg) {
                return CR3Preview(kind: .preview, width: width, height: height, jpeg: jpeg)
            }
        }
        if let jpeg = jpegSlice(in: data, from: jpegStart, limit: box.offset + min(box.size, data.count - box.offset)) {
            return CR3Preview(kind: .preview, width: width, height: height, jpeg: jpeg)
        }
        return nil
    }

    private static func parseTHMB(_ data: Data, box: NamedBox) -> CR3Preview? {
        let payload = box.offset + box.headerSize
        guard payload + 12 <= data.count else { return nil }
        let width = Int(ByteCodec.beU16(data, payload + 4) ?? 0)
        let height = Int(ByteCodec.beU16(data, payload + 6) ?? 0)
        let jpegSize = Int(ByteCodec.beU32(data, payload + 8) ?? 0)
        let jpegStart = payload + 16
        if jpegSize > 0, jpegStart + jpegSize <= data.count {
            let jpeg = data.subdata(in: jpegStart..<(jpegStart + jpegSize))
            if isJPEG(jpeg) {
                return CR3Preview(kind: .thumbnail, width: width, height: height, jpeg: jpeg)
            }
        }
        if let jpeg = jpegSlice(in: data, from: payload, limit: min(data.count, box.offset + box.size)) {
            return CR3Preview(kind: .thumbnail, width: width, height: height, jpeg: jpeg)
        }
        return nil
    }

    private static func scanEmbeddedJPEG(in data: Data) -> CR3Preview? {
        guard let jpeg = jpegSlice(in: data, from: 0, limit: data.count) else { return nil }
        return CR3Preview(kind: .embeddedJPEG, width: 0, height: 0, jpeg: jpeg)
    }

    private static func jpegSlice(in data: Data, from start: Int, limit: Int) -> Data? {
        let end = min(limit, data.count)
        var i = max(0, start)
        var soi: Int?
        while i + 1 < end {
            if data[data.startIndex + i] == 0xFF && data[data.startIndex + i + 1] == 0xD8 {
                soi = i
                break
            }
            i += 1
        }
        guard let startIndex = soi else { return nil }
        var j = startIndex + 2
        while j + 1 < end {
            if data[data.startIndex + j] == 0xFF && data[data.startIndex + j + 1] == 0xD9 {
                return data.subdata(in: (data.startIndex + startIndex)..<(data.startIndex + j + 2))
            }
            j += 1
        }
        return nil
    }

    private static func isJPEG(_ data: Data) -> Bool {
        data.count >= 4
            && data[data.startIndex] == 0xFF
            && data[data.startIndex + 1] == 0xD8
            && data[data.startIndex + data.count - 2] == 0xFF
            && data[data.startIndex + data.count - 1] == 0xD9
    }

    private static func ftypBox() -> Data {
        var payload = Data()
        payload.append(contentsOf: Array("crx ".utf8))
        ByteCodec.appendBEU32(1, to: &payload)
        payload.append(contentsOf: Array("crx ".utf8))
        payload.append(contentsOf: Array("isom".utf8))
        return box(type: "ftyp", payload: payload)
    }

    private static func makeTHMB(jpeg: Data, width: UInt16, height: UInt16) -> Data {
        var payload = Data()
        payload.append(0) // version
        payload.append(contentsOf: [0, 0, 0])
        payload.append(UInt8(width >> 8))
        payload.append(UInt8(width & 0xFF))
        payload.append(UInt8(height >> 8))
        payload.append(UInt8(height & 0xFF))
        ByteCodec.appendBEU32(UInt32(jpeg.count), to: &payload)
        payload.append(contentsOf: [0, 1, 0, 0])
        payload.append(jpeg)
        return box(type: "THMB", payload: payload)
    }

    private static func makePRVW(jpeg: Data, width: UInt16, height: UInt16) -> Data {
        var payload = Data()
        ByteCodec.appendBEU32(0, to: &payload)
        payload.append(contentsOf: [0, 1])
        payload.append(UInt8(width >> 8))
        payload.append(UInt8(width & 0xFF))
        payload.append(UInt8(height >> 8))
        payload.append(UInt8(height & 0xFF))
        payload.append(contentsOf: [0, 1])
        ByteCodec.appendBEU32(UInt32(jpeg.count), to: &payload)
        payload.append(jpeg)
        return box(type: "PRVW", payload: payload)
    }

    private static func uuidBox(uuid: [UInt8], payload: Data) -> Data {
        var body = Data(uuid)
        body.append(payload)
        return box(type: "uuid", payload: body)
    }

    private static func box(type: String, payload: Data) -> Data {
        var data = Data()
        ByteCodec.appendBEU32(UInt32(8 + payload.count), to: &data)
        data.append(contentsOf: Array(type.utf8))
        data.append(payload)
        return data
    }
}
