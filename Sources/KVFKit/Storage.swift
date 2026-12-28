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
