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

    /// Set before the first use of `shared`. The lists of programmes are then saved, and
    /// used however old they are, so there is something to show at once. Whoever sets it
    /// looks at `listsFetchedAt` and forces new ones.
    nonisolated(unsafe) public static var keepsLists = false

    private struct Cached<Value> {
        let value: Value
        let fetchedAt: Date

        func valid(for ttl: TimeInterval) -> Bool { Date().timeIntervalSince(fetchedAt) < ttl }
    }

    private struct SavedLists: Codable {
        var catalogue: [Show] = []
        var topics: [Kind: [ShowSection]] = [:]
        var catalogueFetchedAt = Date.distantPast
        var vit: [VitShow] = []
        var vitFront: [VitShow] = []
        var vitFetchedAt = Date.distantPast
    }

    private static let catalogueTTL: TimeInterval = keepsLists ? .infinity : 6 * 60 * 60
    private static let listsFile = "kvf.lists"
    private static let episodesTTL: TimeInterval = 10 * 60
    private static let guideTTL: TimeInterval = 15 * 60  // a live schedule drifts as programmes run over/under

    private var catalogueCache: Cached<[Show]>?
    private var topicsCache: [Kind: Cached<[ShowSection]>] = [:]
    private var vitCache: Cached<[VitShow]>?
    private var vitFront: [VitShow] = []
    // Several pages ask at the same time when the app starts.
    private var catalogueFetch: Task<[Show], Error>?
    private var vitFetch: Task<[VitShow], Error>?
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

    private init() {
        guard Self.keepsLists, let saved: SavedLists = CacheFile.load(Self.listsFile) else { return }
        if !saved.catalogue.isEmpty {
            catalogueCache = Cached(value: saved.catalogue, fetchedAt: saved.catalogueFetchedAt)
            topicsCache = saved.topics.mapValues { Cached(value: $0, fetchedAt: saved.catalogueFetchedAt) }
        }
        if !saved.vit.isEmpty {
            vitCache = Cached(value: saved.vit, fetchedAt: saved.vitFetchedAt)
            vitFront = saved.vitFront
        }
    }

    /// How old the lists are. Nil until there are both.
    public var listsFetchedAt: Date? {
        guard let catalogueCache, let vitCache else { return nil }
        return min(catalogueCache.fetchedAt, vitCache.fetchedAt)
    }

    private func saveLists() {
        guard Self.keepsLists else { return }
        CacheFile.save(
            SavedLists(
                catalogue: catalogueCache?.value ?? [], topics: topicsCache.mapValues(\.value),
                catalogueFetchedAt: catalogueCache?.fetchedAt ?? .distantPast,
                vit: vitCache?.value ?? [], vitFront: vitFront, vitFetchedAt: vitCache?.fetchedAt ?? .distantPast),
            as: Self.listsFile)
    }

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
        if let catalogueFetch { return try await catalogueFetch.value }
        let task = Task { try await fetchCatalogue() }
        catalogueFetch = task
        defer { catalogueFetch = nil }
        return try await task.value
    }

    private func fetchCatalogue() async throws -> [Show] {
        async let hub = fetchText("\(base)/podcast")
        async let tv = try? fetchText(indexPage(.tv))
        async let radio = try? fetchText(indexPage(.radio))

        var kindByTitle: [String: Kind] = [:]
        let pages = [(Kind.tv, await tv), (.radio, await radio)]
        for case (let kind, let html?) in pages {
            kindByTitle.merge(kinds(inIndex: html, kind: kind)) { _, new in new }
        }

        let shows = buildCatalogue(hubHTML: try await hub, kindByTitle: kindByTitle)
        guard !shows.isEmpty else { throw FeedError.layoutChanged("sendingarskránni") }

        catalogueCache = Cached(value: shows, fetchedAt: Date())
        for case (let kind, let html?) in pages {
            keep(parseSections(html, kind: kind, in: shows).topics, for: kind)
        }
        saveLists()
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
        // They usually come with the catalogue.
        let shows = try await catalogue()
        if let cached = topicsCache[kind], cached.valid(for: Self.catalogueTTL) { return cached.value }
        let topics = parseSections(try await fetchText(indexPage(kind)), kind: kind, in: shows).topics
        guard !topics.isEmpty else { throw FeedError.layoutChanged("bólkunum") }
        keep(topics, for: kind)
        saveLists()
        return topics
    }

    private func keep(_ topics: [ShowSection], for kind: Kind) {
        if !topics.isEmpty { topicsCache[kind] = Cached(value: topics, fetchedAt: Date()) }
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

    /// What can be seen or heard again of what this day has already sent. Programmes
    /// whose episodes cannot be read still lead to their page.
    public func recordings(of day: GuideDay, at now: Date = Date()) async -> [GuideEntry.ID: Recording] {
        let past = day.past(at: now)
        guard !past.isEmpty, let shows = try? await catalogue() else { return [:] }
        // Children's programmes come first: their pages in VIT have pictures.
        let vit = day.kind == .tv ? (try? await vitShows()) ?? [] : []

        let wanted = Set(past.map { programmeKey($0.title) })
        let pages = vit.filter { wanted.contains(programmeKey($0.title)) }.map { (programmeKey($0.title), Recording.vit($0)) }
            + shows.filter { $0.kind == day.kind && wanted.contains(programmeKey($0.title)) }
                .map { (programmeKey($0.title), Recording.show($0)) }

        // A few at a time to go easy on kvf.fo.
        var found: [String: [RecordedShow]] = [:]
        for start in stride(from: 0, to: pages.count, by: 8) {
            guard !Task.isCancelled else { return [:] }
            let some = Array(pages[start..<min(start + 8, pages.count)])
            let read = await withTaskGroup(of: (Int, RecordedShow).self) { group in
                for (index, page) in some.enumerated() {
                    group.addTask { (index, RecordedShow(page: page.1, parts: await self.parts(of: page.1))) }
                }
                return await group.reduce(into: [(Int, RecordedShow)]()) { $0.append($1) }
            }
            for (index, show) in read.sorted(by: { $0.0 < $1.0 }) { found[some[index].0, default: []].append(show) }
        }
        return past.reduce(into: [:]) { links, entry in
            links[entry.id] = found[programmeKey(entry.title)].flatMap { day.recording(of: entry, among: $0) }
        }
    }

    private func parts(of page: Recording) async -> [RecordedShow.Part] {
        switch page {
        case .episode: return []
        case .show(let show):
            guard let detail = try? await episodes(feedID: show.feedID) else { return [] }
            return detail.episodes.map {
                .init(item: WatchItem(show: show, episode: $0, image: detail.image), date: $0.date)
            }
        case .vit(let show):
            guard let detail = try? await vitShow(show) else { return [] }
            return detail.episodes.map { .init(item: WatchItem(show: show, episode: $0), date: $0.date) }
        }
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
        if let vitFetch { return try await vitFetch.value }
        let task = Task { try await fetchVitShows() }
        vitFetch = task
        defer { vitFetch = nil }
        return try await task.value
    }

    private func fetchVitShows() async throws -> [VitShow] {
        let html = try await fetchText("\(base)/sjon/vit")
        let shows = parseVitShows(html)
        guard !shows.isEmpty else { throw FeedError.layoutChanged("VIT-skránni") }

        vitCache = Cached(value: shows, fetchedAt: Date())
        vitFront = Array(parseVitPageOrder(html).prefix(6))
        saveLists()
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
