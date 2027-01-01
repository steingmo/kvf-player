import AVKit
import KVFKit
import MediaPlayer
import SwiftUI
import TVServices

/// What the system is told about radio and radio programmes.
struct SoundInfo {
    let title: String
    let artist: String
    let live: Bool
    /// Play (true), pause (false), or whichever it is not doing (nil).
    let play: @MainActor (Bool?) -> Void
}

/// An AVPlayer that says what went wrong, and reports how far it has got.
@Observable
@MainActor
final class StreamPlayer {
    enum Phase: Equatable {
        case loading, ready
        /// Played to the end; never for live.
        case ended
        /// `code` is for bug reports; the viewer reads the message.
        case failed(message: String, code: String)
    }

    @ObservationIgnored let player = AVPlayer()
    private(set) var phase: Phase = .loading

    @ObservationIgnored private var live = false
    /// Makes the app the one that is playing, in the system's eyes. AVPlayerViewController
    /// does that for the picture, but the radio screen is our own, and without it the
    /// remote's volume buttons turn the television up and down instead of the AirPlay speaker.
    @ObservationIgnored private var session: MPNowPlayingSession?
    /// Starts over with the next address, while there is one.
    @ObservationIgnored private var tryNext: (() -> Void)?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var failObserver: NSObjectProtocol?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var timeout: Task<Void, Never>?
    /// Set only once playback is where it should be, so the zero before a resume
    /// seek lands is never saved as the position.
    @ObservationIgnored private var report: ((Double, Double) -> Void)?

