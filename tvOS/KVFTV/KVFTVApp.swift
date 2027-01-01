import KVFKit
import SwiftUI

@main
struct KVFTVApp: App {
    init() {
        // The default shared cache is far too small to hold a gridful of artwork.
        URLCache.shared = URLCache(memoryCapacity: 32 << 20, diskCapacity: 256 << 20)
        // ListAge sees to it that they are renewed.
        KVFService.keepsLists = true
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

struct RootView: View {
    @State private var router = Router.shared
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let look = LookSetting.shared.look

        Pages(look: look)
            // Built anew, rather than one look's pages turning into the other's.
            .id("\(look) \(ChildMode.shared.isOn)")
            .fullScreenCover(item: $router.playing) { playable in
                // Keyed, so opening something else from the Top Shelf replaces the player.
                PlayerScreen(playable: playable).id(playable.id)
            }
            .onOpenURL { router.open($0) }
            .onChange(of: phase) { if phase == .active { Task { await ListAge.shared.check() } } }
    }
}

private struct Pages: View {
    let look: Look

    @State private var router = Router.shared
    @State private var order = TabOrder.shared
    /// Counts returns to the start page, see below.
    @State private var returns = 0
    /// Whether focus is on the page rather than in the tab bar.
    @FocusState private var inPage: Bool

    var body: some View {
        TabView(selection: $router.tab) {
            ForEach(tabs, id: \.self) { tab in
                page(tab)
                    .focused($inPage)
                    .tabItem { label(tab) }
                    .tag(tab)
            }
        }
        .modifier(MenuStyle(look: look))
        // The side menu keeps its highlight where it was when the page is changed for
        // it. Built anew, it opens on the page that is showing.
        .id(returns)
        // Ready before the viewer gets to them.
        .task(id: ListAge.shared.turn) {
            // The page that is opening goes first.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await OnAir.shared.refresh()
            guard look == .simple else { return }
            let rows: [FeaturedShows.Row] = ChildMode.shared.isOn ? [.vit] : [.vit, .shows, .radio]
            for row in rows where !Task.isCancelled { await FeaturedShows.shared.load(row) }
        }
        // From the page, Back goes up to the tab bar as usual.
        .onExitCommand(perform: inPage ? nil : back)
    }

    private var back: (() -> Void)? {
        guard let toStart = router.backToStart else { return nil }
        return {
            toStart()
            if look == .simple { returns += 1 }
        }
    }

    private var tabs: [AppTab] {
        if ChildMode.shared.isOn { return look == .classic ? [.vit, .search, .lock] : [.search, .vit, .lock] }
        return switch look {
        case .classic: order.tabs + [.search, .settings]
        case .simple: [.search] + order.tabs + [.settings]
        }
    }

    /// The size the bar gives its own symbols, but in one tone: in its usual two, the
    /// television is white on white in focus.
    private static let plainSymbol = UIImage.SymbolConfiguration(pointSize: 26, weight: .semibold)
        .applying(UIImage.SymbolConfiguration.preferringMonochrome())

    @ViewBuilder
    private func label(_ tab: AppTab) -> some View {
        if look == .classic, tab == .live || tab == .liveRadio {
            // The full names push Stillingar off the end of the bar.
            Label {
                Text(tab == .live ? "Sjónvarp" : "Útvarp")
            } icon: {
                Image(uiImage: UIImage(systemName: tab.symbol, withConfiguration: Self.plainSymbol)!)
            }
        } else if look == .classic, order.tabs.contains(tab) {
            Text(tab.title)
        } else {
            Label(tab.title, systemImage: tab.symbol)
        }
    }

    @ViewBuilder
    private func page(_ tab: AppTab) -> some View {
        switch (tab, look) {
        case (.search, _): SearchView()
        case (.settings, _): SettingsView()
        case (.lock, _): LockedView()
        case (.vit, .classic): VitBrowseView()
        case (.live, .classic): LiveBrowseView(kind: .tv)
        case (.liveRadio, .classic): LiveBrowseView(kind: .radio)
        case (.vit, .simple): SimpleVitView()
        case (.live, .simple): SimpleLiveView(kind: .tv)
        case (.liveRadio, .simple): SimpleLiveView(kind: .radio)
        case (.shows, _): ShowsBrowseView(kind: .tv)
        case (.radio, _): ShowsBrowseView(kind: .radio)
        case (.home, _): SimpleHomeView()
        case (.favorites, _): SimpleFavoritesView()
        }
    }
}

/// The side menu came with tvOS 18. Before that the simple look has its tabs along the top.
private struct MenuStyle: ViewModifier {
    let look: Look

    func body(content: Content) -> some View {
        if #available(tvOS 18, *), look == .simple {
            content.tabViewStyle(.sidebarAdaptable)
        } else {
            content
        }
    }
}

/// Loading / error state for the kvf.fo-backed screens.
enum Loadable<Value> {
    case loading
    case failed(String)
    case loaded(Value)

    var isLoaded: Bool { if case .loaded = self { true } else { false } }
}

struct LoadingState: View {
    let message: String?
    let retry: () async -> Void

    var body: some View {
        if let message {
            VStack(spacing: 24) {
                Text("Kundi ikki lesa frá kvf.fo").font(.title2)
                Text(message).font(.callout).foregroundStyle(.secondary)
                Button("Royn aftur") { Task { await retry() } }
            }
        } else {
            ProgressView()
        }
    }
}
