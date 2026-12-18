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
    @Published var gallerySort: GallerySort = .newest
    @Published var isSelecting = false
    @Published var justArrived: [CameraObject] = []
    @Published var throughputSamples: [Double] = Array(repeating: 0, count: 32)
    @Published var wifiBound = false
    @Published var photosState: PhotosAccessState = PhotosSaver.currentState()
    @Published var toast: String?
    @Published var downloadedCount = 0

    let settings: AppSettings
    let diagnostics: DiagnosticsLog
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
    private let ledger: HandleLedger
    private let imageCache = NSCache<NSNumber, UIImage>()
    private var memoryObserver: NSObjectProtocol?

    init(settings: AppSettings, diagnostics: DiagnosticsLog) {
        self.settings = settings
        self.diagnostics = diagnostics
        self.ledger = HandleLedger(store: UserDefaults.standard)
        self.downloadedCount = ledger.downloadedCount
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        self.thumbnailCache = ThumbnailCache(
            memoryLimitBytes: 16 * 1024 * 1024,
            diskLimitBytes: 80 * 1024 * 1024,
            diskDirectory: caches?.appendingPathComponent("r50-thumbs", isDirectory: true)
        )
        imageCache.totalCostLimit = 20 * 1024 * 1024
        imageCache.countLimit = 180
        memoryObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleMemoryWarning()
            }
        }
        TransferEngine.cleanupOrphans(in: FileManager.default.temporaryDirectory.appendingPathComponent("r50-downloads", isDirectory: true))
        diagnostics.record("R50 Rapid ready")
    }

    var isConnected: Bool { phase == .connected }
    var isBusy: Bool { phase == .connecting || phase == .discovering || phase == .reconnecting }

    var visibleObjects: [CameraObject] {
        let filtered = objects.filter { galleryFilter.matches($0) || galleryFilter == .all }
        switch gallerySort {
        case .newest:
            return filtered.sorted { ($0.capturedAt ?? .distantPast) > ($1.capturedAt ?? .distantPast) }
        case .oldest:
            return filtered.sorted { ($0.capturedAt ?? .distantPast) < ($1.capturedAt ?? .distantPast) }
        case .largest:
            return filtered.sorted { $0.size > $1.size }
        }
    }

    func applyIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake && (isConnected || isBusy)
    }

    func refreshPhotosState() {
        photosState = PhotosSaver.currentState()
    }

    func requestPhotosAccess() async {
        photosState = await PhotosSaver.requestAccess()
        if photosState.needsSettings {
            diagnostics.record("Photos access \(photosState)")
        }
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
        diagnostics.record("SSDP discovery started")
        applyIdleTimer()
        let results = await SSDPDiscovery.search(timeout: 2.2)
        diagnostics.record("SSDP replies: \(results.count)")
        if let canon = results.first(where: { $0.isCanon && $0.ipAddress != nil }) ?? results.first(where: { $0.ipAddress != nil }),
           let ip = canon.ipAddress {
            discoveredIP = ip
            settings.cameraIP = ip
            diagnostics.record("Discovered camera at \(ip)")
            await connectCamera(ip: ip)
            return
        }
        let fallback = settings.identity.lastKnownIP ?? settings.cameraIP
        statusText = "No SSDP reply. Trying \(fallback)…"
        diagnostics.record("No SSDP reply, falling back to \(fallback)")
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
        await session?.close()
        provider = nil
        session = nil
        phase = .idle
        statusText = "Disconnected"
        liveMBps = 0
        wifiBound = false
        diagnostics.record("Disconnected")
        applyIdleTimer()
    }

    func refreshGallery() async {
        guard let provider else { return }
        do {
            objects = try await provider.listObjects()
            diagnostics.record("Gallery refreshed: \(objects.count) objects")
            await prefetchThumbnails()
        } catch {
            lastError = error.localizedDescription
            diagnostics.record("Gallery refresh failed: \(error.localizedDescription)")
        }
    }

    func enqueue(_ object: CameraObject) {
        if ledger.contains(object.handle) && transfers.contains(where: { $0.handle == object.handle && $0.state == .completed }) {
            return
        }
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
        R50Haptics.batch()
        showToast("Queued \(chosen.count) file\(chosen.count == 1 ? "" : "s")")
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
        provider?.markSaveFailed(handle)
        if let index = transfers.firstIndex(where: { $0.handle == handle }) {
            transfers[index].state = .cancelled
        }
        diagnostics.record("Cancelled handle \(handle)")
    }

    func retry(handle: UInt32) {
        guard let object = objects.first(where: { $0.handle == handle }) else { return }
        provider?.markSaveFailed(handle)
        if let index = transfers.firstIndex(where: { $0.handle == handle }) {
            transfers.remove(at: index)
        }
        enqueue(object)
    }

    func thumbnailData(for object: CameraObject) -> Data? {
        thumbnails[object.handle] ?? thumbnailCache.data(for: object.handle)
    }

    func thumbnailImage(for object: CameraObject) -> UIImage? {
        let key = NSNumber(value: object.handle)
        if let cached = imageCache.object(forKey: key) {
            return cached
        }
        guard let data = thumbnailData(for: object), let image = UIImage(data: data) else { return nil }
        imageCache.setObject(image, forKey: key, cost: data.count)
        return image
    }

    func loadPreview(for object: CameraObject) async -> Data? {
        if object.kind == .jpeg, let thumb = thumbnailData(for: object), thumb.count > 20_000 {
            return thumb
        }
        guard let data = try? await provider?.previewJPEG(for: object) else { return nil }
        return ImageDownsampler.previewJPEG(from: data) ?? data
    }

    func saveExistingTransfer(handle: UInt32) async {
        guard let item = transfers.first(where: { $0.handle == handle }),
              let path = item.destinationPath else { return }
        do {
            try await PhotosSaver.save(fileURL: URL(fileURLWithPath: path), kind: item.kind, albumName: settings.albumName)
            provider?.markSaved(handle)
            downloadedCount = ledger.downloadedCount
            R50Haptics.saved()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func isDownloaded(_ handle: UInt32) -> Bool {
        ledger.contains(handle) || transfers.contains(where: { $0.handle == handle && $0.state == .completed })
    }

    private func connectDemo() async {
        phase = .connecting
        statusText = "Starting Demo R50…"
        diagnostics.record("Demo R50 starting")
        let demo = DemoCameraProvider(shotInterval: 4, simulatedBytesPerSecond: 7_500_000)
        do {
            try await demo.connect()
            provider = demo
            cameraName = demo.displayName
            phase = .connected
            statusText = "Demo R50 connected — simulated shots will appear automatically"
            wifiBound = false
            objects = try await demo.listObjects()
            await prefetchThumbnails()
            startPolling()
            applyIdleTimer()
            R50Haptics.connect()
            diagnostics.record("Demo R50 connected")
        } catch {
            phase = .failed
            lastError = error.localizedDescription
            statusText = "Demo camera failed"
            diagnostics.record("Demo failed: \(error.localizedDescription)")
        }
    }

    private func connectCamera(ip: String) async {
        phase = .connecting
        statusText = "Connecting to \(ip):\(R50Defaults.ptpPort)…"
        diagnostics.record("PTP/IP connect \(ip):\(R50Defaults.ptpPort) over Wi-Fi")
        let identity = settings.identityStore.loadOrCreate()
        let command = NWConnectionTransport(host: ip, port: R50Defaults.ptpPort)
        let event = NWConnectionTransport(host: ip, port: R50Defaults.ptpPort)
        let session = PTPIPSession(command: command, event: event)
        do {
            try await session.connect(guid: identity.guid, friendlyName: identity.friendlyName)
            let name = await session.cameraName
            let client = PTPCameraClient(
                session: session,
                displayName: name.isEmpty ? "Canon EOS R50" : name,
                chunkSize: settings.chunkSizeBytes,
                ledger: ledger
            )
            self.session = session
            self.provider = client
            self.cameraName = client.displayName
            settings.identityStore.saveLastKnownIP(ip)
            settings.cameraIP = ip
            phase = .connected
            wifiBound = command.boundToWiFi && event.boundToWiFi
            statusText = "Connected to \(cameraName)"
            reconnectAttempt = 0
            diagnostics.record("Handshake complete with \(cameraName) at \(ip); Wi-Fi bound=\(wifiBound)")
            objects = try await client.listObjects()
            await prefetchThumbnails()
            startPolling()
            startHeartbeat()
            applyIdleTimer()
            R50Haptics.connect()
            await requestPhotosAccess()
        } catch {
            await session.close()
            phase = .failed
            lastError = error.localizedDescription
            statusText = "Could not connect. Confirm pairing on the R50, then retry."
            diagnostics.record("Connect failed: \(error.localizedDescription)")
            applyIdleTimer()
            R50Haptics.warning()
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
                    self.diagnostics.record("KeepDeviceOn failed: \(error.localizedDescription)")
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
                if settings.autoPullEnabled && settings.autoPullFilter.matches(object) && !ledger.contains(object.handle) {
                    enqueue(object)
                    diagnostics.record("Auto-Pull queued \(object.filename) handle \(object.handle)")
                }
            }
            if !added.isEmpty {
                await prefetchThumbnails()
            }
        } catch {
            diagnostics.record("GetEvent failed: \(error.localizedDescription)")
            await handleDrop()
        }
    }

    private func handleDrop() async {
        guard !userRequestedDisconnect, !settings.demoMode else { return }
        phase = .reconnecting
        statusText = "Wi-Fi dropped. Reconnecting…"
        diagnostics.record("Connection dropped, reconnecting")
        await session?.close()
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
        TransferEngine.cleanupOrphans(in: folder)
        do {
            try DiskSpace.ensureAvailable(needed: object.size, at: folder)
        } catch {
            updateTransfer(object.handle) {
                $0.state = .failed
                $0.errorMessage = error.localizedDescription
            }
            diagnostics.record("Disk space check failed for \(object.filename)")
            return
        }
        let destination = folder.appendingPathComponent(object.filename)
        do {
            let handle = object.handle
            let url = try await provider.download(object: object, to: destination) { [weak self] progress in
                let mbps = progress.megabytesPerSecond
                let received = progress.bytesReceived
                let rate = progress.bytesPerSecond
                let eta = progress.etaSeconds
                Task { @MainActor in
                    self?.liveMBps = mbps
                    self?.pushThroughput(mbps)
                    self?.updateTransfer(handle) { item in
                        item.bytesReceived = received
                        item.bytesPerSecond = rate
                        item.etaSeconds = eta
                        item.state = .running
                    }
                }
            }
            let written = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.uint64Value ?? 0
            guard written == object.size || object.size == 0 else {
                throw R50Error.io("Downloaded \(written) bytes but expected \(object.size)")
            }
            try await PhotosSaver.save(fileURL: url, kind: object.kind, albumName: settings.albumName)
            provider.markSaved(object.handle)
            downloadedCount = ledger.downloadedCount
            photosState = PhotosSaver.currentState()
            updateTransfer(object.handle) {
                $0.state = .completed
                $0.bytesReceived = object.size
                $0.destinationPath = url.path
                $0.etaSeconds = 0
            }
            rememberArrival(object)
            R50Haptics.saved()
            showToast("Saved \(object.filename)")
            diagnostics.record(String(format: "Saved %@ (%.1f MB) at %.1f MB/s", object.filename, Double(object.size) / 1_048_576, liveMBps))
        } catch is CancellationError {
            provider.markSaveFailed(object.handle)
            updateTransfer(object.handle) { $0.state = .cancelled }
        } catch R50Error.cancelled {
            provider.markSaveFailed(object.handle)
            updateTransfer(object.handle) { $0.state = .cancelled }
        } catch {
            provider.markSaveFailed(object.handle)
            photosState = PhotosSaver.currentState()
            updateTransfer(object.handle) {
                $0.state = .failed
                $0.errorMessage = error.localizedDescription
            }
            diagnostics.record("Transfer failed \(object.filename): \(error.localizedDescription)")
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
                let compact = ImageDownsampler.thumbnailJPEG(from: data) ?? data
                thumbnailCache.store(handle: object.handle, data: compact)
                thumbnails[object.handle] = compact
            }
        }
    }

    private func rememberArrival(_ object: CameraObject) {
        justArrived.removeAll { $0.handle == object.handle }
        justArrived.insert(object, at: 0)
        if justArrived.count > 16 {
            justArrived = Array(justArrived.prefix(16))
        }
    }

    private func pushThroughput(_ mbps: Double) {
        throughputSamples.append(mbps)
        if throughputSamples.count > 32 {
            throughputSamples.removeFirst(throughputSamples.count - 32)
        }
    }

    private func showToast(_ text: String) {
        toast = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if self.toast == text {
                self.toast = nil
            }
        }
    }

    private func handleMemoryWarning() {
        thumbnailCache.clearMemory()
        imageCache.removeAllObjects()
        thumbnails.removeAll()
        let watching = memoryObserver != nil
        diagnostics.record("Memory warning: cleared in-memory thumbnail caches (observer \(watching ? "active" : "missing"))")
    }
}
