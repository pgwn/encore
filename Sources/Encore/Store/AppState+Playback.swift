import AppKit
import Foundation
import SwiftUI

extension AppState {
    // MARK: Playback

    /// True while this title/episode is being started.
    func isStarting(_ videoId: String) -> Bool {
        playStatus?.phase == .working && playStatus?.videoId == videoId
    }

    private func stagePlayer(meta: Meta, video: Video?) {
        guard playback == nil, !settings.passthrough, !settings.exclusiveAudio else { return }
        let asked = audioLanguages(original: originalLanguages.known(meta) ?? OriginalLanguage.guess(meta))
        let saved = watch.trackChoice(for: meta.id)?.audio
        let languages = saved.map { (languageCodes($0) + [asked].compactMap { $0 }).joined(separator: ",") } ?? asked
        startingPlayer = StartingPlayer(settings: settings,
            position: watch.resumePosition(metaId: meta.id, videoId: video?.id ?? meta.id), languages: languages)
    }

    /// Finds streams and plays the first one that checks out. Progress and failures
    /// show in the status panel, which can cancel it.
    func requestPlay(meta: Meta, video: Video?, preferBingeGroup: String? = nil, comingUp: Bool = false) {
        playTask?.cancel()
        startingPlayer = nil
        playTask = Task { await startPlayback(meta: meta, video: video, preferBingeGroup: preferBingeGroup, comingUp: comingUp) }
    }

    /// Plays one stream the user picked, after checking it.
    func requestPlay(meta: Meta, video: Video?, stream: StreamItem, alternatives: [StreamItem]) {
        playTask?.cancel()
        startingPlayer = nil
        playTask = Task {
            guard !Task.isCancelled else { return }
            playStatus = PlayStatus(meta: meta, video: video, message: "Checking stream…", detail: stream.oneLine)
            lookUpLanguage(for: meta)
            if checkedURL(stream) == nil { stagePlayer(meta: meta, video: video) }
            switch await check(stream, stage: startingPlayer) {
            case .playable(let url):
                guard !Task.isCancelled else { return }
                playStatus = nil
                play(meta: meta, video: video, stream: stream, url: url, alternatives: alternatives)
            case .failed(let reason), .unreachable(let reason):
                guard !Task.isCancelled, !StreamProbe.isCancelled(reason) else { return }
                startingPlayer = nil
                // The list stays on the loading screen, so another can be picked right there.
                playStatus = PlayStatus(meta: meta, video: video, phase: .failed,
                                        message: "That stream didn't work", detail: reason, streams: alternatives)
            }
        }
    }

    func cancelPlay() {
        playTask?.cancel()
        startingPlayer = nil
        playTask = nil
        playStatus = nil
    }

    @MainActor private final class Race { var listed = false, checked: URL?, over = false }

