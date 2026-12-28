import KVFKit
import SwiftUI

// MARK: - Sendingar

struct BrowseView: View {
    @State private var state: Loadable<[Show]> = .loading
    @State private var router = Router.shared
    @State private var favorites = Favorites.shared
    @State private var progress = WatchProgress.shared

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 40), count: 3)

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
                            ContinueShelf(items: progress.history.continueWatching.filter { !$0.isVit })
                            if !favorites.shows.isEmpty {
                                Shelf(title: "Yndis", items: favorites.shows) { ShowCardLink(show: $0) }
                            }
                            Text("Allar sendingar").font(.title3.weight(.semibold))
                            LazyVGrid(columns: columns, spacing: 30) {
                                ForEach(shows) { ShowTextLink(show: $0) }
                            }
                            .focusSection()
                        }
                        .padding(.horizontal, 80)
                        .padding(.vertical, 40)
                    }
                }
            }
            .navigationDestination(for: Show.self) { ShowView(show: $0) }
        }
        .task { await load() }
    }

    private func load() async {
        if case .loaded = state { return }
        state = .loading
        do {
            let shows = try await KVFService.shared.catalogue()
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
                EpisodeList(show: .show(show), rows: detail.episodes.map {
                    EpisodeRow(
                        item: WatchItem(show: show, episode: $0, image: detail.image),
                        date: $0.date,
                        durationSec: $0.durationSec)
                })
            }
        }
        .navigationTitle(show.title)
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

struct EpisodeList: View {
    let show: AnyShow
    let rows: [EpisodeRow]

    @FocusState private var focused: String?

    var body: some View {
        List {
            FavoriteButton(show: show)
            ForEach(rows, id: \.item.id) { row in
                row.focused($focused, equals: row.item.id)
            }
        }
        // Not the favourite button above: a press on arrival should play something.
        .defaultFocus($focused, rows.first?.item.id)
    }
}

/// An episode, with how much of it has been seen.
struct EpisodeRow: View {
    let item: WatchItem
    let date: Date?
    var durationSec = 0

    @State private var progress = WatchProgress.shared
    @State private var choosing = false

    var body: some View {
        let started = progress.item(id: item.id)

        Button {
            if started != nil { choosing = true } else { play(fromStart: true) }
        } label: {
            HStack(spacing: 30) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                    HStack(spacing: 12) {
                        if let date { Text(date.formatted(date: .abbreviated, time: .omitted)) }
                        if durationSec > 0 { Text(formatDuration(durationSec)) }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                if let started {
                    ProgressBar(value: started.progress).frame(width: 200).clipShape(Capsule())
                } else if progress.isFinished(item) {
                    Label("Sædd", systemImage: "checkmark").font(.caption).foregroundStyle(.secondary)
                }
            }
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

// MARK: - VIT

struct VitBrowseView: View {
    @State private var state: Loadable<[VitShow]> = .loading
    @State private var router = Router.shared
    @State private var favorites = Favorites.shared
    @State private var progress = WatchProgress.shared

    private let vitColumns = Array(repeating: GridItem(.flexible(), spacing: 50), count: 4)

    var body: some View {
        NavigationStack(path: $router.vitPath) {
            Group {
                switch state {
                case .loading:
                    LoadingState(message: nil) {}
                case .failed(let message):
                    LoadingState(message: message) { await load() }
                case .loaded(let shows):
                    let started = progress.history.continueWatching.filter(\.isVit)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 40) {
                            ContinueShelf(items: started)
                            if !favorites.vitShows.isEmpty {
                                Shelf(title: "Yndis", items: favorites.vitShows) { VitLink(show: $0) }
                            }
                            if !started.isEmpty || !favorites.vitShows.isEmpty {
                                Text("Allar sendingar").font(.title3.weight(.semibold))
                            }
                            LazyVGrid(columns: vitColumns, spacing: 50) {
                                ForEach(shows) { VitLink(show: $0) }
                            }
                            .focusSection()
                        }
                        .padding(.horizontal, 80)
                        .padding(.vertical, 40)
                    }
                }
            }
            .navigationDestination(for: VitShow.self) { VitShowView(show: $0) }
        }
        .task { await load() }
    }

    private func load() async {
        if case .loaded = state { return }
        state = .loading
        do {
            state = .loaded(try await KVFService.shared.vitShows())
        } catch {
            state = .failed(loadFailureMessage(error))
        }
    }
}

struct VitShowView: View {
    let show: VitShow

    @State private var state: Loadable<VitShowDetail> = .loading

    var body: some View {
        Group {
            switch state {
            case .loading:
                LoadingState(message: nil) {}
            case .failed(let message):
                LoadingState(message: message) { await load() }
            case .loaded(let detail):
                EpisodeList(show: .vit(show), rows: detail.episodes.map {
                    EpisodeRow(item: WatchItem(show: show, episode: $0), date: $0.date)
                })
            }
        }
        .navigationTitle(show.title)
        .task(id: show.path) { await load() }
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
