import KVFKit
import SwiftUI

// MARK: - The simple look

/// A programme good enough to fill the screen, with what is needed to play it.
struct Featured: Identifiable, Codable, Sendable {
    let show: AnyShow
    let image: URL
    let items: [WatchItem]
    let newest: Date?

    var id: String { show.id }

    var caption: String {
        switch show {
        case .vit: "VIT" + (items.count > 1 ? " · \(items.count) partar" : "")
        // Worked out when shown: what was found yesterday may say today.
        case .show: newest.map { "Nýggjur partur \(formatRecentDate($0))" } ?? ""
        }
    }

    @MainActor var next: WatchItem? {
        WatchProgress.shared.history.upNext(showID: show.id, among: items, newest: newest)
    }
}

/// Found once for each turn of the lists and shared by the pages that open with it.
/// Finding them takes many seconds, since the pictures have to be looked at, so they are
/// saved: the next time the app starts, those are there until the new ones are.
@MainActor
final class FeaturedShows {
    static let shared = FeaturedShows()

    enum Row: String, Codable { case vit, shows, radio }

    private static let file = "kvf.featured"
    private static let count = 4

    private var lists: [Row: [Featured]]
    /// The turn of the lists that each was found in. Saved ones have none.
    private var turns: [Row: Int] = [:]
    private var running: [Row: Task<Void, Never>] = [:]

    private init() { lists = CacheFile.load(Self.file) ?? [:] }

    subscript(_ row: Row) -> [Featured] { lists[row] ?? [] }

    /// Those asking at the same time wait for the same search.
    func load(_ row: Row) async {
        if let task = running[row] { return await task.value }
        let turn = ListAge.shared.turn
        guard turns[row] != turn else { return }
        let task = Task {
            let found = await find(row)
            // Those from before are better than none.
            guard !found.isEmpty else { return }
            lists[row] = found
            turns[row] = turn
            CacheFile.save(lists, as: Self.file)
        }
        running[row] = task
        await task.value
        running[row] = nil
    }

    private func find(_ row: Row) async -> [Featured] {
        switch row {
        case .vit: return await findVit()
        case .shows:
            await NewEpisodes.shared.refresh()
            return await Self.collect(NewEpisodes.shared.episodes.filter(\.item.isTV), Self.feature)
        case .radio:
            await NewEpisodes.shared.refreshRadio()
            return await Self.collect(NewEpisodes.shared.radioEpisodes, Self.feature)
        }
    }

    private func findVit() async -> [Featured] {
        // The programme of the day, and then what KVF has put first.
        let today = await DailyShow.shared.find(isFit: canOpenPage)
        let details = ((try? await KVFService.shared.vitFeatured()) ?? []).filter { $0.show != today?.show }
        let found = await Self.collect(details) { detail in
            guard let banner = detail.banner, await fillsScreen(banner) else { return nil }
            // Now with every episode, since play may start from the first.
            let whole = (try? await KVFService.shared.vitShow(detail.show)) ?? detail
            return Self.feature(whole, image: banner)
        }
        let first = today.flatMap { today in today.banner.map { Self.feature(today, image: $0) } }
        return Array(([first].compactMap(\.self) + found).prefix(Self.count))
    }

    nonisolated private static func feature(_ detail: VitShowDetail, image: URL) -> Featured {
        Featured(
            show: .vit(detail.show), image: image,
            items: detail.episodes.map { WatchItem(show: detail.show, episode: $0) },
            newest: detail.episodes.first?.date)
    }

    @Sendable private static func feature(_ new: NewEpisode) async -> Featured? {
            guard case .show(let show, _, _) = new.item.source, let image = new.item.image,
                  await fillsScreen(image),
                  let detail = try? await KVFService.shared.episodes(feedID: show.feedID)
            else { return nil }
            return Featured(
                show: .show(show), image: image,
                items: detail.episodes.map { WatchItem(show: show, episode: $0, image: detail.image) },
                newest: new.date)
    }

