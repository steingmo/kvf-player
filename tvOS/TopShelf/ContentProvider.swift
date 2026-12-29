import KVFKit
import TVServices

/// "Hygg víðari", "Nýggir partar" and "Yndis" above the app's icon on the home screen. With none
/// to show, tvOS falls back to the static Top Shelf image.
final class ContentProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
        await Self.content()
    }

    @MainActor
    private static func content() async -> (any TVTopShelfContent)? {
        // tvOS keeps this process around between changes the app has made.
        WatchProgress.shared.reload()
        Favorites.shared.reload()
        ShowArtwork.shared.reload()
        NewEpisodes.shared.reload()
        ChildMode.shared.reload()
        let onlyVit = ChildMode.shared.isOn
        // tvOS gives up on a slow answer; then what was found last time will do.
        if !onlyVit { await wait(atMost: 5) { await NewEpisodes.shared.refresh() } }

        let started = WatchProgress.shared.history.continueWatching.filter { $0.isVit || !onlyVit }.prefix(10).map { item in
            let entry = card(id: item.id, title: title(item), image: item.image,
                             link: .play(id: item.id))
            entry.playbackProgress = item.progress
            return entry
        }
        let new = (onlyVit ? NewEpisodes.shared.vitEpisodes : NewEpisodes.shared.episodes).prefix(10).map { new in
            card(id: new.id, title: title(new.item), image: new.item.image,
                 link: .play(id: new.id))
        }
        let favorites = Favorites.shared.vitShows.map {
            card(id: $0.id, title: $0.title, image: $0.image, link: .show(id: $0.id))
        } + (onlyVit ? [] : Favorites.shared.shows).map {
            card(id: $0.id, title: $0.title, image: ShowArtwork.shared.images[$0.id], link: .show(id: $0.id))
        }

        let sections = [("Hygg víðari", started), ("Nýggir partar", new), ("Yndis", favorites)]
            .filter { !$0.1.isEmpty }
            .map { title, items in
                let section = TVTopShelfItemCollection(items: items)
                section.title = title
                return section
            }
        return sections.isEmpty ? nil : TVTopShelfSectionedContent(sections: sections)
    }

    /// Many programmes give every episode the programme's own name.
    private static func title(_ item: WatchItem) -> String {
        item.title == item.showTitle ? item.title : "\(item.showTitle): \(item.title)"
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
