import KVFKit
import SwiftUI

// MARK: - Sjón and Ljóð

/// All of KVF's television or radio programmes, by topic: there are hundreds of each.
struct ShowsBrowseView: View {
    let kind: Kind

    @State private var state: Loadable<Lists> = .loading
    @State private var featured: [Featured] = []
    @State private var age = ListAge.shared
    /// The turn of the lists that the page shows.
    @State private var shown = 0
    @State private var router = Router.shared
    @State private var new = NewEpisodes.shared

    private struct Lists {
        let shows: [Show]
        let topics: [ShowSection]
    }

    var body: some View {
        NavigationStack(path: kind == .tv ? $router.showPath : $router.radioPath) {
            switch LookSetting.shared.look {
            case .classic: classic
            case .simple:
                SimplePage(state: state, featured: featured, retry: load) { rows($0, wide: 460) }
            }
        }
        .task(id: age.turn) { await load() }
    }

    private var classic: some View {
        Group {
            switch state {
            case .loading:
                LoadingState(message: nil) {}
            case .failed(let message):
                LoadingState(message: message) { await load() }
            case .loaded(let lists):
                ScrollView {
                    // Lazy, since every card asks for its own picture.
                    LazyVStack(alignment: .leading, spacing: 40) { rows(lists, wide: 400) }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 40)
                }
                .scrollClipDisabled()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(pageBackground.ignoresSafeArea())
        .navigationDestination(for: Show.self) { ShowView(show: $0) }
    }

    @ViewBuilder
    private func rows(_ lists: Lists, wide: CGFloat) -> some View {
        let favorites = Favorites.shared.shows.filter { $0.kind == kind }
        let started = WatchProgress.shared.history.continueWatching.filter { kind == .tv ? $0.isTV : $0.isRadio }
        let episodes = kind == .tv ? new.episodes.filter(\.item.isTV) : new.radioEpisodes

        ContinueShelf(items: started, width: wide)
        NewShelf(episodes: episodes)
        if !favorites.isEmpty {
            Shelf(title: "Yndis", items: favorites) { ShowCardLink(show: $0) }
        }
        ForEach(lists.topics) { topic in
            Shelf(title: topic.title, items: topic.shows) { ShowCardLink(show: $0) }
        }
        SectionTitle("Allar sendingar")
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 40), count: 4), spacing: 40) {
            ForEach(lists.shows) { ShowCardLink(show: $0) }
        }
        .focusSection()
    }

    private static func refreshNew(_ kind: Kind) async {
        switch kind {
        case .tv: await NewEpisodes.shared.refresh()
        case .radio: await NewEpisodes.shared.refreshRadio()
        }
    }

    private func load() async {
        let turn = age.turn
        if state.isLoaded, shown == turn { return await Self.refreshNew(kind) }
        if !state.isLoaded { state = .loading }
        do {
            let shows = try await KVFService.shared.catalogue().filter { $0.kind == kind }
            // The full list is enough to go on without them.
            let topics = (try? await KVFService.shared.topics(kind: kind)) ?? []
            // Before anything is shown, so the rows do not push the page down under the viewer.
            let kind = kind
            if LookSetting.shared.look == .simple {
                await wait(atMost: 6) {
                    switch kind {
                    case .tv: await FeaturedShows.shared.loadShows()
                    case .radio: await FeaturedShows.shared.loadRadio()
                    }
                }
                featured = kind == .tv ? FeaturedShows.shared.shows : FeaturedShows.shared.radio
            } else {
                await wait(atMost: 4) { await Self.refreshNew(kind) }
            }
            state = .loaded(Lists(shows: shows, topics: topics))
            shown = turn
        } catch {
            if !state.isLoaded { state = .failed(loadFailureMessage(error)) }
        }
    }
}
