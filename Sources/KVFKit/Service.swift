import Foundation
import OSLog

private let log = Logger(subsystem: "com.steingrimosa.kvf", category: "kvf")

private let base = "https://kvf.fo"

public enum HTTPError: LocalizedError {
    case status(url: URL, code: Int)

    public var errorDescription: String? {
        switch self {
        case .status(let url, let code): "\(url.host() ?? "kvf.fo") svaraði \(code)."
        }
    }
}

/// Fetches and parses everything the app needs from kvf.fo, with the same TTLs
/// the Glaze backend used: 6h for the catalogues, 15 min for the live schedule.
public actor KVFService {
    public static let shared = KVFService()

    private struct Cached<Value> {
        let value: Value
        let fetchedAt: Date

        func valid(for ttl: TimeInterval) -> Bool { Date().timeIntervalSince(fetchedAt) < ttl }
    }

    private static let catalogueTTL: TimeInterval = 6 * 60 * 60
    private static let episodesTTL: TimeInterval = 10 * 60
    private static let guideTTL: TimeInterval = 15 * 60  // a live schedule drifts as programmes run over/under

    private var catalogueCache: Cached<[Show]>?
    private var vitCache: Cached<[VitShow]>?
    private var vitFront: [VitShow] = []
    private var episodesCache: [String: Cached<ShowEpisodes>] = [:]
    private var guideCache: [String: Cached<GuideDay>] = [:]
    private var vitShowCache: [String: Cached<VitShowDetail>] = [:]
    private var vitStreamCache: [String: Cached<VitStream>] = [:]

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.httpAdditionalHeaders = [
            // Some CDN edges reject a default agent string.
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15",
            "Accept": "text/html,application/xhtml+xml,application/xml,*/*",
        ]
        return URLSession(configuration: config)
    }()

    private func fetchData(_ url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw HTTPError.status(url: url, code: http.statusCode)
        }
        return data
    }

    private func fetchText(_ path: String) async throws -> String {
        guard let url = URL(string: path) else { throw FeedError.layoutChanged(path) }
        let data = try await fetchData(url)
        return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
    }

    // MARK: On-demand catalogue

    public func catalogue(force: Bool = false) async throws -> [Show] {
        if !force, let cached = catalogueCache, cached.valid(for: Self.catalogueTTL) { return cached.value }

        async let hub = fetchText("\(base)/podcast")
        async let tv = try? fetchText(indexPage(.tv))
        async let radio = try? fetchText(indexPage(.radio))

        var kindByTitle: [String: Kind] = [:]
        if let html = await tv { kindByTitle.merge(kinds(inIndex: html, kind: .tv)) { _, new in new } }
        if let html = await radio { kindByTitle.merge(kinds(inIndex: html, kind: .radio)) { _, new in new } }

        let shows = buildCatalogue(hubHTML: try await hub, kindByTitle: kindByTitle)
        guard !shows.isEmpty else { throw FeedError.layoutChanged("sendingarskránni") }

        catalogueCache = Cached(value: shows, fetchedAt: Date())
        log.info("Parsed \(shows.count) on-demand shows")
        return shows
    }

    public func episodes(feedID: String) async throws -> ShowEpisodes {
        guard feedID.allSatisfy(\.isNumber), !feedID.isEmpty else { throw FeedError.invalidFeedID(feedID) }
        if let cached = episodesCache[feedID], cached.valid(for: Self.episodesTTL) { return cached.value }

        guard let url = URL(string: "\(base)/podcast/\(feedID)/feed.xml") else {
            throw FeedError.invalidFeedID(feedID)
        }
        let show = try parseFeed(feedID: feedID, xml: try await fetchData(url))
        episodesCache[feedID] = Cached(value: show, fetchedAt: Date())
        return show
    }

    /// What KVF calls the newest on its page for this kind.
    public func newestShows(kind: Kind = .tv) async throws -> [Show] {
        async let html = fetchText(indexPage(kind))
        let shows = parseNewestShows(try await html, kind: kind, in: try await catalogue())
        guard !shows.isEmpty else { throw FeedError.layoutChanged("tí nýggjasta") }
        return shows
    }

    /// The programmes by topic, the way KVF has arranged them.
    public func topics(kind: Kind) async throws -> [ShowSection] {
        async let html = fetchText(indexPage(kind))
        let topics = parseSections(try await html, kind: kind, in: try await catalogue()).topics
        guard !topics.isEmpty else { throw FeedError.layoutChanged("bólkunum") }
        return topics
    }

    private nonisolated func indexPage(_ kind: Kind) -> String { "\(base)/\(kind == .tv ? "sjon" : "ljod")" }

    /// The latest episode of each. Programmes that cannot be read, or whose episodes
    /// have no date, are left out.
    public func newestEpisodes(of shows: [Show], vit: [VitShow]) async -> [NewEpisode] {
        await withTaskGroup(of: NewEpisode?.self) { group in
            for show in shows {
                group.addTask {
                    guard let detail = try? await self.episodes(feedID: show.feedID),
                          let episode = detail.episodes.first, let date = episode.date else { return nil }
                    return NewEpisode(item: WatchItem(show: show, episode: episode, image: detail.image), date: date)
                }
            }
            for show in vit {
                group.addTask {
                    guard let episode = try? await self.vitShow(show, complete: false).episodes.first,
                          let date = episode.date else { return nil }
                    return NewEpisode(item: WatchItem(show: show, episode: episode), date: date)
                }
            }
            var found: [NewEpisode] = []
            for await episode in group { if let episode { found.append(episode) } }
            return found
        }
    }

    /// The latest episode of every VIT programme. VIT has no list of what is new, so each
    /// programme's page is read, a few at a time to go easy on kvf.fo.
    public func newestVitEpisodes() async throws -> [NewEpisode] {
        let shows = try await vitShows()
        var found: [NewEpisode] = []
        for start in stride(from: 0, to: shows.count, by: 8) {
            found += await newestEpisodes(of: [], vit: Array(shows[start..<min(start + 8, shows.count)]))
        }
        guard found.count > shows.count / 2 else { throw FeedError.layoutChanged("VIT-skránni") }
        return found
    }

    /// Every episode of the programme this one belongs to, newest first.
    public func siblings(of item: WatchItem) async throws -> [WatchItem] {
        switch item.source {
        case .show(let show, _, _):
            let detail = try await episodes(feedID: show.feedID)
            return detail.episodes.map { WatchItem(show: show, episode: $0, image: detail.image) }
        case .vit(let show, _):
            return try await vitShow(show).episodes.map { WatchItem(show: show, episode: $0) }
        }
    }

    // MARK: Programme guide

    public func guideDay(kind: Kind, date: String, force: Bool = false) async throws -> GuideDay {
        let key = "\(kind.rawValue):\(date)"
        if !force, let cached = guideCache[key], cached.valid(for: Self.guideTTL) { return cached.value }

        let path = kind == .tv ? "sv" : "uv"
        let entries = parseGuideHTML(try await fetchText("\(base)/nskra/\(path)?date=\(date)"))
        guard !entries.isEmpty else { throw FeedError.layoutChanged("skránni") }

        let day = GuideDay(kind: kind, date: date, entries: entries)
        guideCache[key] = Cached(value: day, fetchedAt: Date())
        return day
    }

    // MARK: VIT

    /// Episode list for one VIT programme. Pages that carry a single programme and no
    /// list get one synthesized entry so the UI has something to play.
    ///
    /// `complete` follows the page's "more" button to the first episode ever sent.
    /// Without it only the newest dozen are fetched.
    public func vitShow(_ show: VitShow, force: Bool = false, complete: Bool = true) async throws -> VitShowDetail {
        if !force, let cached = vitShowCache[show.path], cached.valid(for: Self.episodesTTL) {
            return cached.value
        }

        let html = try await fetchText("\(base)\(show.path)")
        var episodes = parseVitEpisodes(html)

        if episodes.isEmpty, parseVitStream(html) != nil {
            let title = parseVitPageTitle(html)
            episodes = [
                VitEpisode(sid: "", title: title.isEmpty ? show.title : title, date: nil, image: nil)
            ]
        }
        guard !episodes.isEmpty else { throw FeedError.layoutChanged("\(show.title)") }

        var whole = true
        if let more = parseVitMorePath(html) {
            whole = false
            if complete {
                let (older, reachedEnd) = await olderVitEpisodes(more)
                let known = Set(episodes.map(\.id))
                episodes += older.filter { !known.contains($0.id) }
                whole = reachedEnd
            }
        }

        let detail = VitShowDetail(
            show: show, episodes: episodes, summary: parseVitSummary(html), banner: parseVitBanner(html))
        // Part of a list would otherwise pass for all of it until the cache expires.
        if whole { vitShowCache[show.path] = Cached(value: detail, fetchedAt: Date()) }
        return detail
    }

    /// Everything after the first page, a few pages at a time. Stops at the first page
    /// that cannot be read, so the list never has a hole in it.
    private func olderVitEpisodes(_ path: String) async -> (episodes: [VitEpisode], reachedEnd: Bool) {
        let batch = 4
        var episodes: [VitEpisode] = []

        for start in stride(from: 1, through: 57, by: batch) {
            let pages = await withTaskGroup(of: (Int, String?).self) { group in
                for page in start..<start + batch {
                    group.addTask { (page, try? await self.fetchText("\(base)\(path)\(page)")) }
                }
                var pages: [Int: String] = [:]
                for await (page, html) in group { pages[page] = html }
                return pages
            }
            for page in start..<start + batch {
                guard let html = pages[page] else { return (episodes, false) }
                let known = Set(episodes.map(\.id))
                episodes += parseVitEpisodes(html).filter { !known.contains($0.id) }
                if parseVitMorePath(html) == nil { return (episodes, true) }
            }
        }
        return (episodes, true)
    }

    /// Resolves the stream for one VIT programme. The URL is assembled from JW Player
    /// variables on the page, so it needs a fetch per episode rather than coming from
    /// a feed. Pass an empty sid for a page that carries a single programme.
    public func vitStream(path: String, sid: String) async throws -> VitStream {
        let key = "\(path)?\(sid)"
        if let cached = vitStreamCache[key], cached.valid(for: Self.episodesTTL) { return cached.value }

        let suffix = sid.isEmpty ? "" : (path.contains("?") ? "&sid=\(sid)" : "?sid=\(sid)")
        let html = try await fetchText("\(base)\(path)\(suffix)")
        guard let stream = parseVitStream(html) else {
            throw FeedError.layoutChanged("VIT-streyminum")
        }

        vitStreamCache[key] = Cached(value: stream, fetchedAt: Date())
        return stream
    }

    public func vitShows(force: Bool = false) async throws -> [VitShow] {
        if !force, let cached = vitCache, cached.valid(for: Self.catalogueTTL) { return cached.value }

        let html = try await fetchText("\(base)/sjon/vit")
        let shows = parseVitShows(html)
        guard !shows.isEmpty else { throw FeedError.layoutChanged("VIT-skránni") }

        vitCache = Cached(value: shows, fetchedAt: Date())
        vitFront = Array(parseVitPageOrder(html).prefix(6))
        return shows
    }

    /// The programmes KVF has put first on its VIT page, the one with the newest
    /// episode first. Any that cannot be read are left out, and only the newest episodes
    /// of each are included.
    public func vitFeatured() async throws -> [VitShowDetail] {
        _ = try await vitShows()
        let front = vitFront
        let details = await withTaskGroup(of: VitShowDetail?.self) { group in
            for show in front { group.addTask { try? await self.vitShow(show, complete: false) } }
            var details: [VitShowDetail] = []
            for await detail in group { if let detail { details.append(detail) } }
            return details
        }
        return details.sorted { $0.newestDate > $1.newestDate }
    }
}
