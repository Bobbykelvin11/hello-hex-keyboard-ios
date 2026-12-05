import SwiftUI

enum Brand {
    static let accent = Color(red: 0.200, green: 0.400, blue: 1.000)   // #3366FF
    static let accentSoft = Color(red: 0.200, green: 0.400, blue: 1.000).opacity(0.12)
    static let teal = Color(red: 0.13, green: 0.72, blue: 0.95)
    static let violet = Color(red: 0.545, green: 0.361, blue: 0.965)  // #8B5CF6
    static let ink = Color(red: 0.07, green: 0.08, blue: 0.10)
    static let canvas = Color(red: 0.965, green: 0.969, blue: 0.980)
    /// Hello-style soft wash behind screens.
    static let wash = LinearGradient(colors: [Color(red: 0.90, green: 0.95, blue: 1.0), Color(red: 0.95, green: 0.97, blue: 0.99), .white], startPoint: .top, endPoint: .bottom)
    static let orb = LinearGradient(colors: [Color(red: 0.25, green: 0.55, blue: 1.0), Color(red: 0.55, green: 0.36, blue: 0.97)], startPoint: .topLeading, endPoint: .bottomTrailing)
}

extension WritingIssue.Kind {
    var color: Color {
        switch self {
        case .spelling: return Color(red: 0.93, green: 0.27, blue: 0.33)
        case .grammar: return Color(red: 0.98, green: 0.58, blue: 0.13)
        case .punctuation: return Color(red: 0.20, green: 0.55, blue: 0.98)
        case .clarity: return Color(red: 0.62, green: 0.40, blue: 0.95)
        }
    }
}
