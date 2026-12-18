import SwiftUI
import UIKit
import R50Core

struct LiveView: View {
    @EnvironmentObject private var session: SessionController
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        NavigationView {
            ZStack(alignment: .top) {
                ScrollView {
                    VStack(spacing: 14) {
                        connectionCard
                        if session.photosState.needsSettings {
                            photosDeniedCard
                        }
                        autoPullCard
                        if !session.justArrived.isEmpty {
                            arrivedCard
                        }
                        queueCard
                    }
                    .padding(16)
                    .padding(.bottom, 24)
                }
                if let toast = session.toast {
                    ToastBanner(text: toast)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(R50Theme.spring, value: session.toast)
            .background(R50Theme.background.ignoresSafeArea())
            .navigationTitle("R50 Rapid")
            .navigationBarTitleDisplayMode(.inline)
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ConnectionPulseRing(color: statusColor, active: session.phase == .connected || session.phase == .connecting)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.cameraName)
                        .font(.headline)
                    Text(session.phase.rawValue.uppercased())
                        .font(.caption.weight(.semibold))
                        .foregroundColor(R50Theme.textSecondary)
                }
                Spacer()
                if session.wifiBound {
                    Text("CELL BYPASS")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(R50Theme.good.opacity(0.18))
                        .foregroundColor(R50Theme.good)
                        .clipShape(Capsule())
                }
            }
            Text(session.statusText)
                .font(.subheadline)
                .foregroundColor(R50Theme.textSecondary)
            if let ip = session.discoveredIP ?? Optional(settings.cameraIP) {
                Text(ip)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundColor(.white.opacity(0.8))
            }
            if let error = session.lastError {
                Text(error)
                    .font(.footnote)
                    .foregroundColor(R50Theme.warn)
            }
            HStack {
                MonoMetric(label: "MB/S", value: String(format: "%4.1f", session.liveMBps))
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text("THROUGHPUT")
                        .font(.caption.weight(.bold))
                        .foregroundColor(R50Theme.textSecondary)
                    ThroughputSparkline(samples: session.throughputSamples)
                        .frame(width: 140)
                }
            }
            Toggle(isOn: Binding(
                get: { settings.demoMode },
                set: { newValue in
                    settings.demoMode = newValue
                    R50Haptics.toggle()
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Demo R50")
                        .font(.subheadline.weight(.semibold))
                    Text("Try the full workflow without the physical camera")
                        .font(.caption)
                        .foregroundColor(R50Theme.textSecondary)
                }
            }
            .toggleStyle(SwitchToggleStyle(tint: R50Theme.accent))
            .disabled(session.isConnected || session.isBusy)

            HStack(spacing: 10) {
                Button(action: {
                    Task { await session.discoverAndConnect() }
                }) {
                    labelButton(session.isConnected ? "Reconnect" : "Connect", filled: true)
                }
                .disabled(session.isBusy)

                if session.isConnected || session.phase == .reconnecting {
                    Button(action: {
                        Task { await session.disconnect() }
                    }) {
                        labelButton("Disconnect", filled: false)
                    }
                } else {
                    Button(action: {
                        Task { await session.connect() }
                    }) {
                        labelButton("Use IP", filled: false)
                    }
                    .disabled(session.isBusy)
                }
            }
        }
        .r50Card()
    }

    private var photosDeniedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Photos access is off")
                .font(.headline)
            Text("R50 Rapid needs permission to save original JPEG, CR3, and MP4 files into the \(settings.albumName) album.")
                .font(.subheadline)
                .foregroundColor(R50Theme.textSecondary)
            Button(action: PhotosSaver.openSettings) {
                Text("Open Settings")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(R50Theme.accent)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .r50Card()
    }

    private var autoPullCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(
                get: { settings.autoPullEnabled },
                set: { newValue in
                    settings.autoPullEnabled = newValue
                    R50Haptics.toggle()
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Real-Time Auto-Pull")
                        .font(.headline)
                    Text("New shots jump the queue and land in Photos")
                        .font(.caption)
                        .foregroundColor(R50Theme.textSecondary)
                }
            }
            .toggleStyle(SwitchToggleStyle(tint: R50Theme.accent))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(liveFilters) { filter in
                        PillFilter(title: filter.title, selected: settings.autoPullFilter == filter) {
                            settings.autoPullFilter = filter
                        }
                    }
                }
            }
            HStack {
                Text("Downloaded")
                    .font(.caption.weight(.bold))
                    .foregroundColor(R50Theme.textSecondary)
                Spacer()
                Text("\(session.downloadedCount)")
                    .font(.system(.title3, design: .monospaced).weight(.bold))
            }
        }
        .r50Card()
    }

    private var arrivedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Just Arrived")
                .font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(session.justArrived) { object in
                        VStack(alignment: .leading, spacing: 6) {
                            thumbnail(object)
                                .frame(width: 92, height: 92)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            Text(object.filename)
                                .font(.caption2)
                                .lineLimit(1)
                                .frame(width: 92, alignment: .leading)
                        }
                    }
                }
            }
        }
        .r50Card()
    }

    private var queueCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Transfer queue")
                    .font(.headline)
                Spacer()
                Button("Open Photos") {
                    if let url = URL(string: "photos-redirect://") {
                        UIApplication.shared.open(url)
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundColor(R50Theme.accent)
            }
            if session.transfers.isEmpty {
                Text("Shots you capture, or files you pick in Gallery, show up here.")
                    .font(.subheadline)
                    .foregroundColor(R50Theme.textSecondary)
            } else {
                ForEach(session.transfers.prefix(12)) { item in
                    TransferRow(item: item)
                }
            }
        }
        .r50Card()
    }

    private var liveFilters: [AutoPullFilter] {
        [.all, .photosOnly, .videosOnly, .rawOnly, .ratedOnly]
    }

    private var statusColor: Color {
        switch session.phase {
        case .connected: return R50Theme.good
        case .connecting, .discovering, .reconnecting, .pairing: return R50Theme.warn
        case .failed: return R50Theme.accent
        case .idle: return Color.white.opacity(0.3)
        }
    }

    private func labelButton(_ title: String, filled: Bool) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(filled ? R50Theme.accent : R50Theme.control)
            .foregroundColor(.white)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private func thumbnail(_ object: CameraObject) -> some View {
        if let image = session.thumbnailImage(for: object) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            R50Theme.control
                .overlay(Image(systemName: object.kind.isVideo ? "video.fill" : "photo").foregroundColor(R50Theme.textSecondary))
        }
    }
}

