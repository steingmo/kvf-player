import KVFKit
import TVServices

/// "Hygg víðari" and "Yndis" above the app's icon on the home screen. With neither
/// to show, tvOS falls back to the static Top Shelf image.
final class ContentProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
        await Self.content()
    }

    @MainActor
    private static func content() -> (any TVTopShelfContent)? {
        // tvOS keeps this process around between changes the app has made.
        WatchProgress.shared.reload()
        Favorites.shared.reload()
        ShowArtwork.shared.reload()

        let started = WatchProgress.shared.history.continueWatching.prefix(10).map { item in
            let entry = card(id: item.id, title: "\(item.showTitle): \(item.title)", image: item.image,
                             link: .play(id: item.id))
            entry.playbackProgress = item.progress
            return entry
        }
        let favorites = Favorites.shared.vitShows.map {
            card(id: $0.id, title: $0.title, image: $0.image, link: .show(id: $0.id))
        } + Favorites.shared.shows.map {
            card(id: $0.id, title: $0.title, image: ShowArtwork.shared.images[$0.id], link: .show(id: $0.id))
        }

        let sections = [("Hygg víðari", started), ("Yndis", favorites)]
            .filter { !$0.1.isEmpty }
            .map { title, items in
                let section = TVTopShelfItemCollection(items: items)
                section.title = title
                return section
            }
        return sections.isEmpty ? nil : TVTopShelfSectionedContent(sections: sections)
    }

    @MainActor
    private static func card(id: String, title: String, image: URL?, link: TopShelfLink) -> TVTopShelfSectionedItem {
        let item = TVTopShelfSectionedItem(identifier: id)
        item.title = title
        item.imageShape = .hdtv
        item.setImageURL(image, for: [.screenScale1x, .screenScale2x])
        if let url = link.url {
            item.displayAction = TVTopShelfAction(url: url)
            item.playAction = TVTopShelfAction(url: url)
        }
        return item
    }
}
