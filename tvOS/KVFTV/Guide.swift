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
            await refresh()
            try? await Task.sleep(for: .seconds(30))
        }
    }

    func refresh() async {
        clock = Date()
        let today = todayDateString(clock)
        // Cached by the service, so this rarely reaches the network.
        async let tv = try? KVFService.shared.guideDay(kind: .tv, date: today)
        async let radio = try? KVFService.shared.guideDay(kind: .radio, date: today)
        if let day = await tv { days[.tv] = day }
        if let day = await radio { days[.radio] = day }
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
    /// Comes after the list itself, since every programme's episodes have to be read.
    @State private var recordings: [GuideEntry.ID: Recording] = [:]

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
                    GuideList(day: day, onAir: day.onAir(now: now), recordings: recordings)
                        .id(day.date)
                        // Again when a programme ends, as it may now be seen again.
                        .task(id: day.onAir(now: now)) {
                            let found = await KVFService.shared.recordings(of: day)
                            if !Task.isCancelled { recordings = found }
                        }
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
        // Coming back from a programme should find the list as it was left.
        if case .loaded(let day) = state, day.date == date { return }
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
    let recordings: [GuideEntry.ID: Recording]

    @State private var expanded: GuideEntry.ID?
    @FocusState private var focused: GuideEntry.ID?

    private var channel: Channel? { liveLineup.first { $0.guideKind == day.kind } }

    var body: some View {
        ScrollViewReader { proxy in
            List(day.entries) { entry in
                Button {
                    if entry.id == onAir, let channel {
                        Router.shared.playing = .live(channel)
                    } else if let recording = recordings[entry.id] {
                        open(recording)
                    } else {
                        toggle(entry)
                    }
                } label: {
                    // A press on the one on air plays it, so its description is always open.
                    GuideRow(
                        entry: entry, onAir: entry.id == onAir, recording: recordings[entry.id],
                        expanded: entry.id == onAir || entry.id == expanded)
                }
                .contextMenu {
                    // A press does something else here, so the description is in the menu.
                    if let recording = recordings[entry.id], entry.id != onAir {
                        if entry.hasDetail {
                            Button(expanded == entry.id ? "Goym tekstin" : "Les um sendingina", systemImage: "text.alignleft") {
                                toggle(entry)
                            }
                        }
                        if case .episode(let item) = recording {
                            Button("Allir partar", systemImage: "list.bullet") { openPage(of: item) }
                        }
                    }
                }
                .focused($focused, equals: entry.id)
            }
            .defaultFocus($focused, onAir ?? day.entries.first?.id)
            .onAppear {
                if let onAir { proxy.scrollTo(onAir, anchor: .center) }
            }
        }
    }

    private func toggle(_ entry: GuideEntry) { expanded = expanded == entry.id ? nil : entry.id }

    private func open(_ recording: Recording) {
        switch recording {
        case .episode(let item): Router.shared.playing = .watch(item, fromStart: false)
        case .show(let show): push(show)
        case .vit(let show): push(show)
        }
    }

    private func openPage(of item: WatchItem) {
        switch item.source {
        case .show(let show, _, _): push(show)
        case .vit(let show, _): push(show)
        }
    }

    /// On top of the schedule, so Back returns to it.
    private func push(_ show: some Hashable) {
        switch day.kind {
        case .tv: Router.shared.livePath.append(show)
        case .radio: Router.shared.liveRadioPath.append(show)
        }
    }
}

private struct GuideRow: View {
    let entry: GuideEntry
    let onAir: Bool
    let recording: Recording?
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
            } else if let recording {
                Group {
                    if case .episode(let item) = recording {
                        Label(item.isAudio ? "Lurta" : "Hygg", systemImage: "play.fill")
                    } else {
                        Label("Partar", systemImage: "list.bullet")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            } else if entry.hasDetail {
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