struct TransferRow: View {
    @EnvironmentObject private var session: SessionController
    let item: TransferItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ProgressRing(fraction: fraction)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        FormatBadge(text: item.kind.badge)
                        Text(item.filename)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }
                    Text(byteLabel)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(R50Theme.textSecondary)
                }
                Spacer()
                Text(item.state.rawValue)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(stateColor)
            }
            ProgressView(value: fraction)
                .tint(R50Theme.accent)
            HStack {
                if item.bytesPerSecond > 0 {
                    Text(String(format: "%.1f MB/s", item.bytesPerSecond / 1_048_576))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(R50Theme.textSecondary)
                }
                Spacer()
                if let eta = item.etaSeconds, item.state == .running {
                    Text(etaLabel(eta))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(R50Theme.textSecondary)
                }
            }
            HStack(spacing: 14) {
                if item.state == .running {
                    Button("Pause") { session.pauseActive() }
                }
                if item.state == .paused {
                    Button("Resume") { session.resumeActive() }
                }
                if item.state == .queued || item.state == .running || item.state == .paused {
                    Button("Cancel") { session.cancel(handle: item.handle) }
                }
                if item.state == .failed || item.state == .cancelled {
                    Button("Retry") { session.retry(handle: item.handle) }
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundColor(R50Theme.accent)
            if let error = item.errorMessage {
                Text(error)
                    .font(.caption2)
                    .foregroundColor(R50Theme.warn)
            }
        }
        .padding(.vertical, 6)
    }

    private var fraction: Double {
        guard item.totalBytes > 0 else { return item.state == .completed ? 1 : 0 }
        return min(1, Double(item.bytesReceived) / Double(item.totalBytes))
    }

    private var stateColor: Color {
        switch item.state {
        case .completed: return R50Theme.good
        case .failed: return R50Theme.accent
        case .paused, .queued: return R50Theme.warn
        default: return R50Theme.textSecondary
        }
    }

    private var byteLabel: String {
        let received = Double(item.bytesReceived) / 1_048_576
        let total = Double(item.totalBytes) / 1_048_576
        return String(format: "%.1f / %.1f MB", received, total)
    }

    private func etaLabel(_ seconds: Double) -> String {
        let value = max(0, Int(seconds.rounded()))
        return String(format: "ETA %d:%02d", value / 60, value % 60)
    }
}

struct ProgressRing: View {
    let fraction: Double

    var body: some View {
        ZStack {
            Circle()
                .stroke(R50Theme.control, lineWidth: 3)
            Circle()
                .trim(from: 0, to: CGFloat(min(1, max(0, fraction))))
                .stroke(R50Theme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 28, height: 28)
    }
}
