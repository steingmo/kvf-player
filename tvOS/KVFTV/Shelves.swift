import KVFKit
import SwiftUI
import TVServices

/// A titled row that scrolls sideways.
struct Shelf<Item: Identifiable, Card: View>: View {
    let title: String
    let items: [Item]
    @ViewBuilder let card: (Item) -> Card

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.weight(.semibold))
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 50) {
                    ForEach(items) { card($0).frame(width: 362) }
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

    var body: some View {
        if !items.isEmpty {
            Shelf(title: "Hygg víðari", items: items) { item in
                Button { Router.shared.playing = .watch(item, fromStart: false) } label: {
                    MediaCard(
                        title: item.showTitle, subtitle: item.title, image: item.image,
                        progress: item.progress, symbol: item.isVit ? vitSymbol : showSymbol)
                }
                .buttonStyle(.card)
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

let vitSymbol = "figure.and.child.holdinghands"
let showSymbol = "play.rectangle"

struct MediaCard: View {
    let title: String
    var subtitle: String?
    let image: URL?
    var progress: Double?
    let symbol: String

    var body: some View {
        VStack(spacing: 0) {
            // A fixed 16:9 box with the image as an overlay, clipped to the box. Sizing
            // the image itself and clipping after let a scaledToFill image lay out at its
            // natural width, which spilled over neighbouring tiles once focus scaled it.
            Color(white: 0.16)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay {
                    CachedImage(url: image) {
                        Image(systemName: symbol)
                            .font(.system(size: 44, weight: .light))
                            .foregroundStyle(.secondary)
                    }
                }
                .clipped()
                .overlay(alignment: .bottom) {
                    if let progress { ProgressBar(value: progress) }
                }

            VStack(spacing: 2) {
                Text(title).lineLimit(subtitle == nil ? 2 : 1)
                if let subtitle {
                    Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .font(.caption)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 70, alignment: .top)
            .padding(.horizontal, 8)
            .padding(.top, 10)
            .background(Color(white: 0.12))
        }
    }
}

struct ProgressBar: View {
    let value: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Color.black.opacity(0.6)
                Color.red.frame(width: proxy.size.width * value)
            }
        }
        .frame(height: 8)
    }
}

// MARK: - Programme links

struct VitLink: View {
    let show: VitShow

    var body: some View {
        NavigationLink(value: show) {
            MediaCard(title: show.title, image: show.image, symbol: vitSymbol)
        }
        .buttonStyle(.card)
        .contextMenu { FavoriteButton(show: .vit(show)) }
    }
}

/// With artwork, which has to be fetched per programme — so for short rows only.
struct ShowCardLink: View {
    let show: Show
    @State private var artwork = ShowArtwork.shared

    var body: some View {
        NavigationLink(value: show) {
            MediaCard(title: show.title, image: artwork.images[show.id], symbol: showSymbol)
        }
        .buttonStyle(.card)
        .contextMenu { FavoriteButton(show: .show(show)) }
        .task { await artwork.load(for: show) }
    }
}

struct ShowTextLink: View {
    let show: Show

    var body: some View {
        NavigationLink(value: show) {
            Text(show.title)
                .font(.callout)
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 90, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 10)
                .background(Color(white: 0.16))
        }
        .buttonStyle(.card)
        .contextMenu { FavoriteButton(show: .show(show)) }
    }
}

enum AnyShow {
    case vit(VitShow), show(Show)
}

struct FavoriteButton: View {
    let show: AnyShow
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
                systemImage: isFavorite ? "heart.fill" : "heart")
        }
    }
}
