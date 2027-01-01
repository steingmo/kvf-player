import Foundation
import KVFKit
import Observation

/// Notices when the lists on screen have become old. An Apple TV keeps an app for days
/// without starting it anew, and the pages keep what they have once it is loaded.
@Observable
@MainActor
final class ListAge {
    static let shared = ListAge()

    private static let maxAge: TimeInterval = 6 * 3600

    /// Goes up when newer lists are ready. A page that has shown an earlier turn loads
    /// again, but keeps what it has until then.
    private(set) var turn = 0

    @ObservationIgnored private var busy = false

    /// Called when the app comes to the front.
    func check() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        // Without any yet, the pages are fetching the first ones. Those from the last
        // time the app was open are shown meanwhile.
        guard let fetchedAt = await KVFService.shared.listsFetchedAt else { return }
        let age = Date().timeIntervalSince(fetchedAt)
        // A new day brings another programme to the top of VIT.
        let newDay = todayDateString(fetchedAt) != todayDateString()
        guard newDay || age < 0 || age > Self.maxAge else { return }
        // The network can take a moment to return after the Apple TV has been asleep.
        for pause in [0, 5, 20] {
            try? await Task.sleep(for: .seconds(pause))
            async let vit = try? KVFService.shared.vitShows(force: true)
            async let shows = try? KVFService.shared.catalogue(force: true)
            let (gotVit, gotShows) = await (vit != nil, shows != nil)
            if gotVit, gotShows {
                turn += 1
                return
            }
        }
    }
}
