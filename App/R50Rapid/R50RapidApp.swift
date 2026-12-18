import SwiftUI

@main
struct R50RapidApp: App {
    @StateObject private var settings: AppSettings
    @StateObject private var session: SessionController
    @StateObject private var usb: USBCameraImporter

    init() {
        let settings = AppSettings()
        _settings = StateObject(wrappedValue: settings)
        _session = StateObject(wrappedValue: SessionController(settings: settings))
        _usb = StateObject(wrappedValue: USBCameraImporter(albumName: settings.albumName))
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(settings)
                .environmentObject(session)
                .environmentObject(usb)
                .preferredColorScheme(.dark)
                .onAppear {
                    session.applyIdleTimer()
                }
        }
    }
}
