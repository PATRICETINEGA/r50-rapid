import Foundation
import Photos
import UIKit
import UniformTypeIdentifiers
import R50Core

enum PhotosAccessState: Equatable {
    case notDetermined
    case authorized
    case limited
    case denied
    case restricted

    var canSave: Bool {
        self == .authorized || self == .limited
    }

    var needsSettings: Bool {
        self == .denied || self == .restricted
    }
}

enum PhotosSaver {
    static func currentState() -> PhotosAccessState {
        map(PHPhotoLibrary.authorizationStatus(for: .readWrite))
    }

    static func requestAccess() async -> PhotosAccessState {
        let current = currentState()
        if current.canSave { return current }
        if current == .denied || current == .restricted { return current }
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return map(status)
    }

    static func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    static func save(fileURL: URL, kind: MediaKind, albumName: String) async throws {
        let state = await requestAccess()
        guard state.canSave else {
            throw R50Error.io("Photos access is \(state == .restricted ? "restricted" : "denied"). Enable it in Settings.")
        }
        let album = try await AlbumCoordinator.shared.album(named: albumName)
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = false
            options.originalFilename = fileURL.lastPathComponent
            options.uniformTypeIdentifier = uti(for: fileURL, kind: kind)
            switch kind {
            case .video:
                request.addResource(with: .video, fileURL: fileURL, options: options)
            default:
                request.addResource(with: .photo, fileURL: fileURL, options: options)
            }
            if let placeholder = request.placeholderForCreatedAsset,
               let albumChange = PHAssetCollectionChangeRequest(for: album) {
                albumChange.addAssets([placeholder] as NSArray)
            }
        }
    }

    private static func uti(for fileURL: URL, kind: MediaKind) -> String {
        let ext = fileURL.pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg":
            return UTType.jpeg.identifier
        case "cr3":
            return "com.canon.cr3-raw-image"
        case "cr2":
            return "com.canon.cr2-raw-image"
        case "mp4":
            return UTType.mpeg4Movie.identifier
        case "mov":
            return UTType.quickTimeMovie.identifier
        case "heic", "heif", "hif":
            return UTType.heic.identifier
        default:
            if let type = UTType(filenameExtension: ext) {
                return type.identifier
            }
            return kind.isVideo ? UTType.mpeg4Movie.identifier : UTType.jpeg.identifier
        }
    }

    private static func map(_ status: PHAuthorizationStatus) -> PhotosAccessState {
        switch status {
        case .notDetermined: return .notDetermined
        case .restricted: return .restricted
        case .denied: return .denied
        case .authorized: return .authorized
        case .limited: return .limited
        @unknown default: return .denied
        }
    }
}

private final class PlaceholderBox: @unchecked Sendable {
    private let lock = SyncLock()
    private var value: PHObjectPlaceholder?

    func store(_ placeholder: PHObjectPlaceholder?) {
        lock.withLock { value = placeholder }
    }

    func current() -> PHObjectPlaceholder? {
        lock.withLock { value }
    }
}

actor AlbumCoordinator {
    static let shared = AlbumCoordinator()
    private var cached: [String: String] = [:]
    private var creating: [String: Task<PHAssetCollection, Error>] = [:]

    func album(named name: String) async throws -> PHAssetCollection {
        if let identifier = cached[name], let album = fetch(identifier: identifier) {
            return album
        }
        if let existing = fetch(named: name) {
            cached[name] = existing.localIdentifier
            return existing
        }
        if let task = creating[name] {
            return try await task.value
        }
        let task = Task<PHAssetCollection, Error> {
            try await Self.createAlbum(named: name)
        }
        creating[name] = task
        do {
            let album = try await task.value
            cached[name] = album.localIdentifier
            creating[name] = nil
            return album
        } catch {
            creating[name] = nil
            throw error
        }
    }

    private static func createAlbum(named name: String) async throws -> PHAssetCollection {
        let placeholder = PlaceholderBox()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: name)
            placeholder.store(request.placeholderForCreatedAssetCollection)
        }
        if let identifier = placeholder.current()?.localIdentifier, let album = fetch(identifier: identifier) {
            return album
        }
        if let existing = fetch(named: name) {
            return existing
        }
        throw R50Error.io("Could not create the \(name) album.")
    }

    private static func fetch(named name: String) -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", name)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: options).firstObject
    }

    private static func fetch(identifier: String) -> PHAssetCollection? {
        PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [identifier], options: nil).firstObject
    }

    private func fetch(identifier: String) -> PHAssetCollection? {
        Self.fetch(identifier: identifier)
    }

    private func fetch(named name: String) -> PHAssetCollection? {
        Self.fetch(named: name)
    }
}
