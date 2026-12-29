import Foundation
import Observation

/// Starred on-demand shows, persisted to UserDefaults and observed by the
/// sidebar, the browse list and the show view.
@Observable
@MainActor
public final class Favorites {
    public static let shared = Favorites()

    private static let key = "kvf.favorites"
    private static let vitKey = "kvf.favorites.vit"

    public private(set) var shows: [Show] = []
    public private(set) var vitShows: [VitShow] = []

    public var isEmpty: Bool { shows.isEmpty && vitShows.isEmpty }

    private init() { reload() }

    public func reload() {
        shows = Storage.load(Self.key) ?? []
        vitShows = Storage.load(Self.vitKey) ?? []
    }

    public func contains(_ show: Show) -> Bool { shows.contains(show) }

    public func toggle(_ show: Show) {
        if let index = shows.firstIndex(of: show) {
            shows.remove(at: index)
        } else {
            shows.append(show)
        }
        Storage.save(shows, to: Self.key)
    }

    public func contains(_ show: VitShow) -> Bool { vitShows.contains(show) }

    public func toggle(_ show: VitShow) {
        if let index = vitShows.firstIndex(of: show) {
            vitShows.remove(at: index)
        } else {
            vitShows.append(show)
        }
        Storage.save(vitShows, to: Self.vitKey)
    }
}

// MARK: - Faroese dates

// Hand-rolled: the guide needs Faroese weekday/month names and we don't want to
// depend on the "fo" locale being present in whatever macOS the user runs.
private let weekdays = [
    "sunnudagur", "mánadagur", "týsdagur", "mikudagur", "hósdagur", "fríggjadagur", "laturdagur",
]
private let months = [
    "januar", "februar", "mars", "apríl", "mai", "juni",
    "juli", "august", "september", "oktober", "november", "desember",
]

/// KVF's schedule is in Faroese time, wherever the viewer's clock happens to be set.
public let faroeseCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Atlantic/Faroe") ?? .gmt
    return calendar
}()

private let isoFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = faroeseCalendar.timeZone
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter
}()

/// "YYYY-MM-DD" for today in the Faroes.
public func todayDateString(_ date: Date = Date()) -> String { isoFormatter.string(from: date) }

public func addDays(_ days: Int, to dateString: String) -> String {
    guard let date = isoFormatter.date(from: dateString),
          let moved = faroeseCalendar.date(byAdding: .day, value: days, to: date)
    else { return dateString }
    return isoFormatter.string(from: moved)
}

/// "15:50", in Faroese time like the schedules.
public func formatClock(_ date: Date) -> String {
    let parts = faroeseCalendar.dateComponents([.hour, .minute], from: date)
    return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
}

/// "mánadagur 18. august" — the guide's day header.
public func formatGuideDate(_ dateString: String) -> String {
    guard let date = isoFormatter.date(from: dateString) else { return dateString }
    let parts = faroeseCalendar.dateComponents([.weekday, .day, .month], from: date)
    guard let weekday = parts.weekday, let day = parts.day, let month = parts.month else { return dateString }
    return "\(weekdays[weekday - 1]) \(day). \(months[month - 1])"
}

/// "9. mai 2017" — when an episode was sent.
public func formatDate(_ date: Date) -> String {
    let parts = faroeseCalendar.dateComponents([.day, .month, .year], from: date)
    guard let day = parts.day, let month = parts.month, let year = parts.year else { return "" }
    return "\(day). \(months[month - 1]) \(year)"
}

/// "í dag", "í gjár" or "26. desember". For the last few weeks, where the year goes without saying.
public func formatRecentDate(_ date: Date, now: Date = Date()) -> String {
    let days = faroeseCalendar.dateComponents(
        [.day], from: faroeseCalendar.startOfDay(for: date), to: faroeseCalendar.startOfDay(for: now)).day
    return switch days {
    case 0: "í dag"
    case 1: "í gjár"
    default: formatDate(date).split(separator: " ").dropLast().joined(separator: " ")
    }
}

/// "1:02:03" / "4:07" — episode durations.
public func formatDuration(_ seconds: Int) -> String {
    guard seconds > 0 else { return "" }
    let (hours, minutes, secs) = (seconds / 3600, (seconds % 3600) / 60, seconds % 60)
    return hours > 0
        ? String(format: "%d:%02d:%02d", hours, minutes, secs)
        : String(format: "%d:%02d", minutes, secs)
}
