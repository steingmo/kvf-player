import Foundation

/// Where a programme in the schedule can be seen or heard again.
public enum Recording: Sendable {
    case episode(WatchItem)
    /// On demand, but which of its episodes was sent is not certain.
    case show(Show)
    case vit(VitShow)
}

/// An on-demand programme with its episodes, newest first.
public struct RecordedShow: Sendable {
    public struct Part: Sendable {
        let item: WatchItem
        let title: String
        /// "yyyy-MM-dd", as in the schedule.
        let day: String?

        public init(item: WatchItem, date: Date?) {
            self.item = item
            title = titleKey(item.title)
            day = date.map { todayDateString($0) }
        }
    }

    let page: Recording
    let parts: [Part]

    public init(page: Recording, parts: [Part]) {
        self.page = page
        self.parts = parts
    }
}

private func titleKey(_ text: String) -> String {
    let flat = searchKey(text).map { $0.isLetter || $0.isNumber ? $0 : " " }
    return String(flat).split(separator: " ").joined(separator: " ")
}

private func withoutRerunMark(_ title: String) -> String { title.replacing(#/\(e\)/#, with: "") }

/// The programme's own title: without "(e)", "3:5" or a last number.
public func programmeKey(_ title: String) -> String {
    titleKey(withoutRerunMark(title)
        .replacing(#/\(?\d+:\d+\)?/#, with: "")
        .replacing(#/\s\d+\s*$/#, with: ""))
}

/// "3:5" as the title of an episode would have it once flattened.
private func partNumber(_ text: String) -> String? {
    text.firstMatch(of: #/(\d+):(\d+)/#).map { "\($0.1) \($0.2)" }
}

extension GuideDay {
    /// What has been sent, without the programme on air.
    public func past(at now: Date = Date()) -> [GuideEntry] {
        let today = todayDateString(now)
        if date != today { return date < today ? entries : [] }
        let later = Set(upcoming(at: now).map(\.id)), onAir = onAir(now: now)
        return entries.filter { $0.id != onAir && !later.contains($0.id) }
    }

    /// kvf.fo has no link from the schedule to what can be seen again, so it is worked
    /// out from title, day and part number. When in doubt the programme's page is given
    /// rather than an episode that may be the wrong one.
    public func recording(of entry: GuideEntry, among shows: [RecordedShow]) -> Recording? {
        for show in shows {
            if let item = episode(of: entry, in: show) { return .episode(item) }
        }
        return (shows.first { !$0.parts.isEmpty } ?? shows.first)?.page
    }

    private func episode(of entry: GuideEntry, in show: RecordedShow) -> WatchItem? {
        let full = titleKey(withoutRerunMark(entry.title))
        // "Jólakongur 23" names one episode, whenever it was first sent.
        if full != programmeKey(entry.title) {
            let named = show.parts.filter { $0.title == full }
            if let part = named.first(where: { ($0.day ?? "") <= addDays(7, to: date) }) { return part.item }
        }

        if let number = partNumber(entry.title) ?? partNumber(entry.subtitle) {
            // Another season may have the same number.
            let near = addDays(-90, to: date)...addDays(90, to: date)
            if let part = show.parts.first(where: {
                " \($0.title) ".contains(" \(number) ") && $0.day.map(near.contains) == true
            }) { return part.item }
            // An episode that says it is another part is not this one.
            let sameDay = show.parts.filter { $0.day == date }
            return sameDay.count == 1 && sameDay[0].title == programmeKey(entry.title) ? sameDay[0].item : nil
        }

        switch airing(of: entry) {
        case .first:
            let sameDay = show.parts.filter { $0.day == date }
            if sameDay.count == 1 { return sameDay[0].item }
        case .rerunOfEarlierDay:
            let week = addDays(-7, to: date)..<date
            let recent = show.parts.filter { $0.day.map(week.contains) == true }
            if let newest = recent.first, recent.filter({ $0.day == newest.day }).count == 1 { return newest.item }
        case .unknownRerun:
            break
        }

        // A programme that is only one episode, unless it is from another year's.
        let month = addDays(-30, to: date)...addDays(30, to: date)
        if show.parts.count == 1, show.parts[0].day.map(month.contains) == true { return show.parts[0].item }
        return nil
    }

    private enum Airing { case first, rerunOfEarlierDay, unknownRerun }

    private func airing(of entry: GuideEntry) -> Airing {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return .unknownRerun }
        if isNightOrMarked(index) {
            let key = programmeKey(entry.title)
            let sentToday = entries[..<index].indices.contains {
                !isNightOrMarked($0) && programmeKey(entries[$0].title) == key
            }
            return sentToday ? .first : .rerunOfEarlierDay
        }
        return entry.subtitle.localizedCaseInsensitiveContains("endurs") ? .unknownRerun : .first
    }

    /// Marked as sent before, or sent in the night, when nothing is new. That includes
    /// the small hours at the end of a day's schedule.
    private func isNightOrMarked(_ index: Int) -> Bool {
        entries[index].title.contains("(e)") || entries[index].time < "06:00"
    }
}
