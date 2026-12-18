import Foundation

public enum PTPIPPacketType: UInt32, Equatable {
    case initCommandRequest = 0x0000_0001
    case initCommandAck = 0x0000_0002
    case initEventRequest = 0x0000_0003
    case initEventAck = 0x0000_0004
    case initFail = 0x0000_0005
    case operationRequest = 0x0000_0006
    case operationResponse = 0x0000_0007
    case event = 0x0000_0008
    case startData = 0x0000_0009
    case data = 0x0000_000A
    case cancelTransaction = 0x0000_000B
    case endData = 0x0000_000C
    case probeRequest = 0x0000_000D
    case probeResponse = 0x0000_000E
}

public enum PTPOperation: UInt16 {
    case getDeviceInfo = 0x1001
    case openSession = 0x1002
    case closeSession = 0x1003
    case getStorageIDs = 0x1004
    case getStorageInfo = 0x1005
    case getObjectHandles = 0x1007
    case getObjectInfo = 0x1008
    case getObject = 0x1009
    case getThumb = 0x100A
    case getPartialObject = 0x101B

    case eosGetStorageIDs = 0x9101
    case eosGetObjectInfo = 0x9103
    case eosGetPartialObject = 0x9107
    case eosGetObjectInfoEx = 0x9109
    case eosGetThumbEx = 0x910A
    case eosSetRemoteMode = 0x9114
    case eosSetEventMode = 0x9115
    case eosGetEvent = 0x9116
    case eosTransferComplete = 0x9117
    case eosKeepDeviceOn = 0x911D
    case eosGetPartialObjectEx = 0x912C
    case eosGetObjectInfo64 = 0x9170
    case eosGetObject64 = 0x9171
    case eosGetPartialObject64 = 0x9172
    case eosGetPartialObjectEx64 = 0x9174
}

public enum PTPResponseCode: UInt16 {
    case ok = 0x2001
    case generalError = 0x2002
    case sessionNotOpen = 0x2003
    case invalidTransactionID = 0x2004
    case operationNotSupported = 0x2005
    case parameterNotSupported = 0x2006
    case incompleteTransfer = 0x2007
    case invalidStorageID = 0x2008
    case invalidObjectHandle = 0x2009
    case deviceBusy = 0x2019
    case sessionAlreadyOpen = 0x201E
}

public enum PTPObjectFormat: UInt16 {
    case undefined = 0x3000
    case association = 0x3001
    case exifJPEG = 0x3801
    case tiff = 0x380D
    case canonCRW = 0xB101
    case canonCR2 = 0xB103
    case canonCR3 = 0xB108
    case mp4 = 0xB982
    case heif = 0x3812
    case quickTime = 0x300D
}

public enum PTPEventCode: UInt32 {
    case objectAdded = 0x4002
    case objectRemoved = 0x4003
}

public enum CanonEventCode: UInt32 {
    case empty = 0x0000
    case requestGetEvent = 0xC101
    case objectAddedEx = 0xC181
    case objectRemoved = 0xC182
    case requestGetObjectInfoEx = 0xC183
    case storageStatusChanged = 0xC184
    case storageInfoChanged = 0xC185
    case requestObjectTransfer = 0xC186
    case objectInfoChangedEx = 0xC187
    case objectContentChanged = 0xC188
    case devicePropChanged = 0xC189
    case availListChanged = 0xC18A
    case cameraStatusChanged = 0xC18B
    case willSoonShutdown = 0xC18D
    case shutdownTimerUpdated = 0xC18E
    case requestCancelTransfer = 0xC18F
    case requestObjectTransferDT = 0xC190
    case objectAddedEx64 = 0xC1A7
    case objectInfoChangedEx64 = 0xC1A8
    case requestObjectTransfer64 = 0xC1A9
    case infoCheckComplete = 0xC1A4
}

public enum PTPDataPhase: UInt32 {
    case noneOrIn = 1
    case dataOut = 2
    case dataIn = 3
}

public enum R50Defaults {
    public static let ptpPort: UInt16 = 15740
    public static let cameraAccessPointIP = "192.168.1.2"
    public static let clientName = "R50 Rapid iPhone X"
    public static let defaultAlbumName = "Canon R50"
    public static let defaultChunkSize: UInt32 = 1_048_576
    public static let ssdpAddress = "239.255.255.250"
    public static let ssdpPort: UInt16 = 1900
    public static let unknownDataLength: UInt64 = 0xFFFF_FFFF_FFFF_FFFF
    public static let commandTimeout: TimeInterval = 20
}
