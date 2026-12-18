import Foundation

/// In-process virtual EOS R50 so the UI can be exercised without a physical camera.
public final class DemoCameraProvider: CameraProvider, PartialObjectSource {
    public let displayName = "Demo R50"
    public var shotInterval: TimeInterval
    public var simulatedBytesPerSecond: Double

    private let lock = SyncLock()
    private var objects: [CameraObject] = []
    private var files: [UInt32: Data] = [:]
    private var nextHandle: UInt32 = 100
    private var connected = false
    private var shotTask: Task<Void, Never>?
    private var engine = TransferEngine(chunkSize: 64 * 1024)
    private var pendingEvents: [CameraObject] = []
    private var shotCounter = 1
    private var storedDropAfterBytes: UInt64?
    public var onNewObject: ((CameraObject) -> Void)?

    public var dropAfterBytes: UInt64? {
        get { lock.withLock { storedDropAfterBytes } }
        set { lock.withLock { storedDropAfterBytes = newValue } }
    }

    public init(
        shotInterval: TimeInterval = 4,
        simulatedBytesPerSecond: Double = 6_000_000,
        seedCatalog: Bool = true
    ) {
        self.shotInterval = shotInterval
        self.simulatedBytesPerSecond = simulatedBytesPerSecond
        if seedCatalog {
            seed()
        }
    }

    public func connect() async throws {
        try await Task.sleep(nanoseconds: 350_000_000)
        lock.withLock { connected = true }
        startShotLoop()
    }

    public func disconnect() async {
        shotTask?.cancel()
        shotTask = nil
        lock.withLock { connected = false }
        engine.cancel()
    }

    public func listObjects() async throws -> [CameraObject] {
        try ensureConnected()
        let snapshot = lock.withLock { objects }
        return snapshot.sorted { ($0.capturedAt ?? .distantPast) > ($1.capturedAt ?? .distantPast) }
    }

    public func thumbnail(for object: CameraObject) async throws -> Data {
        try ensureConnected()
        let file = lock.withLock { files[object.handle] }
        guard let file else { throw R50Error.io("Demo object missing") }
        if object.kind == .raw, let preview = CR3PreviewExtractor.extract(from: file, preferPreview: false) {
            return preview.jpeg
        }
        if object.kind == .jpeg {
            return file
        }
        return SampleMedia.tinyJPEG
    }

    public func previewJPEG(for object: CameraObject) async throws -> Data? {
        try ensureConnected()
        let file = lock.withLock { files[object.handle] }
        guard let file else { return nil }
        if object.kind == .raw {
            return CR3PreviewExtractor.extract(from: file, preferPreview: true)?.jpeg
        }
        if object.kind == .jpeg {
            return file
        }
        return SampleMedia.tinyJPEG
    }

    public func download(
        object: CameraObject,
        to destination: URL,
        progress: @escaping (TransferProgress) -> Void
    ) async throws -> URL {
        try ensureConnected()
        engine.resetControlFlags()
        return try await engine.download(
            handle: object.handle,
            filename: object.filename,
            totalBytes: object.size,
            destination: destination,
            source: self,
            progress: progress
        )
    }

    public func pauseDownload() { engine.pause() }
    public func resumeDownload() { engine.resume() }
    public func cancelDownload() { engine.cancel() }

    public func pollNewObjects() async throws -> [CameraObject] {
        try ensureConnected()
        return lock.withLock {
            let events = pendingEvents
            pendingEvents.removeAll()
            return events
        }
    }

    public func readPartial(handle: UInt32, offset: UInt64, maxBytes: UInt32) async throws -> Data {
        let snapshot: (Data?, UInt64?) = lock.withLock { (files[handle], storedDropAfterBytes) }
        guard let file = snapshot.0 else { throw R50Error.io("Demo object missing") }
        if let dropAfter = snapshot.1, offset >= dropAfter {
            lock.withLock { storedDropAfterBytes = nil }
            throw R50Error.io("Simulated Wi-Fi drop")
        }
        let start = Int(offset)
        guard start < file.count else { return Data() }
        let end = min(file.count, start + Int(maxBytes))
        let chunk = file.subdata(in: start..<end)
        if simulatedBytesPerSecond > 0 {
            let delay = Double(chunk.count) / simulatedBytesPerSecond
            try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
        return chunk
    }

    /// Immediately inject a newly captured shot (used by tests).
    @discardableResult
    public func captureShot(kind: MediaKind = .jpeg, rating: Int = 0) -> CameraObject {
        let ids: (UInt32, Int) = lock.withLock {
            let handle = nextHandle
            nextHandle += 1
            let index = shotCounter
            shotCounter += 1
            return (handle, index)
        }

        let filename: String
        let format: UInt16
        let data: Data
        switch kind {
        case .raw:
            filename = String(format: "IMG_%04d.CR3", ids.1)
            format = PTPObjectFormat.canonCR3.rawValue
            data = SampleMedia.cr3(named: filename)
        case .video:
            filename = String(format: "MVI_%04d.MP4", ids.1)
            format = PTPObjectFormat.mp4.rawValue
            data = SampleMedia.mp4(named: filename)
        default:
            filename = String(format: "IMG_%04d.JPG", ids.1)
            format = PTPObjectFormat.exifJPEG.rawValue
            data = SampleMedia.jpeg(named: filename)
        }
        let object = CameraObject(
            handle: ids.0,
            filename: filename,
            kind: kind == .other ? .jpeg : kind,
            formatCode: format,
            size: UInt64(data.count),
            capturedAt: Date(),
            rating: rating,
            pixelWidth: kind == .video ? 3840 : 6000,
            pixelHeight: kind == .video ? 2160 : 4000,
            isFourK: kind == .video
        )
        lock.withLock {
            objects.insert(object, at: 0)
            files[ids.0] = data
            pendingEvents.append(object)
        }
        onNewObject?(object)
        return object
    }

    private func seed() {
        _ = captureShot(kind: .jpeg, rating: 0)
        _ = captureShot(kind: .raw, rating: 3)
        _ = captureShot(kind: .video, rating: 0)
        _ = captureShot(kind: .jpeg, rating: 5)
        lock.withLock { pendingEvents.removeAll() }
    }

    private func startShotLoop() {
        shotTask?.cancel()
        let interval = shotInterval
        shotTask = Task { [weak self] in
            while !Task.isCancelled {
                let nanos = UInt64(max(0.5, interval) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
                guard let self, !Task.isCancelled else { return }
                let snapshot = self.lock.withLock { (self.connected, self.shotCounter) }
                guard snapshot.0 else { return }
                let kind: MediaKind
                switch snapshot.1 % 5 {
                case 0: kind = .video
                case 1: kind = .raw
                default: kind = .jpeg
                }
                _ = self.captureShot(kind: kind, rating: snapshot.1 % 7 == 0 ? 4 : 0)
            }
        }
    }

    private func ensureConnected() throws {
        let isConnected = lock.withLock { connected }
        if !isConnected { throw R50Error.notConnected }
    }
}
