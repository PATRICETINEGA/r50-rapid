import SwiftUI
import R50Core

struct USBImportView: View {
    @EnvironmentObject private var usb: USBCameraImporter
    @EnvironmentObject private var settings: AppSettings
    @State private var selected: Set<String> = []

    var body: some View {
        NavigationView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(usb.cameraName ?? "Waiting for a cable")
                            .font(.headline)
                        Spacer()
                        if usb.cameraName != nil {
                            Circle().fill(R50Theme.good).frame(width: 8, height: 8)
                        }
                    }
                    Text(usb.statusText)
                        .font(.subheadline)
                        .foregroundColor(R50Theme.textSecondary)
                    Text("Plug in your Canon R50 via a Lightning-to-USB-C camera cable like the Anker 514 and set USB Connection App to Photo Import.")
                        .font(.caption)
                        .foregroundColor(R50Theme.textSecondary)
                    if let error = usb.lastError {
                        Text(error)
                            .font(.footnote)
                            .foregroundColor(R50Theme.warn)
                    }
                    if usb.isImporting || !usb.progressText.isEmpty {
                        ProgressView(value: usb.progressFraction)
                            .tint(R50Theme.accent)
                        Text(usb.progressText)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundColor(R50Theme.good)
                    }
                }
                .r50Card()
                .padding(.horizontal, 16)
                .padding(.top, 12)

                if usb.items.isEmpty {
                    Spacer()
                    VStack(spacing: 8) {
                        Image(systemName: "cable.connector")
                            .font(.system(size: 32))
                            .foregroundColor(R50Theme.textSecondary)
                        Text("Waiting for the R50")
                            .font(.headline)
                        Text("No files yet. Keep the camera on and the USB Connection App set to Photo Import.")
                            .font(.subheadline)
                            .multilineTextAlignment(.center)
                            .foregroundColor(R50Theme.textSecondary)
                            .padding(.horizontal, 32)
                    }
                    .frame(maxWidth: .infinity)
                    Spacer()
                } else {
                    List(usb.items) { item in
                        Button(action: { toggle(item.id) }) {
                            HStack {
                                Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(R50Theme.accent)
                                VStack(alignment: .leading) {
                                    Text(item.filename)
                                        .foregroundColor(.white)
                                    Text(String(format: "%.1f MB", Double(item.size) / 1_048_576))
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundColor(R50Theme.textSecondary)
                                }
                                Spacer()
                                FormatBadge(text: CameraObject.detectKind(filename: item.filename, formatCode: 0).badge)
                            }
                        }
                        .listRowBackground(R50Theme.card)
                    }
                    .listStyle(PlainListStyle())
                }

                Button(action: importSelected) {
                    Text(usb.isImporting ? "Importing…" : "Import selected to \(settings.albumName)")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(selected.isEmpty ? R50Theme.control : R50Theme.accent)
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .disabled(selected.isEmpty || usb.isImporting)
                .padding(16)
            }
            .background(R50Theme.background.ignoresSafeArea())
            .navigationTitle("USB Import")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Refresh") { usb.refresh() }
                }
            }
            .onAppear {
                usb.updateAlbumName(settings.albumName)
                usb.start()
            }
            .onDisappear {
                usb.stop()
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private func toggle(_ id: String) {
        if selected.contains(id) {
            selected.remove(id)
        } else {
            selected.insert(id)
        }
    }

    private func importSelected() {
        let items = usb.items.filter { selected.contains($0.id) }
        R50Haptics.batch()
        Task {
            await usb.importItems(items)
            selected.removeAll()
        }
    }
}
