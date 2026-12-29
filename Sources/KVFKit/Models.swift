import Foundation

public enum Kind: String, Codable, Hashable, CaseIterable, Sendable {
    case tv, radio

    public var faroese: String { self == .tv ? "Sjónvarp" : "Útvarp" }
}

// MARK: - Live channels

/// KVF live streams. Both TV and radio are HLS from play.kringvarp.fo; the
/// /redirect endpoint resolves to the current edge server, so it stays valid
/// even when the CDN host rotates.
public struct Channel: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let tagline: String
    public let kind: Kind
    public let url: URL

    /// Which of kvf.fo's two schedules covers this channel. The others have none.
    public var guideKind: Kind? {
        switch id {
        case "sjonvarp": .tv
        case "utvarp": .radio
        default: nil
        }
    }
}

public let channels: [Channel] = [
    Channel(
        id: "sjonvarp", name: "KVF Sjónvarp", tagline: "Beinleiðis sjónvarp", kind: .tv,
        url: URL(string: "https://play.kringvarp.fo/redirect/kvf/_definst_/smil:kvf.smil?type=m3u8")!),
    Channel(
        id: "tingvarp", name: "Tingvarp", tagline: "Løgtingið beinleiðis", kind: .tv,
        url: URL(string: "https://play.kringvarp.fo/redirect/tingvarp/_definst_/smil:tingvarp.smil?type=m3u8")!),
    Channel(
        id: "utvarp", name: "Útvarp Føroya", tagline: "Beinleiðis útvarp", kind: .radio,
        url: URL(string: "https://play.kringvarp.fo/redirect/radio/_definst_/radio.stream?type=m3u8")!),
    Channel(
        id: "tingutvarp", name: "Tingútvarp", tagline: "Útvarp úr Løgtinginum", kind: .radio,
        url: URL(string: "https://play.kringvarp.fo/redirect/tingradio/_definst_/tingradio.stream?type=m3u8")!),
]

/// The Apple TV line-up: KVF's own channels plus the other Faroese radio stations.
/// Kept apart from `channels`, which is what the Mac app's sidebar shows.
public let liveLineup: [Channel] = [
    channels[0],
    Channel(
        id: "kvf2", name: "KVF2", tagline: "Beinleiðis sjónvarp", kind: .tv,
        url: URL(string: "https://play.kringvarp.fo/redirect/kvf-2/_definst_/smil:kvf-2.smil?type=m3u8")!),
    channels[1],
    channels[2],
    Channel(
        id: "kvf2-utvarp", name: "KVF2 útvarp", tagline: "Beinleiðis útvarp", kind: .radio,
        url: URL(string: "https://play.kringvarp.fo/redirect/radio2/_definst_/radio2.stream?type=m3u8")!),
    channels[3],
    Channel(
        id: "fm1", name: "FM1", tagline: "Beinleiðis útvarp", kind: .radio,
        url: URL(string: "https://stream-secure.midlar.fo/fm1-128")!),
    Channel(
        id: "voxpop", name: "VoxPop", tagline: "Beinleiðis útvarp", kind: .radio,
        url: URL(string: "https://stream-secure.midlar.fo/voxpop-128")!),
    Channel(
        id: "aldan", name: "Aldan", tagline: "Beinleiðis útvarp", kind: .radio,
        url: URL(string: "https://streaming.radio.co/s4d14b9fcc/listen")!),
    Channel(
        id: "nordlysid", name: "Norðlýsið", tagline: "Beinleiðis útvarp", kind: .radio,
        url: URL(string: "https://liveradio.stream.fo/listen/nordlysid/web")!),
    Channel(
        id: "sjey", name: "Sjey", tagline: "Beinleiðis útvarp", kind: .radio,
        url: URL(string: "https://lurta.sjey.fo/high_aac")!),
    Channel(
        id: "lindin", name: "Lindin", tagline: "Beinleiðis útvarp", kind: .radio,
        url: URL(string: "https://high.lindin.fo/")!),
]

public let defaultChannelID = "sjonvarp"

public func channel(_ id: String) -> Channel? { channels.first { $0.id == id } }

// MARK: - On demand

public struct Show: Identifiable, Hashable, Codable, Sendable {
    public let feedID: String
    public let title: String
    public let kind: Kind

    public var id: String { "\(kind.rawValue):\(feedID)" }

    public init(feedID: String, title: String, kind: Kind) {
        self.feedID = feedID
        self.title = title
        self.kind = kind
    }
}

public struct Episode: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let date: Date?
    public let durationSec: Int
    public let description: String
    public let mediaURL: URL
    public let kind: Kind

    public init(
        id: String, title: String, date: Date?, durationSec: Int, description: String, mediaURL: URL, kind: Kind
    ) {
        self.id = id
        self.title = title
        self.date = date
        self.durationSec = durationSec
        self.description = description
        self.mediaURL = mediaURL
        self.kind = kind
    }
}

