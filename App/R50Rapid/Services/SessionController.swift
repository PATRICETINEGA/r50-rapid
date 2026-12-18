import Foundation
import Combine
import UIKit
import R50Core

@MainActor
final class SessionController: ObservableObject {
    @Published var phase: ConnectionPhase = .idle
    @Published var statusText: String = "Ready to connect"
    @Published var cameraName: String = "Canon EOS R50"
    @Published var objects: [CameraObject] = []
    @Published var transfers: [TransferItem] = []
    @Published var liveMBps: Double = 0
    @Published var lastError: String?
    @Published var discoveredIP: String?
    @Published var selectedHandles: Set<UInt32> = []
    @Published var thumbnails: [UInt32: Data] = [:]
    @Published var galleryFilter: AutoPullFilter = .all
    @Published var isSelecting = false

    let settings: AppSettings
    private var provider: CameraProvider?
    private var session: PTPIPSession?
    private var pollTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var transferTask: Task<Void, Never>?
    private var thumbnailCache: ThumbnailCache
    private var pendingQueue: [CameraObject] = []
    private var activeHandle: UInt32?
    private let reconnectPolicy = ReconnectPolicy()
    private var reconnectAttempt = 0
    private var userRequestedDisconnect = false

    init(settings: AppSettings) {
        self.settings = settings
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        self.thumbnailCache = ThumbnailCache(
            diskDirectory: caches?.appendingPathComponent("r50-thumbs", isDirectory: true)
        )
    }

    var isConnected: Bool { phase == .connected }
    var isBusy: Bool { phase == .connecting || phase == .discovering || phase == .reconnecting }

