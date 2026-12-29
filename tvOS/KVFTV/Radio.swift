import AVKit
import KVFKit
import SwiftUI

/// Sound, made to be left on in the room: a picture, the time and what is on. Live radio
/// and radio programmes share it.
struct SoundScreen<Art: View, Details: View, Backdrop: View>: View {
    struct Control: Identifiable {
        let title: String
        var symbol: String?
        let action: () -> Void

        var id: String { title }
    }

    let name: String
    let state: SoundState
    let toggle: () -> Void
    var live = false
    /// The buttons on either side of play/pause.
    var before: [Control] = []
    var after: [Control] = []
    @ViewBuilder let art: () -> Art
    @ViewBuilder let details: () -> Details
    @ViewBuilder let backdrop: () -> Backdrop

    private static var main: String { "main" }

    /// Whether the controls have faded, because nobody has touched the remote for a while.
    @State private var resting = false
    @State private var touches = 0
    @State private var nudge = CGSize.zero
    @State private var sleep = SleepTimer.shared
    @State private var choosingSleep = false
    @FocusState private var focus: String?

    var body: some View {
        HStack(spacing: 90) {
            art()
                .clipShape(RoundedRectangle(cornerRadius: 56))
                .shadow(color: .black.opacity(0.45), radius: 50, y: 24)
                .saturation(state == .paused ? 0.2 : 1)
                .opacity(state == .paused ? 0.6 : 1)
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    clock
                    Spacer().frame(height: 56)
                    station
                    details()
                }
                .foregroundStyle(.white)
                controls.padding(.top, 44)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 120)
        .offset(nudge)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { backdrop().ignoresSafeArea() }
        .animation(.easeInOut(duration: 0.5), value: state)
        .onPlayPauseCommand { touches += 1; toggle() }
        .onMoveCommand { _ in touches += 1 }
        .onChange(of: focus) { touches += 1 }
        .task(id: "\(touches) \(state)") {
            withAnimation(.easeOut(duration: 0.3)) { resting = false }
            guard state == .playing else { return }
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            withAnimation(.easeInOut(duration: 1.5)) { resting = true }
        }
        .task {
            // Never quite still, so nothing burns into the television.
            while true {
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                withAnimation(.easeInOut(duration: 8)) {
                    nudge = CGSize(width: .random(in: -24...24), height: .random(in: -24...24))
                }
            }
        }
        .defaultFocus($focus, Self.main)
        // Not on appearing: when one episode follows another, the buttons are not there yet.
        .task { focus = Self.main }
        // Otherwise the screen saver would cover it after a few minutes.
        .onChange(of: state, initial: true) { UIApplication.shared.isIdleTimerDisabled = state == .playing }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var clock: some View {
        TimelineView(.everyMinute) { context in
            VStack(alignment: .leading, spacing: 0) {
                Text(formatClock(context.date))
                    .font(.system(size: 190, weight: .thin))
                    .contentTransition(.numericText())
                    // Its line is far taller than its figures.
                    .padding(.vertical, -26)
                    .padding(.leading, -8)
                Text(formatGuideDate(todayDateString(context.date)))
                    .font(.system(size: 34, weight: .medium))
                    .opacity(0.75)
            }
        }
    }

    private var station: some View {
        HStack(spacing: 18) {
            Image(systemName: state == .paused ? "pause.fill" : "waveform")
                .symbolEffect(.variableColor.iterative, isActive: state == .playing)
                .frame(width: 44)
            Text(name).lineLimit(1)
            if state == .loading { ProgressView().scaleEffect(0.7) }
        }
        .font(.system(size: 34, weight: .bold))
    }

