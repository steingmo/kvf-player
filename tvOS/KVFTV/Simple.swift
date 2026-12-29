import KVFKit
import SwiftUI

// MARK: - The simple look

/// A programme good enough to fill the screen, with what is needed to play it.
struct Featured: Identifiable {
    let show: AnyShow
    let image: URL
    let caption: String
    let items: [WatchItem]
    let newest: Date?

    var id: String { show.id }

    @MainActor var next: WatchItem? {
        WatchProgress.shared.history.upNext(showID: show.id, among: items, newest: newest)
    }
}

/// Found once per launch and shared by the pages that open with it.
@MainActor
final class FeaturedShows {
    static let shared = FeaturedShows()

    private(set) var vit: [Featured] = []
    private(set) var shows: [Featured] = []

    private static let count = 4

    func loadVit() async {
        guard vit.isEmpty else { return }
        let details = (try? await KVFService.shared.vitFeatured()) ?? []
        vit = await Self.collect(details) { detail in
            guard let banner = detail.banner, await fillsScreen(banner) else { return nil }
            // Now with every episode, since play may start from the first.
            let whole = (try? await KVFService.shared.vitShow(detail.show)) ?? detail
            return Featured(
                show: .vit(detail.show), image: banner,
                caption: "VIT" + (whole.episodes.count > 1 ? " · \(whole.episodes.count) partar" : ""),
                items: whole.episodes.map { WatchItem(show: detail.show, episode: $0) },
                newest: whole.episodes.first?.date)
        }
    }

    func loadShows() async {
        guard shows.isEmpty else { return }
        await NewEpisodes.shared.refresh()
        let newest = NewEpisodes.shared.episodes.filter { !$0.item.isVit }
        shows = await Self.collect(newest) { new in
            guard case .show(let show, _, _) = new.item.source, let image = new.item.image,
                  await fillsScreen(image),
                  let detail = try? await KVFService.shared.episodes(feedID: show.feedID)
            else { return nil }
            return Featured(
                show: .show(show), image: image, caption: "Nýggjur partur \(formatRecentDate(new.date))",
                items: detail.episodes.map { WatchItem(show: show, episode: $0, image: detail.image) },
                newest: new.date)
        }
    }

    /// The first few that qualify, looked up together but kept in their order.
    private static func collect<Source: Sendable>(
        _ sources: [Source], _ make: @escaping @Sendable (Source) async -> Featured?
    ) async -> [Featured] {
        await withTaskGroup(of: (Int, Featured?).self) { group in
            for (index, source) in sources.prefix(8).enumerated() {
                group.addTask {
                    let featured = await make(source)
                    if let featured { _ = await ImageLoader.shared.hasTitle(featured.image) }
                    return (index, featured)
                }
            }
            var clean: [Int: Featured] = [:]
            var titled: [Int: Featured] = [:]
            for await (index, featured) in group {
                guard let featured else { continue }
                // Looked up already, so this only fetches the answer.
                if await ImageLoader.shared.hasTitle(featured.image) {
                    titled[index] = featured
                } else {
                    clean[index] = featured
                }
            }
            // Pictures that can fill the screen go first.
            let ordered = [clean, titled].flatMap { $0.sorted { $0.key < $1.key }.map(\.value) }
            return Array(ordered.prefix(count))
        }
    }
}

private func fillsScreen(_ url: URL) async -> Bool {
    guard let size = await ImageLoader.shared.image(for: url)?.size else { return false }
    return size.width >= HeroBackdrop.sharpWidth && size.width > size.height
}

// MARK: Pages

/// Everything in one place: what is half-seen, what is new, and the way into the rest.
struct SimpleHomeView: View {
    @State private var state: Loadable<(vit: [VitShow], shows: [Show])> = .loading
    @State private var featured: [Featured] = []
    @State private var router = Router.shared
    @State private var favorites = Favorites.shared
    @State private var progress = WatchProgress.shared
    @State private var new = NewEpisodes.shared

