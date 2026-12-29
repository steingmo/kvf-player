import Foundation
import Observation

/// One on-demand episode, with everything needed to list it and play it again
/// without going back through its programme page.
public struct WatchItem: Codable, Hashable, Identifiable, Sendable {
    public enum Source: Codable, Hashable, Sendable {
        case show(Show, episodeID: String, mediaURL: URL)
        /// VIT stream URLs are resolved from the episode's page at play time.
        case vit(VitShow, sid: String)
    }

    public let source: Source
    public let title: String
    public let image: URL?
    public internal(set) var position: Double = 0
    public internal(set) var duration: Double = 0

    public init(show: Show, episode: Episode, image: URL?) {
        source = .show(show, episodeID: episode.id, mediaURL: episode.mediaURL)
        title = episode.title
        self.image = image
    }

    public init(show: VitShow, episode: VitEpisode) {
        source = .vit(show, sid: episode.sid)
        title = episode.title
        image = episode.image ?? show.image
    }

    public var id: String {
        switch source {
        case .show(let show, let episodeID, _): "\(show.id):\(episodeID)"
        case .vit(let show, let sid): "vit:\(show.path)?\(sid)"
        }
    }

    public var showID: String {
        switch source {
        case .show(let show, _, _): show.id
        case .vit(let show, _): show.path
        }
    }

    public var showTitle: String {
        switch source {
        case .show(let show, _, _): show.title
        case .vit(let show, _): show.title
        }
    }

    public var isVit: Bool {
        if case .vit = source { true } else { false }
    }

    /// Belongs to a radio programme.
    public var isRadio: Bool {
        if case .show(let show, _, _) = source { show.kind == .radio } else { false }
    }

    /// Belongs to a television programme for grown-ups.
    public var isTV: Bool { !isVit && !isRadio }

    /// Sound without a picture. A few radio programmes have episodes on video, and the
    /// other way round, so this goes by the file.
    public var isAudio: Bool {
        guard case .show(_, _, let mediaURL) = source else { return false }
        return ["m4a", "mp3", "aac"].contains(mediaURL.pathExtension.lowercased())
    }

    public var progress: Double { duration > 0 ? min(1, position / duration) : 0 }
}

/// What has been watched and how far. A plain value, so the rules can be checked
/// without a player.
public struct WatchHistory: Codable, Sendable {
    /// Started but not finished, most recent first.
    public private(set) var items: [WatchItem] = []
    /// IDs of finished episodes, most recent first.
    public private(set) var finished: [String] = []

    // tvOS caps an app's defaults at 1 MB, so neither list may grow without bound.
    private static let maxItems = 100
    private static let maxFinished = 1000

    public init() {}

    public mutating func record(_ item: WatchItem, position: Double, duration: Double) {
        guard position.isFinite, duration.isFinite, position >= 0, duration > 0 else { return }
        let known = items.contains { $0.id == item.id }

        // The last few percent are credits.
        if position / duration >= 0.95 {
            items.removeAll { $0.id == item.id }
            finished.removeAll { $0 == item.id }
            finished = Array(([item.id] + finished).prefix(Self.maxFinished))
            return
        }
        // Opening something by mistake should not put it in the row.
        guard known || position >= 30 else { return }

        var updated = item
        updated.position = position
        updated.duration = duration
        items.removeAll { $0.id == item.id }
        items = Array(([updated] + items).prefix(Self.maxItems))
        finished.removeAll { $0 == item.id }
    }

    public mutating func forget(showID: String) { items.removeAll { $0.showID == showID } }

    /// What to play when someone just presses play on a programme. `episodes` are newest
    /// first, as kvf.fo lists them.
    ///
    /// Something half-seen comes first, then the newest one not seen. Except in VIT,
    /// where most programmes tell a story: once one has ended it is watched from its
    /// first part. Elsewhere the oldest episodes are often no longer available at all.
    public func upNext(showID: String, among episodes: [WatchItem], newest: Date?, now: Date = Date()) -> WatchItem? {
        if let started = items.first(where: { $0.showID == showID }) { return started }
        let unseen = episodes.filter { !finished.contains($0.id) }
        let fromFirst = episodes.first?.isVit == true && !isRecent(newest, now: now)
        return (fromFirst ? unseen.last : unseen.first) ?? episodes.first
    }

    /// One entry per programme: the episode watched last.
    public var continueWatching: [WatchItem] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.showID).inserted }
    }
}

/// The episode sent after this one, or nil if it is the latest. `episodes` are newest first.
public func episode(after item: WatchItem, among episodes: [WatchItem]) -> WatchItem? {
    guard let index = episodes.firstIndex(where: { $0.id == item.id }), index > 0 else { return nil }
    return episodes[index - 1]
}

/// Sent within the last two weeks.
public func isRecent(_ date: Date?, now: Date = Date(), days: Double = 14) -> Bool {
    guard let date else { return false }
    return date > now.addingTimeInterval(-days * 24 * 3600)
}

@Observable
@MainActor
public final class WatchProgress {
    public static let shared = WatchProgress()

    private static let key = "kvf.history"

    public private(set) var history = WatchHistory()

    private init() { reload() }

    /// The Top Shelf process can outlive a change made by the app.
    public func reload() { history = Storage.load(Self.key) ?? WatchHistory() }

    public func item(id: String) -> WatchItem? { history.items.first { $0.id == id } }

    public func isFinished(_ item: WatchItem) -> Bool { history.finished.contains(item.id) }

    public func record(_ item: WatchItem, position: Double, duration: Double) {
        history.record(item, position: position, duration: duration)
        Storage.save(history, to: Self.key)
    }

    public func forget(showID: String) {
        history.forget(showID: showID)
        Storage.save(history, to: Self.key)
    }
}

/// Programme artwork, remembered as it is seen. The catalogue has none — it only
/// comes with each programme's own feed — and the Top Shelf cannot wait for that.
@Observable
@MainActor
public final class ShowArtwork {
    public static let shared = ShowArtwork()

    private static let key = "kvf.artwork"

    public private(set) var images: [String: URL] = [:]

    private init() { reload() }

    public func reload() { images = Storage.load(Self.key) ?? [:] }

    public func load(for show: Show) async {
        guard images[show.id] == nil,
              let image = try? await KVFService.shared.episodes(feedID: show.feedID).image
        else { return }
        images[show.id] = image
        Storage.save(images, to: Self.key)
    }
}
