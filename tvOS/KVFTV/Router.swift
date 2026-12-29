import Foundation
import KVFKit
import Observation
import SwiftUI

enum AppTab: String, Codable { case vit, shows, live, search, settings }

/// The order the viewer wants the tabs in. The first one is what the app opens on.
/// Search and settings are not part of it: they always come last.
@Observable
@MainActor
final class TabOrder {
    static let shared = TabOrder()

    private static let key = "kvf.tabOrder"
    private static let standard: [AppTab] = [.vit, .shows, .live]

    private(set) var tabs: [AppTab]

    private init() {
        // Tolerates anything an older or newer version may have saved.
        let saved = (UserDefaults.standard.stringArray(forKey: Self.key) ?? []).compactMap(AppTab.init)
        var tabs: [AppTab] = []
        for tab in saved + Self.standard where Self.standard.contains(tab) && !tabs.contains(tab) {
            tabs.append(tab)
        }
        self.tabs = tabs
    }

    func moveForward(_ tab: AppTab) {
        guard let index = tabs.firstIndex(of: tab), index > 0 else { return }
        tabs.swapAt(index, index - 1)
        UserDefaults.standard.set(tabs.map(\.rawValue), forKey: Self.key)
    }
}

/// What the full-screen player is showing.
enum Playable: Identifiable {
    /// `fromStart` ignores the saved position.
    case watch(WatchItem, fromStart: Bool)
    case live(Channel)

    var id: String {
        switch self {
        case .watch(let item, _): item.id
        case .live(let channel): channel.id
        }
    }
}

/// Navigation lives in one place so the Top Shelf can open anything, whatever the
/// app was showing when it was left.
@Observable
@MainActor
final class Router {
    static let shared = Router()

    var tab: AppTab = TabOrder.shared.tabs[0]
    var vitPath: [VitShow] = []
    var showPath: [Show] = []
    var livePath: [Kind] = []
    var playing: Playable?

    /// What Back does once there is nothing further back on the page: return to the
    /// start page, and only from there, where this is nil, leave the app.
    var backToStart: (() -> Void)? {
        let start = TabOrder.shared.tabs[0]
        return tab == start ? nil : { self.tab = start }
    }

    func open(_ url: URL) {
        guard let link = TopShelfLink(url: url) else { return }
        switch link {
        case .play(let id):
            guard let item = WatchProgress.shared.item(id: id) ?? NewEpisodes.shared.item(id: id) else { return }
            playing = .watch(item, fromStart: false)
        case .show(let id):
            playing = nil
            if let show = Favorites.shared.vitShows.first(where: { $0.id == id }) {
                tab = .vit
                vitPath = [show]
            } else if let show = Favorites.shared.shows.first(where: { $0.id == id }) {
                tab = .shows
                showPath = [show]
            }
        }
    }
}