    var body: some View {
        NavigationStack(path: $router.homePath) {
            SimplePage(state: state, featured: featured, retry: load) { all in
                ContinueShelf(items: progress.history.continueWatching, width: 460)
                NewShelf(episodes: new.episodes)
                if !favorites.isEmpty {
                    Shelf(title: "Yndis", items: favorites.all) { AnyShowLink(show: $0) }
                }
                if !all.vit.isEmpty {
                    Shelf(title: "VIT", items: all.vit, width: 260) { PosterLink(show: $0) }
                }
                if !all.shows.isEmpty {
                    Shelf(title: "Sendingar", items: all.shows) { ShowCardLink(show: $0) }
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        if case .loaded = state { return await new.refresh() }
        state = .loading
        await wait(atMost: 7) {
            async let vit: Void = FeaturedShows.shared.loadVit()
            async let shows: Void = FeaturedShows.shared.loadShows()
            _ = await (vit, shows)
        }
        async let vitLoad = KVFService.shared.vitShows()
        async let showLoad = KVFService.shared.catalogue()
        // Either half is worth showing without the other.
        var failure: Error?
        var vit: [VitShow] = []
        var shows: [Show] = []
        do { vit = try await vitLoad } catch { failure = error }
        do { shows = try await showLoad.filter { $0.kind == .tv } } catch { failure = error }
        if let failure, vit.isEmpty, shows.isEmpty {
            state = .failed(loadFailureMessage(failure))
            return
        }
        // One from each in turn.
        let (children, others) = (FeaturedShows.shared.vit, FeaturedShows.shared.shows)
        featured = Array((0..<max(children.count, others.count)).flatMap { index in
            [children, others].compactMap { $0.indices.contains(index) ? $0[index] : nil }
        }.prefix(5))
        state = .loaded((vit, shows))
    }
}

struct SimpleVitView: View {
    @State private var state: Loadable<[VitShow]> = .loading
    @State private var featured: [Featured] = []
    @State private var router = Router.shared
    @State private var favorites = Favorites.shared
    @State private var progress = WatchProgress.shared

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 36), count: 6)

    var body: some View {
        NavigationStack(path: $router.vitPath) {
            SimplePage(state: state, featured: featured, retry: load) { shows in
                ContinueShelf(items: progress.history.continueWatching.filter(\.isVit), width: 460)
                if !favorites.vitShows.isEmpty {
                    Shelf(title: "Yndis", items: favorites.vitShows, width: 260) { PosterLink(show: $0) }
                }
                SectionTitle("Allar sendingar")
                LazyVGrid(columns: columns, spacing: 30) {
                    ForEach(shows) { PosterLink(show: $0) }
                }
                .focusSection()
            }
        }
        .task { await load() }
    }

    private func load() async {
        if case .loaded = state { return }
        state = .loading
        do {
            let shows = try await KVFService.shared.vitShows()
            await wait(atMost: 6) { await FeaturedShows.shared.loadVit() }
            featured = FeaturedShows.shared.vit
            state = .loaded(shows)
        } catch {
            state = .failed(loadFailureMessage(error))
        }
    }
}

struct SimpleShowsView: View {
    @State private var state: Loadable<[Show]> = .loading
    @State private var featured: [Featured] = []
    @State private var router = Router.shared
    @State private var favorites = Favorites.shared
    @State private var progress = WatchProgress.shared
    @State private var new = NewEpisodes.shared

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 40), count: 4)

    var body: some View {
        NavigationStack(path: $router.showPath) {
            SimplePage(state: state, featured: featured, retry: load) { shows in
                ContinueShelf(items: progress.history.continueWatching.filter { !$0.isVit }, width: 460)
                NewShelf(episodes: new.episodes.filter { !$0.item.isVit })
                if !favorites.shows.isEmpty {
                    Shelf(title: "Yndis", items: favorites.shows) { ShowCardLink(show: $0) }
                }
                SectionTitle("Allar sendingar")
                LazyVGrid(columns: columns, spacing: 40) {
                    ForEach(shows) { ShowCardLink(show: $0) }
                }
                .focusSection()
            }
        }
        .task { await load() }
    }

    private func load() async {
        if case .loaded = state { return await new.refresh() }
        state = .loading
        do {
            let shows = try await KVFService.shared.catalogue()
            await wait(atMost: 6) { await FeaturedShows.shared.loadShows() }
            featured = FeaturedShows.shared.shows
            state = .loaded(shows.filter { $0.kind == .tv })
        } catch {
            state = .failed(loadFailureMessage(error))
        }
    }
}

