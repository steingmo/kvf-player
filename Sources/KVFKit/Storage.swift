import Foundation

/// Shared by the tvOS app and its Top Shelf extension, which run as separate
/// processes and can only see each other's data through an app group.
public let appGroupID = "group.osanet.rasarum"

enum Storage {
    static let defaults: UserDefaults = {
        #if os(tvOS)
        return UserDefaults(suiteName: appGroupID) ?? .standard
        #else
        return .standard
        #endif
    }()

    static func load<Value: Decodable>(_ key: String) -> Value? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    static func save(_ value: some Encodable, to key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }
}

/// For what is too large for the defaults, which tvOS limits to half a megabyte. The
/// system may clear these, so only for what can be fetched again.
public enum CacheFile {
    private static func url(_ name: String) -> URL {
        URL.cachesDirectory.appending(path: "\(name).json")
    }

    public static func load<Value: Decodable>(_ name: String) -> Value? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    public static func save(_ value: some Encodable, as name: String) {
        try? JSONEncoder().encode(value).write(to: url(name), options: .atomic)
    }
}
