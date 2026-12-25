import Foundation

/// Anime broadcast schedules by IMDb id, kept between launches: asking for them all again at
/// every start is slow, and AniList turns down too many questions at once. An answer is used
/// as it is for six hours, since schedules move now and then; after that only until, or
/// unless, a new one comes.
actor AirSchedules {
    struct Entry: Codable, Sendable {
        /// Season → episode → broadcast time.
        var seasons: [Int: [Int: Date]]
        /// The seasons that were asked about, found or not (none are for a show that isn't anime).
        var asked: Set<Int>
        var at: Date

        func answers(_ wanted: Set<Int>, now: Date) -> Bool {
            wanted.isSubset(of: asked) && now.timeIntervalSince(at) < 6 * 3600
        }
    }

    private static let key = "encore.airSchedules"
    /// nil keeps them in memory only (scripted test runs).
    private let suite: UserDefaults?
    private var entries: [String: Entry]

    init(defaults: UserDefaults?) {
        suite = defaults
        entries = defaults?.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    func entry(_ imdb: String) -> Entry? { entries[imdb] }

    func save(_ entry: Entry, for imdb: String) {
        entries[imdb] = entry
        // A show nobody has asked about for two months is over, or not followed any more.
        entries = entries.filter { entry.at.timeIntervalSince($0.value.at) < 60 * 86400 }
        if let suite, let data = try? JSONEncoder().encode(entries) { suite.set(data, forKey: Self.key) }
    }
}
