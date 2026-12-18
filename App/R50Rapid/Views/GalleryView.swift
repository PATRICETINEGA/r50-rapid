import SwiftUI
import UIKit
import R50Core

struct GalleryView: View {
    @EnvironmentObject private var session: SessionController
    @State private var lightboxIndex: Int?

    private let columns = [
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4)
    ]

    var body: some View {
        NavigationView {
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    filterBar
                    if session.visibleObjects.isEmpty {
                        emptyState
                    } else {
                        ScrollView {
                            LazyVGrid(columns: columns, spacing: 4) {
                                ForEach(Array(session.visibleObjects.enumerated()), id: \.element.id) { index, object in
                                    GalleryCell(object: object, selected: session.selectedHandles.contains(object.handle), downloaded: session.isDownloaded(object.handle))
                                        .onTapGesture {
                                            if session.isSelecting {
                                                toggle(object.handle)
                                            } else {
                                                lightboxIndex = index
                                            }
                                        }
                                        .onLongPressGesture {
                                            session.isSelecting = true
                                            toggle(object.handle)
                                            R50Haptics.toggle()
                                        }
                                }
                            }
                            .padding(4)
                            .padding(.bottom, session.isSelecting ? 88 : 8)
                        }
                    }
                }
                if session.isSelecting {
                    batchDock
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(R50Theme.spring, value: session.isSelecting)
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
                    Button("Refresh") {
                        Task { await session.refreshGallery() }
                    }
                }
            }
            .fullScreenCover(isPresented: Binding(
                get: { lightboxIndex != nil },
                set: { if !$0 { lightboxIndex = nil } }
            )) {
                if let lightboxIndex {
                    LightboxView(objects: session.visibleObjects, startIndex: lightboxIndex)
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private var filterBar: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach([AutoPullFilter.all, .photosOnly, .videosOnly, .rawOnly, .ratedOnly]) { filter in
                        PillFilter(title: filter.title, selected: session.galleryFilter == filter) {
                            session.galleryFilter = filter
                        }
                    }
                }
                .padding(.horizontal, 12)
            }
            HStack {
                ForEach(GallerySort.allCases) { sort in
                    Button(action: { session.gallerySort = sort }) {
                        Text(sort.title)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(session.gallerySort == sort ? .white : R50Theme.textSecondary)
                    }
                    if sort != .largest { Text("·").foregroundColor(R50Theme.textSecondary) }
                }
                Spacer()
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 8)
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

    private var batchDock: some View {
        HStack {
            Text("\(session.selectedHandles.count) selected")
                .font(.subheadline.weight(.semibold))
            Spacer()
            Button("Download") { session.enqueueSelected() }
                .font(.subheadline.weight(.bold))
                .disabled(session.selectedHandles.isEmpty)
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(session.selectedHandles.isEmpty ? R50Theme.control : R50Theme.accent)
                .clipShape(Capsule())
        }
        .padding(14)
        .background(R50Theme.card)
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(R50Theme.cardStroke, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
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
    let downloaded: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            thumbnail
            HStack(spacing: 4) {
                FormatBadge(text: object.kind.badge)
                if object.isFourK || object.kind.isVideo {
                    FormatBadge(text: object.isFourK ? "4K" : sizeBadge, tint: Color.white.opacity(0.22))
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
                    if downloaded {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(R50Theme.good)
                    }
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

    private var sizeBadge: String {
        String(format: "%.0f MB", Double(object.size) / 1_048_576)
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let image = session.thumbnailImage(for: object) {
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

struct LightboxView: View {
    @EnvironmentObject private var session: SessionController
    @Environment(\.presentationMode) private var presentationMode
    let objects: [CameraObject]
    let startIndex: Int
    @State private var index: Int
    @State private var showMeta = false
    @State private var preview: Data?
    @State private var scale: CGFloat = 1
    @State private var message: String?

    init(objects: [CameraObject], startIndex: Int) {
        self.objects = objects
        self.startIndex = startIndex
        _index = State(initialValue: startIndex)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $index) {
                ForEach(Array(objects.enumerated()), id: \.element.id) { itemIndex, object in
                    zoomableImage(object, isCurrent: itemIndex == index)
                        .tag(itemIndex)
                }
            }
            .tabViewStyle(PageTabViewStyle(indexDisplayMode: .never))
            VStack {
                HStack {
                    Button("Close") { presentationMode.wrappedValue.dismiss() }
                    Spacer()
                    Button(showMeta ? "Hide Info" : "Info") { showMeta.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.white)
                .padding()
                Spacer()
                if showMeta, objects.indices.contains(index) {
                    metadataDrawer(objects[index])
                }
                if let message {
                    ToastBanner(text: message)
                        .padding(.bottom, 8)
                }
                if objects.indices.contains(index) {
                    Button(action: saveCurrent) {
                        Text("Save original")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(R50Theme.accent)
                            .foregroundColor(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 20)
                }
            }
        }
        .onChange(of: index) { _ in
            scale = 1
            preview = nil
            loadCurrent()
        }
        .onAppear(perform: loadCurrent)
    }

    @ViewBuilder
    private func zoomableImage(_ object: CameraObject, isCurrent: Bool) -> some View {
        Group {
            if isCurrent, let preview, let image = UIImage(data: preview) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .gesture(MagnificationGesture().onChanged { scale = min(4, max(1, $0)) })
            } else if let image = session.thumbnailImage(for: object) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func metadataDrawer(_ object: CameraObject) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                FormatBadge(text: object.kind.badge)
                Text(object.filename).font(.headline)
            }
            Text(String(format: "%.1f MB · handle %u", Double(object.size) / 1_048_576, object.handle))
                .font(.system(.footnote, design: .monospaced))
                .foregroundColor(R50Theme.textSecondary)
            if object.pixelWidth > 0 {
                Text("\(object.pixelWidth) × \(object.pixelHeight)")
                    .font(.footnote)
                    .foregroundColor(R50Theme.textSecondary)
            }
            if object.rating > 0 {
                Text(String(repeating: "★", count: object.rating)).foregroundColor(.yellow)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(R50Theme.card.opacity(0.92))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 16)
    }

    private func loadCurrent() {
        guard objects.indices.contains(index) else { return }
        let object = objects[index]
        Task {
            preview = await session.loadPreview(for: object)
        }
    }

    private func saveCurrent() {
        guard objects.indices.contains(index) else { return }
        let object = objects[index]
        session.enqueue(object)
        message = "Queued. The original file lands in Photos with no recompression."
        R50Haptics.saved()
    }
}
