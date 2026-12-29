import Foundation
import Observation

/// The latest episode of a programme, and when it was sent.
public struct NewEpisode: Codable, Hashable, Identifiable, Sendable {
    public let item: WatchItem
    public let date: Date

    public init(item: WatchItem, date: Date) {
        self.item = item
        self.date = date
    }

    public var id: String { item.id }
}

/// Newest first, with the viewer's own programmes ahead of the rest. Leaves out what is
/// more than two weeks old, already seen, or half-seen and so under "Hygg víðari".
public func arrangeNew(
    favorites: [NewEpisode], others: [NewEpisode], history: WatchHistory, now: Date = Date()
) -> [NewEpisode] {
    var seen = Set<String>()
    let newestFirst = [favorites, others].flatMap { $0.sorted { $0.date > $1.date } }
    return newestFirst.filter { new in
        isRecent(new.date, now: now)
            && !history.finished.contains(new.id)
            && !history.items.contains { $0.id == new.id }
            && seen.insert(new.item.showID).inserted
    }
}

/// "Nýggir partar". Saved, so the row is there at once the next time, and so the Top
/// Shelf has something to show when kvf.fo is slow.
@Observable
@MainActor
public final class NewEpisodes {
    public static let shared = NewEpisodes()

    private static let key = "kvf.new"
    private static let maxAge: TimeInterval = 30 * 60

    private struct Saved: Codable {
        var favorites: [NewEpisode] = []
        var others: [NewEpisode] = []
        /// What was starred at the time; another set means fetching again.
        var starred: Set<String> = []
        var fetchedAt = Date.distantPast
    }

    private var saved = Saved()

    private init() { reload() }

    public func reload() { saved = Storage.load(Self.key) ?? Saved() }

    public var episodes: [NewEpisode] {
        arrangeNew(favorites: saved.favorites, others: saved.others, history: WatchProgress.shared.history)
    }

    /// Also what has left the row since the Top Shelf was drawn.
    public func item(id: String) -> WatchItem? {
        reload()
        return (saved.favorites + saved.others).first { $0.id == id }?.item
    }

    public func refresh() async {
        let shows = Favorites.shared.shows
        let vitShows = Favorites.shared.vitShows
        let starred = Set(shows.map(\.id) + vitShows.map(\.id))
        let age = Date().timeIntervalSince(saved.fetchedAt)
        guard starred != saved.starred || age < 0 || age > Self.maxAge else { return }

        async let favorites = KVFService.shared.newestEpisodes(of: shows, vit: vitShows)
        // Without KVF's own list this is not an answer worth keeping.
        guard let newest = try? await KVFService.shared.newestShows() else { return }
        let others = await KVFService.shared.newestEpisodes(of: newest, vit: [])

        saved = Saved(favorites: await favorites, others: others, starred: starred, fetchedAt: Date())
        Storage.save(saved, to: Self.key)
    }
}

/// Waits for `work`, but no longer than this. The work itself carries on.
public func wait(atMost seconds: Double, for work: @escaping @Sendable () async -> Void) async {
    let (signals, signal) = AsyncStream.makeStream(of: Void.self)
    Task { await work(); signal.yield() }
    Task { try? await Task.sleep(for: .seconds(seconds)); signal.yield() }
    for await _ in signals { return }
}
