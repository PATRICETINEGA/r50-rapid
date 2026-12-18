import SwiftUI
import R50Core

struct LiveView: View {
    @EnvironmentObject private var session: SessionController
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 14) {
                    connectionCard
                    autoPullCard
                    meterCard
                    queueCard
                }
                .padding(16)
            }
            .background(R50Theme.background.ignoresSafeArea())
            .navigationTitle("R50 Rapid")
            .navigationBarTitleDisplayMode(.inline)
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Circle()
                    .fill(statusColor)
                    .frame(width: 10, height: 10)
                Text(session.cameraName)
                    .font(.headline)
                Spacer()
                Text(session.phase.rawValue.uppercased())
                    .font(.caption.weight(.semibold))
                    .foregroundColor(R50Theme.textSecondary)
            }
            Text(session.statusText)
                .font(.subheadline)
                .foregroundColor(R50Theme.textSecondary)
            if let error = session.lastError {
                Text(error)
                    .font(.footnote)
                    .foregroundColor(R50Theme.warn)
            }
            Toggle(isOn: $settings.demoMode) {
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

                Button(action: {
                    Task { await session.connect() }
                }) {
                    labelButton("Use IP", filled: false)
                }
                .disabled(session.isBusy)

                if session.isConnected || session.phase == .reconnecting {
                    Button(action: {
                        Task { await session.disconnect() }
                    }) {
                        labelButton("Stop", filled: false)
                    }
                }
            }
        }
        .r50Card()
    }

    private var autoPullCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $settings.autoPullEnabled) {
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
                    ForEach(AutoPullFilter.allCases) { filter in
                        Button(action: { settings.autoPullFilter = filter }) {
                            Text(filter.title)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(settings.autoPullFilter == filter ? R50Theme.accent : R50Theme.chip)
                                .foregroundColor(.white)
                                .clipShape(Capsule())
                        }
                    }
                }
            }
        }
        .r50Card()
    }

    private var meterCard: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("LIVE TRANSFER")
                    .font(.caption.weight(.bold))
                    .foregroundColor(R50Theme.textSecondary)
                Text(String(format: "%.1f MB/s", session.liveMBps))
                    .font(.system(size: 28, weight: .bold, design: .rounded))
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text("QUEUE")
                    .font(.caption.weight(.bold))
                    .foregroundColor(R50Theme.textSecondary)
                Text("\(session.transfers.filter { $0.state == .queued || $0.state == .running || $0.state == .paused }.count)")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
            }
        }
        .r50Card()
    }

    private var queueCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Transfer queue")
                .font(.headline)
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
            .background(filled ? R50Theme.accent : R50Theme.chip)
            .foregroundColor(.white)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct TransferRow: View {
    @EnvironmentObject private var session: SessionController
    let item: TransferItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                FormatBadge(text: item.kind.badge)
                Text(item.filename)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text(item.state.rawValue)
                    .font(.caption)
                    .foregroundColor(R50Theme.textSecondary)
            }
            ProgressView(value: item.totalBytes == 0 ? 0 : Double(item.bytesReceived) / Double(item.totalBytes))
                .accentColor(R50Theme.accent)
            HStack {
                Text(byteLabel)
                    .font(.caption)
                    .foregroundColor(R50Theme.textSecondary)
                Spacer()
                if item.bytesPerSecond > 0 {
                    Text(String(format: "%.1f MB/s", item.bytesPerSecond / 1_048_576))
                        .font(.caption)
                        .foregroundColor(R50Theme.textSecondary)
                }
            }
            HStack(spacing: 12) {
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
        .padding(.vertical, 4)
    }

    private var byteLabel: String {
        let received = Double(item.bytesReceived) / 1_048_576
        let total = Double(item.totalBytes) / 1_048_576
        return String(format: "%.1f / %.1f MB", received, total)
    }
}
