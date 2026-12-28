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

    var body: some View {
        TabView(selection: $router.tab) {
            ForEach(order.tabs, id: \.self) { tab in
                page(tab)
                    .tabItem { Text(tab.title) }
                    .tag(tab)
            }
            SearchView()
                .tabItem { Label("Leita", systemImage: "magnifyingglass") }
                .tag(AppTab.search)
            SettingsView()
                .tabItem { Label("Stillingar", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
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
