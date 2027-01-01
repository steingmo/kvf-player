import AVKit
import KVFKit
import SwiftUI

// MARK: - Svøvntíð

/// Stops what is playing after a while. Chosen in the player, and kept from one episode
/// or station to the next.
@Observable
@MainActor
final class SleepTimer {
    static let shared = SleepTimer()

    enum Choice: Hashable {
        case off, minutes(Int), afterEpisode

        var title: String {
            switch self {
            case .off: "Sløkt"
            case .minutes(let minutes): "\(minutes) minuttir"
            case .afterEpisode: "Eftir hendan partin"
            }
        }
    }

    private(set) var choice: Choice = .off
    /// Changes once a minute, so that it can be shown.
    private(set) var minutesLeft: Int?
    @ObservationIgnored private var endsAt: Date?

    private init() {}

    static func choices(live: Bool) -> [Choice] {
        [.minutes(15), .minutes(30), .minutes(60)] + (live ? [] : [.afterEpisode]) + [.off]
    }

    func choose(_ choice: Choice) {
        self.choice = choice
        endsAt = if case .minutes(let minutes) = choice { Date().addingTimeInterval(Double(minutes) * 60) } else { nil }
        update()
    }

    var secondsLeft: Double? { endsAt.map { $0.timeIntervalSinceNow } }

    func update() {
        let minutes = secondsLeft.map { max(1, Int(($0 / 60).rounded(.up))) }
        if minutes != minutesLeft { minutesLeft = minutes }
    }

    /// One that ran out while nothing was playing has nothing to stop.
    func dropIfOver() {
        if let secondsLeft, secondsLeft <= 0 { choose(.off) }
    }
}

/// The system's player with the sleep timer among its buttons, which SwiftUI's own
/// `VideoPlayer` has no way to add.
struct VideoScreen: UIViewControllerRepresentable {
    let player: AVPlayer
    let live: Bool
    let choice: SleepTimer.Choice
    let minutesLeft: Int?
    /// For live television.
    let info: LiveInfo?

    struct Shown: Equatable {
        let live: Bool
        let choice: SleepTimer.Choice
        let minutesLeft: Int?
    }

    final class Coordinator {
        var shown: Shown?
        var info: LiveInfo?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
        if let info, context.coordinator.info != info {
            context.coordinator.info = info
            player.currentItem?.externalMetadata = info.metadata
            // Once there it stays, and follows the clock by itself.
            if info.hasSchedule, controller.customInfoViewControllers.isEmpty {
                controller.customInfoViewControllers = [ScheduleStrip.controller(for: info.channel)]
            }
        }
        let shown = Shown(live: live, choice: choice, minutesLeft: minutesLeft)
        guard context.coordinator.shown != shown else { return }
        context.coordinator.shown = shown
        controller.transportBarCustomMenuItems = [
            UIMenu(
                title: minutesLeft.map { "Svøvntíð: \($0) min. eftir" } ?? "Svøvntíð",
                image: UIImage(systemName: choice == .off ? "moon" : "moon.fill"),
                options: .singleSelection,
                children: SleepTimer.choices(live: live).map { option in
                    UIAction(title: option.title, state: option == choice ? .on : .off) { _ in
                        SleepTimer.shared.choose(option)
                    }
                })
        ]
    }
}

/// Dark, since someone may be asleep in front of it.
struct AsleepScreen: View {
    let resume: () -> Void

    var body: some View {
        VStack(spacing: 30) {
            Image(systemName: "moon.fill").font(.system(size: 70, weight: .light))
            Text("Svøvntíðin er úti").font(.system(size: 40, weight: .semibold))
            Button("Halt fram", action: resume).padding(.top, 20)
        }
        .foregroundStyle(.secondary)
        .opacity(0.6)
    }
}
