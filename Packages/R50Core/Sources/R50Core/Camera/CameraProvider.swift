import Foundation

public protocol CameraProvider: AnyObject {
    var displayName: String { get }
    func connect() async throws
    func disconnect() async
    func listObjects() async throws -> [CameraObject]
    func thumbnail(for object: CameraObject) async throws -> Data
    func previewJPEG(for object: CameraObject) async throws -> Data?
    func download(
        object: CameraObject,
        to destination: URL,
        progress: @escaping (TransferProgress) -> Void
    ) async throws -> URL
    func pauseDownload()
    func resumeDownload()
    func cancelDownload()
    func pollNewObjects() async throws -> [CameraObject]
    func markSaved(_ handle: UInt32)
    func markSaveFailed(_ handle: UInt32)
}

extension CameraProvider {
    public func markSaved(_ handle: UInt32) {}
    public func markSaveFailed(_ handle: UInt32) {}
}

public final class PTPCameraClient: CameraProvider, PartialObjectSource {
    public let displayName: String
    private let session: PTPIPSession
    private let engine: TransferEngine
    private let lock = SyncLock()
    private var knownHandles = Set<UInt32>()
    private var objectCache: [UInt32: CameraObject] = [:]
    public let ledger: HandleLedger
    public var chunkSize: UInt32 {
        get { engine.chunkSize }
        set { engine.chunkSize = max(16 * 1024, newValue) }
    }

    public init(
        session: PTPIPSession,
        displayName: String = "Canon EOS R50",
        chunkSize: UInt32 = R50Defaults.defaultChunkSize,
        ledger: HandleLedger = HandleLedger()
    ) {
        self.session = session
        self.displayName = displayName
        self.engine = TransferEngine(chunkSize: chunkSize)
        self.ledger = ledger
    }

    public func connect() async throws {}

    public func disconnect() async {
        await session.close()
    }

    public func listObjects() async throws -> [CameraObject] {
        let storages = try await session.getStorageIDs()
        var objects: [CameraObject] = []
        for storage in storages {
            let handles = try await session.getObjectHandles(storageID: storage)
            for handle in handles {
                if let cached = lock.withLock({ objectCache[handle] }) {
                    objects.append(cached)
                    continue
                }
                let resolved = try await session.getObjectInfoResolved(handle: handle)
                if resolved.info.objectFormat == PTPObjectFormat.association.rawValue {
                    continue
                }
                var object = CameraObject.from(info: resolved.info, handle: handle)
                object.size = resolved.size
                lock.withLock { objectCache[handle] = object }
                objects.append(object)
            }
        }
        lock.withLock { knownHandles = Set(objects.map(\.handle)) }
        return objects.sorted { ($0.capturedAt ?? .distantPast) > ($1.capturedAt ?? .distantPast) }
    }

    public func thumbnail(for object: CameraObject) async throws -> Data {
        let data = try await session.getThumb(handle: object.handle)
        if object.kind == .raw, let preview = CR3PreviewExtractor.extract(from: data, preferPreview: false) {
            return preview.jpeg
        }
        return data
    }

    public func previewJPEG(for object: CameraObject) async throws -> Data? {
        if object.kind == .jpeg {
            let prefix = try await session.getPartialObject(
                handle: object.handle,
                offset: 0,
                maxBytes: UInt32(min(object.size, 512 * 1024)),
                objectSize: object.size
            )
            return prefix
        }
        if object.kind == .raw {
            let prefixSize = UInt32(min(object.size, 2 * 1024 * 1024))
            let prefix = try await session.getPartialObject(
                handle: object.handle,
                offset: 0,
                maxBytes: prefixSize,
                objectSize: object.size
            )
            if let extracted = CR3PreviewExtractor.extract(from: prefix, preferPreview: true) {
                return extracted.jpeg
            }
        }
        return try? await thumbnail(for: object)
    }

    public func download(
        object: CameraObject,
        to destination: URL,
        progress: @escaping (TransferProgress) -> Void
    ) async throws -> URL {
        ledger.markInFlight(object.handle)
        do {
            let url = try await engine.download(
                handle: object.handle,
                filename: object.filename,
                totalBytes: object.size,
                destination: destination,
                source: self,
                progress: progress
            )
            await session.transferComplete(handle: object.handle)
            return url
        } catch {
            ledger.markFailed(object.handle)
            throw error
        }
    }

    public func markSaved(_ handle: UInt32) {
        ledger.markDownloaded(handle)
    }

    public func markSaveFailed(_ handle: UInt32) {
        ledger.markFailed(handle)
    }

    public func pauseDownload() { engine.pause() }
    public func resumeDownload() { engine.resume() }
    public func cancelDownload() { engine.cancel() }

    public func pollNewObjects() async throws -> [CameraObject] {
        // Heartbeat is serialized by the session actor with GetEvent / GetPartialObject.
        try? await session.keepDeviceOn()
        let events = try await session.getEvent()
        var added: [CameraObject] = []
        for event in events where event.isNewObject {
            guard let handle = event.objectHandle else { continue }
            let alreadyKnown = lock.withLock { knownHandles.contains(handle) }
            if alreadyKnown || ledger.contains(handle) { continue }
            var object: CameraObject
            if let filename = event.filename, !filename.isEmpty {
                let format = event.objectFormat ?? 0
                object = CameraObject(
                    handle: handle,
                    storageID: event.storageID ?? 0,
                    filename: filename,
                    kind: CameraObject.detectKind(filename: filename, formatCode: format),
                    formatCode: format,
                    size: event.compressedSize ?? 0,
                    capturedAt: Date(),
                    rating: event.rating ?? 0,
                    isFourK: (event.compressedSize ?? 0) > 400_000_000
                )
            } else {
                let resolved = try await session.getObjectInfoResolved(handle: handle)
                object = CameraObject.from(info: resolved.info, handle: handle, rating: event.rating ?? 0)
                object.size = event.compressedSize ?? resolved.size
            }
            lock.withLock {
                knownHandles.insert(handle)
                objectCache[handle] = object
            }
            added.append(object)
        }
        return added
    }

    public func readPartial(handle: UInt32, offset: UInt64, maxBytes: UInt32) async throws -> Data {
        let size = lock.withLock { objectCache[handle]?.size } ?? UInt64(UInt32.max)
        return try await session.getPartialObject(handle: handle, offset: offset, maxBytes: maxBytes, objectSize: size)
    }
}
