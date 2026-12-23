import AppKit

/// One paused renderer per explicit Play. A redirect is only a hint. The probe
/// still has to validate the final response before the player can be presented.
@MainActor
final class StartingPlayer {
    private let player: MPVController
    private let view: MPVVideoView
    private let window: NSWindow
    private let position: Double?
    private let languages: String?
    private var source: String?
    private var target: URL?
    private var rank = Int.max
    private var headers: [String: String] = [:]
    private var active = true
    private var expiry: Task<Void, Never>?

    init(settings: Settings, position: Double?, languages: String?) {
        self.position = position
        self.languages = languages
        let previous = MPVController.current
        player = MPVController(settings: settings)
        MPVController.current = previous
        player.setPaused(true)
        view = MPVVideoView(controller: player)
        // The OpenGL layer needs a window before it can create mpv's render context.
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 360),
                          styleMask: .borderless, backing: .buffered, defer: false)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.isExcludedFromWindowsMenu = true
        window.collectionBehavior = [.transient, .ignoresCycle]
        window.contentView = view
        window.orderBack(nil)
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled { self?.discard() }
        }
    }

    /// `rank` is the stream's place in the order Play tries them: a better one takes over
    /// from a backup whose redirect came first.
    func hint(_ url: URL, stream: StreamItem, rank: Int) {
        // Some file servers use opaque download paths. Never forward credentials
        // or addon-specific headers to an unconfirmed redirect destination.
        guard active, rank < self.rank,
              stream.requestHeaders.keys.allSatisfy({ $0.lowercased() == "user-agent" }),
              url.scheme == "https", url.host != nil, url.user == nil, url.password == nil,
              StreamProbe.errorVideoReason(url) == nil else { return }
        source = stream.url
        target = url
        self.rank = rank
        headers = stream.requestHeaders
        player.load(url: url.absoluteString, headers: headers, startAt: position, audioLanguages: languages)
    }

    func take(_ request: PlaybackRequest, languages: String?) -> (MPVController, Bool)? {
        guard active, player.problem == nil,
              target == nil || (target == request.url && source == request.stream.url &&
                request.stream.requestHeaders == headers && request.startAt == position && languages == self.languages)
        else { discard(); return nil }
        detach()
        player.waitingView = view
        MPVController.current = player
        return (player, target != nil)
    }

    func discard() {
        guard active else { return }
        player.shutdown()
        detach()
    }

    private func detach() {
        active = false
        expiry?.cancel()
        window.orderOut(nil)
        window.contentView = nil
    }
}
