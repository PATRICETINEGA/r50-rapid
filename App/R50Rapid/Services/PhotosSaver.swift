import Foundation
import Photos
import R50Core

enum PhotosSaver {
    static func requestAccess() async -> Bool {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if current == .authorized || current == .limited {
            return true
        }
        let addOnly = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if addOnly == .authorized {
            return true
        }
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return status == .authorized || status == .limited
    }

    static func save(fileURL: URL, kind: MediaKind, albumName: String) async throws {
        let granted = await requestAccess()
        guard granted else {
            throw R50Error.io("Photos access was denied. Enable it in Settings.")
        }
        let album = try await ensureAlbum(named: albumName)
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = false
            options.originalFilename = fileURL.lastPathComponent
            switch kind {
            case .video:
                request.addResource(with: .video, fileURL: fileURL, options: options)
            case .raw:
                request.addResource(with: .photo, fileURL: fileURL, options: options)
            default:
                request.addResource(with: .photo, fileURL: fileURL, options: options)
            }
            if let placeholder = request.placeholderForCreatedAsset,
               let albumChange = PHAssetCollectionChangeRequest(for: album) {
                albumChange.addAssets([placeholder] as NSArray)
            }
        }
    }

    private static func ensureAlbum(named name: String) async throws -> PHAssetCollection {
        if let existing = fetchAlbum(named: name) {
            return existing
        }
        var placeholder: PHObjectPlaceholder?
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: name)
            placeholder = request.placeholderForCreatedAssetCollection
        }
        if let identifier = placeholder?.localIdentifier {
            let result = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [identifier], options: nil)
            if let album = result.firstObject {
                return album
            }
        }
        if let existing = fetchAlbum(named: name) {
            return existing
        }
        throw R50Error.io("Could not create the \(name) album.")
    }

    private static func fetchAlbum(named name: String) -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", name)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: options).firstObject
    }
}
