import SwiftUI

@main
struct KVFTVApp: App {
    init() {
        // The default shared cache is far too small to hold a gridful of artwork.
        URLCache.shared = URLCache(memoryCapacity: 32 << 20, diskCapacity: 256 << 20)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

struct RootView: View {
    @State private var router = Router.shared
    @State private var order = TabOrder.shared
    /// Whether focus is on the page rather than in the tab bar.
    @FocusState private var inPage: Bool

    var body: some View {
        TabView(selection: $router.tab) {
            ForEach(order.tabs, id: \.self) { tab in
                page(tab)
                    .focused($inPage)
                    .tabItem { Text(tab.title) }
                    .tag(tab)
            }
            SearchView()
                .focused($inPage)
                .tabItem { Label("Leita", systemImage: "magnifyingglass") }
                .tag(AppTab.search)
            SettingsView()
                .focused($inPage)
                .tabItem { Label("Stillingar", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        // From the page, Back goes up to the tab bar as usual.
        .onExitCommand(perform: inPage ? nil : router.backToStart)
        .fullScreenCover(item: $router.playing) { playable in
            // Keyed, so opening something else from the Top Shelf replaces the player.
            PlayerScreen(playable: playable).id(playable.id)
        }
        .onOpenURL { router.open($0) }
    }

    @ViewBuilder
    private func page(_ tab: AppTab) -> some View {
        switch tab {
        case .vit: VitBrowseView()
        case .shows: BrowseView()
        case .live: LiveBrowseView()
        case .search, .settings: EmptyView()
        }
    }
}

/// Loading / error state for the kvf.fo-backed screens.
enum Loadable<Value> {
    case loading
    case failed(String)
    case loaded(Value)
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
