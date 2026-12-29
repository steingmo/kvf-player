import Foundation

/// One programme a day at the top of VIT, and none of them again until the others have
/// had their turn. A plain value, so the rules can be checked without a network.
public struct DailyPick: Codable, Equatable, Sendable {
    public private(set) var day = ""
    public private(set) var id: String?
    /// Those that have been shown, or turned out not to be fit for it.
    public private(set) var used: Set<String> = []

    public init() {}

    /// What to try, in order. On a day that already has its programme that one is first.
    public func candidates(among shows: [VitShow], day: String) -> [VitShow] {
        let today = day == self.day ? shows.filter { $0.id == id } : []
        let inSeason = shows.filter { isInSeason($0, day: day) }
        return today + inSeason.filter { !used.contains($0.id) }.shuffled()
    }

    public mutating func choose(_ show: VitShow, day: String) {
        (self.day, id) = (day, show.id)
        used.insert(show.id)
    }

    public mutating func reject(_ show: VitShow) { used.insert(show.id) }

    /// Everyone has been used: start over, though not with the last one.
    public mutating func startOver() { used = id.map { [$0] } ?? [] }
}

/// Christmas programmes are for December, and until the thirteenth day of Christmas.
func isInSeason(_ show: VitShow, day: String) -> Bool {
    guard show.title.lowercased().contains("jól") else { return true }
    let date = day.suffix(5)
    return date >= "12-01" || date <= "01-06"
}

/// Finds the programme of the day.
@MainActor
public final class DailyShow {
    public static let shared = DailyShow()

    private static let key = "kvf.daily"

    private var running: Task<VitShowDetail?, Never>?

    private init() {}

    /// `isFit` says whether it has what it takes to open a page. Those asking at the
    /// same time get the same answer.
    public func find(isFit: @escaping @Sendable (VitShowDetail) async -> Bool) async -> VitShowDetail? {
        if let running { return await running.value }
        let task = Task { await look(isFit) }
        running = task
        let found = await task.value
        running = nil
        return found
    }

    private func look(_ isFit: @Sendable (VitShowDetail) async -> Bool) async -> VitShowDetail? {
        guard let shows = try? await KVFService.shared.vitShows() else { return nil }
        let day = todayDateString()
        var pick: DailyPick = Storage.load(Self.key) ?? DailyPick()
        defer { Storage.save(pick, to: Self.key) }

        for round in 1...2 {
            for show in pick.candidates(among: shows, day: day) {
                // One that cannot be read says nothing about how fit it is.
                guard let detail = try? await KVFService.shared.vitShow(show, complete: false) else { continue }
                if await isFit(detail) {
                    pick.choose(show, day: day)
                    // Now with every episode, since play may start from the first.
                    return (try? await KVFService.shared.vitShow(show)) ?? detail
                }
                pick.reject(show)
            }
            if round == 1 { pick.startOver() }
        }
        return nil
    }
}
