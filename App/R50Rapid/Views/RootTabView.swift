import SwiftUI

struct RootTabView: View {
    @EnvironmentObject private var session: SessionController
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        TabView {
            LiveView()
                .tabItem {
                    Label("Live", systemImage: "dot.radiowaves.left.and.right")
                }
            GalleryView()
                .tabItem {
                    Label("Gallery", systemImage: "square.grid.3x3.fill")
                }
            USBImportView()
                .tabItem {
                    Label("USB", systemImage: "cable.connector")
                }
            SettingsView()
                .tabItem {
                    Label("Settings", systemImage: "gearshape.fill")
                }
        }
        .accentColor(R50Theme.accent)
        .onAppear {
            session.applyIdleTimer()
        }
        .onChange(of: settings.keepScreenAwake) { _ in
            session.applyIdleTimer()
        }
        .onChange(of: session.phase) { _ in
            session.applyIdleTimer()
        }
    }
}
