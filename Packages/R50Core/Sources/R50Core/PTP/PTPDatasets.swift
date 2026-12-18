import Foundation

public struct PTPStorageIDs: Equatable {
    public var ids: [UInt32]

    public static func parse(_ data: Data) throws -> PTPStorageIDs {
        guard data.count >= 4, let count = ByteCodec.u32(data, 0) else {
            throw R50Error.invalidPacket("GetStorageIDs dataset too short")
        }
        var ids: [UInt32] = []
        var offset = 4
        for _ in 0..<count {
            guard let value = ByteCodec.u32(data, offset) else { break }
            ids.append(value)
            offset += 4
        }
        return PTPStorageIDs(ids: ids)
    }

    public static func encode(_ ids: [UInt32]) -> Data {
        var data = Data()
        ByteCodec.appendU32(UInt32(ids.count), to: &data)
        for id in ids {
            ByteCodec.appendU32(id, to: &data)
        }
        return data
    }
}

public struct PTPObjectHandles: Equatable {
    public var handles: [UInt32]

    public static func parse(_ data: Data) throws -> PTPObjectHandles {
        guard data.count >= 4, let count = ByteCodec.u32(data, 0) else {
            throw R50Error.invalidPacket("GetObjectHandles dataset too short")
        }
        var handles: [UInt32] = []
        var offset = 4
        for _ in 0..<count {
            guard let value = ByteCodec.u32(data, offset) else { break }
            handles.append(value)
            offset += 4
        }
        return PTPObjectHandles(handles: handles)
    }

    public static func encode(_ handles: [UInt32]) -> Data {
        var data = Data()
        ByteCodec.appendU32(UInt32(handles.count), to: &data)
        for handle in handles {
            ByteCodec.appendU32(handle, to: &data)
        }
        return data
    }
}

public struct PTPObjectInfo: Equatable {
    public var storageID: UInt32
    public var objectFormat: UInt16
    public var protectionStatus: UInt16
    public var compressedSize: UInt32
    public var thumbFormat: UInt16
    public var thumbCompressedSize: UInt32
    public var thumbPixWidth: UInt32
    public var thumbPixHeight: UInt32
    public var imagePixWidth: UInt32
    public var imagePixHeight: UInt32
    public var imageBitDepth: UInt32
    public var parentObject: UInt32
    public var associationType: UInt16
    public var associationDesc: UInt32
    public var sequenceNumber: UInt32
    public var filename: String
    public var captureDate: String
    public var modificationDate: String
    public var keywords: String

    public static func parse(_ data: Data) throws -> PTPObjectInfo {
        guard data.count >= 52 else {
            throw R50Error.invalidPacket("ObjectInfo dataset too short")
        }
        guard
            let storageID = ByteCodec.u32(data, 0),
            let objectFormat = ByteCodec.u16(data, 4),
            let protectionStatus = ByteCodec.u16(data, 6),
            let compressedSize = ByteCodec.u32(data, 8),
            let thumbFormat = ByteCodec.u16(data, 12),
            let thumbCompressedSize = ByteCodec.u32(data, 14),
            let thumbPixWidth = ByteCodec.u32(data, 18),
            let thumbPixHeight = ByteCodec.u32(data, 22),
            let imagePixWidth = ByteCodec.u32(data, 26),
            let imagePixHeight = ByteCodec.u32(data, 30),
            let imageBitDepth = ByteCodec.u32(data, 34),
            let parentObject = ByteCodec.u32(data, 38),
            let associationType = ByteCodec.u16(data, 42),
            let associationDesc = ByteCodec.u32(data, 44),
            let sequenceNumber = ByteCodec.u32(data, 48)
        else {
            throw R50Error.invalidPacket("ObjectInfo fields missing")
        }
        var offset = 52
        let filename = ByteCodec.decodePTPString(data, offset: offset) ?? ("", offset)
        offset = filename.1
        let captureDate = ByteCodec.decodePTPString(data, offset: offset) ?? ("", offset)
        offset = captureDate.1
        let modificationDate = ByteCodec.decodePTPString(data, offset: offset) ?? ("", offset)
        offset = modificationDate.1
        let keywords = ByteCodec.decodePTPString(data, offset: offset) ?? ("", offset)
        return make(
            storageID: storageID,
            objectFormat: objectFormat,
            protectionStatus: protectionStatus,
            compressedSize: compressedSize,
            thumbFormat: thumbFormat,
            thumbCompressedSize: thumbCompressedSize,
            thumbPixWidth: thumbPixWidth,
            thumbPixHeight: thumbPixHeight,
            imagePixWidth: imagePixWidth,
            imagePixHeight: imagePixHeight,
            imageBitDepth: imageBitDepth,
            parentObject: parentObject,
            associationType: associationType,
            associationDesc: associationDesc,
            sequenceNumber: sequenceNumber,
            filename: filename.0,
            captureDate: captureDate.0,
            modificationDate: modificationDate.0,
            keywords: keywords.0
        )
    }

