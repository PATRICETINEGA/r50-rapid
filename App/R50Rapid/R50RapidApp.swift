import SwiftUI

@main
struct R50RapidApp: App {
    @StateObject private var settings: AppSettings
    @StateObject private var diagnostics: DiagnosticsLog
    @StateObject private var session: SessionController
    @StateObject private var usb: USBCameraImporter

    init() {
        let settings = AppSettings()
        let diagnostics = DiagnosticsLog()
        _settings = StateObject(wrappedValue: settings)
        _diagnostics = StateObject(wrappedValue: diagnostics)
        _session = StateObject(wrappedValue: SessionController(settings: settings, diagnostics: diagnostics))
        _usb = StateObject(wrappedValue: USBCameraImporter(albumName: settings.albumName, diagnostics: diagnostics))
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(settings)
                .environmentObject(session)
                .environmentObject(usb)
                .environmentObject(diagnostics)
                .preferredColorScheme(.dark)
                .onAppear {
                    session.applyIdleTimer()
                    session.refreshPhotosState()
                }
        }
    }
}