    /// The first few that qualify, looked up together but kept in their order.
    private static func collect<Source: Sendable>(
        _ sources: [Source], _ make: @escaping @Sendable (Source) async -> Featured?
    ) async -> [Featured] {
        await withTaskGroup(of: (Int, Featured?).self) { group in
            for (index, source) in sources.prefix(8).enumerated() {
                group.addTask {
                    let featured = await make(source)
                    // On radio they all have one.
                    if let featured, !featured.show.isRadio { _ = await ImageLoader.shared.hasTitle(featured.image) }
                    return (index, featured)
                }
            }
            var clean: [Int: Featured] = [:]
            var titled: [Int: Featured] = [:]
            for await (index, featured) in group {
                guard let featured else { continue }
                if await ImageLoader.shared.isKnownTitled(featured.image) {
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

/// Has a description, and a picture good enough to fill the screen.
@Sendable func canOpenPage(_ detail: VitShowDetail) async -> Bool {
    guard !detail.summary.isEmpty, let banner = detail.banner else { return false }
    return await fillsScreen(banner)
}

private func fillsScreen(_ url: URL) async -> Bool {
    guard let size = await ImageLoader.shared.image(for: url)?.size else { return false }
    return size.width >= HeroBackdrop.sharpWidth && size.width > size.height
}

// MARK: Pages

/// Everything in one place: what is half-seen, what is new, and the way into the rest.
struct SimpleHomeView: View {
    @State private var state: Loadable<(vit: [VitShow], shows: [Show])> = .loading
    @State private var featured: [Featured]?
    @State private var lists = ListAge.shared
    /// The turn of the lists that the page shows.
    @State private var shown = 0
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
                    Shelf(title: AppTab.shows.title, items: all.shows) { ShowCardLink(show: $0) }
                }
            }
        }
        .task(id: lists.turn) { await load() }
    }

    private func load() async {
        let turn = lists.turn
        if state.isLoaded, shown == turn { return await new.refresh() }
        if !state.isLoaded { state = .loading }
        async let vitLoad = KVFService.shared.vitShows()
        async let showLoad = KVFService.shared.catalogue()
        // Either half is worth showing without the other.
        var failure: Error?
        var vit: [VitShow] = []
        var shows: [Show] = []
        do { vit = try await vitLoad } catch { failure = error }
        do { shows = try await showLoad.filter { $0.kind == .tv } } catch { failure = error }
        if let failure, vit.isEmpty, shows.isEmpty {
            if !state.isLoaded { state = .failed(loadFailureMessage(failure)) }
            return
        }
        featured = await firstFeatured(from: .vit, .shows)
        state = .loaded((vit, shows))
        featured = await newFeatured(from: .vit, .shows)
        shown = turn
    }
}

/// What a page can open with now: nil when nothing is ready yet, not even from the last
/// time, after waiting a little for it.
@MainActor func firstFeatured(from rows: FeaturedShows.Row...) async -> [Featured]? {
    if mixed(rows).isEmpty { await wait(atMost: 3) { await loadAll(rows) } }
    let found = mixed(rows)
    return found.isEmpty ? nil : found
}

/// The newest there is, however long it takes.
@MainActor func newFeatured(from rows: FeaturedShows.Row...) async -> [Featured] {
    await loadAll(rows)
    return mixed(rows)
}

private func loadAll(_ rows: [FeaturedShows.Row]) async {
    await withTaskGroup(of: Void.self) { group in
        for row in rows { group.addTask { await FeaturedShows.shared.load(row) } }
    }
}

/// One from each in turn.
@MainActor private func mixed(_ rows: [FeaturedShows.Row]) -> [Featured] {
    let lists = rows.map { FeaturedShows.shared[$0] }
    return Array((0..<(lists.map(\.count).max() ?? 0)).flatMap { index in
        lists.compactMap { $0.indices.contains(index) ? $0[index] : nil }
    }.prefix(5))
}

struct SimpleVitView: View {
    @State private var state: Loadable<[VitShow]> = .loading
    @State private var featured: [Featured]?
    @State private var lists = ListAge.shared
    /// The turn of the lists that the page shows.
    @State private var shown = 0
    @State private var router = Router.shared
    @State private var favorites = Favorites.shared
    @State private var progress = WatchProgress.shared
    @State private var new = NewEpisodes.shared

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 36), count: 6)

    var body: some View {
        NavigationStack(path: $router.vitPath) {
            SimplePage(state: state, featured: featured, retry: load) { shows in
                ContinueShelf(items: progress.history.continueWatching.filter(\.isVit), width: 460)
                NewShelf(episodes: new.vitEpisodes)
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
        .task(id: lists.turn) { await load() }
    }

    private func load() async {
        let turn = lists.turn
        if state.isLoaded, shown == turn { return await new.refreshVit() }
        if !state.isLoaded { state = .loading }
        do {
            let shows = try await KVFService.shared.vitShows()
            // Takes a while the first time, so the row may come after the page.
            Task { await new.refreshVit() }
            featured = await firstFeatured(from: .vit)
            state = .loaded(shows)
            featured = await newFeatured(from: .vit)
            shown = turn
        } catch {
            if !state.isLoaded { state = .failed(loadFailureMessage(error)) }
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
struct SimplePage<Value, Content: View>: View {
    let state: Loadable<Value>
    /// Nil while they are being found: the page keeps their place, so that the rows do
    /// not move when they come.
    let featured: [Featured]?
    let retry: () async -> Void
    @ViewBuilder let content: (Value) -> Content

    @State private var chosen: Featured.ID?

    /// Stays on the same programme when newer ones come, if it is still among them.
    private var index: Int { featured?.firstIndex { $0.id == chosen } ?? 0 }

    var body: some View {
        Group {
            switch state {
            case .loading:
                LoadingState(message: nil) {}
            case .failed(let message):
                LoadingState(message: message, retry: retry)
            case .loaded(let value):
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 44) {
                        if let featured {
                            if !featured.isEmpty {
                                Carousel(featured: featured, index: Binding { index } set: { chosen = featured[$0].id })
                            }
                        } else {
                            ProgressView().frame(maxWidth: .infinity).frame(height: carouselHeight)
                        }
                        content(value)
                    }
                    .padding(.horizontal, 90)
                    .padding(.top, featured?.isEmpty == true ? 170 : 0)
                    .padding(.bottom, 80)
                    .background(alignment: .top) {
                        if let featured, !featured.isEmpty { HeroBackdrop(
                                url: featured[index].image, look: .simple, titled: featured[index].show.isRadio) }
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

private let carouselHeight: CGFloat = 780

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
                    // Clear of the picture, which has the title on it too.
                    .frame(maxWidth: current.show.isRadio ? 900 : 1100, alignment: .leading)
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
        .frame(height: carouselHeight, alignment: .bottomLeading)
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
                        .frame(maxWidth: show.isRadio ? 900 : 1200, alignment: .leading)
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
            .background(alignment: .top) { HeroBackdrop(url: image, look: .simple, titled: show.isRadio) }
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
                .multilineTextAlignment(.center)
                // Room for two even when one is enough, so the rows line up.
                .lineLimit(2, reservesSpace: true)
                .opacity(focused ? 1 : 0.8)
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

/// What is on television or radio now, across the whole screen, with the other channels under it.
struct SimpleLiveView: View {
    let kind: Kind

    @State private var router = Router.shared

    private var lineup: [Channel] { liveLineup.filter { $0.kind == kind } }
    private var main: Channel { lineup[0] }

    var body: some View {
        let (now, next) = OnAir.shared.nowAndNext(on: main)

        NavigationStack(path: kind == .tv ? $router.livePath : $router.liveRadioPath) {
            VStack(alignment: .leading, spacing: 50) {
                HStack(alignment: .bottom, spacing: 80) {
                    VStack(alignment: .leading, spacing: 14) {
                        // Between programmes only the channel is named: what comes next
                        // would look like it was on, and is in the list beside.
                        if let now {
                            HStack(spacing: 14) {
                                Circle().fill(.red).frame(width: 18, height: 18)
                                Text("\(main.name) · Beint nú")
                            }
                            .font(.system(size: 29, weight: .bold))
                            Text(now.title)
                                .font(.system(size: 88, weight: .heavy))
                                .lineLimit(2)
                                .minimumScaleFactor(0.5)
                            if !now.subtitle.isEmpty {
                                Text(now.subtitle).font(.system(size: 29)).lineLimit(2).opacity(0.9)
                            }
                            OnAirTimes(channel: main, now: now, next: next)
                                .font(.system(size: 29, weight: .medium))
                                .frame(maxWidth: 640, alignment: .leading)
                                .padding(.top, 6)
                        } else {
                            Text(main.name)
                                .font(.system(size: 88, weight: .heavy))
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                            if let next {
                                Text("Næsta sending byrjar kl. \(next.time)")
                                    .font(.system(size: 29, weight: .medium)).monospacedDigit().opacity(0.9)
                            }
                        }
                        HStack(spacing: 26) {
                            Button { router.playing = .live(main) } label: { Label(kind == .tv ? "Hygg nú" : "Lurta nú", systemImage: "play.fill") }
                            NavigationLink(value: kind) {
                                Label(kind == .tv ? "Sjónvarpsskrá" : "Útvarpsskrá", systemImage: "calendar")
                            }
                        }
                        .padding(.top, 14)
                    }
                    .shadow(color: .black.opacity(0.4), radius: 16)
                    .frame(maxWidth: .infinity, alignment: .leading)

                    LaterList(entries: OnAir.shared.upcoming(on: main).prefix(6))
                }
                .focusSection()

                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 44) {
                        ForEach(lineup.dropFirst()) { channel in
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
                if let image = now?.image {
                    HeroBackdrop(url: image, look: .simple)
                } else {
                    LinearGradient(
                        colors: [kvfRed, Color(red: 0.2, green: 0.03, blue: 0.07), .black],
                        startPoint: .topTrailing, endPoint: .bottomLeading)
                }
            }
            .ignoresSafeArea()
            .navigationDestination(for: Kind.self) { GuideView(kind: $0) }
            .navigationDestination(for: Show.self) { ShowView(show: $0) }
            .navigationDestination(for: VitShow.self) { VitShowView(show: $0) }
        }
        .task { await OnAir.shared.follow() }
    }
}

/// What the main channel sends for the rest of the day.
private struct LaterList: View {
    let entries: ArraySlice<GuideEntry>

    var body: some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Seinni í dag").font(.system(size: 31, weight: .bold)).padding(.bottom, 14)
                ForEach(entries) { entry in
                    Divider()
                    HStack(spacing: 28) {
                        Text(entry.time).monospacedDigit().opacity(0.7)
                        Text(entry.title).fontWeight(.semibold).lineLimit(1)
                    }
                    .font(.system(size: 28))
                    .padding(.vertical, 15)
                }
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 28)
            .frame(width: 680, alignment: .leading)
            .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 28))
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
