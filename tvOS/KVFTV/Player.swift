import AVKit
import KVFKit
import SwiftUI
import TVServices

/// An AVPlayer that says what went wrong, and reports how far it has got.
@Observable
@MainActor
final class StreamPlayer {
    enum Phase: Equatable {
        case loading, ready
        /// `code` is for bug reports; the viewer reads the message.
        case failed(message: String, code: String)
    }

    @ObservationIgnored let player = AVPlayer()
    private(set) var phase: Phase = .loading

    @ObservationIgnored private var live = false
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var timeout: Task<Void, Never>?
    /// Set only once playback is where it should be, so the zero before a resume
    /// seek lands is never saved as the position.
    @ObservationIgnored private var report: ((Double, Double) -> Void)?

    func load(_ url: URL, live: Bool, from start: Double = 0, onProgress: ((Double, Double) -> Void)? = nil) {
        stop()
        self.live = live
        phase = .loading
        try? AVAudioSession.sharedInstance().setCategory(.playback)

        let item = AVPlayerItem(url: url)
        statusObservation = item.observe(\.status) { [weak self] item, _ in
            Task { @MainActor in await self?.statusChanged(item, start: start, onProgress: onProgress) }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] note in
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            Task { @MainActor in self?.fail(error, item: item) }
        }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 10, preferredTimescale: 1), queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.reportProgress() }
        }
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(25))
            guard !Task.isCancelled, let self, self.phase == .loading else { return }
            self.fail(URLError(.timedOut), item: item)
        }
        player.replaceCurrentItem(with: item)
    }

    /// For failures that happen before there is a stream to load.
    func fail(_ error: Error) { fail(error, item: nil) }

    func beginLoading() { phase = .loading }

    func stop() {
        reportProgress()
        report = nil
        timeout?.cancel()
        statusObservation = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func statusChanged(
        _ item: AVPlayerItem, start: Double, onProgress: ((Double, Double) -> Void)?
    ) async {
        guard player.currentItem === item else { return }
        switch item.status {
        case .readyToPlay:
            guard phase == .loading else { return }
            timeout?.cancel()
            if start > 0 {
                // Up to a few seconds early is fine; late would skip something unseen.
                await player.seek(
                    to: CMTime(seconds: start, preferredTimescale: 600),
                    toleranceBefore: CMTime(seconds: 5, preferredTimescale: 1), toleranceAfter: .zero)
                guard player.currentItem === item else { return }
            }
            report = onProgress
            phase = .ready
            player.play()
        case .failed:
            fail(item.error, item: item)
        default:
            break
        }
    }

    private func fail(_ error: Error?, item: AVPlayerItem?) {
        guard item == nil || player.currentItem === item else { return }
        let event = item?.errorLog()?.events.last
        let failure = Failure(error, logComment: event?.errorComment)
        let nsError = error as NSError?
        let code = [nsError.map { "\($0.domain) \($0.code)" }, event.map { "\($0.errorStatusCode)" }]
            .compactMap { $0 }
            .joined(separator: " · ")
        stop()
        phase = .failed(message: failure.message(live: live), code: code)
    }

    private func reportProgress() {
        guard let report, let item = player.currentItem else { return }
        report(player.currentTime().seconds, item.duration.seconds)
    }
}

/// The one full-screen player: on demand, live TV and radio.
struct PlayerScreen: View {
    let playable: Playable

    @State private var stream = StreamPlayer()
    @State private var paused = false
    @State private var attempt = 0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if case .failed(let message, let code) = stream.phase {
                failure(message, code)
            } else if case .live(let channel) = playable, channel.kind == .radio {
                radio(channel)
            } else if stream.phase == .loading {
                ProgressView()
            } else {
                VideoPlayer(player: stream.player).ignoresSafeArea()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A full-screen cover is see-through on tvOS unless it brings its own backdrop.
        .background(Color.black.ignoresSafeArea())
        .task(id: attempt) { await start() }
        .onDisappear {
            stream.stop()
            TVTopShelfContentProvider.topShelfContentDidChange()
        }
        .onExitCommand { dismiss() }
    }

    private func start() async {
        paused = false
        switch playable {
        case .live(let channel):
            stream.load(channel.url, live: true)
        case .watch(let item, let fromStart):
            stream.beginLoading()
            do {
                let url = try await streamURL(for: item)
                guard !Task.isCancelled else { return }
                // A retry carries on from where it broke, even if this began from the start.
                let resume = !fromStart || attempt > 0
                stream.load(
                    url, live: false,
                    from: resume ? WatchProgress.shared.item(id: item.id)?.position ?? 0 : 0
                ) { position, duration in
                    WatchProgress.shared.record(item, position: position, duration: duration)
                }
            } catch {
                guard !Task.isCancelled else { return }
                stream.fail(error)
            }
        }
    }

    private func streamURL(for item: WatchItem) async throws -> URL {
        switch item.source {
        case .show(_, _, let mediaURL): mediaURL
        case .vit(let show, let sid): try await KVFService.shared.vitStream(path: show.path, sid: sid).url
        }
    }

    private func failure(_ message: String, _ code: String) -> some View {
        VStack(spacing: 24) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 80, weight: .light))
            Text("Kundi ikki spæla \(name)").font(.title2).multilineTextAlignment(.center)
            Text(message).foregroundStyle(.secondary)
            HStack(spacing: 30) {
                Button("Royn aftur") { attempt += 1 }
                Button("Aftur") { dismiss() }
            }
            .padding(.top, 20)
            if !code.isEmpty {
                Text("Feilkota: \(code)").font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }

    private var name: String {
        switch playable {
        case .watch(let item, _): "»\(item.title)«"
        case .live(let channel): channel.name
        }
    }

    private func radio(_ channel: Channel) -> some View {
        VStack(spacing: 40) {
            ChannelLogo(channel: channel)
                .frame(width: 440, height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 24))
                .opacity(paused ? 0.5 : 1)
            VStack(spacing: 8) {
                Text(channel.name).font(.title2.weight(.semibold))
                Text(channel.tagline).foregroundStyle(.secondary)
            }
            schedule(channel)
            // Present while loading too: with nothing focusable on screen, the remote's
            // play/pause and back presses never reach this view.
            Button(action: toggleRadio) {
                Label(paused ? "Spæl" : "Steðga", systemImage: paused ? "play.fill" : "pause.fill")
            }
            ProgressView().opacity(stream.phase == .loading && !paused ? 1 : 0)
        }
        .onPlayPauseCommand(perform: toggleRadio)
        .task { if channel.guideKind != nil { await OnAir.shared.follow() } }
    }

    @ViewBuilder
    private func schedule(_ channel: Channel) -> some View {
        let (now, next) = OnAir.shared.nowAndNext(on: channel)
        if now != nil || next != nil {
            VStack(spacing: 8) {
                if let now { Text("Nú: \(now.title)") }
                if let next {
                    Text("Kl. \(next.time): \(next.title)").font(.callout).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
        }
    }

    private func toggleRadio() {
        if paused {
            // Rejoin the broadcast rather than resuming from an old buffer.
            attempt += 1
        } else {
            stream.stop()
            paused = true
        }
    }
}
