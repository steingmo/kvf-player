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
/// too old (two weeks unless told otherwise), already seen, or half-seen and so under "Hygg víðari".
public func arrangeNew(
    favorites: [NewEpisode], others: [NewEpisode], history: WatchHistory, now: Date = Date(), days: Double = 14
) -> [NewEpisode] {
    var seen = Set<String>()
    let newestFirst = [favorites, others].flatMap { $0.sorted { $0.date > $1.date } }
    return newestFirst.filter { new in
        isRecent(new.date, now: now, days: days)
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

    // VIT gets something new far less often than the rest, and the only way to find it
    // is to look at every programme. So it reaches further back and is fetched seldom.
    private static let vitKey = "kvf.new.vit"
    private static let vitMaxAge: TimeInterval = 6 * 3600
    private static let vitDays: Double = 60

    private struct SavedVit: Codable {
        var episodes: [NewEpisode] = []
        var fetchedAt = Date.distantPast
    }

    private var savedVit = SavedVit()
    @ObservationIgnored private var vitRefresh: Task<Void, Never>?

    // Radio, like VIT, has a page of its own.
    private static let radioKey = "kvf.new.radio"
    private var savedRadio = Saved()

    private init() {
        reload()
        savedRadio = Storage.load(Self.radioKey) ?? Saved()
    }

    public func reload() {
        saved = Storage.load(Self.key) ?? Saved()
        savedVit = Storage.load(Self.vitKey) ?? SavedVit()
    }

    public var episodes: [NewEpisode] {
        arrangeNew(favorites: saved.favorites, others: saved.others, history: WatchProgress.shared.history)
    }

    /// The same for the VIT page alone.
    public var vitEpisodes: [NewEpisode] {
        let favorites = Set(Favorites.shared.vitShows.map(\.id))
        return arrangeNew(
            favorites: savedVit.episodes.filter { favorites.contains($0.item.showID) },
            others: savedVit.episodes.filter { !favorites.contains($0.item.showID) },
            history: WatchProgress.shared.history, days: Self.vitDays)
    }

    /// The same for the radio page alone.
    public var radioEpisodes: [NewEpisode] {
        arrangeNew(
            favorites: savedRadio.favorites, others: savedRadio.others, history: WatchProgress.shared.history)
    }

    public func refreshRadio() async {
        let shows = Favorites.shared.shows.filter { $0.kind == .radio }
        let starred = Set(shows.map(\.id))
        guard isOld(savedRadio, starred: starred),
              let found = await fetch(shows: shows, vit: [], kind: .radio, starred: starred) else { return }
        savedRadio = found
        Storage.save(found, to: Self.radioKey)
    }

    private func isOld(_ saved: Saved, starred: Set<String>) -> Bool {
        let age = Date().timeIntervalSince(saved.fetchedAt)
        return starred != saved.starred || age < 0 || age > Self.maxAge
    }

    /// Nil without KVF's own list: that is not an answer worth keeping.
    private func fetch(shows: [Show], vit: [VitShow], kind: Kind, starred: Set<String>) async -> Saved? {
        async let favorites = KVFService.shared.newestEpisodes(of: shows, vit: vit)
        guard let newest = try? await KVFService.shared.newestShows(kind: kind) else { return nil }
        let others = await KVFService.shared.newestEpisodes(of: newest, vit: [])
        return Saved(favorites: await favorites, others: others, starred: starred, fetchedAt: Date())
    }

    public func refreshVit() async {
        if let vitRefresh { return await vitRefresh.value }
        let age = Date().timeIntervalSince(savedVit.fetchedAt)
        guard age < 0 || age > Self.vitMaxAge else { return }
        let task = Task {
            // Without most of the programmes this is not an answer worth keeping.
            guard let newest = try? await KVFService.shared.newestVitEpisodes() else { return }
            savedVit = SavedVit(
                episodes: newest.filter { isRecent($0.date, days: Self.vitDays) }, fetchedAt: Date())
            Storage.save(savedVit, to: Self.vitKey)
        }
        vitRefresh = task
        await task.value
        vitRefresh = nil
    }

    /// Also what has left the row since the Top Shelf was drawn.
    public func item(id: String) -> WatchItem? {
        reload()
        return (saved.favorites + saved.others + savedVit.episodes).first { $0.id == id }?.item
    }

    public func refresh() async {
        let shows = Favorites.shared.shows
        let vitShows = Favorites.shared.vitShows
        let starred = Set(shows.map(\.id) + vitShows.map(\.id))
        guard isOld(saved, starred: starred),
              let found = await fetch(shows: shows, vit: vitShows, kind: .tv, starred: starred) else { return }
        saved = found
        Storage.save(found, to: Self.key)
    }
}

/// Waits for `work`, but no longer than this. The work itself carries on.
public func wait(atMost seconds: Double, for work: @escaping @Sendable () async -> Void) async {
    let (signals, signal) = AsyncStream.makeStream(of: Void.self)
    Task { await work(); signal.yield() }
    Task { try? await Task.sleep(for: .seconds(seconds)); signal.yield() }
    for await _ in signals { return }
}