struct SimpleFavoritesView: View {
    @State private var router = Router.shared
    @State private var favorites = Favorites.shared

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 40), count: 4)

    var body: some View {
        NavigationStack(path: $router.favoritesPath) {
            if favorites.isEmpty {
                ContentUnavailableView(
                    "Einki í Yndis enn", systemImage: "heart",
                    description: Text("Vel + á eini sending, so kemur hon her."))
                    .focusable()
            } else {
                SimplePage(state: .loaded(favorites.all), featured: [], retry: {}) { shows in
                    SectionTitle("Yndis")
                    LazyVGrid(columns: columns, spacing: 40) {
                        ForEach(shows) { AnyShowLink(show: $0) }
                    }
                    .focusSection()
                }
            }
        }
    }
}

/// A page that opens with full-screen programmes to leaf through, over its rows.
private struct SimplePage<Value, Content: View>: View {
    let state: Loadable<Value>
    let featured: [Featured]
    let retry: () async -> Void
    @ViewBuilder let content: (Value) -> Content

    @State private var index = 0

    var body: some View {
        Group {
            switch state {
            case .loading:
                LoadingState(message: nil) {}
            case .failed(let message):
                LoadingState(message: message, retry: retry)
            case .loaded(let value):
                ScrollView {
                    VStack(alignment: .leading, spacing: 44) {
                        if !featured.isEmpty { Carousel(featured: featured, index: $index) }
                        content(value)
                    }
                    .padding(.horizontal, 90)
                    .padding(.top, featured.isEmpty ? 170 : 0)
                    .padding(.bottom, 80)
                    .background(alignment: .top) {
                        if !featured.isEmpty { HeroBackdrop(url: featured[index].image, look: .simple) }
                    }
                }
                .scrollClipDisabled()
                .ignoresSafeArea()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(pageBackground.ignoresSafeArea())
        .navigationDestination(for: VitShow.self) { VitShowView(show: $0) }
        .navigationDestination(for: Show.self) { ShowView(show: $0) }
    }
}

/// Going right past the last button brings the next programme, and left past the first
/// one the previous. From the first programme, left opens the menu.
private struct Carousel: View {
    let featured: [Featured]
    @Binding var index: Int

    private enum Spot: Hashable { case previous, play, next }
    @FocusState private var focus: Spot?

    var body: some View {
        let current = featured[index]

        VStack(alignment: .leading, spacing: 18) {
            Group {
                Text(current.show.title)
                    .font(.system(size: 100, weight: .heavy))
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: 1100, alignment: .leading)
                Text(current.caption).font(.system(size: 29, weight: .medium)).opacity(0.9)
            }
            .shadow(color: .black.opacity(0.5), radius: 16)
            HStack(spacing: 26) {
                if let next = current.next {
                    PlayButton(item: next, named: false).focused($focus, equals: .play)
                }
                RoundButtons(show: current.show, link: current.items.count > 1)
                if featured.count > 1 { edge(.next) }
            }
            .overlay(alignment: .leading) { if index > 0 { edge(.previous).offset(x: -28) } }
            .padding(.top, 12)
        }
        .frame(height: 780, alignment: .bottomLeading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { if featured.count > 1 { dots } }
        .focusSection()
        .defaultFocus($focus, .play, priority: .userInitiated)
        .onChange(of: focus) { _, spot in
            switch spot {
            case .previous: turn(-1)
            case .next: turn(1)
            default: break
            }
        }
    }

    /// Takes focus only to pass it on.
    private func edge(_ spot: Spot) -> some View {
        Color.clear
            .frame(width: 2, height: 60)
            .focusable()
            .focused($focus, equals: spot)
            .accessibilityHidden(true)
    }

    private func turn(_ step: Int) {
        withAnimation(.easeInOut(duration: 0.35)) {
            index = (index + step + featured.count) % featured.count
        }
        focus = .play
    }

    private var dots: some View {
        HStack(spacing: 14) {
            ForEach(featured.indices, id: \.self) { dot in
                Capsule()
                    .fill(.white.opacity(dot == index ? 1 : 0.45))
                    .frame(width: dot == index ? 34 : 12, height: 12)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Add to Yndis, and all the episodes, as symbols only.
private struct RoundButtons: View {
    let show: AnyShow
    /// Whether there is a page of episodes worth going to.
    let link: Bool

    var body: some View {
        Group {
            FavoriteButton(show: show, symbols: (on: "checkmark", off: "plus"))
            if link {
                switch show {
                case .vit(let show): NavigationLink(value: show) { episodes }
                case .show(let show): NavigationLink(value: show) { episodes }
                }
            }
        }
        .labelStyle(.iconOnly)
        .buttonBorderShape(.circle)
    }

    private var episodes: some View { Label("Allir partar", systemImage: "list.bullet") }
}

/// How the simple look draws a programme's own page.
struct SimpleHeroPage<Content: View>: View {
    let title: String
    let text: String
    let caption: String?
    let image: URL?
    let play: WatchItem?
    let namesEpisode: Bool
    let show: AnyShow
    @ViewBuilder let content: () -> Content

    @FocusState private var playFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 50) {
                VStack(alignment: .leading, spacing: 18) {
                    Text(title)
                        .font(.system(size: 110, weight: .heavy))
                        .lineLimit(2)
                        .minimumScaleFactor(0.5)
                        .frame(maxWidth: 1200, alignment: .leading)
                    if let caption {
                        Text(caption).font(.system(size: 28, weight: .semibold)).opacity(0.9)
                    }
                    if !text.isEmpty {
                        Text(text)
                            .font(.system(size: 28)).lineLimit(2).opacity(0.85)
                            .frame(maxWidth: 900, alignment: .leading)
                    }
                    HStack(spacing: 26) {
                        if let play { PlayButton(item: play, named: namesEpisode).focused($playFocused) }
                        RoundButtons(show: show, link: false)
                    }
                    .padding(.top, 12)
                }
                .shadow(color: .black.opacity(0.4), radius: 16)
                .frame(height: 640, alignment: .bottomLeading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .focusSection()
                .defaultFocus($playFocused, true, priority: .userInitiated)
                content()
            }
            .padding(.horizontal, 90)
            .padding(.bottom, 80)
            .background(alignment: .top) { HeroBackdrop(url: image, look: .simple) }
        }
        .task { playFocused = true }
        .scrollClipDisabled()
        .background(pageBackground)
        .ignoresSafeArea()
    }
}

// MARK: Cards

/// An upright picture. The title only shows under the one in focus: most of the
/// pictures already carry it.
private struct PosterLink: View {
    let show: VitShow

    var body: some View {
        NavigationLink(value: show) { Poster(title: show.title, image: show.image) }
            .buttonStyle(.borderless)
            .contextMenu { FavoriteButton(show: .vit(show)) }
            .accessibilityLabel(show.title)
    }
}

private struct Poster: View {
    let title: String
    let image: URL?

    @Environment(\.isFocused) private var focused
    @State private var picture: UIImage?
    @State private var hasTitle = false

    var body: some View {
        VStack(spacing: 24) {
            Color(white: 0.16)
                .aspectRatio(5.0 / 7.0, contentMode: .fit)
                .overlay {
                    if let picture {
                        if hasTitle {
                            // Upright, the title would be cut off at both ends.
                            Image(uiImage: picture).resizable().scaledToFill().blur(radius: 30).opacity(0.7)
                        } else {
                            Image(uiImage: picture).resizable().scaledToFill()
                        }
                    } else {
                        Text(title).font(.system(size: 26, weight: .semibold)).padding(12)
                    }
                }
                .overlay {
                    if let picture, hasTitle { Image(uiImage: picture).resizable().scaledToFit() }
                }
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .hoverEffect(.highlight)
            Text(title)
                .font(.system(size: 24, weight: .semibold))
                .lineLimit(1)
                .opacity(focused ? 1 : 0)
        }
        .task(id: image) {
            guard let url = image.map(kvfCardImageURL) else { return }
            let loaded = await ImageLoader.shared.image(for: url)
            let titled = await ImageLoader.shared.hasTitle(url)
            guard !Task.isCancelled else { return }
            (picture, hasTitle) = (loaded, titled)
        }
    }
}

private struct AnyShowLink: View {
    let show: AnyShow

    var body: some View {
        switch show {
        case .vit(let show): VitLink(show: show)
        case .show(let show): ShowCardLink(show: show)
        }
    }
}

extension Favorites {
    var all: [AnyShow] { vitShows.map(AnyShow.vit) + shows.map(AnyShow.show) }
}

// MARK: Beinleiðis

/// What is on television now, across the whole screen, with the other channels under it.
struct SimpleLiveView: View {
    @State private var router = Router.shared

    private let main = liveLineup[0]

    var body: some View {
        let (now, next) = OnAir.shared.nowAndNext(on: main)

        NavigationStack(path: $router.livePath) {
            VStack(alignment: .leading, spacing: 50) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 14) {
                        if now != nil { Circle().fill(.red).frame(width: 18, height: 18) }
                        Text(main.name)
                    }
                    .font(.system(size: 29, weight: .bold))
                    Text(now?.title ?? next?.title ?? "Beinleiðis")
                        .font(.system(size: 100, weight: .heavy))
                        .lineLimit(2)
                        .minimumScaleFactor(0.5)
                        .frame(maxWidth: 1200, alignment: .leading)
                    if let times = times(now, next) {
                        Text(times).font(.system(size: 29, weight: .medium)).monospacedDigit().opacity(0.9)
                    }
                    HStack(spacing: 26) {
                        Button { router.playing = .live(main) } label: { Label("Hygg nú", systemImage: "play.fill") }
                        NavigationLink(value: Kind.tv) { Label("Sjónvarpsskrá", systemImage: "calendar") }
                        NavigationLink(value: Kind.radio) { Label("Útvarpsskrá", systemImage: "calendar") }
                    }
                    .padding(.top, 14)
                }
                .shadow(color: .black.opacity(0.4), radius: 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .focusSection()

                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 44) {
                        ForEach(liveLineup.dropFirst()) { channel in
                            Button(channel.name) { router.playing = .live(channel) }
                                .buttonStyle(RoundChannelStyle(channel: channel))
                        }
                    }
                    .padding(.vertical, 20)
                }
                .scrollClipDisabled()
                .focusSection()
            }
            .padding(.horizontal, 90)
            .padding(.bottom, 50)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .background {
                if let image = (now ?? next)?.image {
                    HeroBackdrop(url: image, look: .simple)
                } else {
                    LinearGradient(
                        colors: [kvfRed, Color(red: 0.2, green: 0.03, blue: 0.07), .black],
                        startPoint: .topTrailing, endPoint: .bottomLeading)
                }
            }
            .ignoresSafeArea()
            .navigationDestination(for: Kind.self) { GuideView(kind: $0) }
        }
        .task { await OnAir.shared.follow() }
    }

