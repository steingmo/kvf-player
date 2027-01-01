import Foundation
import KVFKit
import Observation
import SwiftUI
import TVServices

enum AppTab: String, Codable { case home, vit, shows, radio, live, liveRadio, favorites, search, settings, lock }

/// The order the viewer wants the tabs in. The first one is what the app opens on.
/// Search and settings are not part of it: they have fixed places. Each look has its
/// own order, since they do not have the same pages.
@Observable
@MainActor
final class TabOrder {
    static let shared = TabOrder()

    private var orders: [Look: [AppTab]]

    var tabs: [AppTab] { orders[LookSetting.shared.look] ?? LookSetting.shared.look.pages }

    private init() {
        orders = Dictionary(uniqueKeysWithValues: Look.allCases.map { ($0, Self.saved(for: $0)) })
    }

    private static func key(for look: Look) -> String {
        // The first look had this key to itself.
        look == .classic ? "kvf.tabOrder" : "kvf.tabOrder.\(look.rawValue)"
    }

    /// Tolerates anything an older or newer version may have saved.
    private static func saved(for look: Look) -> [AppTab] {
        var saved = (UserDefaults.standard.stringArray(forKey: key(for: look)) ?? []).compactMap(AppTab.init)
        // Live radio used to be on the live television page: an order from then gets
        // it next to that page rather than last.
        if let live = saved.firstIndex(of: .live), !saved.contains(.liveRadio) {
            saved.insert(.liveRadio, at: live + 1)
        }
        var tabs: [AppTab] = []
        for tab in saved + look.pages where look.pages.contains(tab) && !tabs.contains(tab) {
            tabs.append(tab)
        }
        return tabs
    }

    func moveForward(_ tab: AppTab) {
        let look = LookSetting.shared.look
        var tabs = tabs
        guard let index = tabs.firstIndex(of: tab), index > 0 else { return }
        tabs.swapAt(index, index - 1)
        orders[look] = tabs
        UserDefaults.standard.set(tabs.map(\.rawValue), forKey: Self.key(for: look))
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

    var tab: AppTab = Router.startPage
    /// Both kinds of programme.
    var homePath = NavigationPath()
    var favoritesPath = NavigationPath()
    var vitPath: [VitShow] = []
    var showPath: [Show] = []
    var radioPath: [Show] = []
    /// The schedule, and the programmes it leads to.
    var livePath = NavigationPath()
    var liveRadioPath = NavigationPath()
    var playing: Playable?

    /// What Back does once there is nothing further back on the page: return to the
    /// start page, and only from there, where this is nil, leave the app.
    var backToStart: (() -> Void)? {
        let start = Self.startPage
        return tab == start ? nil : { self.tab = start }
    }

    private static var startPage: AppTab { ChildMode.shared.isOn ? .vit : TabOrder.shared.tabs[0] }

    func enterChildMode() {
        ChildMode.shared.change { $0.turnOn() }
        modeChanged()
    }

    func leaveChildMode() {
        ChildMode.shared.change { $0.turnOff() }
        modeChanged()
    }

    private func modeChanged() {
        homePath = NavigationPath()
        favoritesPath = NavigationPath()
        livePath = NavigationPath()
        liveRadioPath = NavigationPath()
        (vitPath, showPath, radioPath) = ([], [], [])
        tab = Self.startPage
        TVTopShelfContentProvider.topShelfContentDidChange()
    }

    func open(_ show: Show) {
        guard !ChildMode.shared.isOn else { return }
        switch show.kind {
        case .tv: (tab, showPath) = (.shows, [show])
        case .radio: (tab, radioPath) = (.radio, [show])
        }
    }

    func open(_ show: VitShow) {
        tab = .vit
        vitPath = [show]
    }

    func open(_ url: URL) {
        guard let link = TopShelfLink(url: url) else { return }
        switch link {
        case .play(let id):
            guard let item = WatchProgress.shared.item(id: id) ?? NewEpisodes.shared.item(id: id),
                  // The Top Shelf may be showing what was there before.
                  item.isVit || !ChildMode.shared.isOn else { return }
            playing = .watch(item, fromStart: false)
        case .show(let id):
            playing = nil
            if let show = Favorites.shared.vitShows.first(where: { $0.id == id }) {
                tab = .vit
                vitPath = [show]
            } else if let show = Favorites.shared.shows.first(where: { $0.id == id }) {
                open(show)
            }
        }
    }
}
