import Foundation
import Observation

/// Only VIT, until a grown-up enters the code. A plain value, so the rules can be
/// checked without the app.
public struct ChildLock: Codable, Equatable, Sendable {
    public private(set) var isOn = false
    /// Four digits. Kept as they are: it holds back a child, not someone reading the disk.
    public var code: String?
    /// Minutes of playing to allow each time it is turned on; nil for no limit.
    public var limit: Int?
    /// Seconds of playing left; nil for no limit.
    public private(set) var left: Double?

    public init() {}

    public var timeIsUp: Bool { isOn && left.map { $0 <= 0 } ?? false }

    /// Never without a code, or there would be no way out again.
    public mutating func turnOn() {
        guard code != nil else { return }
        isOn = true
        left = limit.map { Double($0) * 60 }
    }

    public mutating func turnOff() {
        isOn = false
        left = nil
    }

    /// On top of what is left; nil for no limit. The usual one stays as it was.
    public mutating func allow(minutes: Int?) { left = minutes.map { (left ?? 0) + Double($0) * 60 } }

    public mutating func played(_ seconds: Double) {
        guard isOn, let left, seconds > 0 else { return }
        self.left = max(0, left - seconds)
    }
}

@Observable
@MainActor
public final class ChildMode {
    public static let shared = ChildMode()

    private static let key = "kvf.child"
    private static let maxMisses = 5
    private static let pause: TimeInterval = 30

    public private(set) var lock = ChildLock()
    /// No code is accepted before this, after too many wrong ones.
    public private(set) var blockedUntil: Date?
    @ObservationIgnored private var misses = 0
    /// Played but not yet written down: once a second is more often than it needs saving.
    @ObservationIgnored private var unsaved: Double = 0

    public var isOn: Bool { lock.isOn }

    private init() { reload() }

    /// The Top Shelf process can outlive a change made by the app.
    public func reload() { lock = Storage.load(Self.key) ?? ChildLock() }

    public func change(_ change: (inout ChildLock) -> Void) {
        lock.played(unsaved)
        unsaved = 0
        change(&lock)
        Storage.save(lock, to: Self.key)
    }

    /// Seconds of playing left; nil for no limit.
    public var left: Double? { lock.isOn ? lock.left.map { max(0, $0 - unsaved) } : nil }

    public func played(_ seconds: Double) {
        guard lock.isOn, lock.left != nil else { return }
        unsaved += seconds
        if unsaved >= 10 || left == 0 { change { _ in } }
    }

    public func accepts(_ code: String, now: Date = Date()) -> Bool {
        if let blockedUntil, now < blockedUntil { return false }
        blockedUntil = nil
        if code == lock.code {
            misses = 0
            return true
        }
        misses += 1
        if misses >= Self.maxMisses {
            misses = 0
            blockedUntil = now.addingTimeInterval(Self.pause)
        }
        return false
    }
}