public struct ShowEpisodes: Hashable, Codable, Sendable {
    public let feedID: String
    public let title: String
    public let image: URL?
    public let kind: Kind
    public let episodes: [Episode]
}

// MARK: - Programme guide (Skrá)

public struct GuideEntry: Identifiable, Hashable, Sendable {
    public let id = UUID()
    /// "HH:MM"
    public let time: String
    public let title: String
    public let subtitle: String
    public let description: String
    public let image: URL?
    /// Faroe-only viewing/listening restriction.
    public let restricted: Bool

    /// Only rows with something to read are worth expanding. Plenty of entries carry
    /// a generic programme banner and no description; those used to open into nothing
    /// but a large picture.
    public var hasDetail: Bool { !description.isEmpty }
}

public struct GuideDay: Sendable {
    public let kind: Kind
    public let date: String
    public let entries: [GuideEntry]

    public init(kind: Kind, date: String, entries: [GuideEntry]) {
        self.kind = kind
        self.date = date
        self.entries = entries
    }

    /// The programme on air, worked out from the clock.
    ///
    /// kvf.fo marks the current programme in the page itself, but that marker is
    /// baked in when the page is rendered and we cache pages for 15 minutes, so it
    /// drifts — and KVF's own copy is often already behind. Nil unless this is
    /// today's schedule, or when the day has not started yet.
    public func onAir(now: Date = Date()) -> GuideEntry.ID? { nowAndNext(at: now).now?.id }

    /// The programme on air and the one after it. Before the day starts only `next` is set.
    public func nowAndNext(at date: Date = Date()) -> (now: GuideEntry?, next: GuideEntry?) {
        let (now, _, later) = split(at: date)
        return (now, later.first)
    }

    /// Everything still to come today.
    public func upcoming(at date: Date = Date()) -> [GuideEntry] { split(at: date).later }

    /// How much of the programme on air has been sent, 0...1. Nil for the day's last
    /// programme, whose end the schedule does not give.
    public func progress(at date: Date = Date()) -> Double? { split(at: date).progress }

    private func split(at date: Date) -> (now: GuideEntry?, progress: Double?, later: [GuideEntry]) {
        guard self.date == todayDateString(date) else { return (nil, nil, []) }

        let minutesNow = faroeseCalendar.component(.hour, from: date) * 60
            + faroeseCalendar.component(.minute, from: date)

        // Radio days run past midnight — 23:00 is followed by 00:00, which belongs to
        // tomorrow. Carry a day's offset from the wrap so those entries sort last
        // instead of matching every time of day.
        var offset = 0
        var previous = -1
        var onAir: (entry: GuideEntry, start: Int)?

        for (index, entry) in entries.enumerated() {
            guard let start = minutesSinceMidnight(entry.time) else { continue }
            if start < previous { offset += 24 * 60 }
            previous = start

            guard start + offset <= minutesNow else {
                let progress = onAir.map {
                    Double(minutesNow - $0.start) / Double(start + offset - $0.start)
                }
                return (onAir?.entry, progress, Array(entries[index...]))
            }
            onAir = (entry, start + offset)
        }

        return (onAir?.entry, nil, [])
    }
}

private func minutesSinceMidnight(_ time: String) -> Int? {
    let parts = time.split(separator: ":")
    guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
    return hour * 60 + minute
}

// MARK: - VIT (children's section)

public struct VitShow: Identifiable, Hashable, Codable, Sendable {
    /// Path on kvf.fo, e.g. "/vit/sending/sv/snipp-snapp".
    public let path: String
    public let title: String
    public let image: URL?

    public var id: String { path }

    public init(path: String, title: String, image: URL? = nil) {
        self.path = path
        self.title = title
        self.image = image
    }

    // Identity is the path alone. Favourites are stored as JSON, and artwork added
    // later (or a retitled programme) would otherwise stop matching what is starred.
    public static func == (lhs: VitShow, rhs: VitShow) -> Bool { lhs.path == rhs.path }

    public func hash(into hasher: inout Hasher) { hasher.combine(path) }
}

public struct VitEpisode: Identifiable, Hashable, Sendable {
    /// kvf.fo's programme id, used as ?sid= on the show page. Empty when the show
    /// page carries a single programme and no episode list.
    public let sid: String
    public let title: String
    public let date: Date?
    public let image: URL?

    public var id: String { sid.isEmpty ? title : sid }

    public init(sid: String, title: String, date: Date?, image: URL?) {
        self.sid = sid
        self.title = title
        self.date = date
        self.image = image
    }
}

public struct VitShowDetail: Sendable {
    public let show: VitShow
    public let episodes: [VitEpisode]
    public let summary: String
    /// The programme's artwork at full size.
    public let banner: URL?

    var newestDate: Date { episodes.compactMap(\.date).max() ?? .distantPast }
}

/// VIT pages have no podcast feed; the stream is assembled from the JW Player
/// variables the page sets. See `parseVitStream`.
public struct VitStream: Hashable, Sendable {
    public let url: URL
    public let video: Bool
}