    /// Canon `GetObjectInfo64` widens the compressed-size field to 8 bytes so 4K clips over 4 GB stay exact.
    public static func parse64(_ data: Data) throws -> (info: PTPObjectInfo, size: UInt64) {
        guard data.count >= 56 else {
            let info = try parse(data)
            return (info, UInt64(info.compressedSize))
        }
        guard
            let storageID = ByteCodec.u32(data, 0),
            let objectFormat = ByteCodec.u16(data, 4),
            let protectionStatus = ByteCodec.u16(data, 6),
            let compressedSize = ByteCodec.u64(data, 8),
            let thumbFormat = ByteCodec.u16(data, 16),
            let thumbCompressedSize = ByteCodec.u32(data, 18),
            let thumbPixWidth = ByteCodec.u32(data, 22),
            let thumbPixHeight = ByteCodec.u32(data, 26),
            let imagePixWidth = ByteCodec.u32(data, 30),
            let imagePixHeight = ByteCodec.u32(data, 34),
            let imageBitDepth = ByteCodec.u32(data, 38),
            let parentObject = ByteCodec.u32(data, 42),
            let associationType = ByteCodec.u16(data, 46),
            let associationDesc = ByteCodec.u32(data, 48),
            let sequenceNumber = ByteCodec.u32(data, 52)
        else {
            throw R50Error.invalidPacket("ObjectInfo64 fields missing")
        }
        var offset = 56
        let filename = ByteCodec.decodePTPString(data, offset: offset) ?? ("", offset)
        offset = filename.1
        let captureDate = ByteCodec.decodePTPString(data, offset: offset) ?? ("", offset)
        offset = captureDate.1
        let modificationDate = ByteCodec.decodePTPString(data, offset: offset) ?? ("", offset)
        offset = modificationDate.1
        let keywords = ByteCodec.decodePTPString(data, offset: offset) ?? ("", offset)
        let info = make(
            storageID: storageID,
            objectFormat: objectFormat,
            protectionStatus: protectionStatus,
            compressedSize: compressedSize > UInt64(UInt32.max) ? UInt32.max : UInt32(compressedSize),
            thumbFormat: thumbFormat,
            thumbCompressedSize: thumbCompressedSize,
            thumbPixWidth: thumbPixWidth,
            thumbPixHeight: thumbPixHeight,
            imagePixWidth: imagePixWidth,
            imagePixHeight: imagePixHeight,
            imageBitDepth: imageBitDepth,
            parentObject: parentObject,
            associationType: associationType,
            associationDesc: associationDesc,
            sequenceNumber: sequenceNumber,
            filename: filename.0,
            captureDate: captureDate.0,
            modificationDate: modificationDate.0,
            keywords: keywords.0
        )
        return (info, compressedSize)
    }

    private static func make(
        storageID: UInt32,
        objectFormat: UInt16,
        protectionStatus: UInt16,
        compressedSize: UInt32,
        thumbFormat: UInt16,
        thumbCompressedSize: UInt32,
        thumbPixWidth: UInt32,
        thumbPixHeight: UInt32,
        imagePixWidth: UInt32,
        imagePixHeight: UInt32,
        imageBitDepth: UInt32,
        parentObject: UInt32,
        associationType: UInt16,
        associationDesc: UInt32,
        sequenceNumber: UInt32,
        filename: String,
        captureDate: String,
        modificationDate: String,
        keywords: String
    ) -> PTPObjectInfo {
        PTPObjectInfo(
            storageID: storageID,
            objectFormat: objectFormat,
            protectionStatus: protectionStatus,
            compressedSize: compressedSize,
            thumbFormat: thumbFormat,
            thumbCompressedSize: thumbCompressedSize,
            thumbPixWidth: thumbPixWidth,
            thumbPixHeight: thumbPixHeight,
            imagePixWidth: imagePixWidth,
            imagePixHeight: imagePixHeight,
            imageBitDepth: imageBitDepth,
            parentObject: parentObject,
            associationType: associationType,
            associationDesc: associationDesc,
            sequenceNumber: sequenceNumber,
            filename: filename,
            captureDate: captureDate,
            modificationDate: modificationDate,
            keywords: keywords
        )
    }

    public func encode() -> Data {
        var data = Data()
        ByteCodec.appendU32(storageID, to: &data)
        ByteCodec.appendU16(objectFormat, to: &data)
        ByteCodec.appendU16(protectionStatus, to: &data)
        ByteCodec.appendU32(compressedSize, to: &data)
        ByteCodec.appendU16(thumbFormat, to: &data)
        ByteCodec.appendU32(thumbCompressedSize, to: &data)
        ByteCodec.appendU32(thumbPixWidth, to: &data)
        ByteCodec.appendU32(thumbPixHeight, to: &data)
        ByteCodec.appendU32(imagePixWidth, to: &data)
        ByteCodec.appendU32(imagePixHeight, to: &data)
        ByteCodec.appendU32(imageBitDepth, to: &data)
        ByteCodec.appendU32(parentObject, to: &data)
        ByteCodec.appendU16(associationType, to: &data)
        ByteCodec.appendU32(associationDesc, to: &data)
        ByteCodec.appendU32(sequenceNumber, to: &data)
        data.append(ByteCodec.encodePTPString(filename))
        data.append(ByteCodec.encodePTPString(captureDate))
        data.append(ByteCodec.encodePTPString(modificationDate))
        data.append(ByteCodec.encodePTPString(keywords))
        return data
    }
}