    /// Always there, if not always seen: with nothing to focus, the remote's play/pause
    /// and back presses never reach this view.
    private var controls: some View {
        VStack(alignment: .leading, spacing: 24) {
            mainControls.fixedSize().focusSection()
            // A row of their own when there is no room beside the others.
            if !before.isEmpty {
                // Full width, so pressing down from any button above lands here.
                HStack(spacing: 20) { extras }.frame(maxWidth: .infinity, alignment: .leading).focusSection()
            }
        }
        .confirmationDialog("Svøvntíð", isPresented: $choosingSleep, titleVisibility: .visible) {
            ForEach(SleepTimer.choices(live: live), id: \.self) { choice in
                Button(choice == sleep.choice ? "\(choice.title) ✓" : choice.title) { sleep.choose(choice) }
            }
            Button("Aftur", role: .cancel) {}
        }
        .lineLimit(1)
        .opacity(resting ? 0.011 : 1)
    }

    @ViewBuilder private var extras: some View {
        Button { press { choosingSleep = true } } label: {
            HStack(spacing: 12) {
                Image(systemName: sleep.choice == .off ? "moon" : "moon.fill")
                if let minutes = sleep.minutesLeft { Text("\(minutes) min.").monospacedDigit() }
            }
        }
        .focused($focus, equals: "sleep")
        .accessibilityLabel("Svøvntíð")
        // The system draws it larger than the other buttons.
        AirPlayButton().frame(width: 96, height: 86).scaleEffect(0.77).frame(width: 74, height: 66)
    }

    private var mainControls: some View {
        HStack(spacing: 20) {
            ForEach(before) { button($0) }
            Button { press(toggle) } label: {
                Label(state == .paused ? "Spæl" : "Steðga", systemImage: state == .paused ? "play.fill" : "pause.fill")
            }
            .focused($focus, equals: Self.main)
            ForEach(after) { button($0) }
            if before.isEmpty { extras }
        }
    }

    private func button(_ control: Control) -> some View {
        Button { press(control.action) } label: {
            if let symbol = control.symbol {
                Label(control.title, systemImage: symbol).labelStyle(.iconOnly)
            } else {
                Text(control.title)
            }
        }
        .focused($focus, equals: control.id)
    }

    /// The first press only brings the buttons back.
    private func press(_ action: () -> Void) {
        if !resting { action() }
        touches += 1
    }
}

/// The system's own button and list of speakers. What is chosen there holds for radio, see
/// `StreamPlayer.load`.
private struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        view.accessibilityLabel = "AirPlay"
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

enum SoundState { case loading, playing, paused }

/// A station, live.
struct RadioScreen: View {
    let channel: Channel
    let state: SoundState
    let toggle: () -> Void

    var body: some View {
        SoundScreen(name: channel.name, state: state, toggle: toggle, live: true) {
            ChannelLogo(channel: channel, scale: ChannelLogo.isKVF(channel) ? 2.6 : 1.8)
                .frame(width: 560, height: 560)
        } details: {
            OnNow(channel: channel)
        } backdrop: {
            Glow(colors: channel.colors, moves: state == .playing)
        }
        .task { if channel.guideKind != nil { await OnAir.shared.follow() } }
    }
}

/// An episode of a radio programme.
struct EpisodeSoundScreen: View {
    let item: WatchItem
    let state: SoundState
    let stream: StreamPlayer
    let toggle: () -> Void

    var body: some View {
        SoundScreen(
            name: item.showTitle, state: state, toggle: toggle,
            before: [
                .init(title: "−5 min.") { stream.skip(-300) },
                .init(title: "30 sekund aftur", symbol: "gobackward.30") { stream.skip(-30) },
            ],
            after: [
                .init(title: "30 sekund fram", symbol: "goforward.30") { stream.skip(30) },
                .init(title: "+5 min.") { stream.skip(300) },
            ]
        ) {
            Color(white: 0.16)
                .frame(width: 720, height: 405)
                .overlay { picture }
        } details: {
            VStack(alignment: .leading, spacing: 26) {
                Text(item.title)
                    .font(.system(size: 52, weight: .heavy))
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let (position, length) = (stream.position, stream.length)
                    HStack(spacing: 20) {
                        Text(position > 0 ? formatDuration(Int(position)) : "0:00")
                        TimeBar(value: length > 0 ? position / length : 0)
                        Text(formatDuration(Int(length)))
                    }
                    .font(.system(size: 28, weight: .medium))
                    .monospacedDigit()
                }
                // Neither is known before the episode has been opened.
                .opacity(state == .loading ? 0 : 1)
            }
            .padding(.top, 14)
        } backdrop: {
            ZStack {
                Color.black
                // As an overlay, so the image's own size never reaches the layout.
                Color.clear.overlay { picture.blur(radius: 90) }.clipped().opacity(0.55)
                Color.black.opacity(0.35)
            }
            .accessibilityHidden(true)
        }
    }

    private var picture: some View {
        CachedImage(url: item.image.map(kvfCardImageURL)) {
            Image(systemName: item.symbol).font(.system(size: 90, weight: .light)).foregroundStyle(.white)
        }
    }
}

