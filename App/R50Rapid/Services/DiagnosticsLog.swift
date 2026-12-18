import Foundation
import Combine
import UIKit

@MainActor
final class DiagnosticsLog: ObservableObject {
    @Published private(set) var lines: [String] = []
    private let limit = 400
    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    func record(_ message: String) {
        let line = "[\(formatter.string(from: Date()))] \(message)"
        lines.append(line)
        if lines.count > limit {
            lines.removeFirst(lines.count - limit)
        }
    }

    var text: String {
        lines.joined(separator: "\n")
    }

    func copyToPasteboard() {
        UIPasteboard.general.string = text
    }

    func clear() {
        lines.removeAll()
    }
}
