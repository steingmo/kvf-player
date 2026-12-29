import KVFKit
import SwiftUI

let kvfRed = Color(red: 0.7, green: 0.13, blue: 0.11)

/// Artwork across the top of a page, fading into the page on the left, where the
/// text is, and at the bottom, where the rows are.
struct HeroBackdrop: View {
    let url: URL?
    var look = Look.classic
    /// Known to have its title written on it, so there is no need to look for one.
    var titled = false
    /// Whether to look for a title in the picture. The simple look writes across it and
    /// always does; the other one writes mostly beside it.
    var checksTitle = false

    /// The simple look fills the screen.
    private var height: CGFloat { look == .simple ? 1080 : 860 }
    /// Narrower than this looks blurred across a whole television.
    nonisolated static let sharpWidth: CGFloat = 1000

    @State private var image: UIImage?
    @State private var hasTitle = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            pageBackground
            if let image {
                Group {
                    if !hasTitle, image.size.width >= Self.sharpWidth, image.size.width > image.size.height {
                        fill(image)
                    } else {
                        fill(image).blur(radius: 50).opacity(0.5)
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 960, height: 540)
                            .mask(LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .center))
                            .mask(LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0), .init(color: .black, location: 0.25),
                                    .init(color: .black, location: 0.75), .init(color: .clear, location: 1),
                                ], startPoint: .top, endPoint: .bottom))
                            .padding(.top, 60)
                    }
                }
                // One picture fades into the next.
                .id(image)
                .transition(.opacity)
            }
            shade
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .clipped()
        .accessibilityHidden(true)
        .task(id: url) {
            guard let url else { return image = nil }
            let loaded = await ImageLoader.shared.image(for: url)
            let hasTitle = look == .simple || checksTitle ? (titled ? true : await ImageLoader.shared.hasTitle(url)) : false
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.3)) {
                image = loaded
                self.hasTitle = hasTitle
            }
        }
    }

    @ViewBuilder private var shade: some View {
        switch look {
        case .classic:
            LinearGradient(
                stops: [
                    .init(color: pageBackground.opacity(0.94), location: 0),
                    .init(color: pageBackground.opacity(0.78), location: 0.34),
                    .init(color: .clear, location: 0.66),
                ], startPoint: .leading, endPoint: .trailing)
            LinearGradient(
                stops: [
                    .init(color: pageBackground.opacity(0.4), location: 0),
                    .init(color: .clear, location: 0.2),
                    .init(color: .clear, location: 0.45),
                    .init(color: pageBackground, location: 0.95),
                ], startPoint: .top, endPoint: .bottom)
        case .simple:
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .leading, endPoint: .center)
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.35),
                    .init(color: .black.opacity(0.5), location: 0.7),
                    .init(color: .black, location: 1),
                ], startPoint: .top, endPoint: .bottom)
        }
    }

    private func fill(_ image: UIImage) -> some View {
        // As an overlay, so the image's own size never reaches the layout.
        Color.clear
            .overlay(alignment: .top) { Image(uiImage: image).resizable().scaledToFill() }
            .clipped()
    }
}

/// A scrolling page that opens with a hero: title, a few lines and the buttons.
struct HeroPage<Buttons: View, Content: View>: View {
    let title: String
    let text: String
    let caption: String?
    let image: URL?
    /// What the play button starts, and whether it says which episode that is.
    let play: WatchItem?
    let namesEpisode: Bool
    /// Moves focus to the play button once the page is there. While an episode list
    /// loads nothing can hold focus, and it does not come back by itself. Not for a
    /// tab's own page, which would take it from the tab bar.
    var takesFocus = true
    var checksTitle = false
    /// The buttons after the play button.
    @ViewBuilder let buttons: () -> Buttons
    @ViewBuilder let content: () -> Content

    @FocusState private var playFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 50) {
                VStack(alignment: .leading, spacing: 24) {
                    Text(title)
                        .font(.system(size: 84, weight: .heavy))
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                    if !text.isEmpty {
                        Text(text).font(.system(size: 30)).lineLimit(3).foregroundStyle(.white.opacity(0.9))
                    }
                    if let caption {
                        Text(caption).font(.system(size: 26, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 30) {
                        if let play {
                            PlayButton(item: play, named: namesEpisode).focused($playFocused)
                        }
                        buttons()
                    }
                    .padding(.top, 10)
                }
                .frame(width: 880, alignment: .leading)
                .frame(height: 420, alignment: .bottomLeading)
                // Full width, so pressing up from any card in the first row lands here.
                .frame(maxWidth: .infinity, alignment: .leading)
                .focusSection()
                // Wherever focus comes from, not the button that happens to be nearest.
                .defaultFocus($playFocused, true, priority: .userInitiated)
                content()
            }
            .padding(.horizontal, 90)
            .padding(.top, 120)
            .padding(.bottom, 80)
            .background(alignment: .top) { HeroBackdrop(url: image, checksTitle: checksTitle) }
        }
        .task { if takesFocus { playFocused = true } }
        .scrollClipDisabled()
        .background(pageBackground)
        .ignoresSafeArea()
    }
}

/// Plays what `WatchHistory.upNext` picked.
struct PlayButton: View {
    let item: WatchItem
    /// Whether to say which episode it is; pointless when there is only one.
    let named: Bool

    @State private var progress = WatchProgress.shared

    var body: some View {
        let started = progress.item(id: item.id) != nil
        Button { Router.shared.playing = .watch(item, fromStart: false) } label: {
            Label(
                (started ? "Halt fram" : "Spæl") + (named ? ": \(item.title)" : ""),
                systemImage: "play.fill")
                .lineLimit(1)
        }
    }
}

extension WatchProgress {
    /// "8 min. eftir" for something half-seen.
    func remaining(_ item: WatchItem) -> String? {
        guard let saved = self.item(id: item.id), saved.duration > saved.position else { return nil }
        return "\(Int(((saved.duration - saved.position) / 60).rounded(.up))) min. eftir"
    }
}