private struct TimeBar: View {
    let value: Double

    var body: some View {
        Capsule().fill(.white.opacity(0.25))
            .overlay(alignment: .leading) {
                GeometryReader { Capsule().fill(.white).frame(width: $0.size.width * min(1, max(0, value))) }
            }
            .frame(width: 460, height: 8)
    }
}

/// What the station is sending, for the one KVF has a schedule for.
private struct OnNow: View {
    let channel: Channel

    var body: some View {
        let (now, next) = OnAir.shared.nowAndNext(on: channel)

        VStack(alignment: .leading, spacing: 22) {
            Text(now?.title ?? channel.tagline)
                .font(.system(size: now == nil ? 34 : 60, weight: now == nil ? .medium : .heavy))
                .opacity(now == nil ? 0.75 : 1)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
            if let now, let next, let progress = OnAir.shared.progress(on: channel) {
                HStack(spacing: 20) {
                    Text(now.time)
                    TimeBar(value: progress)
                    Text(next.time)
                }
                .monospacedDigit()
            }
            if let next {
                Text("Kl. \(next.time): \(next.title)").lineLimit(1).opacity(0.75)
            }
        }
        .font(.system(size: 28, weight: .medium))
        .padding(.top, 14)
    }
}

/// The station's colours, drifting slowly over black.
private struct Glow: View {
    let colors: (Color, Color)
    let moves: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Slow enough that a few pictures a second is plenty.
        TimelineView(.animation(minimumInterval: 1 / 15, paused: !moves || reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate / 14

            GeometryReader { proxy in
                let size = proxy.size
                ZStack {
                    Color.black
                    blob(colors.0, size.width * 1.1)
                        .position(x: size.width * (0.2 + 0.12 * cos(time)), y: size.height * (0.35 + 0.2 * sin(time * 0.8)))
                    blob(colors.1, size.width * 0.95)
                        .position(x: size.width * (0.8 + 0.1 * sin(time * 0.7)), y: size.height * (0.8 + 0.2 * cos(time * 0.9)))
                    // Keeps white text readable on the light colours.
                    Color.black.opacity(0.25)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func blob(_ color: Color, _ width: CGFloat) -> some View {
        RadialGradient(colors: [color.opacity(0.8), color.opacity(0)], center: .center, startRadius: 0, endRadius: width / 2)
            .frame(width: width, height: width)
    }
}

private extension Channel {
    /// From the station's logo.
    var colors: (Color, Color) {
        func rgb(_ red: Double, _ green: Double, _ blue: Double) -> Color {
            Color(red: red / 255, green: green / 255, blue: blue / 255)
        }
        return switch id {
        case "fm1": (rgb(70, 140, 180), rgb(16, 50, 90))
        case "voxpop": (rgb(225, 80, 20), rgb(110, 25, 10))
        case "aldan": (rgb(100, 45, 190), rgb(200, 100, 20))
        case "nordlysid": (rgb(11, 120, 190), rgb(10, 130, 110))
        case "sjey": (rgb(165, 45, 125), rgb(60, 60, 110))
        case "lindin": (rgb(35, 65, 95), rgb(165, 25, 55))
        default: (kvfRed, rgb(90, 15, 45))
        }
    }
}
