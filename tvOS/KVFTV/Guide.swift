import KVFKit
import Observation
import SwiftUI

// MARK: - Skrá

/// What KVF Sjónvarp and Útvarp Føroya are sending right now.
@Observable
@MainActor
final class OnAir {
    static let shared = OnAir()

    private var days: [Kind: GuideDay] = [:]
    private var clock = Date()

    /// Keeps up with the clock for as long as the calling view is on screen.
    /// A schedule that cannot be read is simply left out: the channels still play.
    func follow() async {
        while !Task.isCancelled {
            clock = Date()
            for kind in [Kind.tv, .radio] {
                // Cached by the service, so this rarely reaches the network.
                if let day = try? await KVFService.shared.guideDay(kind: kind, date: todayDateString(clock)) {
                    days[kind] = day
                }
            }
            try? await Task.sleep(for: .seconds(30))
        }
    }

    func nowAndNext(on channel: Channel) -> (now: GuideEntry?, next: GuideEntry?) {
        guard let kind = channel.guideKind, let day = days[kind] else { return (nil, nil) }
        return day.nowAndNext(at: clock)
    }

    func progress(on channel: Channel) -> Double? {
        channel.guideKind.flatMap { days[$0] }?.progress(at: clock)
    }

    func upcoming(on channel: Channel) -> [GuideEntry] {
        channel.guideKind.flatMap { days[$0] }?.upcoming(at: clock) ?? []
    }
}

/// A whole day's schedule. The days are to the left of the list rather than above it,
/// so changing day is one press away from anywhere in a long list.
struct GuideView: View {
    let kind: Kind

    @State private var date = todayDateString()
    @State private var state: Loadable<GuideDay> = .loading
    @State private var now = Date()

    var body: some View {
        HStack(alignment: .top, spacing: 60) {
            VStack(alignment: .leading, spacing: 24) {
                Text(kind == .tv ? "Sjónvarpsskrá" : "Útvarpsskrá").font(.title3.weight(.semibold))
                Text(formatGuideDate(date)).foregroundStyle(.secondary)
                dayButton("Í dag", "calendar") { todayDateString() }
                dayButton("Dagin fyri", "chevron.left") { addDays(-1, to: date) }
                dayButton("Dagin eftir", "chevron.right") { addDays(1, to: date) }
            }
            .frame(width: 420, alignment: .leading)
            .focusSection()

            Group {
                switch state {
                case .loading:
                    LoadingState(message: nil) {}
                case .failed(let message):
                    LoadingState(message: message) { await load() }
                case .loaded(let day):
                    GuideList(day: day, onAir: day.onAir(now: now)).id(day.date)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .focusSection()
        }
        // The tab bar would otherwise float over the list, which opens part-way down.
        .toolbar(.hidden, for: .tabBar)
        .task(id: date) { await load() }
        .task {
            while !Task.isCancelled {
                now = Date()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private func dayButton(_ title: String, _ icon: String, to day: @escaping () -> String) -> some View {
        Button { date = day() } label: {
            Label(title, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func load() async {
        state = .loading
        do {
            let day = try await KVFService.shared.guideDay(kind: kind, date: date)
            guard !Task.isCancelled else { return }
            state = .loaded(day)
        } catch {
            guard !Task.isCancelled else { return }
            state = .failed(loadFailureMessage(error))
        }
    }
}

private struct GuideList: View {
    let day: GuideDay
    let onAir: GuideEntry.ID?

    @State private var expanded: GuideEntry.ID?
    @FocusState private var focused: GuideEntry.ID?

    private var channel: Channel? { liveLineup.first { $0.guideKind == day.kind } }

    var body: some View {
        ScrollViewReader { proxy in
            List(day.entries) { entry in
                Button {
                    if entry.id == onAir, let channel {
                        Router.shared.playing = .live(channel)
                    } else {
                        expanded = expanded == entry.id ? nil : entry.id
                    }
                } label: {
                    // A press on the one on air plays it, so its description is always open.
                    GuideRow(
                        entry: entry, onAir: entry.id == onAir,
                        expanded: entry.id == onAir || entry.id == expanded)
                }
                .focused($focused, equals: entry.id)
            }
            .defaultFocus($focused, onAir ?? day.entries.first?.id)
            .onAppear {
                if let onAir { proxy.scrollTo(onAir, anchor: .center) }
            }
        }
    }
}

private struct GuideRow: View {
    let entry: GuideEntry
    let onAir: Bool
    let expanded: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 30) {
            Text(entry.time).monospacedDigit().foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 16) {
                    Text(entry.title).fontWeight(onAir ? .bold : .regular)
                    if onAir {
                        Text("Í GONGD")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .background(kvfRed, in: Capsule())
                    }
                }
                if !entry.subtitle.isEmpty {
                    Text(entry.subtitle).font(.caption).foregroundStyle(.secondary)
                }
                if entry.restricted {
                    Text("Bert í Føroyum").font(.caption).foregroundStyle(.secondary)
                }
                if expanded, entry.hasDetail {
                    Text(entry.description).font(.caption).padding(.top, 6)
                }
            }
            Spacer(minLength: 0)
            if onAir {
                Label("Spæl", systemImage: "play.fill").font(.caption)
            } else if entry.hasDetail {
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
