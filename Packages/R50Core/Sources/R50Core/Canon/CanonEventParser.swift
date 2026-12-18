import Foundation

public struct CanonCameraEvent: Equatable {
    public var code: UInt32
    public var objectHandle: UInt32?
    public var storageID: UInt32?
    public var objectFormat: UInt16?
    public var compressedSize: UInt64?
    public var parentObject: UInt32?
    public var filename: String?
    public var rating: Int?
    public var rawPayload: Data

    public var isNewObject: Bool {
        switch code {
        case CanonEventCode.objectAddedEx.rawValue,
             CanonEventCode.objectAddedEx64.rawValue,
             CanonEventCode.requestObjectTransfer.rawValue,
             CanonEventCode.requestObjectTransferDT.rawValue,
             CanonEventCode.requestObjectTransfer64.rawValue,
             PTPEventCode.objectAdded.rawValue:
            return objectHandle != nil
        default:
            return false
        }
    }
}

public enum CanonEventParser {
    public static func parse(_ data: Data) -> [CanonCameraEvent] {
        guard !data.isEmpty else { return [] }
        var events: [CanonCameraEvent] = []
        var offset = 0
        while offset + 8 <= data.count {
            guard let size = ByteCodec.u32(data, offset), let code = ByteCodec.u32(data, offset + 4) else {
                break
            }
            if size == 0 && code == 0 {
                break
            }
            if size < 8 {
                // Skip a corrupt length rather than aborting the rest of the payload.
                offset += 4
                continue
            }
            let end = offset + Int(size)
            if end > data.count {
                break
            }
            let record = data.subdata(in: offset..<end)
            events.append(parseRecord(code: code, record: record))
            offset = end
        }
        return events
    }

    public static func encodeObjectAddedEx(
        handle: UInt32,
        storageID: UInt32,
        format: UInt16,
        size: UInt32,
        parent: UInt32,
        filename: String,
        rating: UInt8 = 0
    ) -> Data {
        var record = Data(count: 0x40)
        let nameBytes = Array(filename.utf8) + [0]
        record.append(contentsOf: nameBytes)
        while record.count % 4 != 0 {
            record.append(0)
        }
        let total = UInt32(record.count)
        writeU32(total, into: &record, at: 0)
        writeU32(CanonEventCode.objectAddedEx.rawValue, into: &record, at: 4)
        writeU32(handle, into: &record, at: 8)
        writeU32(storageID, into: &record, at: 0x0C)
        writeU16(format, into: &record, at: 0x10)
        writeU32(size, into: &record, at: 0x28)
        writeU32(parent, into: &record, at: 0x32)
        if record.count > 0x36 {
            record[0x36] = rating
        }
        return record
    }

    public static func encodeObjectAddedEx64(
        handle: UInt32,
        storageID: UInt32,
        format: UInt16,
        size: UInt64,
        parent: UInt32,
        filename: String
    ) -> Data {
        var record = Data(count: 0x48)
        let nameBytes = Array(filename.utf8) + [0]
        record.append(contentsOf: nameBytes)
        while record.count % 4 != 0 {
            record.append(0)
        }
        writeU32(UInt32(record.count), into: &record, at: 0)
        writeU32(CanonEventCode.objectAddedEx64.rawValue, into: &record, at: 4)
        writeU32(handle, into: &record, at: 8)
        writeU32(storageID, into: &record, at: 0x0C)
        writeU16(format, into: &record, at: 0x10)
        writeU64(size, into: &record, at: 0x28)
        writeU32(parent, into: &record, at: 0x38)
        return record
    }

    public static func encodeRequestObjectTransfer(
        handle: UInt32,
        format: UInt16,
        size: UInt32,
        filename: String
    ) -> Data {
        var record = Data(count: 0x1C)
        record.append(contentsOf: Array(filename.utf8) + [0])
        while record.count % 4 != 0 {
            record.append(0)
        }
        writeU32(UInt32(record.count), into: &record, at: 0)
        writeU32(CanonEventCode.requestObjectTransfer.rawValue, into: &record, at: 4)
        writeU32(handle, into: &record, at: 8)
        writeU16(format, into: &record, at: 0x0C)
        writeU32(size, into: &record, at: 0x14)
        return record
    }

