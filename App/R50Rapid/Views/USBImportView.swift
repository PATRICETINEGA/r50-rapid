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
                    Text(usb.cameraName ?? "No USB camera")
                        .font(.headline)
                    Text(usb.statusText)
                        .font(.subheadline)
                        .foregroundColor(R50Theme.textSecondary)
                    Text("Use a Lightning to USB Camera Adapter or a powered Lightning-to-USB-C cable. Large 4K clips copy over USB 2.0 straight into the \(settings.albumName) album.")
                        .font(.caption)
                        .foregroundColor(R50Theme.textSecondary)
                    if let error = usb.lastError {
                        Text(error)
                            .font(.footnote)
                            .foregroundColor(R50Theme.warn)
                    }
                    if !usb.progressText.isEmpty {
                        Text(usb.progressText)
                            .font(.footnote)
                            .foregroundColor(R50Theme.good)
                    }
                }
                .r50Card()
                .padding(.horizontal, 16)
                .padding(.top, 12)

                if usb.items.isEmpty {
                    Spacer()
                    Text("Waiting for files…")
                        .foregroundColor(R50Theme.textSecondary)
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
                                        .font(.caption)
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
                    Text(usb.isImporting ? "Importing…" : "Import selected to Photos")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(selected.isEmpty ? R50Theme.chip : R50Theme.accent)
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
        Task {
            await usb.importItems(items)
            selected.removeAll()
        }
    }
}
