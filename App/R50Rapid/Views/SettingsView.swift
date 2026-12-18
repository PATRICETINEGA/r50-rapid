import SwiftUI
import UIKit
import R50Core

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var session: SessionController
    @EnvironmentObject private var diagnostics: DiagnosticsLog
    @State private var showGuide = false
    @State private var showDiagnostics = false
    @State private var confirmReset = false

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Camera")) {
                    HStack {
                        Text("IP address")
                        Spacer()
                        TextField("192.168.1.2", text: $settings.cameraIP)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.numbersAndPunctuation)
                            .foregroundColor(R50Theme.textSecondary)
                    }
                    HStack {
                        Text("Pairing GUID")
                        Spacer()
                        Text(shortGUID)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundColor(R50Theme.textSecondary)
                    }
                    HStack {
                        Text("Client name")
                        Spacer()
                        Text(settings.identity.friendlyName)
                            .foregroundColor(R50Theme.textSecondary)
                    }
                    Button("Reset pairing GUID") {
                        confirmReset = true
                    }
                    .foregroundColor(R50Theme.accent)
                }

                Section(header: Text("Photos")) {
                    HStack {
                        Text("Album name")
                        Spacer()
                        TextField("Canon R50", text: $settings.albumName)
                            .multilineTextAlignment(.trailing)
                    }
                    HStack {
                        Text("Access")
                        Spacer()
                        Text(accessLabel)
                            .foregroundColor(session.photosState.needsSettings ? R50Theme.warn : R50Theme.textSecondary)
                    }
                    if session.photosState.needsSettings {
                        Button("Open Settings") { PhotosSaver.openSettings() }
                            .foregroundColor(R50Theme.accent)
                    }
                }

                Section(header: Text("Transfer")) {
                    Stepper(value: $settings.chunkSizeKB, in: 256...4096, step: 256) {
                        Text("Chunk size: \(settings.chunkSizeKB) KB")
                    }
                    Toggle("Keep screen awake", isOn: $settings.keepScreenAwake)
                        .onChange(of: settings.keepScreenAwake) { _ in
                            session.applyIdleTimer()
                        }
                    Text("Wi-Fi sockets stay off Cellular Data so the R50 access point at 192.168.1.2 is not routed through the cell modem.")
                        .font(.footnote)
                        .foregroundColor(R50Theme.textSecondary)
                }

                Section(header: Text("Help")) {
                    Button("Canon R50 Wi-Fi checklist") { showGuide = true }
                    Button("Diagnostics log") { showDiagnostics = true }
                    Text("R50 Rapid talks PTP/IP on port 15740. Use EOS Utility pairing on the camera, not Camera Connect. Camera Connect now requires a newer iOS than the iPhone X supports.")
                        .font(.footnote)
                        .foregroundColor(R50Theme.textSecondary)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showGuide) {
                SetupGuideView()
            }
            .sheet(isPresented: $showDiagnostics) {
                DiagnosticsView()
            }
            .alert(isPresented: $confirmReset) {
                Alert(
                    title: Text("Reset pairing?"),
                    message: Text("The R50 will treat this iPhone as a new device. Confirm the next connection on the camera screen."),
                    primaryButton: .destructive(Text("Reset")) {
                        settings.resetPairing()
                        diagnostics.record("Pairing GUID reset")
                    },
                    secondaryButton: .cancel()
                )
            }
            .onAppear { session.refreshPhotosState() }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private var accessLabel: String {
        switch session.photosState {
        case .authorized: return "Full access"
        case .limited: return "Limited"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not asked"
        }
    }

    private var shortGUID: String {
        let hex = settings.identity.guidHex
        if hex.count <= 12 { return hex }
        return String(hex.prefix(8)) + "…" + String(hex.suffix(4))
    }
}

struct DiagnosticsView: View {
    @EnvironmentObject private var diagnostics: DiagnosticsLog
    @Environment(\.presentationMode) private var presentationMode
    @State private var copied = false

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                ScrollView {
                    Text(diagnostics.text.isEmpty ? "No events yet. Connect to the R50 to record discovery, handshake, speeds, and camera error codes." : diagnostics.text)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }
                Button(action: copy) {
                    Text(copied ? "Copied" : "Copy Log")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(R50Theme.accent)
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .padding(16)
            }
            .background(R50Theme.background.ignoresSafeArea())
            .navigationTitle("Diagnostics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Clear") { diagnostics.clear() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { presentationMode.wrappedValue.dismiss() }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private func copy() {
        diagnostics.copyToPasteboard()
        copied = true
        R50Haptics.saved()
    }
}

struct SetupGuideView: View {
    @Environment(\.presentationMode) private var presentationMode

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    guideStep(number: 1, title: "Charge both devices", body: "Wi-Fi transfer is fastest when the R50 battery is healthy. Keep the iPhone X unlocked during the first pairing.")
                    guideStep(number: 2, title: "Open the R50 communication menu", body: "Press MENU, open the yellow Communication tab, then choose Connect to EOS Utility. This is the PTP/IP path on port 15740.")
                    guideStep(number: 3, title: "Add a device", body: "Choose Add a device to connect to. The camera shows an SSID and password. For a direct link, stay in Camera access point mode.")
                    guideStep(number: 4, title: "Join the camera Wi-Fi on the iPhone", body: "Open iOS Settings → Wi-Fi and join the R50 network. Leave Cellular Data on. R50 Rapid forces the PTP socket onto Wi-Fi so 192.168.1.2 is not sent over the cell modem.")
                    guideStep(number: 5, title: "Confirm pairing on the camera", body: "Return to R50 Rapid and tap Connect. The first time, the R50 asks you to confirm the device named R50 Rapid iPhone X. Choose OK.")
                    guideStep(number: 6, title: "Shoot and pull", body: "Leave Real-Time Auto-Pull on. New JPEG, CR3, and MP4 files download into the Canon R50 album. The pairing GUID is saved so later reconnects skip the confirmation.")
                    guideStep(number: 7, title: "Optional USB for big 4K clips", body: "Plug the camera into the iPhone with a Lightning-to-USB-C cable such as the Anker 514, set USB Connection App to Photo Import, open the USB tab, and import into the same album.")
                }
                .padding(16)
            }
            .background(R50Theme.background.ignoresSafeArea())
            .navigationTitle("R50 Wi-Fi Checklist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { presentationMode.wrappedValue.dismiss() }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private func guideStep(number: Int, title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(number). \(title)")
                .font(.headline)
            Text(body)
                .font(.subheadline)
                .foregroundColor(R50Theme.textSecondary)
        }
        .r50Card()
    }
}
