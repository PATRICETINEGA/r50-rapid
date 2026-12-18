import SwiftUI
import UIKit

enum R50Theme {
    static let background = Color.black
    static let card = Color(red: 14 / 255, green: 16 / 255, blue: 21 / 255)
    static let control = Color(red: 23 / 255, green: 26 / 255, blue: 34 / 255)
    static let cardStroke = Color.white.opacity(0.08)
    static let accent = Color(red: 229 / 255, green: 37 / 255, blue: 42 / 255)
    static let accentSoft = Color(red: 229 / 255, green: 37 / 255, blue: 42 / 255).opacity(0.18)
    static let good = Color(red: 34 / 255, green: 197 / 255, blue: 94 / 255)
    static let warn = Color(red: 245 / 255, green: 158 / 255, blue: 11 / 255)
    static let textSecondary = Color.white.opacity(0.62)
    static let chip = Color.white.opacity(0.08)

    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.82)
}

enum R50Haptics {
    static func connect() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func toggle() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    static func saved() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func batch() {
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
    }

    static func warning() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }
}

struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .background(R50Theme.card)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(R50Theme.cardStroke, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

extension View {
    func r50Card() -> some View {
        modifier(CardBackground())
    }
}

struct FormatBadge: View {
    let text: String
    var tint: Color = R50Theme.accent

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(tint.opacity(0.92))
            .foregroundColor(.white)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

struct PillFilter: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(selected ? R50Theme.accent : R50Theme.control)
                .foregroundColor(.white)
                .overlay(
                    Capsule().stroke(R50Theme.cardStroke, lineWidth: selected ? 0 : 1)
                )
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct ConnectionPulseRing: View {
    let color: Color
    let active: Bool
    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(color.opacity(active ? 0.35 : 0.12), lineWidth: 2)
                .frame(width: 18, height: 18)
                .scaleEffect(pulse && active ? 1.55 : 1)
                .opacity(pulse && active ? 0 : 1)
            Circle()
                .fill(color)
                .frame(width: 9, height: 9)
        }
        .onAppear {
            guard active else { return }
            withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) {
                pulse = true
            }
        }
        .onChange(of: active) { isActive in
            pulse = false
            if isActive {
                withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) {
                    pulse = true
                }
            }
        }
    }
}

struct ThroughputSparkline: View {
    let samples: [Double]

    var body: some View {
        Canvas { context, size in
            guard samples.count > 1 else { return }
            let peak = max(samples.max() ?? 1, 0.4)
            var path = Path()
            for (index, sample) in samples.enumerated() {
                let x = size.width * CGFloat(index) / CGFloat(samples.count - 1)
                let y = size.height - (CGFloat(sample / peak) * size.height)
                if index == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
            context.stroke(path, with: .color(R50Theme.accent), lineWidth: 1.8)
        }
        .frame(height: 36)
    }
}

struct ToastBanner: View {
    let text: String
    var tint: Color = R50Theme.good

    var body: some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(tint.opacity(0.92))
            .clipShape(Capsule())
            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
    }
}

struct MonoMetric: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption.weight(.bold))
                .foregroundColor(R50Theme.textSecondary)
            Text(value)
                .font(.system(size: 26, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
        }
    }
}