    private func times(_ now: GuideEntry?, _ next: GuideEntry?) -> String? {
        switch (now, next) {
        case (let now?, let next?): "\(now.time)–\(next.time) · Síðani \(next.title)"
        case (let now?, nil): "Byrjaði kl. \(now.time)"
        case (nil, let next?): "Byrjar kl. \(next.time)"
        case (nil, nil): nil
        }
    }
}

/// The system's own styles put a rounded square behind the circle.
private struct RoundChannelStyle: ButtonStyle {
    let channel: Channel

    func makeBody(configuration: Configuration) -> some View {
        RoundChannel(channel: channel, pressed: configuration.isPressed)
    }
}

private struct RoundChannel: View {
    let channel: Channel
    let pressed: Bool

    @Environment(\.isFocused) private var focused

    var body: some View {
        VStack(spacing: 26) {
            ChannelLogo(channel: channel, inset: 26)
                .frame(width: 180, height: 180)
                .clipShape(Circle())
                .overlay { Circle().strokeBorder(.white, lineWidth: 5).padding(-10).opacity(focused ? 1 : 0) }
                .shadow(color: .black.opacity(focused ? 0.6 : 0), radius: 24, y: 14)
                .scaleEffect(focused && !pressed ? 1.12 : 1)
            Text(channel.name)
                .font(.system(size: 26, weight: .semibold))
                .lineLimit(1)
                .opacity(focused ? 1 : 0.8)
        }
        .frame(width: 200)
        .animation(.easeOut(duration: 0.18), value: focused)
        .animation(.easeOut(duration: 0.1), value: pressed)
    }
}
