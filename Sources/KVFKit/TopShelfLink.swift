import Foundation

/// The links the Top Shelf opens the app with.
public enum TopShelfLink: Equatable, Sendable {
    case play(id: String)
    case show(id: String)

    public static let scheme = "vitogsendingar"

    public init?(url: URL) {
        guard url.scheme == Self.scheme,
              let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "id" })?.value
        else { return nil }
        switch url.host() {
        case "play": self = .play(id: id)
        case "show": self = .show(id: id)
        default: return nil
        }
    }

    public var url: URL? {
        var components = URLComponents()
        components.scheme = Self.scheme
        switch self {
        case .play(let id):
            components.host = "play"
            components.queryItems = [URLQueryItem(name: "id", value: id)]
        case .show(let id):
            components.host = "show"
            components.queryItems = [URLQueryItem(name: "id", value: id)]
        }
        return components.url
    }
}
