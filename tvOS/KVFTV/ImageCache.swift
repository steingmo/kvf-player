import ImageIO
import KVFKit
import SwiftUI
import Vision

/// Artwork caching for the grids.
///
/// kvf.fo sends ETag and Last-Modified but no Cache-Control, so URLSession has no
/// freshness lifetime to work from and revalidates every image on every launch —
/// which is why tiles visibly reloaded. Programme artwork does not change under a
/// given URL, so cached bytes are used outright when present.
actor ImageLoader {
    static let shared = ImageLoader()

    private let decoded = NSCache<NSURL, UIImage>()
    private static let titledKey = "kvf.titled"
    /// Remembered between launches: looking takes a good while for a pageful, and the
    /// artwork behind a URL is fixed.
    private var titled = UserDefaults.standard.dictionary(forKey: titledKey) as? [String: Bool] ?? [:]
    private var looking: [URL: Task<Void, Never>] = [:]
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]

    private init() {
        // Bounded by bytes rather than count, so a few large images cannot squeeze
        // out the rest of the grid.
        decoded.totalCostLimit = 64 << 20
    }

    func image(for url: URL) async -> UIImage? {
        if let hit = decoded.object(forKey: url as NSURL) { return hit }
        if let running = inFlight[url] { return await running.value }

        let task = Task<UIImage?, Never> {
            var found = await Self.fetch(url)
            // kvf.fo only has the card size of pictures it has shown at that size itself.
            if found == nil, let original = kvfImageURL(url.absoluteString), original != url {
                found = await Self.fetch(original, maxSize: 960)
            }
            guard let image = found else { return nil }

            let cost = Int(image.size.width * image.size.height) * 4
            decoded.setObject(image, forKey: url as NSURL, cost: cost)
            return image
        }

        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        return image
    }

    /// Whether the picture has a title written across it, as much of KVF's artwork does.
    /// A title of our own on top of that cannot be read.
    func hasTitle(_ url: URL) async -> Bool {
        // The small version is enough, and is the one the cards ask about as well.
        let url = kvfCardImageURL(url)
        if titled[url.absoluteString] == nil {
            // Quick once the system has its text model loaded, which can take long the
            // first time. No page waits for that; the answer is then there for the next.
            await wait(atMost: 2) { await self.lookForTitle(url) }
        }
        return titled[url.absoluteString] ?? false
    }

    /// The answer if there is one already, and no title otherwise.
    func isKnownTitled(_ url: URL) -> Bool { titled[kvfCardImageURL(url).absoluteString] ?? false }

    /// Those asking about the same picture share the one look.
    private func lookForTitle(_ url: URL) async {
        if let running = looking[url] { return await running.value }
        let task = Task { await readTitle(url) }
        looking[url] = task
        await task.value
        looking[url] = nil
    }

    private func readTitle(_ url: URL) async {
        guard let image = await image(for: url)?.cgImage else { return }
        // Off the actor, so the grids get their pictures meanwhile.
        let found = await Task.detached { () -> Bool? in
            let request = VNRecognizeTextRequest()
            // The fast level misses the handwriting KVF is fond of.
            request.recognitionLevel = .accurate
            do { try VNImageRequestHandler(cgImage: image).perform([request]) } catch { return nil }
            // Leaves out small print and logos in the corners.
            return request.results?.contains { $0.boundingBox.width > 0.15 && $0.boundingBox.height > 0.05 }
        }.value
        guard let found else { return }
        if titled.count >= 1000 { titled = [:] }
        titled[url.absoluteString] = found
        UserDefaults.standard.set(titled, forKey: Self.titledKey)
    }

    private static func fetch(_ url: URL, maxSize: Int = 1920) async -> UIImage? {
        var request = URLRequest(url: url)
        // Bytes on disk win over a round trip: the artwork behind a URL is fixed.
        request.cachePolicy = .returnCacheDataElseLoad
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return nil }
        return decode(data, maxSize: maxSize)
    }

    /// No larger than the screen: some originals on kvf.fo are over 4700 pixels wide.
    private static func decode(_ data: Data, maxSize: Int) -> UIImage? {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSize,
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
        else { return nil }
        return UIImage(cgImage: image)
    }
}

/// Drop-in for AsyncImage that goes through ImageLoader.
struct CachedImage<Placeholder: View>: View {
    let url: URL?
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            guard let url else { return }
            image = await ImageLoader.shared.image(for: url)
        }
    }
}
