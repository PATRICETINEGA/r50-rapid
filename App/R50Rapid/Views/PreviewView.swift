import SwiftUI
import UIKit
import R50Core

struct PreviewView: View {
    @EnvironmentObject private var session: SessionController
    @Environment(\.presentationMode) private var presentationMode
    let object: CameraObject

    @State private var imageData: Data?
    @State private var saving = false
    @State private var message: String?

    var body: some View {
        NavigationView {
            VStack(spacing: 16) {
                preview
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        FormatBadge(text: object.kind.badge)
                        if object.isFourK { FormatBadge(text: "4K", tint: .blue) }
                        Text(object.filename)
                            .font(.headline)
                    }
                    Text(sizeLabel)
                        .font(.subheadline)
                        .foregroundColor(R50Theme.textSecondary)
                    if object.rating > 0 {
                        Text(String(repeating: "★", count: object.rating))
                            .foregroundColor(.yellow)
                    }
                    if let message {
                        Text(message)
                            .font(.footnote)
                            .foregroundColor(R50Theme.good)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)

                Button(action: save) {
                    Text(saving ? "Saving…" : "Save original to Photos")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(R50Theme.accent)
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .disabled(saving)
                .padding(.horizontal, 16)
                Spacer()
            }
            .background(R50Theme.background.ignoresSafeArea())
            .navigationTitle("Preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Close") { presentationMode.wrappedValue.dismiss() }
                }
            }
            .task {
                imageData = await session.loadPreview(for: object)
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    @ViewBuilder
    private var preview: some View {
        if let imageData, let image = UIImage(data: imageData) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 420)
        } else {
            ZStack {
                R50Theme.card
                ProgressView()
            }
            .frame(height: 280)
        }
    }

    private var sizeLabel: String {
        let mb = Double(object.size) / 1_048_576
        return String(format: "%.1f MB · handle %u", mb, object.handle)
    }

    private func save() {
        saving = true
        session.enqueue(object)
        message = "Queued. The original file will land in the Photos album with no recompression."
        saving = false
    }
}