    public static func terminator() -> Data {
        Data(count: 12)
    }

    private static func parseRecord(code: UInt32, record: Data) -> CanonCameraEvent {
        var event = CanonCameraEvent(
            code: code,
            objectHandle: nil,
            storageID: nil,
            objectFormat: nil,
            compressedSize: nil,
            parentObject: nil,
            filename: nil,
            rating: nil,
            rawPayload: record
        )
        switch code {
        case CanonEventCode.objectAddedEx.rawValue, CanonEventCode.objectInfoChangedEx.rawValue:
            event.objectHandle = ByteCodec.u32(record, 8)
            event.storageID = ByteCodec.u32(record, 0x0C)
            event.objectFormat = ByteCodec.u16(record, 0x10)
            event.compressedSize = ByteCodec.u32(record, 0x28).map(UInt64.init)
            event.parentObject = ByteCodec.u32(record, 0x32)
            if record.count > 0x40 {
                event.filename = ByteCodec.asciiCString(record, offset: 0x40)
            }
            if record.count > 0x36 {
                event.rating = Int(record[0x36])
            }
        case CanonEventCode.objectAddedEx64.rawValue, CanonEventCode.objectInfoChangedEx64.rawValue:
            event.objectHandle = ByteCodec.u32(record, 8)
            event.storageID = ByteCodec.u32(record, 0x0C)
            event.objectFormat = ByteCodec.u16(record, 0x10)
            event.compressedSize = ByteCodec.u64(record, 0x28)
            event.parentObject = ByteCodec.u32(record, 0x38)
            if record.count > 0x48 {
                event.filename = ByteCodec.asciiCString(record, offset: 0x48)
            } else if record.count > 0x40 {
                event.filename = ByteCodec.asciiCString(record, offset: 0x40)
            }
        case CanonEventCode.requestObjectTransfer.rawValue,
             CanonEventCode.requestObjectTransferDT.rawValue:
            event.objectHandle = ByteCodec.u32(record, 8)
            event.objectFormat = ByteCodec.u16(record, 0x0C)
            event.compressedSize = ByteCodec.u32(record, 0x14).map(UInt64.init)
            if record.count > 0x1C {
                event.filename = ByteCodec.asciiCString(record, offset: 0x1C)
            }
        case CanonEventCode.requestObjectTransfer64.rawValue:
            event.objectHandle = ByteCodec.u32(record, 8)
            event.objectFormat = ByteCodec.u16(record, 0x0C)
            event.compressedSize = ByteCodec.u64(record, 0x14) ?? ByteCodec.u32(record, 0x14).map(UInt64.init)
            if record.count > 0x20 {
                event.filename = ByteCodec.asciiCString(record, offset: 0x20)
            } else if record.count > 0x1C {
                event.filename = ByteCodec.asciiCString(record, offset: 0x1C)
            }
        case CanonEventCode.objectRemoved.rawValue, PTPEventCode.objectAdded.rawValue, PTPEventCode.objectRemoved.rawValue:
            event.objectHandle = ByteCodec.u32(record, 8)
        default:
            if record.count >= 12 {
                event.objectHandle = ByteCodec.u32(record, 8)
            }
        }
        return event
    }

    private static func writeU16(_ value: UInt16, into data: inout Data, at offset: Int) {
        data[offset] = UInt8(value & 0xFF)
        data[offset + 1] = UInt8((value >> 8) & 0xFF)
    }

    private static func writeU32(_ value: UInt32, into data: inout Data, at offset: Int) {
        data[offset] = UInt8(value & 0xFF)
        data[offset + 1] = UInt8((value >> 8) & 0xFF)
        data[offset + 2] = UInt8((value >> 16) & 0xFF)
        data[offset + 3] = UInt8((value >> 24) & 0xFF)
    }

    private static func writeU64(_ value: UInt64, into data: inout Data, at offset: Int) {
        writeU32(UInt32(value & 0xFFFF_FFFF), into: &data, at: offset)
        writeU32(UInt32(value >> 32), into: &data, at: offset + 4)
    }
}
