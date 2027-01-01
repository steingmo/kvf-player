import AVKit
import KVFKit
import SwiftUI

// MARK: - The schedule over live television

/// What the player says about the channel it is showing.
struct LiveInfo: Equatable {
    let channel: Channel
    let now: GuideEntry?
    let next: GuideEntry?

    @MainActor init(_ channel: Channel) {
        self.channel = channel
        (now, next) = OnAir.shared.nowAndNext(on: channel)
    }

    var hasSchedule: Bool { now != nil || next != nil }

    /// Shown with the player's own controls: what is on, and what comes next. Without the
    /// description, which would get a tab of its own ahead of the schedule.
    var metadata: [AVMetadataItem] {
        let subtitle: String? = switch (now, next) {
        case (let now?, let next?): "\(now.time)–\(next.time) · Síðani: \(next.title)"
        case (let now?, nil): "Byrjaði kl. \(now.time)"
        case (nil, let next?): "Kl. \(next.time): \(next.title)"
        case (nil, nil): nil
        }
        return [
            (.commonIdentifierTitle, now?.title ?? channel.name),
            (.iTunesMetadataTrackSubTitle, subtitle),
        ].compactMap { (identifier: AVMetadataIdentifier, text: String?) in
            guard let text, !text.isEmpty else { return nil }
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = text as NSString
            // Any language; without one the player leaves it out.
            item.extendedLanguageTag = "und"
            return item
        }
    }
}

/// The rest of the day in a row at the bottom of the picture, which plays on behind it.
/// Swiping down in the player brings it.
struct ScheduleStrip: View {
    let channel: Channel

    static let height: CGFloat = 250

    /// As a tab in the system's player.
    @MainActor static func controller(for channel: Channel) -> UIViewController {
        let controller = UIHostingController(rootView: ScheduleStrip(channel: channel))
        controller.title = "Skráin"
        controller.view.backgroundColor = .clear
        controller.preferredContentSize = CGSize(width: 0, height: height)
        return controller
    }

    var body: some View {
        let now = OnAir.shared.nowAndNext(on: channel).now

        ScrollView(.horizontal) {
            HStack(spacing: 28) {
                if let now {
                    ScheduleCard(entry: now, progress: OnAir.shared.progress(on: channel), onAir: true)
                }
                ForEach(OnAir.shared.upcoming(on: channel)) { ScheduleCard(entry: $0, progress: nil, onAir: false) }
            }
            .padding(.vertical, 20)
        }
        .scrollClipDisabled()
        .frame(height: Self.height)
    }
}

private struct ScheduleCard: View {
    let entry: GuideEntry
    let progress: Double?
    let onAir: Bool

    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                Text(entry.time).monospacedDigit()
                if onAir {
                    Text("Í GONGD")
                        .font(.system(size: 20, weight: .bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 3)
                        .background(kvfRed, in: Capsule())
                }
            }
            .font(.system(size: 26, weight: .semibold))
            Text(entry.title).font(.system(size: 30, weight: .bold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let progress {
                Capsule().fill(.white.opacity(0.3))
                    .overlay(alignment: .leading) {
                        GeometryReader { Capsule().fill(.white).frame(width: $0.size.width * progress) }
                    }
                    .frame(height: 8)
            } else if !entry.subtitle.isEmpty {
                Text(entry.subtitle).font(.system(size: 23)).lineLimit(1).opacity(0.75)
            }
        }
        .foregroundStyle(.white)
        .padding(24)
        .frame(width: 400, height: 200, alignment: .topLeading)
        .background(.black.opacity(focused ? 0.8 : 0.6), in: RoundedRectangle(cornerRadius: 24))
        .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(.white, lineWidth: 4).opacity(focused ? 1 : 0) }
        .scaleEffect(focused ? 1.05 : 1)
        .animation(.easeOut(duration: 0.18), value: focused)
        // Nothing to press, but focus is what moves the row along.
        .focusable()
        .focused($focused)
        .accessibilityElement(children: .combine)
    }
}
