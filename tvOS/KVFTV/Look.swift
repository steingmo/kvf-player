import Observation
import SwiftUI

/// The designs the viewer can choose between in Stillingar. To add one: add a case,
/// and the compiler points out what it has to say about itself.
enum Look: String, CaseIterable, Identifiable {
    /// Tabs along the top, and a hero beside its text.
    case classic
    /// A menu in the side, full-screen pictures and few words.
    case simple

    var id: Self { self }

    var title: String {
        switch self {
        case .classic: "Vanlig"
        case .simple: "Einføld"
        }
    }

    var summary: String {
        switch self {
        case .classic: "Fliparnir eru ovast, og hvør síða er fyri seg."
        case .simple: "Menu til vinstru, stórar myndir og ein felags forsíða."
        }
    }

    /// The pages in their standard order, without search and settings.
    var pages: [AppTab] {
        switch self {
        case .classic: [.vit, .shows, .radio, .live, .liveRadio]
        case .simple: [.home, .vit, .shows, .radio, .live, .liveRadio, .favorites]
        }
    }

    var background: Color {
        switch self {
        case .classic: Color(red: 0.043, green: 0.059, blue: 0.09)
        case .simple: .black
        }
    }
}

@Observable
@MainActor
final class LookSetting {
    static let shared = LookSetting()

    private static let key = "kvf.look"

    var look: Look {
        didSet { UserDefaults.standard.set(look.rawValue, forKey: Self.key) }
    }

    private init() {
        look = UserDefaults.standard.string(forKey: Self.key).flatMap(Look.init) ?? .classic
    }
}

/// Follows the chosen look when read from a view's body.
@MainActor var pageBackground: Color { LookSetting.shared.look.background }
