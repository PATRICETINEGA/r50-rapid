import Foundation
import CoreGraphics
import ImageCaptureCore
import R50Core

@MainActor
final class USBCameraImporter: NSObject, ObservableObject {
    @Published var statusText = "Plug in your Canon R50 via a Lightning-to-USB-C camera cable like the Anker 514 and set USB Connection App to Photo Import."
    @Published var cameraName: String?
    @Published var items: [USBMediaItem] = []
    @Published var isImporting = false
    @Published var progressText = ""
    @Published var progressFraction: Double = 0
    @Published var lastError: String?

    private let browser = ICDeviceBrowser()
    private var camera: ICCameraDevice?
    private var albumName: String
    private let diagnostics: DiagnosticsLog?

    init(albumName: String, diagnostics: DiagnosticsLog? = nil) {
        self.albumName = albumName
        self.diagnostics = diagnostics
        super.init()
        browser.delegate = self
    }

    func updateAlbumName(_ name: String) {
        albumName = name
    }

    func start() {
        browser.start()
        statusText = "Looking for a USB camera…"
        diagnostics?.record("USB browser started")
    }

    func stop() {
        browser.stop()
        camera?.requestCloseSession()
        camera = nil
        items = []
        cameraName = nil
        isImporting = false
        progressText = ""
        progressFraction = 0
        statusText = "Plug in your Canon R50 via a Lightning-to-USB-C camera cable like the Anker 514 and set USB Connection App to Photo Import."
        diagnostics?.record("USB browser stopped")
    }

    func refresh() {
        guard let camera else { return }
        reloadItems(from: camera)
    }

    func importItems(_ selected: [USBMediaItem]) async {
        guard let camera else { return }
        isImporting = true
        defer { isImporting = false }
        var imported = 0
        for (index, item) in selected.enumerated() {
            progressText = "Importing \(item.filename) (\(index + 1)/\(selected.count))…"
            progressFraction = Double(index) / Double(max(selected.count, 1))
            do {
                try DiskSpace.ensureAvailable(needed: item.size, at: FileManager.default.temporaryDirectory)
                let url = try await download(item.file, from: camera)
                let written = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.uint64Value ?? 0
                if item.size > 0, written > 0, written != item.size {
                    throw R50Error.io("USB copy of \(item.filename) was incomplete")
                }
                let kind = CameraObject.detectKind(filename: item.filename, formatCode: 0)
                try await PhotosSaver.save(fileURL: url, kind: kind, albumName: albumName)
                imported += 1
                diagnostics?.record("USB imported \(item.filename)")
            } catch {
                lastError = error.localizedDescription
                diagnostics?.record("USB import failed \(item.filename): \(error.localizedDescription)")
            }
        }
        progressFraction = 1
        progressText = imported == selected.count ? "USB import finished" : "Imported \(imported) of \(selected.count)"
        if imported > 0 {
            R50Haptics.saved()
        }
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
        if items.isEmpty {
            statusText = "Camera opened. Waiting for files… Set USB Connection App to Photo Import if the card looks empty."
        } else {
            statusText = "\(items.count) files on the camera"
        }
    }

    private func download(_ file: ICCameraFile, from camera: ICCameraDevice) async throws -> URL {
        let displayName = file.name ?? "capture.bin"
        return try await withCheckedThrowingContinuation { continuation in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("r50-usb", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let options: [ICDownloadOption: Any] = [
                .downloadsDirectoryURL: folder,
                .overwrite: NSNumber(value: true),
                .saveAsFilename: displayName
            ]
            let progress: @Sendable (Int64, Int64) -> Void = { [weak self] downloaded, total in
                let received = downloaded
                let expected = total
                let name = displayName
                Task { @MainActor in
                    guard let self, expected > 0 else { return }
                    self.progressFraction = Double(received) / Double(expected)
                    self.progressText = String(format: "Importing %@  %.1f / %.1f MB", name, Double(received) / 1_048_576, Double(expected) / 1_048_576)
                }
            }
            USBDownloadDelegate.shared.prepare(
                continuation: continuation,
                folder: folder,
                filename: displayName,
                onProgress: progress
            )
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

final class USBDownloadDelegate: NSObject, ICCameraDeviceDownloadDelegate, @unchecked Sendable {
    static let shared = USBDownloadDelegate()
    private let lock = SyncLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var folder: URL?
    private var filename: String = "capture.bin"
    private var onProgress: (@Sendable (Int64, Int64) -> Void)?

    func prepare(
        continuation: CheckedContinuation<URL, Error>,
        folder: URL,
        filename: String,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) {
        lock.withLock {
            self.continuation = continuation
            self.folder = folder
            self.filename = filename
            self.onProgress = onProgress
        }
    }

    func didReceiveDownloadProgress(for file: ICCameraFile, downloadedBytes: Int64, maxBytes: Int64) {
        let callback = lock.withLock { onProgress }
        callback?(downloadedBytes, maxBytes)
    }

    @objc func didDownloadFile(_ file: ICCameraFile, error: Error?, options: [String: Any], contextInfo: UnsafeMutableRawPointer?) {
        let snapshot: (CheckedContinuation<URL, Error>?, URL?, String) = lock.withLock {
            let pending = continuation
            continuation = nil
            return (pending, folder, filename)
        }
        if let error {
            snapshot.0?.resume(throwing: error)
            return
        }
        let savedName = (options[ICDownloadOption.savedFilename.rawValue] as? String) ?? snapshot.2
        let directory = (options[ICDownloadOption.downloadsDirectoryURL.rawValue] as? URL) ?? snapshot.1 ?? FileManager.default.temporaryDirectory
        snapshot.0?.resume(returning: directory.appendingPathComponent(savedName))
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
            self.diagnostics?.record("USB camera attached: \(camera.name ?? "camera")")
        }
    }

    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        Task { @MainActor in
            if device === self.camera {
                self.camera = nil
                self.cameraName = nil
                self.items = []
                self.statusText = "USB camera disconnected. Plug in your Canon R50 via a Lightning-to-USB-C camera cable like the Anker 514 and set USB Connection App to Photo Import."
                self.diagnostics?.record("USB camera removed")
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