    /// Resuming: Play picks the stream this video last played on, so that one is checked
    /// while the list is still on its way. True if it's playing; the list then only fills in
    /// the Source menu. If the list is in first, or the old link is dead, false.
    private func playLastStream(meta: Meta, video: Video?, list: Task<PreparedStreams, Error>, comingUp: Bool) async -> Bool {
        guard let choice = watch.streamChoice(for: meta.id), choice.videoId == video?.id ?? meta.id,
              let last = choice.stream, streamFailure(last) == nil else { return false }
        let race = Race()
        Task { _ = await list.result; race.listed = true }
        try? await Task.sleep(for: .milliseconds(15)) // fetched ahead of time: nothing to gain
        guard !race.listed, !Task.isCancelled else { return false }
        // Not `check`: a link from last time that has expired doesn't count against the stream.
        let probe = Task {
            if case .playable(let url) = await StreamProbe.check(last) { race.checked = url }
            race.over = true
        }
        defer { probe.cancel() }
        while !race.listed, !race.over, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(15)) }
        guard let url = race.checked, !Task.isCancelled else { return false }
        if let key = last.url { probed[key] = (url, Date()) }
        playStatus = nil
        play(meta: meta, video: video, stream: last, url: url, alternatives: [last])
        playback?.comingUp = comingUp
        let id = playback?.id
        Task {
            guard let found = try? await list.value, playback?.id == id else { return }
            playback?.matcher = found.matcher
            playback?.alternatives = order(found.streams, matcher: found.matcher, meta: meta, video: video, preferBingeGroup: nil)
        }
        return true
    }

    /// At launch: the stream lists of the first few in Continue Watching, one after another
    /// (the one last watched is prewarmed already).
    func listContinueWatching() {
        let latest = watch.continueWatching.first?.videoId
        let entries = continueRow.filter { $0.videoId != latest }.prefix(3)
        Task {
            for entry in entries {
                guard playback == nil, playStatus == nil else { return }
                guard let meta = await fullMeta(type: entry.title.type, id: entry.title.id) else { continue }
                guard playback == nil, playStatus == nil else { return }
                let video = meta.videos.first { $0.id == entry.videoId }
                if meta.isSeriesLike, video == nil { continue }
                _ = try? await preparedStreams(meta: meta, video: video).value
            }
        }
    }

    /// How long a stream that's ready waits for a higher-ranked one still being checked.
    static let streamPatience: Double = 1

    func startPlayback(meta: Meta, video: Video?, preferBingeGroup: String?, comingUp: Bool = false) async {
        guard !Task.isCancelled else { return }
        prewarmTask?.cancel()
        var status = PlayStatus(meta: meta, video: video, message: "Finding streams…", comingUp: comingUp)
        playStatus = status
        lookUpLanguage(for: meta)
        let needsList = prepared[video?.id ?? meta.id] == nil
        let list = preparedStreams(meta: meta, video: video)
        // Let the addon request start first, then prepare the renderer during the wait.
        if needsList {
            await Task.yield()
            guard !Task.isCancelled else { return }
            stagePlayer(meta: meta, video: video)
        }
        if preferBingeGroup == nil, await playLastStream(meta: meta, video: video, list: list, comingUp: comingUp) { return }
        guard !Task.isCancelled else { return }
        let found: PreparedStreams
        do {
            found = try await list.value
        } catch {
            guard !Task.isCancelled else { return }
            status.phase = .failed
            startingPlayer = nil
            status.message = "Couldn't get streams"
            status.detail = error.localizedDescription
            playStatus = status
            return
        }
        guard !Task.isCancelled else { return }
        let streams = found.streams, matcher = found.matcher
        let ordered = order(streams, matcher: matcher, meta: meta, video: video, preferBingeGroup: preferBingeGroup)
        let candidates = Array(ordered.prefix(8))

        // Keep two probes in flight. A failed backup frees its slot immediately.
        // Once a backup is ready, higher-ranked streams get `streamPatience` more to answer.
        enum Event { case result(Int, StreamProbe.Result), deadline }
        let (events, sink) = AsyncStream<Event>.makeStream()
        var checks: [Int: Task<Void, Never>] = [:]
        var next = 0
        var unreachableCount = 0
        var ready: (index: Int, url: URL)?
        var elapsed = false
        var deadline: Task<Void, Never>?
        defer {
            deadline?.cancel()
            sink.finish()
            checks.values.forEach { $0.cancel() }
        }
        func fill() {
            while checks.count < 2, next < candidates.count, ready == nil {
                let index = next
                let stream = candidates[index]
                next += 1
                checks[index] = Task {
                    guard !Task.isCancelled else { return }
                    let result = await self.check(stream, stage: self.startingPlayer, rank: index)
                    sink.yield(.result(index, result))
                }
                if checkedURL(stream) != nil { break }
            }
        }
        if startingPlayer == nil, let first = candidates.first, checkedURL(first) == nil {
            stagePlayer(meta: meta, video: video)
        }
        fill()
        var iterator = events.makeAsyncIterator()
        while let first = checks.keys.min() {
            status.message = candidates.count > 1 ? "Checking stream \(first + 1) of \(candidates.count)…" : "Checking stream…"
            status.detail = candidates[first].oneLine
            playStatus = status
            guard let event = await iterator.next() else { return }
            guard !Task.isCancelled else { return }
            switch event {
            case .deadline: elapsed = true
            case .result(let index, let result):
                checks[index] = nil
                let stream = candidates[index]
                switch result {
                case .playable(let url):
                    if index < (ready?.index ?? Int.max) { ready = (index, url) }
                case .failed(let reason):
                    if !StreamProbe.isCancelled(reason) {
                        status.failures.append("\(stream.oneLine): \(reason)")
                    }
                case .unreachable(let reason):
                    unreachableCount += 1
                    status.failures.append("\(stream.oneLine): \(reason)")
                }
            }
            if let winner = ready {
                let candidate = candidates[winner.index]
                let safeBackup = !matcher.isMismatch(candidate) && !candidate.looksLikeExtra
                if winner.index < (checks.keys.min() ?? Int.max) || (elapsed && safeBackup) {
                    playStatus = nil
                    play(meta: meta, video: video, stream: candidate, url: winner.url, alternatives: ordered)
                    playback?.matcher = matcher
                    playback?.comingUp = comingUp
                    return
                }
                if deadline == nil {
                    deadline = Task {
                        try? await Task.sleep(for: .seconds(Self.streamPatience))
                        if !Task.isCancelled { sink.yield(.deadline) }
                    }
                }
            }
            fill()
        }
        let key = video?.id ?? meta.id
        startingPlayer = nil
        if prepared[key]?.task == list {
            prepared[key] = nil
            client?.invalidateStreams(type: meta.type, videoId: key)
        }

        status.phase = .failed
        status.streams = streams
        if streams.isEmpty {
            status.message = "No streams found"
            status.detail = "Your addon didn't return anything for this."
        } else if candidates.isEmpty {
            status.message = "No playable streams"
            status.detail = "Only torrent or external results came back; those need a debrid service in AIOStreams."
        } else if unreachableCount == candidates.count {
            status.message = "Can't reach the streams"
            status.detail = "Check your connection and try again."
        } else {
            status.message = "None of the top \(candidates.count) streams worked"
            status.detail = nil
        }
        playStatus = status
    }

    /// Playable streams in the order Play tries them (see `StreamRanking`), given what
    /// was last played for this title.
    func order(_ streams: [StreamItem], matcher: EpisodeMatcher, meta: Meta, video: Video?, preferBingeGroup: String?) -> [StreamItem] {
        StreamRanking.order(streams, matcher: matcher, video: video, videoId: video?.id ?? meta.id,
                            remembered: watch.streamChoice(for: meta.id), preferBingeGroup: preferBingeGroup)
    }

    /// The order Play would try streams in (for checking the ranking).
    func rankedStreams(meta: Meta, video: Video?) async -> [StreamItem] {
        guard let found = try? await preparedStreams(meta: meta, video: video).value else { return [] }
        return order(found.streams, matcher: found.matcher, meta: meta, video: video, preferBingeGroup: nil)
    }

    // MARK: Prefetching

    /// The stream list (and wrong-episode matcher) for a video, shared between prefetching
    /// and Play so the addon is asked once. Kept 15 minutes; failures aren't kept.
    func preparedStreams(meta: Meta, video: Video?) -> Task<PreparedStreams, Error> {
        let key = video?.id ?? meta.id
        if let hit = prepared[key], Date().timeIntervalSince(hit.at) < 15 * 60 { return hit.task }
        let task = Task<PreparedStreams, Error> {
            async let matcher = EpisodeMatcher.make(meta: meta, video: video)
            let streams = try await self.streams(for: meta, video: video)
            return PreparedStreams(streams: streams, matcher: await matcher)
        }
        prepared[key] = (task, Date())
        prepared = prepared.filter { Date().timeIntervalSince($0.value.at) < 15 * 60 }
        Task {
            // An empty answer isn't kept either: it's often the addon having a bad moment.
            let result = await task.result
            let useless = (try? result.get())?.streams.isEmpty ?? true
            if useless, prepared[key]?.task == task { prepared[key] = nil }
        }
        return task
    }

    // MARK: Streams that didn't work

    /// How long a failure is remembered: long enough to come back to the list, short
    /// enough that a source that was still getting ready isn't marked for good.
    static let failureMemory: TimeInterval = 30 * 60

    /// A stream didn't work: it didn't check out, or it stopped or wouldn't play.
    func noteStreamFailed(_ stream: StreamItem, reason: String, now: Date = Date()) {
        guard !StreamProbe.isCancelled(reason) else { return }
        if let key = stream.url { probed[key] = nil }
        streamFailures = streamFailures.filter { now.timeIntervalSince($0.value.at) < Self.failureMemory }
        for key in Self.failureKeys(stream) { streamFailures[key] = (reason, now) }
    }

    /// It worked after all: no longer marked.
    func noteStreamWorked(_ stream: StreamItem) {
        let keys = Self.failureKeys(stream)
        guard keys.contains(where: { streamFailures[$0] != nil }) else { return }
        for key in keys { streamFailures[key] = nil }
    }

    /// Why this stream didn't work, if it failed in the last half hour.
    func streamFailure(_ stream: StreamItem, now: Date = Date()) -> String? {
        Self.failureKeys(stream).lazy.compactMap { self.streamFailures[$0] }
            .first { now.timeIntervalSince($0.at) < Self.failureMemory }?.reason
    }

    /// A stream is known by its link, and by what it is (source, file and size): asked
    /// for again, an addon may hand out the same file under a fresh link.
    nonisolated static func failureKeys(_ s: StreamItem) -> [String] {
        var keys = s.url.map { [$0] } ?? []
        if s.filename != nil || s.videoSize != nil {
            keys.append("file|\(s.name ?? "")|\(s.filename ?? "")|\(s.videoSize ?? 0)")
        }
        return keys
    }

    /// Where a stream leads, if it was checked recently.
    func checkedURL(_ stream: StreamItem) -> URL? {
        guard let key = stream.url, let hit = probed[key], Date().timeIntervalSince(hit.at) < 20 * 60 else { return nil }
        return hit.url
    }

    /// Checks a stream, reusing a recent result. Only successes are remembered: debrid
    /// links stay valid for hours, but a failure (e.g. still downloading) may clear up.
    func check(_ stream: StreamItem, stage: StartingPlayer? = nil, rank: Int = 0) async -> StreamProbe.Result {
        guard let key = stream.url else { return await StreamProbe.check(stream) }
        if let url = checkedURL(stream) { return .playable(url) }
        if let underWay = probing[key] { return await underWay.value }
        // Its own task: leaving the page or pressing Play cancels whoever was waiting, not a
        // check that's already half done.
        let task = Task { [weak stage, client] in
            guard stage != nil else { return await StreamProbe.check(stream, client: client) }
            return await StreamProbe.check(stream, client: client) { [weak stage] url in
                Task { @MainActor in stage?.hint(url, stream: stream, rank: rank) }
            }
        }
        probing[key] = task
        let result = await task.value
        probing[key] = nil
        // Every stream that was tried and didn't play is marked, unreachable ones too.
        switch result {
        case .failed(let reason): noteStreamFailed(stream, reason: reason)
        case .unreachable(let reason): noteStreamFailed(stream, reason: "Couldn't reach it (\(reason))")
        case .playable: break
        }
        if case .playable(let url) = result {
            noteStreamWorked(stream)
            probed = probed.filter { Date().timeIntervalSince($0.value.at) < 20 * 60 }
            probed[key] = (url, Date())
        }
        return result
    }

    /// Gets a title ready to play before the user presses Play: fetches its stream list and
    /// checks the stream Play would pick first. That's two requests, done once per video for
    /// 15 minutes. Only the latest call runs (opening another page or hovering another
    /// card cancels the last one), it waits a moment so pages flicked past cost nothing,
    /// and it stays quiet while something is playing.
    func prewarm(meta: Meta, video: Video?) {
        if meta.isSeriesLike, video == nil { return }
        // Its page was opened on purpose, and Play is often the next click.
        runPrewarm(after: 0) { (meta, video) }
    }

    /// Same, for a Continue Watching entry (looks up the title first; that's cached too).
    func prewarm(_ entry: WatchEntry) {
        runPrewarm(after: 0.2) { [weak self] in
            guard let meta = await self?.fullMeta(type: entry.title.type, id: entry.title.id) else { return nil }
            return (meta, meta.videos.first { $0.id == entry.videoId })
        }
    }

    func runPrewarm(after delay: Double, _ target: @escaping () async -> (Meta, Video?)?) {
        guard client != nil, playback == nil, playStatus?.phase != .working else { return }
        prewarmTask?.cancel()
        prewarmTask = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let (meta, video) = await target(), !Task.isCancelled else { return }
            lookUpLanguage(for: meta)
            guard let found = try? await preparedStreams(meta: meta, video: video).value, !Task.isCancelled,
                  let first = order(found.streams, matcher: found.matcher, meta: meta, video: video, preferBingeGroup: nil).first
            else { return }
            _ = await check(first)
        }
    }

    /// Near the end of an episode: gets the next one ready the way `prewarm` does (its
    /// stream list, and a check of the stream Play would pick first, in the same release
    /// group), so going on to it doesn't start from nothing. Unlike `prewarm` it runs while
    /// something is playing; both results are reused by Play for 15 and 20 minutes.
    func prepareNext(meta: Meta, video: Video, preferBingeGroup: String?) {
        guard client != nil else { return }
        nextPrepTask?.cancel()
        nextPrepTask = Task {
            lookUpLanguage(for: meta)
            guard let found = try? await preparedStreams(meta: meta, video: video).value, !Task.isCancelled,
                  let first = order(found.streams, matcher: found.matcher, meta: meta, video: video,
                                    preferBingeGroup: preferBingeGroup).first
            else { return }
            _ = await check(first)
        }
    }

    func play(meta: Meta, video: Video?, stream: StreamItem, url: URL, alternatives: [StreamItem]) {
        let videoId = video?.id ?? meta.id
        watch.rememberStream(stream, metaId: meta.id, videoId: videoId)
        playback = PlaybackRequest(
            meta: meta, video: video, stream: stream, url: url, alternatives: alternatives,
            startAt: watch.resumePosition(metaId: meta.id, videoId: videoId),
            audioLanguages: audioLanguages(original: originalLanguages.known(meta) ?? OriginalLanguage.guess(meta)),
            languageLookup: languageLookup(for: meta)
        )
    }

    /// Starts looking up the title's original language, if it's needed and not known yet.
    func lookUpLanguage(for meta: Meta) {
        guard settings.preferOriginalAudio else { return }
        Task { _ = await originalLanguages.find(meta) }
    }

    /// For the player to wait on; nil when there's nothing to find out.
    private func languageLookup(for meta: Meta) -> Task<String?, Never>? {
        guard settings.preferOriginalAudio, meta.imdbId != nil, originalLanguages.known(meta) == nil else { return nil }
        return Task {
            guard let code = await originalLanguages.find(meta) else { return nil }
            return audioLanguages(original: code)
        }
    }

    /// mpv `alang`: the title's original language when that setting is on, then the
    /// preferred languages from Settings.
    func audioLanguages(original: String?) -> String? {
        let manual = settings.preferredAudioLanguages.trimmingCharacters(in: .whitespaces)
        var codes = settings.preferOriginalAudio ? original.map(languageCodes) ?? [] : []
        if !manual.isEmpty { codes.append(manual) }
        var seen = Set<String>()
        codes = codes.filter { seen.insert($0).inserted }
        return codes.isEmpty ? nil : codes.joined(separator: ",")
    }

    func nextVideo(in meta: Meta, after video: Video?) -> Video? {
        guard let video else { return nil }
        let ordered = meta.videos
            .filter { ($0.season ?? 1) > 0 }
            .sorted { ($0.season ?? 0, $0.episode ?? 0) < ($1.season ?? 0, $1.episode ?? 0) }
        guard let i = ordered.firstIndex(where: { $0.id == video.id }), i + 1 < ordered.count else { return nil }
        return ordered[i + 1]
    }

    /// Where "Play" should start for a title: the episode in progress, else the next one, else the first.
    func resumeTarget(for meta: Meta) -> (video: Video?, label: String) {
        guard meta.isSeriesLike, !meta.videos.isEmpty else {
            if let e = watch.entry(for: meta.id), e.position > 30, !e.isFinished {
                return (nil, "Resume · \(formatRemaining(e.remaining)) left")
            }
            return (nil, "Play")
        }
        let ordered = meta.videos
            .filter { ($0.season ?? 1) > 0 }
            .sorted { ($0.season ?? 0, $0.episode ?? 0) < ($1.season ?? 0, $1.episode ?? 0) }
        if let e = watch.entry(for: meta.id), let current = ordered.first(where: { $0.id == e.videoId }) {
            if !e.isFinished {
                return (current, "Resume \(e.episodeLabel ?? "")")
            }
            if let next = nextVideo(in: meta, after: current) {
                let label = next.season.flatMap { s in next.episode.map { String(format: "S%02dE%02d", s, $0) } } ?? ""
                return (next, "Play \(label)")
            }
        }
        if let first = ordered.first {
            let label = first.season.flatMap { s in first.episode.map { String(format: "S%02dE%02d", s, $0) } } ?? ""
            return (first, "Play \(label)")
        }
        return (nil, "Play")
    }
}