    func applyIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake && (isConnected || isBusy)
    }

    func connect() async {
        userRequestedDisconnect = false
        lastError = nil
        applyIdleTimer()
        if settings.demoMode {
            await connectDemo()
            return
        }
        await connectCamera(ip: settings.cameraIP)
    }

    func discoverAndConnect() async {
        userRequestedDisconnect = false
        phase = .discovering
        statusText = "Searching the local Wi-Fi for a Canon EOS R50…"
        applyIdleTimer()
        let results = await SSDPDiscovery.search(timeout: 2.2)
        if let canon = results.first(where: { $0.isCanon && $0.ipAddress != nil }) ?? results.first(where: { $0.ipAddress != nil }),
           let ip = canon.ipAddress {
            discoveredIP = ip
            settings.cameraIP = ip
            await connectCamera(ip: ip)
            return
        }
        let fallback = settings.identity.lastKnownIP ?? settings.cameraIP
        statusText = "No SSDP reply. Trying \(fallback)…"
        await connectCamera(ip: fallback)
    }

    func disconnect() async {
        userRequestedDisconnect = true
        pollTask?.cancel()
        heartbeatTask?.cancel()
        reconnectTask?.cancel()
        transferTask?.cancel()
        provider?.cancelDownload()
        await provider?.disconnect()
        session?.close()
        provider = nil
        session = nil
        phase = .idle
        statusText = "Disconnected"
        liveMBps = 0
        applyIdleTimer()
    }

    func refreshGallery() async {
        guard let provider else { return }
        do {
            objects = try await provider.listObjects()
            await prefetchThumbnails()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func enqueue(_ object: CameraObject) {
        if transfers.contains(where: { $0.handle == object.handle && ($0.state == .queued || $0.state == .running || $0.state == .paused) }) {
            return
        }
        pendingQueue.append(object)
        transfers.insert(
            TransferItem(handle: object.handle, filename: object.filename, kind: object.kind, totalBytes: object.size),
            at: 0
        )
        pumpQueue()
    }

    func enqueueSelected() {
        let chosen = objects.filter { selectedHandles.contains($0.handle) }
        chosen.forEach { enqueue($0) }
        selectedHandles.removeAll()
        isSelecting = false
    }

    func pauseActive() {
        provider?.pauseDownload()
        if let handle = activeHandle, let index = transfers.firstIndex(where: { $0.handle == handle }) {
            transfers[index].state = .paused
        }
    }

    func resumeActive() {
        provider?.resumeDownload()
        if let handle = activeHandle, let index = transfers.firstIndex(where: { $0.handle == handle }) {
            transfers[index].state = .running
        }
    }

    func cancel(handle: UInt32) {
        if activeHandle == handle {
            provider?.cancelDownload()
        }
        pendingQueue.removeAll { $0.handle == handle }
        if let index = transfers.firstIndex(where: { $0.handle == handle }) {
            transfers[index].state = .cancelled
        }
    }

    func retry(handle: UInt32) {
        guard let object = objects.first(where: { $0.handle == handle }) else { return }
        if let index = transfers.firstIndex(where: { $0.handle == handle }) {
            transfers.remove(at: index)
        }
        enqueue(object)
    }

    func thumbnailData(for object: CameraObject) -> Data? {
        thumbnails[object.handle] ?? thumbnailCache.data(for: object.handle)
    }

    func loadPreview(for object: CameraObject) async -> Data? {
        if object.kind == .jpeg, let thumb = thumbnailData(for: object), thumb.count > 20_000 {
            return thumb
        }
        return try? await provider?.previewJPEG(for: object)
    }

    func saveExistingTransfer(handle: UInt32) async {
        guard let item = transfers.first(where: { $0.handle == handle }),
              let path = item.destinationPath else { return }
        do {
            try await PhotosSaver.save(fileURL: URL(fileURLWithPath: path), kind: item.kind, albumName: settings.albumName)
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func connectDemo() async {
        phase = .connecting
        statusText = "Starting Demo R50…"
        let demo = DemoCameraProvider(shotInterval: 4, simulatedBytesPerSecond: 7_500_000)
        do {
            try await demo.connect()
            provider = demo
            cameraName = demo.displayName
            phase = .connected
            statusText = "Demo R50 connected — simulated shots will appear automatically"
            objects = try await demo.listObjects()
            await prefetchThumbnails()
            startPolling()
            applyIdleTimer()
        } catch {
            phase = .failed
            lastError = error.localizedDescription
            statusText = "Demo camera failed"
        }
    }

    private func connectCamera(ip: String) async {
        phase = .connecting
        statusText = "Connecting to \(ip):\(R50Defaults.ptpPort)…"
        let identity = settings.identityStore.loadOrCreate()
        let command = NWConnectionTransport(host: ip, port: R50Defaults.ptpPort)
        let event = NWConnectionTransport(host: ip, port: R50Defaults.ptpPort)
        let session = PTPIPSession(command: command, event: event)
        do {
            try await session.connect(guid: identity.guid, friendlyName: identity.friendlyName)
            let client = PTPCameraClient(session: session, displayName: session.cameraName.isEmpty ? "Canon EOS R50" : session.cameraName, chunkSize: settings.chunkSizeBytes)
            self.session = session
            self.provider = client
            self.cameraName = client.displayName
            settings.identityStore.saveLastKnownIP(ip)
            settings.cameraIP = ip
            phase = .connected
            statusText = "Connected to \(cameraName)"
            reconnectAttempt = 0
            objects = try await client.listObjects()
            await prefetchThumbnails()
            startPolling()
            startHeartbeat()
            applyIdleTimer()
        } catch {
            session.close()
            phase = .failed
            lastError = error.localizedDescription
            statusText = "Could not connect. Confirm pairing on the R50, then retry."
            applyIdleTimer()
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 450_000_000)
                await self?.pollOnce()
            }
        }
    }

    private func startHeartbeat() {
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard let self, let session = self.session else { return }
                do {
                    try await session.keepDeviceOn()
                } catch {
                    await self.handleDrop()
                    return
                }
            }
        }
    }

    private func pollOnce() async {
        guard let provider, phase == .connected else { return }
        do {
            let added = try await provider.pollNewObjects()
            for object in added {
                if !objects.contains(where: { $0.handle == object.handle }) {
                    objects.insert(object, at: 0)
                }
                if settings.autoPullEnabled && settings.autoPullFilter.matches(object) {
                    enqueue(object)
                }
            }
            if !added.isEmpty {
                await prefetchThumbnails()
            }
        } catch {
            await handleDrop()
        }
    }

    private func handleDrop() async {
        guard !userRequestedDisconnect, !settings.demoMode else { return }
        phase = .reconnecting
        statusText = "Wi-Fi dropped. Reconnecting…"
        session?.close()
        provider = nil
        session = nil
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled && self.reconnectAttempt < self.reconnectPolicy.maxAttempts {
                let delay = self.reconnectPolicy.delay(forAttempt: self.reconnectAttempt)
                self.reconnectAttempt += 1
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                await self.connectCamera(ip: self.settings.cameraIP)
                if self.phase == .connected { return }
            }
            self.phase = .failed
            self.statusText = "Reconnect failed. Check the R50 Wi-Fi and try again."
        }
    }

    private func pumpQueue() {
        guard transferTask == nil || transferTask?.isCancelled == true else { return }
        guard activeHandle == nil else { return }
        transferTask = Task { [weak self] in
            await self?.runQueue()
        }
    }

    private func runQueue() async {
        while !pendingQueue.isEmpty {
            let object = pendingQueue.removeFirst()
            activeHandle = object.handle
            await download(object)
            activeHandle = nil
        }
        transferTask = nil
        liveMBps = 0
    }

    private func download(_ object: CameraObject) async {
        guard let provider else { return }
        updateTransfer(object.handle) { $0.state = .running }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("r50-downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(object.filename)
        do {
            let url = try await provider.download(object: object, to: destination) { [weak self] progress in
                Task { @MainActor in
                    self?.liveMBps = progress.megabytesPerSecond
                    self?.updateTransfer(object.handle) { item in
                        item.bytesReceived = progress.bytesReceived
                        item.bytesPerSecond = progress.bytesPerSecond
                        item.state = .running
                    }
                }
            }
            try await PhotosSaver.save(fileURL: url, kind: object.kind, albumName: settings.albumName)
            updateTransfer(object.handle) {
                $0.state = .completed
                $0.bytesReceived = object.size
                $0.destinationPath = url.path
            }
        } catch is CancellationError {
            updateTransfer(object.handle) { $0.state = .cancelled }
        } catch R50Error.cancelled {
            updateTransfer(object.handle) { $0.state = .cancelled }
        } catch {
            updateTransfer(object.handle) {
                $0.state = .failed
                $0.errorMessage = error.localizedDescription
            }
        }
    }

    private func updateTransfer(_ handle: UInt32, mutate: (inout TransferItem) -> Void) {
        if let index = transfers.firstIndex(where: { $0.handle == handle }) {
            mutate(&transfers[index])
        }
    }

    private func prefetchThumbnails() async {
        guard let provider else { return }
        let missing = objects.prefix(60).filter { thumbnailCache.data(for: $0.handle) == nil }
        for object in missing.prefix(12) {
            if Task.isCancelled { return }
            if let data = try? await provider.thumbnail(for: object) {
                thumbnailCache.store(handle: object.handle, data: data)
                thumbnails[object.handle] = data
            }
        }
    }
}
