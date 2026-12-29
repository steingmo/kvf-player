import KVFKit
import SwiftUI

// MARK: - Sendingar

struct BrowseView: View {
    @State private var state: Loadable<[Show]> = .loading
    @State private var router = Router.shared
    @State private var favorites = Favorites.shared
    @State private var progress = WatchProgress.shared
    @State private var new = NewEpisodes.shared

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 40), count: 4)

    var body: some View {
        NavigationStack(path: $router.showPath) {
            Group {
                switch state {
                case .loading:
                    LoadingState(message: nil) {}
                case .failed(let message):
                    LoadingState(message: message) { await load() }
                case .loaded(let shows):
                    ScrollView {
                        VStack(alignment: .leading, spacing: 40) {
                            NewShelf(episodes: new.episodes.filter { !$0.item.isVit })
                            ContinueShelf(items: progress.history.continueWatching.filter { !$0.isVit })
                            if !favorites.shows.isEmpty {
                                Shelf(title: "Yndis", items: favorites.shows) { ShowCardLink(show: $0) }
                            }
                            SectionTitle("Allar sendingar")
                            LazyVGrid(columns: columns, spacing: 40) {
                                ForEach(shows) { ShowCardLink(show: $0) }
                            }
                            .focusSection()
                        }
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
        .task { await load() }
    }

    private func load() async {
        if case .loaded = state { return await new.refresh() }
        state = .loading
        do {
            let shows = try await KVFService.shared.catalogue()
            // Before anything is shown, so the row does not push the page down under the viewer.
            await wait(atMost: 4) { await NewEpisodes.shared.refresh() }
            state = .loaded(shows.filter { $0.kind == .tv })
        } catch {
            state = .failed(loadFailureMessage(error))
        }
    }
}

struct ShowView: View {
    let show: Show

    @State private var state: Loadable<ShowEpisodes> = .loading

    var body: some View {
        Group {
            switch state {
            case .loading:
                LoadingState(message: nil) {}
            case .failed(let message):
                LoadingState(message: message) { await load() }
            case .loaded(let detail):
                ShowPage(show: show, detail: detail)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(pageBackground.ignoresSafeArea())
        .toolbar(.hidden, for: .tabBar)
        .task(id: show.id) { await load() }
    }

    private func load() async {
        state = .loading
        do {
            state = .loaded(try await KVFService.shared.episodes(feedID: show.feedID))
        } catch {
            state = .failed(loadFailureMessage(error))
        }
    }
}

/// A programme's own page, drawn the way the chosen look does it.
private struct ProgrammePage<Content: View>: View {
    let show: AnyShow
    let text: String
    let caption: String?
    let image: URL?
    let play: WatchItem?
    let namesEpisode: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        switch LookSetting.shared.look {
        case .classic:
            HeroPage(
                title: show.title, text: text, caption: caption, image: image, play: play,
                namesEpisode: namesEpisode, buttons: { FavoriteButton(show: show) }, content: content)
        case .simple:
            SimpleHeroPage(
                title: show.title, text: text, caption: caption, image: image, play: play,
                namesEpisode: namesEpisode, show: show, content: content)
        }
    }
}

/// Episodes come without pictures of their own, and there can be hundreds, so they
/// are listed below each other.
private struct ShowPage: View {
    let show: Show
    let detail: ShowEpisodes

    @State private var progress = WatchProgress.shared

    var body: some View {
        let items = detail.episodes.map { WatchItem(show: show, episode: $0, image: detail.image) }
        let current = progress.history.upNext(
            showID: show.id, among: items, newest: detail.episodes.first?.date)
        let episode = detail.episodes.first { current?.id == WatchItem(show: show, episode: $0, image: nil).id }

        ProgrammePage(
            show: .show(show), text: episode?.description ?? "",
            caption: current.flatMap(progress.remaining) ?? episode?.date.map(formatDate),
            image: detail.image, play: current, namesEpisode: items.count > 1
        ) {
            VStack(alignment: .leading, spacing: 20) {
                SectionTitle("Partar")
                LazyVStack(spacing: 16) {
                    ForEach(Array(zip(items, detail.episodes)), id: \.0.id) { item, episode in
                        EpisodeRow(item: item, date: episode.date, durationSec: episode.durationSec)
                    }
                }
            }
            .focusSection()
        }
    }
}

/// Plays an episode, asking first where from if part of it has been seen.
struct EpisodeButton<Content: View>: View {
    let item: WatchItem
    @ViewBuilder let label: () -> Content

    @State private var progress = WatchProgress.shared
    @State private var choosing = false

    var body: some View {
        let started = progress.item(id: item.id)

        Button {
            if started != nil { choosing = true } else { play(fromStart: true) }
        } label: {
            label()
        }
        .confirmationDialog(item.title, isPresented: $choosing, titleVisibility: .visible) {
            Button("Halt fram frá \(formatDuration(Int(started?.position ?? 0)))") { play(fromStart: false) }
            Button("Byrja av nýggjum") { play(fromStart: true) }
            Button("Angra", role: .cancel) {}
        }
    }

    private func play(fromStart: Bool) {
        Router.shared.playing = .watch(item, fromStart: fromStart)
    }
}

/// An episode, with how much of it has been seen.
struct EpisodeRow: View {
    let item: WatchItem
    let date: Date?
    let durationSec: Int

    @State private var progress = WatchProgress.shared

    var body: some View {
        EpisodeButton(item: item) {
            HStack(spacing: 30) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                    HStack(spacing: 20) {
                        if let date { Text(formatDate(date)) }
                        if durationSec > 0 { Text(formatDuration(durationSec)) }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                if let started = progress.item(id: item.id) {
                    ProgressBar(value: started.progress).frame(width: 200)
                } else if progress.isFinished(item) {
                    Label("Sædd", systemImage: "checkmark").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

struct EpisodeCard: View {
    let item: WatchItem
    let date: Date?

    @State private var progress = WatchProgress.shared

    var body: some View {
        let finished = progress.isFinished(item)

        EpisodeButton(item: item) {
            MediaCard(
                title: item.title,
                subtitle: [date.map(formatDate), finished ? "Sædd" : nil].compactMap(\.self).joined(separator: " · "),
                image: item.image,
                progress: progress.item(id: item.id)?.progress,
                badge: isRecent(date) && !finished ? "NÝTT" : nil,
                symbol: item.isVit ? vitSymbol : showSymbol)
        }
        .buttonStyle(.borderless)
    }
}

// MARK: - VIT

struct VitBrowseView: View {
    @State private var state: Loadable<[VitShow]> = .loading
    @State private var featured: VitShowDetail?
    @State private var router = Router.shared
    @State private var favorites = Favorites.shared
    @State private var progress = WatchProgress.shared

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 40), count: 4)

    var body: some View {
        NavigationStack(path: $router.vitPath) {
            Group {
                switch state {
                case .loading:
                    LoadingState(message: nil) {}
                case .failed(let message):
                    LoadingState(message: message) { await load() }
                case .loaded(let shows):
                    if let featured {
                        hero(featured) { shelves(shows) }
                    } else {
                        ScrollView {
                            shelves(shows).padding(.horizontal, 10).padding(.vertical, 40)
                        }
                        .scrollClipDisabled()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(pageBackground.ignoresSafeArea())
            .navigationDestination(for: VitShow.self) { VitShowView(show: $0) }
        }
        .task { await load() }
    }

    private func hero(_ detail: VitShowDetail, @ViewBuilder content: @escaping () -> some View) -> some View {
        let items = detail.episodes.map { WatchItem(show: detail.show, episode: $0) }
        return HeroPage(
            title: detail.show.title, text: detail.summary, caption: nil, image: detail.banner,
            play: progress.history.upNext(
                showID: detail.show.id, among: items, newest: detail.episodes.first?.date),
            namesEpisode: false, takesFocus: false
        ) {
            if items.count > 1 {
                NavigationLink(value: detail.show) { Label("Allir partar", systemImage: "list.bullet") }
            }
            FavoriteButton(show: .vit(detail.show))
        } content: {
            content()
        }
    }

    private func shelves(_ shows: [VitShow]) -> some View {
        VStack(alignment: .leading, spacing: 40) {
            ContinueShelf(items: progress.history.continueWatching.filter(\.isVit))
            if !favorites.vitShows.isEmpty {
                Shelf(title: "Yndis", items: favorites.vitShows) { VitLink(show: $0) }
            }
            SectionTitle("Allar sendingar")
            LazyVGrid(columns: columns, spacing: 40) {
                ForEach(shows) { VitLink(show: $0) }
            }
            .focusSection()
        }
    }

    private func load() async {
        if case .loaded = state { return }
        state = .loading
        do {
            let shows = try await KVFService.shared.vitShows()
            // Found before anything is shown, so the page does not jump under the viewer.
            featured = await pickFeatured()
            state = .loaded(shows)
        } catch {
            state = .failed(loadFailureMessage(error))
        }
    }

    /// The newest of what KVF has put first that has a description, and a picture good
    /// enough to fill the screen. Without one, or if kvf.fo is slow, the page simply starts with its rows.
    private func pickFeatured() async -> VitShowDetail? {
        // Whichever answers first. A stream rather than a task group, which would wait
        // for the slow one even after giving up on it.
        let (answers, answer) = AsyncStream.makeStream(of: VitShowDetail?.self)
        Task { answer.yield(await Self.findFeatured()) }
        Task {
            try? await Task.sleep(for: .seconds(6))
            answer.yield(nil)
        }
        for await detail in answers { return detail }
        return nil
    }

    private static func findFeatured() async -> VitShowDetail? {
        for detail in (try? await KVFService.shared.vitFeatured()) ?? [] {
            guard !detail.summary.isEmpty, let banner = detail.banner,
                  let size = await ImageLoader.shared.image(for: banner)?.size,
                  size.width >= HeroBackdrop.sharpWidth, size.width > size.height
            else { continue }
            // Now with every episode, since play may start from the first.
            return (try? await KVFService.shared.vitShow(detail.show)) ?? detail
        }
        return nil
    }
}

struct VitShowView: View {
    let show: VitShow

    @State private var state: Loadable<VitShowDetail> = .loading
    @State private var progress = WatchProgress.shared

    var body: some View {
        Group {
            switch state {
            case .loading:
                LoadingState(message: nil) {}
            case .failed(let message):
                LoadingState(message: message) { await load() }
            case .loaded(let detail):
                page(detail)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(pageBackground.ignoresSafeArea())
        .toolbar(.hidden, for: .tabBar)
        .task(id: show.path) { await load() }
    }

    private func page(_ detail: VitShowDetail) -> some View {
        let items = detail.episodes.map { WatchItem(show: show, episode: $0) }
        let dates = Dictionary(zip(items.map(\.id), detail.episodes.map(\.date)), uniquingKeysWith: { first, _ in first })
        let current = progress.history.upNext(
            showID: show.id, among: items, newest: detail.episodes.first?.date)

        return ProgrammePage(
            show: .vit(show), text: detail.summary, caption: current.flatMap(progress.remaining),
            image: detail.banner ?? show.image, play: current, namesEpisode: items.count > 1
        ) {
            if items.count > 1 {
                Shelf(title: "Partar", items: items) { EpisodeCard(item: $0, date: dates[$0.id] ?? nil) }
            }
        }
    }

    private func load() async {
        state = .loading
        do {
            state = .loaded(try await KVFService.shared.vitShow(show))
        } catch {
            state = .failed(loadFailureMessage(error))
        }
    }
}
