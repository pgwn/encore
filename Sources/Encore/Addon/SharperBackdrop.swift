import CoreGraphics
import Foundation
import ImageIO

/// The backdrop an addon hands out for an anime is TheTVDB's first one, which now and then
/// is a small picture blown up to 1920×1080 (Blue Box's), and AniList's banners are too low
/// to fill a page. When one turns out like that, the first sharp one among the show's
/// others on TheTVDB is shown instead.
///
/// Each picture is judged once and the answer kept. One that can't be judged just now
/// (offline, TheTVDB not answering) is shown as it is, and tried again next time.
actor SharperBackdrop {
    static let shared = SharperBackdrop()

    private static let storeKey = "sharperBackdrops"
    /// Scripted test runs don't write to the real answers.
    private let keeps = ProcessInfo.processInfo.environment["ENCORE_ROUTE"] == nil
    /// Backdrop → the one to show instead, or "" when it's fine (or there's no better one).
    private var known: [String: String]
    private var running: [String: Task<String?, Never>] = [:]
    /// How long a picture is held back while its replacement is found.
    private static let patience: Double = 5
    /// How many of a show's backdrops are looked at.
    private static let most = 8

    private init() {
        known = UserDefaults.standard.dictionary(forKey: Self.storeKey) as? [String: String] ?? [:]
    }

    /// The backdrop to load in place of `url`. `imdb` finds the show when the address
    /// doesn't say which it is. Anything that isn't a show's backdrop comes straight back.
    func source(for url: URL, imdb: String? = nil) async -> URL {
        let raw = url.absoluteString
        if let answer = known[raw] { return answer.isEmpty ? url : URL(string: answer) ?? url }
        guard Self.tvdbSeries(in: url) != nil || imdb != nil else { return url }
        let task = running[raw] ?? Task { await self.judge(url, imdb: imdb) }
        running[raw] = task
        let answer = await withinTime(Self.patience, fallback: nil) { await task.value }
        return answer.flatMap { $0.isEmpty ? nil : URL(string: $0) } ?? url
    }

    private func judge(_ url: URL, imdb: String?) async -> String? {
        let raw = url.absoluteString
        defer { running[raw] = nil }
        guard let now = await Self.picture(url) else { return nil }
        var answer = ""
        if Self.isSoft(now) {
            var series = Self.tvdbSeries(in: url)
            if series == nil, let imdb { series = await DiscoveryService.animeSeriesTVDB(imdb: imdb) }
            if let series {
                guard let others = await Self.backdrops(ofSeries: series) else { return nil }
                for other in others.filter({ $0 != raw }).prefix(Self.most) {
                    if let u = URL(string: other), let image = await Self.picture(u), Self.isSharp(image) { answer = other; break }
                }
            }
        }
        known[raw] = answer
        if keeps { UserDefaults.standard.set(known, forKey: Self.storeKey) }
        return answer
    }

    // MARK: TheTVDB

    /// The series in a TheTVDB backdrop's address: …/banners/v4/series/429934/backgrounds/….jpg,
    /// or the older …/banners/fanart/original/429934-3.jpg.
    static func tvdbSeries(in url: URL) -> Int? {
        guard url.host() == "artworks.thetvdb.com" else { return nil }
        let p = url.pathComponents
        if let i = p.firstIndex(of: "series"), p.count > i + 2, p[i + 2] == "backgrounds" { return Int(p[i + 1]) }
        if let i = p.firstIndex(of: "fanart"), p.count > i + 2, p[i + 1] == "original" {
            return p[i + 2].split(separator: "-").first.flatMap { Int($0) }
        }
        return nil
    }

    /// The backdrops on a series page, in TheTVDB's order.
    static func backdrops(inPage html: String) -> [String] {
        let address = #/https://artworks\.thetvdb\.com/banners/[^"' )<>]+\.(?:jpg|jpeg|png)/#
        var seen = Set<String>()
        return html.matches(of: address).map { String($0.output) }
            .filter { URL(string: $0).flatMap(tvdbSeries) != nil && seen.insert($0).inserted }
    }

    /// nil: the page couldn't be had.
    private static func backdrops(ofSeries id: Int) async -> [String]? {
        guard let url = URL(string: "https://thetvdb.com/dereferrer/series/\(id)"),
              let (data, resp) = try? await DiscoveryService.session.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return backdrops(inPage: String(decoding: data, as: UTF8.self))
    }

    private static func picture(_ url: URL) async -> CGImage? {
        // The app is about to show it, or just did: one download serves both.
        let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad)
        guard let (data, resp) = try? await DiscoveryService.session.data(for: request),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    // MARK: Judging a picture

    /// Blown up from something smaller, or too low to fill a page.
    static func isSoft(_ image: CGImage) -> Bool { image.height < 600 || fineness(image) < 0.24 }
    static func isSharp(_ image: CGImage) -> Bool { image.width >= 1280 && image.height >= 600 && fineness(image) >= 0.35 }

    /// How much of a picture's detail is fine detail: what's lost by halving it, against
    /// what's lost by shrinking it to a tenth. An enlarged picture hardly loses anything
    /// when halved, however busy it is; flat, clean artwork still has its crisp edges.
    static func fineness(_ image: CGImage) -> Double {
        let w = 1920, h = max(1, w * image.height / image.width)
        guard let full = gray(image, w, h) else { return 1 }
        func lost(_ by: Int) -> Double {
            guard let small = gray(full.image, w / by, max(1, h / by)), let back = gray(small.image, w, h) else { return 0 }
            var sum = 0.0
            for i in 0..<(w * h) {
                let d = Double(full.pixels[i]) - Double(back.pixels[i])
                sum += d * d
            }
            return sum.squareRoot()
        }
        let coarse = lost(10)
        return coarse > 0 ? lost(2) / coarse : 1
    }

    private static func gray(_ image: CGImage, _ w: Int, _ h: Int) -> (image: CGImage, pixels: [UInt8])? {
        var pixels = [UInt8](repeating: 0, count: w * h)
        let made: CGImage? = pixels.withUnsafeMutableBytes { buffer in
            guard let c = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
            c.interpolationQuality = .high
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return c.makeImage()
        }
        return made.map { ($0, pixels) }
    }
}
