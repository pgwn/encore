import Foundation

/// Sharper posters for anime. Addons mostly hand out Kitsu's, which are always 390×554 even
/// when they were enlarged from something half that size. AniList's is used instead, or
/// Metahub's where AniList only has a small one too; if neither has it, Kitsu's stays.
///
/// Each title's answer is saved, so it's looked up once and then again every few weeks (a
/// show that's airing gets new artwork). A lookup that fails isn't saved.
@MainActor
final class AnimePosters {
    static let shared = AnimePosters(defaults: ProcessInfo.processInfo.environment["ENCORE_ROUTE"] == nil ? .standard : nil)

    struct Answer: Codable, Equatable {
        /// nil: nothing better than Kitsu's.
        var url: String?
        var at: Date
        var isFresh: Bool { Date().timeIntervalSince(at) < (url == nil ? 7 : 30) * 86400 }
    }

    private static let key = "encore.animePosters"
    /// How long a poster waits for its answer before Kitsu's is shown.
    static let patience: Double = 2
    /// After a failed lookup, how long before asking again.
    private static let rest: Double = 60

    /// nil keeps the answers in memory only (scripted test runs).
    private let defaults: UserDefaults?
    /// Better posters by Kitsu id (nil for none); nil altogether if the lookup failed.
    private let lookUp: @Sendable ([Int]) async -> [Int: String?]?
    private var saved: [Int: Answer]
    private var underWay: [Int: Task<Void, Never>] = [:]
    /// Asked for in the last moment, to go out as one request.
    private var waiting: [Int] = []
    private var batch: Task<Void, Never>?
    private var restingUntil = Date.distantPast

    init(defaults: UserDefaults?, lookUp: @escaping @Sendable ([Int]) async -> [Int: String?]? = AnimePosters.ask) {
        self.defaults = defaults
        self.lookUp = lookUp
        saved = defaults?.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Int: Answer].self, from: $0) } ?? [:]
    }

    /// The poster to show for this address, going by what's known already.
    func known(_ raw: String) -> String {
        Self.kitsuId(raw).flatMap { saved[$0]?.url } ?? raw
    }

    /// Same, looking it up first if it never was. Anything but a Kitsu poster comes straight back.
    func best(_ raw: String) async -> String {
        guard let id = Self.kitsuId(raw) else { return raw }
        prepare([raw])
        if saved[id] == nil, let task = underWay[id] {
            await withinTime(Self.patience, fallback: ()) { await task.value }
        }
        return known(raw)
    }

    /// Starts looking up those that need it, all together.
    func prepare(_ posters: [String]) {
        guard restingUntil < .now else { return }
        for id in posters.compactMap(Self.kitsuId) where underWay[id] == nil && saved[id]?.isFresh != true {
            let task = batch ?? Task {
                // A row's cards all ask at about the same moment.
                try? await Task.sleep(for: .milliseconds(50))
                await sendWaiting()
            }
            batch = task
            waiting.append(id)
            underWay[id] = task
        }
    }

    private func sendWaiting() async {
        let ids = waiting
        waiting = []
        batch = nil
        defer { for id in ids { underWay[id] = nil } }
        for start in stride(from: 0, to: ids.count, by: Self.batchSize) {
            let some = Array(ids[start..<min(start + Self.batchSize, ids.count)])
            guard let found = await lookUp(some) else {
                restingUntil = Date(timeIntervalSinceNow: Self.rest)
                break
            }
            for id in some { saved[id] = Answer(url: found[id] ?? nil, at: Date()) }
        }
        if let data = try? JSONEncoder().encode(saved) { defaults?.set(data, forKey: Self.key) }
    }

    // MARK: Reading addresses

    /// The anime a Kitsu poster belongs to: media.kitsu.app/anime/poster_images/176/medium.jpg
    /// (older ones) or …/anime/48323/poster_image/medium-….jpeg.
    nonisolated static func kitsuId(_ raw: String) -> Int? {
        guard raw.contains("kitsu"), let url = URL(string: raw), url.host?.hasPrefix("media.kitsu.") == true else { return nil }
        let parts = url.pathComponents
        guard parts.count > 3, parts[1] == "anime" else { return nil }
        if parts[2] == "poster_images" { return Int(parts[3]) }
        return parts[3] == "poster_image" ? Int(parts[2]) : nil
    }

    /// AniList's biggest cover, if it is one: for small pictures it gives its 230-pixel
    /// version, which is kept under "medium".
    nonisolated static func sharpCover(_ url: String?) -> String? {
        url.flatMap { $0.contains("/cover/large/") ? $0 : nil }
    }

    // MARK: Asking

    /// AniList's most per page; the id service takes 100.
    private static let batchSize = 50

    private struct IDs: Decodable {
        var anilist: Int?, imdb: String?
        private enum K: CodingKey { case anilist, imdb }
        init(from decoder: Decoder) throws {
            // A title it doesn't know is a null.
            guard let c = try? decoder.container(keyedBy: K.self) else { return }
            anilist = try? c.decode(Int.self, forKey: .anilist)
            imdb = (try? c.decode(String.self, forKey: .imdb)) ?? (try? c.decode([String].self, forKey: .imdb))?.first
        }
    }

    private struct Covers: Decodable {
        struct Cover: Decodable { var extraLarge: String? }
        struct Media: Decodable { var id: Int; var coverImage: Cover? }
        struct Page: Decodable { var media: [Media] }
        struct Body: Decodable { var Page: Page }
        var data: Body
    }

    @Sendable nonisolated static func ask(_ kitsu: [Int]) async -> [Int: String?]? {
        guard let ids: [IDs] = await post("https://arm.haglund.dev/api/v2/ids", kitsu.map { ["kitsu": $0] }),
              ids.count == kitsu.count else { return nil }
        var covers: [Int: String] = [:]
        let anilist = ids.compactMap(\.anilist)
        if !anilist.isEmpty {
            let list = anilist.map(String.init).joined(separator: ",")
            let query = "{ Page(perPage: 50) { media(id_in: [\(list)], type: ANIME) { id coverImage { extraLarge } } } }"
            guard let found: Covers = await post("https://graphql.anilist.co", ["query": query]) else { return nil }
            for m in found.data.Page.media { covers[m.id] = sharpCover(m.coverImage?.extraLarge) }
        }
        var out: [Int: String?] = [:]
        var others: [(Int, String)] = []
        for (id, known) in zip(kitsu, ids) {
            if let cover = known.anilist.flatMap({ covers[$0] }) { out[id] = cover }
            else if let backup = backupPoster(known.imdb) { others.append((id, backup)) }
        }
        await withTaskGroup(of: (Int, String?).self) { group in
            for (id, url) in others { group.addTask { (id, await exists(url) ? url : nil) } }
            for await (id, url) in group { out[id] = url }
        }
        return out
    }

    private nonisolated static func post<T: Decodable>(_ url: String, _ body: Any) async -> T? {
        var req = URLRequest(url: URL(string: url)!)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, resp) = try? await DiscoveryService.session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private nonisolated static func exists(_ url: String) async -> Bool {
        guard let url = URL(string: url) else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 8
        guard let (_, resp) = try? await DiscoveryService.session.data(for: req) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode == 200
    }
}
