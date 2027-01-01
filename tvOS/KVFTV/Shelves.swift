import KVFKit
import SwiftUI
import TVServices

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View { Text(text).font(.system(size: 34, weight: .bold)) }
}

/// A titled row that scrolls sideways.
struct Shelf<Item: Identifiable, Card: View>: View {
    let title: String
    let items: [Item]
    var width: CGFloat = 400
    @ViewBuilder let card: (Item) -> Card

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 40) {
                    ForEach(items) { card($0).frame(width: width) }
                }
                .padding(.vertical, 20)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }
}

struct ContinueShelf: View {
    let items: [WatchItem]
    var width: CGFloat = 400

    var body: some View {
        if !items.isEmpty {
            Shelf(title: items.allSatisfy(\.isRadio) ? "Lurta víðari" : "Hygg víðari", items: items, width: width) { item in
                Button { Router.shared.playing = .watch(item, fromStart: false) } label: {
                    MediaCard(
                        title: item.showTitle, subtitle: item.title, image: item.image,
                        progress: item.progress, symbol: item.symbol)
                }
                .buttonStyle(.borderless)
                .contextMenu {
                    Button("Byrja av nýggjum") { Router.shared.playing = .watch(item, fromStart: true) }
                    Button("Tak burtur", role: .destructive) {
                        WatchProgress.shared.forget(showID: item.showID)
                        TVTopShelfContentProvider.topShelfContentDidChange()
                    }
                }
            }
        }
    }
}

/// "Nýggir partar": the latest from the programmes in Yndis, then KVF's own newest.
struct NewShelf: View {
    let episodes: [NewEpisode]

    var body: some View {
        if !episodes.isEmpty {
            Shelf(title: "Nýggir partar", items: episodes) { new in
                Button { Router.shared.playing = .watch(new.item, fromStart: true) } label: {
                    MediaCard(
                        title: new.item.showTitle, subtitle: subtitle(new), image: new.item.image,
                        symbol: new.item.symbol)
                }
                .buttonStyle(.borderless)
                .contextMenu {
                    switch new.item.source {
                    case .show(let show, _, _):
                        Button("Allir partar", systemImage: "list.bullet") { Router.shared.open(show) }
                        FavoriteButton(show: .show(show))
                    case .vit(let show, _):
                        Button("Allir partar", systemImage: "list.bullet") { Router.shared.open(show) }
                        FavoriteButton(show: .vit(show))
                    }
                }
            }
        }
    }

    private func subtitle(_ new: NewEpisode) -> String {
        let date = formatRecentDate(new.date)
        return new.item.title == new.item.showTitle ? date : "\(date) · \(new.item.title)"
    }
}

let vitSymbol = "figure.and.child.holdinghands"
let showSymbol = "play.rectangle"
let radioSymbol = "radio"

extension WatchItem {
    var symbol: String { isVit ? vitSymbol : isRadio ? radioSymbol : showSymbol }
}

/// A picture with its title underneath. For buttons in the borderless style, which
/// lifts the picture and moves the text out of its way.
struct MediaCard: View {
    let title: String
    var subtitle: String?
    let image: URL?
    var progress: Double?
    var badge: String?
    var seen = false
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // A fixed 16:9 box with the image as an overlay, clipped to the box. Sizing
            // the image itself and clipping after let a scaledToFill image lay out at its
            // natural width, which spilled over neighbouring tiles once focus scaled it.
            Color(white: 0.16)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay {
                    CachedImage(url: image.map(kvfCardImageURL)) {
                        Image(systemName: symbol)
                            .font(.system(size: 44, weight: .light))
                            .foregroundStyle(.secondary)
                    }
                }
                .overlay(alignment: .bottom) {
                    if let progress { ProgressBar(value: progress).padding(16) }
                }
                .overlay(alignment: .topLeading) {
                    if let badge { Badge(text: badge).padding(14) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .hoverEffect(.highlight)

            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 26, weight: .semibold))
                // Kept when empty, so a row's pictures and titles line up.
                HStack(spacing: 12) {
                    Text(subtitle ?? " ")
                    if seen { Image(systemName: "checkmark").accessibilityLabel("Sædd") }
                }
                .font(.system(size: 23))
                .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct Badge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 21, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(kvfRed, in: RoundedRectangle(cornerRadius: 8))
    }
}

struct ProgressBar: View {
    let value: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Color.white.opacity(0.4)
                Color.red.frame(width: proxy.size.width * value)
            }
        }
        .frame(height: 8)
        .clipShape(Capsule())
    }
}

// MARK: - Programme links

struct VitLink: View {
    let show: VitShow

    var body: some View {
        NavigationLink(value: show) {
            MediaCard(title: show.title, image: show.image, symbol: vitSymbol)
        }
        .buttonStyle(.borderless)
        .contextMenu { FavoriteButton(show: .vit(show)) }
    }
}

/// With artwork, which has to be fetched per programme, so only as cards come into view.
struct ShowCardLink: View {
    let show: Show
    @State private var artwork = ShowArtwork.shared

    var body: some View {
        NavigationLink(value: show) {
            MediaCard(title: show.title, image: artwork.images[show.id], symbol: show.kind == .radio ? radioSymbol : showSymbol)
        }
        .buttonStyle(.borderless)
        .contextMenu { FavoriteButton(show: .show(show)) }
        .task { await artwork.load(for: show) }
    }
}

enum AnyShow: Identifiable, Codable, Sendable {
    case vit(VitShow), show(Show)

    var id: String {
        switch self {
        case .vit(let show): show.id
        case .show(let show): show.id
        }
    }

    /// Radio artwork is nearly always the programme's title, drawn in a way that is
    /// often hard to recognise as text.
    var isRadio: Bool {
        if case .show(let show) = self { show.kind == .radio } else { false }
    }

    var title: String {
        switch self {
        case .vit(let show): show.title
        case .show(let show): show.title
        }
    }
}

struct FavoriteButton: View {
    let show: AnyShow
    var symbols = (on: "heart.fill", off: "heart")
    @State private var favorites = Favorites.shared

    private var isFavorite: Bool {
        switch show {
        case .vit(let show): favorites.contains(show)
        case .show(let show): favorites.contains(show)
        }
    }

    var body: some View {
        Button {
            switch show {
            case .vit(let show): favorites.toggle(show)
            case .show(let show): favorites.toggle(show)
            }
            TVTopShelfContentProvider.topShelfContentDidChange()
        } label: {
            Label(
                isFavorite ? "Tak úr Yndis" : "Legg í Yndis",
                systemImage: isFavorite ? symbols.on : symbols.off)
        }
    }
}
