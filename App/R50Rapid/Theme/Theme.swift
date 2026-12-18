import SwiftUI

enum R50Theme {
    static let background = Color(red: 0.05, green: 0.05, blue: 0.07)
    static let card = Color(red: 0.11, green: 0.11, blue: 0.14)
    static let cardStroke = Color.white.opacity(0.08)
    static let accent = Color(red: 0.93, green: 0.18, blue: 0.22)
    static let accentSoft = Color(red: 0.93, green: 0.18, blue: 0.22).opacity(0.18)
    static let good = Color(red: 0.30, green: 0.82, blue: 0.48)
    static let warn = Color(red: 0.98, green: 0.72, blue: 0.22)
    static let textSecondary = Color.white.opacity(0.62)
    static let chip = Color.white.opacity(0.08)
}

struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(14)
            .background(R50Theme.card)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(R50Theme.cardStroke, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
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
            .background(tint.opacity(0.9))
            .foregroundColor(.white)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}
