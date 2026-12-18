import SwiftUI
import UIKit
import R50Core

struct GalleryView: View {
    @EnvironmentObject private var session: SessionController
    @State private var previewObject: CameraObject?

    private let columns = [
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4)
    ]

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                filterBar
                if filtered.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 4) {
                            ForEach(filtered) { object in
                                GalleryCell(object: object, selected: session.selectedHandles.contains(object.handle))
                                    .onTapGesture {
                                        if session.isSelecting {
                                            toggle(object.handle)
                                        } else {
                                            previewObject = object
                                        }
                                    }
                                    .onLongPressGesture {
                                        session.isSelecting = true
                                        toggle(object.handle)
                                    }
                            }
                        }
                        .padding(4)
                    }
                }
            }
            .background(R50Theme.background.ignoresSafeArea())
            .navigationTitle("Gallery")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(session.isSelecting ? "Done" : "Select") {
                        session.isSelecting.toggle()
                        if !session.isSelecting {
                            session.selectedHandles.removeAll()
                        }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if session.isSelecting {
                        Button("Download") { session.enqueueSelected() }
                            .disabled(session.selectedHandles.isEmpty)
                    } else {
                        Button("Refresh") {
                            Task { await session.refreshGallery() }
                        }
                    }
                }
            }
            .sheet(item: $previewObject) { object in
                PreviewView(object: object)
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private var filtered: [CameraObject] {
        session.objects.filter { session.galleryFilter.matches($0) || session.galleryFilter == .all }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(AutoPullFilter.allCases) { filter in
                    Button(action: { session.galleryFilter = filter }) {
                        Text(filter.title)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(session.galleryFilter == filter ? R50Theme.accent : R50Theme.chip)
                            .foregroundColor(.white)
                            .clipShape(Capsule())
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 36))
                .foregroundColor(R50Theme.textSecondary)
            Text(session.isConnected ? "No files match this filter" : "Connect to the R50 to browse the card")
                .font(.subheadline)
                .foregroundColor(R50Theme.textSecondary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func toggle(_ handle: UInt32) {
        if session.selectedHandles.contains(handle) {
            session.selectedHandles.remove(handle)
        } else {
            session.selectedHandles.insert(handle)
        }
    }
}

struct GalleryCell: View {
    @EnvironmentObject private var session: SessionController
    let object: CameraObject
    let selected: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            thumbnail
            HStack(spacing: 4) {
                FormatBadge(text: object.kind.badge)
                if object.isFourK {
                    FormatBadge(text: "4K", tint: Color.blue)
                }
            }
            .padding(6)
            VStack {
                Spacer()
                HStack {
                    if object.rating > 0 {
                        Text(String(repeating: "★", count: min(object.rating, 5)))
                            .font(.system(size: 9))
                            .foregroundColor(.yellow)
                    }
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(R50Theme.accent)
                    }
                }
                .padding(6)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipped()
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let data = session.thumbnailData(for: object), let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            Rectangle()
                .fill(R50Theme.card)
                .overlay(
                    Image(systemName: object.kind.isVideo ? "video.fill" : "photo")
                        .foregroundColor(R50Theme.textSecondary)
                )
        }
    }
}
