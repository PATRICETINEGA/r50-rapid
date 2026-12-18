import Foundation
import Combine
import R50Core

final class AppSettings: ObservableObject {
    @Published var cameraIP: String {
        didSet { defaults.set(cameraIP, forKey: Keys.cameraIP) }
    }
    @Published var albumName: String {
        didSet { defaults.set(albumName, forKey: Keys.albumName) }
    }
    @Published var chunkSizeKB: Int {
        didSet { defaults.set(chunkSizeKB, forKey: Keys.chunkSizeKB) }
    }
    @Published var keepScreenAwake: Bool {
        didSet { defaults.set(keepScreenAwake, forKey: Keys.keepScreenAwake) }
    }
    @Published var demoMode: Bool {
        didSet { defaults.set(demoMode, forKey: Keys.demoMode) }
    }
    @Published var autoPullEnabled: Bool {
        didSet { defaults.set(autoPullEnabled, forKey: Keys.autoPull) }
    }
    @Published var autoPullFilter: AutoPullFilter {
        didSet { defaults.set(autoPullFilter.rawValue, forKey: Keys.autoPullFilter) }
    }

    let identityStore: CameraIdentityStore
    private let defaults: UserDefaults

    private enum Keys {
        static let cameraIP = "r50rapid.cameraIP"
        static let albumName = "r50rapid.albumName"
        static let chunkSizeKB = "r50rapid.chunkSizeKB"
        static let keepScreenAwake = "r50rapid.keepScreenAwake"
        static let demoMode = "r50rapid.demoMode"
        static let autoPull = "r50rapid.autoPull"
        static let autoPullFilter = "r50rapid.autoPullFilter"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.identityStore = CameraIdentityStore(store: defaults)
        self.cameraIP = defaults.string(forKey: Keys.cameraIP)
            ?? defaults.string(forKey: CameraIdentityStore.ipKey)
            ?? R50Defaults.cameraAccessPointIP
        self.albumName = defaults.string(forKey: Keys.albumName) ?? R50Defaults.defaultAlbumName
        let storedChunk = defaults.object(forKey: Keys.chunkSizeKB) as? Int
        self.chunkSizeKB = storedChunk ?? 1024
        if defaults.object(forKey: Keys.keepScreenAwake) == nil {
            self.keepScreenAwake = true
        } else {
            self.keepScreenAwake = defaults.bool(forKey: Keys.keepScreenAwake)
        }
        self.demoMode = defaults.bool(forKey: Keys.demoMode)
        if defaults.object(forKey: Keys.autoPull) == nil {
            self.autoPullEnabled = true
        } else {
            self.autoPullEnabled = defaults.bool(forKey: Keys.autoPull)
        }
        if let raw = defaults.string(forKey: Keys.autoPullFilter), let filter = AutoPullFilter(rawValue: raw) {
            self.autoPullFilter = filter
        } else {
            self.autoPullFilter = .all
        }
        _ = identityStore.loadOrCreate()
    }

    var chunkSizeBytes: UInt32 {
        UInt32(max(64, chunkSizeKB) * 1024)
    }

    var identity: CameraIdentity {
        identityStore.loadOrCreate()
    }

    func resetPairing() {
        identityStore.resetPairing()
        objectWillChange.send()
    }
}
