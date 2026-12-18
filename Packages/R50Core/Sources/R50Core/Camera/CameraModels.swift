import Foundation

public enum MediaKind: String, Equatable, Codable, CaseIterable {
    case jpeg
    case raw
    case video
    case heif
    case other

    public var badge: String {
        switch self {
        case .jpeg: return "JPG"
        case .raw: return "CR3"
        case .video: return "MP4"
        case .heif: return "HEIF"
        case .other: return "FILE"
        }
    }

    public var isPhoto: Bool {
        self == .jpeg || self == .raw || self == .heif
    }

    public var isVideo: Bool {
        self == .video
    }
}

public enum AutoPullFilter: String, Equatable, Codable, CaseIterable, Identifiable {
    case all
    case photosOnly
    case videosOnly
    case jpegOnly
    case rawOnly
    case ratedOnly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return "All"
        case .photosOnly: return "Photos"
        case .videosOnly: return "Videos"
        case .jpegOnly: return "JPEG"
        case .rawOnly: return "CR3"
        case .ratedOnly: return "Rated ★"
        }
    }

    public func matches(_ object: CameraObject) -> Bool {
        switch self {
        case .all:
            return object.kind != .other
        case .photosOnly:
            return object.kind.isPhoto
        case .videosOnly:
            return object.kind.isVideo
        case .jpegOnly:
            return object.kind == .jpeg
        case .rawOnly:
            return object.kind == .raw
        case .ratedOnly:
            return object.rating > 0
        }
    }
}

public struct CameraObject: Equatable, Identifiable, Hashable {
    public var handle: UInt32
    public var storageID: UInt32
    public var filename: String
    public var kind: MediaKind
    public var formatCode: UInt16
    public var size: UInt64
    public var capturedAt: Date?
    public var rating: Int
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var isFourK: Bool

    public var id: UInt32 { handle }

    public init(
        handle: UInt32,
        storageID: UInt32 = 0x0001_0001,
        filename: String,
        kind: MediaKind,
        formatCode: UInt16,
        size: UInt64,
        capturedAt: Date? = nil,
        rating: Int = 0,
        pixelWidth: Int = 0,
        pixelHeight: Int = 0,
        isFourK: Bool = false
    ) {
        self.handle = handle
        self.storageID = storageID
        self.filename = filename
        self.kind = kind
        self.formatCode = formatCode
        self.size = size
        self.capturedAt = capturedAt
        self.rating = rating
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.isFourK = isFourK
    }

    public static func detectKind(filename: String, formatCode: UInt16) -> MediaKind {
        let ext = (filename as NSString).pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg": return .jpeg
        case "cr3", "cr2", "crw": return .raw
        case "mp4", "mov", "m4v": return .video
        case "hif", "heif", "heic": return .heif
        default:
            break
        }
        switch formatCode {
        case PTPObjectFormat.exifJPEG.rawValue: return .jpeg
        case PTPObjectFormat.canonCR3.rawValue, PTPObjectFormat.canonCR2.rawValue, PTPObjectFormat.canonCRW.rawValue:
            return .raw
        case PTPObjectFormat.mp4.rawValue, PTPObjectFormat.quickTime.rawValue: return .video
        case PTPObjectFormat.heif.rawValue: return .heif
        default:
            return .other
        }
    }

    public static func from(info: PTPObjectInfo, handle: UInt32, rating: Int = 0) -> CameraObject {
        let kind = detectKind(filename: info.filename, formatCode: info.objectFormat)
        let fourK = kind == .video && (info.imagePixWidth >= 3840 || info.compressedSize > 400_000_000)
        return CameraObject(
            handle: handle,
            storageID: info.storageID,
            filename: info.filename,
            kind: kind,
            formatCode: info.objectFormat,
            size: UInt64(info.compressedSize),
            capturedAt: parsePTPDate(info.captureDate),
            rating: rating,
            pixelWidth: Int(info.imagePixWidth),
            pixelHeight: Int(info.imagePixHeight),
            isFourK: fourK
        )
    }

    public static func parsePTPDate(_ value: String) -> Date? {
        // PTP dates look like 20241218T143000
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss"
        if let date = formatter.date(from: value) {
            return date
        }
        formatter.dateFormat = "yyyyMMdd'T'HHmmss.S"
        return formatter.date(from: value)
    }
}

public enum ConnectionPhase: String, Equatable {
    case idle
    case discovering
    case connecting
    case pairing
    case connected
    case reconnecting
    case failed
}

public struct TransferProgress: Equatable {
    public var handle: UInt32
    public var filename: String
    public var bytesReceived: UInt64
    public var totalBytes: UInt64
    public var bytesPerSecond: Double
    public var etaSeconds: Double?

    public var fraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, Double(bytesReceived) / Double(totalBytes))
    }

    public var megabytesPerSecond: Double {
        bytesPerSecond / 1_048_576
    }
}

public enum TransferState: String, Equatable {
    case queued
    case running
    case paused
    case completed
    case failed
    case cancelled
}

public enum GallerySort: String, Equatable, CaseIterable, Identifiable {
    case newest
    case oldest
    case largest

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .newest: return "Newest"
        case .oldest: return "Oldest"
        case .largest: return "Largest"
        }
    }
}

public struct TransferItem: Equatable, Identifiable {
    public var id: UInt32 { handle }
    public var handle: UInt32
    public var filename: String
    public var kind: MediaKind
    public var totalBytes: UInt64
    public var bytesReceived: UInt64
    public var bytesPerSecond: Double
    public var etaSeconds: Double?
    public var state: TransferState
    public var errorMessage: String?
    public var destinationPath: String?

    public init(
        handle: UInt32,
        filename: String,
        kind: MediaKind,
        totalBytes: UInt64,
        bytesReceived: UInt64 = 0,
        bytesPerSecond: Double = 0,
        etaSeconds: Double? = nil,
        state: TransferState = .queued,
        errorMessage: String? = nil,
        destinationPath: String? = nil
    ) {
        self.handle = handle
        self.filename = filename
        self.kind = kind
        self.totalBytes = totalBytes
        self.bytesReceived = bytesReceived
        self.bytesPerSecond = bytesPerSecond
        self.etaSeconds = etaSeconds
        self.state = state
        self.errorMessage = errorMessage
        self.destinationPath = destinationPath
    }
}

public enum CameraEvent: Equatable {
    case objectAdded(CameraObject)
    case objectRemoved(UInt32)
    case transferProgress(TransferProgress)
    case connectionLost
}