    /// Plays the first of the addresses that answers.
    func load(
        _ urls: [URL], live: Bool, sound: SoundInfo?, from start: Double = 0, onProgress: ((Double, Double) -> Void)? = nil
    ) {
        stop()
        self.live = live
        phase = .loading
        guard let url = urls.first else { return fail(URLError(.badURL)) }
        let rest = Array(urls.dropFirst())
        tryNext = rest.isEmpty ? nil : { [weak self] in
            self?.load(rest, live: live, sound: sound, from: start, onProgress: onProgress)
        }
        // Radio goes where the viewer sends their music and podcasts, with the AirPlay
        // button. Everything with a picture stays with the television.
        try? AVAudioSession.sharedInstance().setCategory(
            .playback, mode: .default, policy: sound == nil ? .default : .longFormAudio)

        let item = AVPlayerItem(url: url)
        if let sound { announce(sound, item) } else { session = nil }
        statusObservation = item.observe(\.status) { [weak self] item, _ in
            Task { @MainActor in await self?.statusChanged(item, start: start, onProgress: onProgress) }
        }
        failObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] note in
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            Task { @MainActor in self?.fail(error, item: item) }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.finish(item) }
        }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 10, preferredTimescale: 1), queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.reportProgress() }
        }
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(rest.isEmpty ? 25 : 10))
            guard !Task.isCancelled, let self, self.phase == .loading else { return }
            self.fail(URLError(.timedOut), item: item)
        }
        player.replaceCurrentItem(with: item)
    }

    // For the screen without a picture, which has no controls of the system's own.

    var position: Double { player.currentTime().seconds.finite }
    var length: Double { (player.currentItem?.duration.seconds ?? 0).finite }

    /// Rather than waiting for data, or paused.
    var isPlaying: Bool { player.timeControlStatus == .playing }

    /// Also when it was not by our doing, as when an AirPlay speaker goes away.
    var isPaused: Bool { phase == .ready && player.currentItem != nil && player.timeControlStatus == .paused }

    func skip(_ seconds: Double) {
        guard phase == .ready, length > 0 else { return }
        // Short of the end, so a press too many does not finish the episode.
        let target = min(max(0, position + seconds), max(position, length - 5))
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
    }

    /// For failures that happen before there is a stream to load.
    func fail(_ error: Error) { fail(error, item: nil) }

    func beginLoading() { phase = .loading }

    func stop() {
        reportProgress()
        report = nil
        tryNext = nil
        timeout?.cancel()
        statusObservation = nil
        for observer in [failObserver, endObserver].compactMap(\.self) {
            NotificationCenter.default.removeObserver(observer)
        }
        failObserver = nil
        endObserver = nil
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player.pause()
        // One that never answered would otherwise hold up whatever is played next.
        player.currentItem?.asset.cancelLoading()
        player.replaceCurrentItem(with: nil)
    }

    /// When the screen goes away.
    func close() {
        stop()
        session = nil
    }

    private func announce(_ sound: SoundInfo, _ item: AVPlayerItem) {
        item.nowPlayingInfo = [
            MPMediaItemPropertyTitle: sound.title,
            MPMediaItemPropertyArtist: sound.artist,
            MPNowPlayingInfoPropertyIsLiveStream: sound.live,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        guard session == nil else { return }
        let session = MPNowPlayingSession(players: [player])
        session.automaticallyPublishesNowPlayingInfo = true
        let center = session.remoteCommandCenter
        for (command, wanted) in [
            (center.playCommand, true), (center.pauseCommand, false), (center.togglePlayPauseCommand, nil),
        ] as [(MPRemoteCommand, Bool?)] {
            command.addTarget { _ in
                Task { @MainActor in sound.play(wanted) }
                return .success
            }
        }
        if !sound.live {
            for (command, seconds) in [(center.skipBackwardCommand, -30.0), (center.skipForwardCommand, 30.0)] {
                command.preferredIntervals = [30]
                command.addTarget { [weak self] _ in
                    Task { @MainActor in self?.skip(seconds) }
                    return .success
                }
            }
        }
        self.session = session
    }

    private func finish(_ item: AVPlayerItem) {
        guard !live, player.currentItem === item else { return }
        stop()
        phase = .ended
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
            tryNext = nil
            phase = .ready
            player.play()
            _ = await session?.becomeActiveIfPossible()
        case .failed:
            fail(item.error, item: item)
        default:
            break
        }
    }

    private func fail(_ error: Error?, item: AVPlayerItem?) {
        guard item == nil || player.currentItem === item else { return }
        if let tryNext { return tryNext() }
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

private extension Double {
    /// AVPlayer answers with NaN while it does not know.
    var finite: Double { isFinite ? self : 0 }
}

/// The one full-screen player: on demand, live TV and radio.
struct PlayerScreen: View {
    let playable: Playable

    @State private var stream = StreamPlayer()
    @State private var paused = false
    @State private var toggled = Date.distantPast
    @State private var attempt = 0
    /// The episode that took over when the one before it ended.
    @State private var following: WatchItem?
    /// What to offer now that the episode is over.
    @State private var offered: WatchItem?
    /// Whether the sleep timer has stopped it.
    @State private var asleep = false
    @State private var sleep = SleepTimer.shared
    @State private var child = ChildMode.shared
    /// Episodes started without anyone touching the remote.
    @State private var unattended = 0
    @Environment(\.dismiss) private var dismiss

    /// Then it asks instead of carrying on, so a child, or an empty room, is not left
    /// with endless television.
    private static let maxUnattended = 3

    private var current: Playable { following.map { .watch($0, fromStart: false) } ?? playable }

    var body: some View {
        Group {
            if child.lock.timeIsUp {
                TimeUpScreen { attempt += 1 }
            } else if asleep {
                AsleepScreen(resume: wake)
            } else if case .failed(let message, let code) = stream.phase {
                failure(message, code)
            } else if stream.phase == .ended {
                if let offered {
                    NextEpisode(item: offered, countsDown: unattended < Self.maxUnattended) { chosen in
                        unattended = chosen ? 0 : unattended + 1
                        play(offered)
                    } decline: {
                        dismiss()
                    }
                } else {
                    ProgressView()
                }
            } else if case .live(let channel) = current, channel.kind == .radio {
                RadioScreen(channel: channel, state: soundState, toggle: toggleRadio)
            } else if case .watch(let item, _) = current, item.isAudio {
                EpisodeSoundScreen(item: item, state: soundState, stream: stream, toggle: toggleEpisode)
                    .id(item.id)
            } else if stream.phase == .loading {
                ProgressView()
            } else {
                VideoScreen(
                    player: stream.player, live: isLive, choice: sleep.choice, minutesLeft: sleep.minutesLeft,
                    info: liveChannel.map(LiveInfo.init)
                )
                .ignoresSafeArea()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A full-screen cover is see-through on tvOS unless it brings its own backdrop.
        .background(Color.black.ignoresSafeArea())
        .task(id: "\(current.id) \(attempt)") { await start() }
        .task(id: stream.phase) { if stream.phase == .ended { await ended() } }
        .task { await keepTime() }
        // The page behind may be another one than Beinleiðis.
        .task(id: current.id) { if liveChannel?.guideKind != nil { await OnAir.shared.follow() } }
        .onDisappear {
            stream.close()
            if sleep.choice == .afterEpisode { sleep.choose(.off) }
            TVTopShelfContentProvider.topShelfContentDidChange()
        }
        .onExitCommand { dismiss() }
    }

    private var isSound: Bool {
        switch current {
        case .live(let channel): channel.kind == .radio
        case .watch(let item, _): item.isAudio
        }
    }

    private var liveChannel: Channel? { if case .live(let channel) = current { channel } else { nil } }

    private var isLive: Bool { if case .live = current { true } else { false } }

    /// Once a second: what the child's limit and the sleep timer have left, fading the
    /// sound for the last half minute of either.
    private func keepTime() async {
        sleep.dropIfOver()
        while true {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            if stream.isPlaying { child.played(1) }
            sleep.update()
            if isSound, stream.isPaused { paused = true }
            if child.lock.timeIsUp {
                if stream.phase != .ended { stream.stop() }
            } else if let left = sleep.secondsLeft, left <= 0 {
                sleep.choose(.off)
                stream.stop()
                asleep = true
            }
            let left = min(child.left ?? .infinity, sleep.secondsLeft ?? .infinity)
            stream.player.volume = Float(min(1, max(0, left / 30)))
        }
    }

    private func ended() async {
        if sleep.choice == .afterEpisode {
            sleep.choose(.off)
            asleep = true
        } else {
            await offerNext()
        }
    }

    private func wake() {
        asleep = false
        if stream.phase == .ended { Task { await offerNext() } } else { attempt += 1 }
    }

    private func offerNext() async {
        guard case .watch(let item, _) = current,
              let siblings = try? await KVFService.shared.siblings(of: item),
              let next = episode(after: item, among: siblings)
        else { return dismiss() }
        offered = next
    }

    private func play(_ item: WatchItem) {
        stream.beginLoading()
        offered = nil
        attempt = 0
        following = item
    }

    private func start() async {
        paused = false
        guard !child.lock.timeIsUp else { return }
        switch current {
        case .live(let channel):
            stream.load([channel.url], live: true, sound: soundInfo)
        case .watch(let item, let fromStart):
            stream.beginLoading()
            do {
                let urls = try await streamURLs(for: item)
                guard !Task.isCancelled else { return }
                // A retry carries on from where it broke, even if this began from the start.
                let resume = !fromStart || attempt > 0
                stream.load(
                    urls, live: false, sound: soundInfo,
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

    private func streamURLs(for item: WatchItem) async throws -> [URL] {
        switch item.source {
        case .show(_, _, let mediaURL): mediaAddresses(for: mediaURL)
        case .vit(let show, let sid): [try await KVFService.shared.vitStream(path: show.path, sid: sid).url]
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
        switch current {
        case .watch(let item, _): "»\(item.title)«"
        case .live(let channel): channel.name
        }
    }

    private var soundState: SoundState {
        paused ? .paused : stream.phase == .loading ? .loading : .playing
    }

    private var soundInfo: SoundInfo? {
        switch current {
        case .live(let channel) where channel.kind == .radio:
            SoundInfo(title: channel.name, artist: channel.tagline, live: true) { play($0, toggleRadio) }
        case .watch(let item, _) where item.isAudio:
            SoundInfo(title: item.title, artist: item.showTitle, live: false) { play($0, toggleEpisode) }
        default: nil
        }
    }

    /// From outside the screen: a phone, the speaker itself, or Siri.
    private func play(_ wanted: Bool?, _ toggle: () -> Void) {
        // The remote's own button may arrive both here and as a press on the screen.
        guard wanted != !paused, Date().timeIntervalSince(toggled) > 0.5 else { return }
        toggle()
    }

    private func toggleEpisode() {
        guard stream.phase == .ready else { return }
        toggled = Date()
        paused ? stream.player.play() : stream.player.pause()
        paused.toggle()
    }

    private func toggleRadio() {
        toggled = Date()
        if paused {
            // Rejoin the broadcast rather than resuming from an old buffer.
            attempt += 1
        } else {
            stream.stop()
            paused = true
        }
    }
}

/// Shown when an episode has ended: the next one, which starts by itself.
private struct NextEpisode: View {
    let item: WatchItem
    let countsDown: Bool
    /// True if the viewer chose it, false if the time ran out.
    let play: (Bool) -> Void
    let decline: () -> Void

    @State private var secondsLeft = 10
    @FocusState private var playFocused: Bool

    var body: some View {
        HStack(spacing: 80) {
            Color(white: 0.16)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay {
                    CachedImage(url: item.image.map(kvfCardImageURL)) {
                        Image(systemName: item.symbol).font(.system(size: 60, weight: .light))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 28))
                .frame(width: 760)
            VStack(alignment: .leading, spacing: 20) {
                Text(countsDown ? "Næsti partur um \(secondsLeft) sekund" : item.isAudio ? "Vilt tú lurta víðari?" : "Vilt tú hyggja víðari?")
                    .font(.system(size: 34, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Text(item.title).font(.system(size: 60, weight: .heavy)).lineLimit(3).minimumScaleFactor(0.6)
                if item.title != item.showTitle {
                    Text(item.showTitle).font(.system(size: 30)).foregroundStyle(.secondary)
                }
                HStack(spacing: 30) {
                    Button { play(true) } label: { Label("Spæl nú", systemImage: "play.fill") }
                        .focused($playFocused)
                    Button("Nei takk", action: decline)
                }
                .padding(.top, 20)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 90)
        .task {
            playFocused = true
            guard countsDown else { return }
            while secondsLeft > 0 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                secondsLeft -= 1
            }
            play(false)
        }
    }
}
