import Foundation
import CoreGraphics
import ImageCaptureCore
import R50Core

@MainActor
final class USBCameraImporter: NSObject, ObservableObject {
    @Published var statusText = "Plug the R50 into the iPhone with a Lightning camera adapter."
    @Published var cameraName: String?
    @Published var items: [USBMediaItem] = []
    @Published var isImporting = false
    @Published var progressText = ""
    @Published var lastError: String?

    private let browser = ICDeviceBrowser()
    private var camera: ICCameraDevice?
    private var albumName: String

    init(albumName: String) {
        self.albumName = albumName
        super.init()
        browser.delegate = self
    }

    func updateAlbumName(_ name: String) {
        albumName = name
    }

    func start() {
        browser.start()
        statusText = "Looking for a USB camera…"
    }

    func stop() {
        browser.stop()
        camera?.requestCloseSession()
        camera = nil
    }

    func refresh() {
        guard let camera else { return }
        reloadItems(from: camera)
    }

    func importItems(_ selected: [USBMediaItem]) async {
        guard let camera else { return }
        isImporting = true
        defer { isImporting = false }
        for item in selected {
            progressText = "Importing \(item.filename)…"
            do {
                let url = try await download(item.file, from: camera)
                let kind = CameraObject.detectKind(filename: item.filename, formatCode: 0)
                try await PhotosSaver.save(fileURL: url, kind: kind, albumName: albumName)
            } catch {
                lastError = error.localizedDescription
            }
        }
        progressText = "USB import finished"
    }

    private func reloadItems(from camera: ICCameraDevice) {
        let files = camera.mediaFiles ?? []
        items = files.compactMap { file in
            guard let cameraFile = file as? ICCameraFile else { return nil }
            let name = cameraFile.name ?? "UNKNOWN"
            let size = UInt64(cameraFile.fileSize)
            return USBMediaItem(
                id: "\(name)-\(size)",
                filename: name,
                size: size,
                file: cameraFile
            )
        }
        statusText = items.isEmpty ? "Camera opened. No files found yet." : "\(items.count) files on the camera"
    }

    private func download(_ file: ICCameraFile, from camera: ICCameraDevice) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("r50-usb", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let options: [ICDownloadOption: Any] = [
                .downloadsDirectoryURL: folder,
                .overwrite: NSNumber(value: true),
                .saveAsFilename: file.name ?? "capture.bin"
            ]
            USBDownloadDelegate.shared.continuation = continuation
            USBDownloadDelegate.shared.folder = folder
            USBDownloadDelegate.shared.filename = file.name ?? "capture.bin"
            camera.requestDownloadFile(
                file,
                options: options,
                downloadDelegate: USBDownloadDelegate.shared,
                didDownloadSelector: #selector(USBDownloadDelegate.didDownloadFile(_:error:options:contextInfo:)),
                contextInfo: nil
            )
        }
    }
}

struct USBMediaItem: Identifiable {
    var id: String
    var filename: String
    var size: UInt64
    var file: ICCameraFile
}

final class USBDownloadDelegate: NSObject, ICCameraDeviceDownloadDelegate {
    static let shared = USBDownloadDelegate()
    var continuation: CheckedContinuation<URL, Error>?
    var folder: URL?
    var filename: String = "capture.bin"

    func didReceiveDownloadProgress(for file: ICCameraFile, downloadedBytes: Int64, maxBytes: Int64) {}

    @objc func didDownloadFile(_ file: ICCameraFile, error: Error?, options: [String: Any], contextInfo: UnsafeMutableRawPointer?) {
        if let error {
            continuation?.resume(throwing: error)
            continuation = nil
            return
        }
        let savedName = (options[ICDownloadOption.savedFilename.rawValue] as? String) ?? filename
        let directory = (options[ICDownloadOption.downloadsDirectoryURL.rawValue] as? URL) ?? folder ?? FileManager.default.temporaryDirectory
        continuation?.resume(returning: directory.appendingPathComponent(savedName))
        continuation = nil
    }
}

extension USBCameraImporter: ICDeviceBrowserDelegate {
    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        Task { @MainActor in
            guard let camera = device as? ICCameraDevice else { return }
            self.camera = camera
            self.cameraName = camera.name
            camera.delegate = self
            camera.requestOpenSession()
            self.statusText = "Opening \(camera.name ?? "camera")…"
        }
    }

    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        Task { @MainActor in
            if device === self.camera {
                self.camera = nil
                self.cameraName = nil
                self.items = []
                self.statusText = "USB camera disconnected"
            }
        }
    }
}

extension USBCameraImporter: ICCameraDeviceDelegate {
    nonisolated func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        Task { @MainActor in
            if let error {
                self.lastError = error.localizedDescription
                self.statusText = "Could not open the USB camera session"
            }
        }
    }

    nonisolated func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {}

    nonisolated func didRemove(_ device: ICDevice) {}

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
        Task { @MainActor in
            self.reloadItems(from: camera)
        }
    }

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {
        Task { @MainActor in
            self.reloadItems(from: camera)
        }
    }

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: Error?) {}

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem, error: Error?) {}

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}

    nonisolated func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}

    nonisolated func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        Task { @MainActor in
            self.reloadItems(from: device)
        }
    }

    nonisolated func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}

    nonisolated func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didCompleteDeleteFilesWithError error: Error?) {}
}
