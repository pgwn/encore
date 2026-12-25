import CoreText
import SwiftUI

/// The parts of Settings, in the order they're listed.
enum SettingsSection: String, CaseIterable, Identifiable {
    case addon = "Addon", home = "Home", playback = "Playback", audio = "Audio", subtitles = "Subtitles",
         sync = "Sync", updates = "Updates"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .addon: "puzzlepiece.extension"
        case .home: "rectangle.grid.1x2"
        case .playback: "play.rectangle"
        case .audio: "speaker.wave.2"
        case .subtitles: "captions.bubble"
        case .sync: "arrow.triangle.2.circlepath"
        case .updates: "arrow.down.circle"
        }
    }
}

/// Sections on the left, each with what it's set to now; the chosen one's settings on the right.
struct SettingsView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        HStack(alignment: .top, spacing: 36) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Settings")
                    .font(.system(size: 34, weight: .bold))
                    .padding(.leading, 12)
                    .padding(.bottom, 16)
                ForEach(SettingsSection.allCases) { section in
                    SectionButton(section: section, summary: summary(of: section), attention: needsAttention(section),
                                  selected: app.settingsSection == section) { app.settingsSection = section }
                }
            }
            .frame(width: 250, alignment: .leading)
            .padding(.top, 100)

            Group {
                if app.settingsSection == .home {
                    // Its list scrolls by itself.
                    HomeSettings().padding(.top, 108).padding(.bottom, 28)
                } else {
                    ScrollView {
                        pane
                            .padding(.top, 108)
                            .padding(.bottom, 60)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollIndicators(.never)
                    .id(app.settingsSection) // each starts at its top
                }
            }
            .frame(maxWidth: 720, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, Theme.gutter)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var pane: some View {
        switch app.settingsSection {
        case .addon: AddonSettings()
        case .home: EmptyView()
        case .playback: PlaybackSettings()
        case .audio: AudioSettings()
        case .subtitles: SubtitleSettings()
        case .sync: SyncSettings()
        case .updates: UpdateSettings()
        }
    }

    private func summary(of section: SettingsSection) -> String {
        let s = app.settings
        switch section {
        case .addon:
            return switch app.connection {
            case .loading: "Connecting…"
            case .failed: "Can't connect"
            case .loaded: app.manifest?.name ?? "Connected"
            case .idle: "Not connected"
            }
        case .home:
            let n = app.rows.count
            return "\(n) row\(n == 1 ? "" : "s")"
        case .playback:
            return s.autoplayNext ? "Next episode plays by itself" : "Stops after each episode"
        case .audio:
            if s.preferOriginalAudio { return "Original language" }
            return PreferredLanguages.names(in: s.preferredAudioLanguages).first ?? "The file's default"
        case .subtitles:
            guard s.subtitlesOnByDefault else { return "Off until you turn them on" }
            return PreferredLanguages.names(in: s.preferredSubtitleLanguages).first ?? "On"
        case .sync:
            let on = [s.jellyfinSync ? "AIOStreams" : nil, s.simklSync ? "Simkl" : nil].compactMap { $0 }
            return on.isEmpty ? "Off" : on.joined(separator: " and ")
        case .updates:
            if let r = app.updater.availableRelease { return "\(r.version) is available" }
            return "Version \(app.updater.currentVersion)"
        }
    }

    private func needsAttention(_ section: SettingsSection) -> Bool {
        switch section {
        case .addon: if case .failed = app.connection { true } else { false }
        case .sync:
            if app.settings.jellyfinSync, case .failed = app.jellyfin.status { true }
            else if app.settings.simklSync, case .failed = app.simkl.status { true }
            else { false }
        case .updates: app.updater.availableRelease != nil
        default: false
        }
    }
}

private struct SectionButton: View {
    let section: SettingsSection
    let summary: String
    let attention: Bool
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: section.icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(section.rawValue).font(.system(size: 14, weight: .semibold))
                    Text(summary).font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if attention {
                    Circle().fill(Theme.accent).frame(width: 7, height: 7).accessibilityLabel("Needs attention")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(selected ? 0.12 : hovering ? 0.05 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: Building blocks

/// A titled block of rows.
private struct SettingsGroup<Content: View>: View {
    var title: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textSecondary).padding(.leading, 4)
            }
            VStack(alignment: .leading, spacing: 0) { content }
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.055)))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What a setting is and does on the left, its control on the right.
private struct SettingRow<Control: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder let control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .medium))
                if let detail {
                    Text(detail).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// On is blue whether or not the window is in front: macOS's own switch turns grey behind
/// others, and on this background on and off then look alike.
private struct ClearSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule()
                .fill(configuration.isOn ? Color(red: 0.2, green: 0.52, blue: 0.86) : Color.white.opacity(0.18))
                .frame(width: 40, height: 23)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(.white).shadow(color: .black.opacity(0.25), radius: 1.5, y: 1).padding(2)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.15), value: configuration.isOn)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

private struct SwitchRow: View {
    let title: String
    var detail: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        SettingRow(title: title, detail: detail) {
            Toggle(title, isOn: $isOn).toggleStyle(ClearSwitch())
        }
    }
}

private struct MenuRow<Value: Hashable>: View {
    let title: String
    var detail: String? = nil
    @Binding var selection: Value
    let options: [(Value, String)]

    var body: some View {
        SettingRow(title: title, detail: detail) {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
            }
            .labelsHidden()
            .fixedSize()
        }
    }
}

private struct RowDivider: View {
    var body: some View {
        Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.75).padding(.leading, 16)
    }
}

private struct NextVideoNote: View {
    var body: some View {
        Text("Changes here apply the next time a video starts.")
            .font(.system(size: 12)).foregroundStyle(Theme.textSecondary).padding(.leading, 4)
    }
}

// MARK: Languages

/// A list of preferred languages as mpv takes it ("en,eng,jpn"), read and changed by language.
enum PreferredLanguages {
    static let common = ["eng", "jpn", "kor", "zho", "spa", "fra", "deu", "ita", "por", "hin", "tel", "tam", "ara", "rus",
                         "tur", "pol", "nld", "swe", "nor", "dan", "fin", "tha", "vie", "ind"]

    private static func codes(in list: String) -> [String] {
        list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// "en" and "eng" are both "English"; a code that isn't a known language is its own name.
    static func name(_ code: String) -> String {
        Locale.current.localizedString(forLanguageCode: code) ?? code
    }

    static func names(in list: String) -> [String] {
        var seen = Set<String>()
        return codes(in: list).map(name).filter { seen.insert($0).inserted }
    }

    /// Adds every way files tag the language, after the ones already there.
    static func adding(_ code: String, to list: String) -> String {
        names(in: list).contains(name(code)) ? list : (codes(in: list) + languageCodes(code)).joined(separator: ",")
    }

    static func removing(_ language: String, from list: String) -> String {
        codes(in: list).filter { name($0) != language }.joined(separator: ",")
    }
}

private struct LanguageRow: View {
    let title: String
    let detail: String
    @Binding var list: String

    var body: some View {
        let chosen = PreferredLanguages.names(in: list)
        // More than fit beside the title go below it.
        let below = chosen.count > 3
        VStack(alignment: .leading, spacing: 0) {
            SettingRow(title: title, detail: detail) {
                HStack(spacing: 6) {
                    if !below { ForEach(chosen, id: \.self) { chip($0) } }
                    Menu("Add") {
                        ForEach(PreferredLanguages.common.filter { !chosen.contains(PreferredLanguages.name($0)) }, id: \.self) { code in
                            Button(PreferredLanguages.name(code)) { list = PreferredLanguages.adding(code, to: list) }
                        }
                    }
                    .fixedSize()
                }
            }
            if below {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 6, alignment: .leading)], alignment: .leading, spacing: 6) {
                    ForEach(chosen, id: \.self) { chip($0) }
                }
                .padding([.horizontal, .bottom], 16)
            }
        }
    }

    private func chip(_ language: String) -> some View {
        Button { list = PreferredLanguages.removing(language, from: list) } label: {
            HStack(spacing: 5) {
                Text(language).lineLimit(1)
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.textSecondary)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Color.white.opacity(0.12)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Remove \(language)")
        .accessibilityLabel("Remove \(language)")
    }
}

// MARK: Sections

private struct AddonSettings: View {
    @Environment(AppState.self) private var app
    @State private var link = ""
    @State private var changing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            if app.connection == .loaded, let m = app.manifest {
                SettingsGroup(title: "Connected") {
                    AddonRow(manifest: m).padding(6)
                    RowDivider()
                    SettingRow(title: "Use a different addon", detail: "Its catalogs replace the ones on Home.") {
                        Button(changing ? "Cancel" : "Change…") {
                            link = ""
                            changing.toggle()
                        }
                    }
                    if changing { linkField.padding([.horizontal, .bottom], 16) }
                }
            } else {
                SettingsGroup(title: "Connect an addon") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Paste your AIOStreams manifest URL. Any Stremio addon works.")
                            .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                        linkField
                        if app.connection == .loading { ProgressView().controlSize(.small) }
                        if case .failed(let message) = app.connection {
                            Label(message, systemImage: "xmark.octagon").foregroundStyle(.red).font(.system(size: 13))
                        }
                    }
                    .padding(16)
                }
            }
        }
        .onAppear { if app.connection != .loaded { link = app.settings.manifestURL } }
        .onChange(of: app.connection) { _, new in if new == .loaded { changing = false } }
    }

    private var linkField: some View {
        HStack {
            TextField("Manifest URL", text: $link, prompt: Text("https://…/manifest.json"))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .onSubmit(connect)
            Button("Connect", action: connect).disabled(!canConnect)
        }
    }

    /// A different link can take over from one that isn't answering.
    private var canConnect: Bool {
        !link.isEmpty && !(app.connection == .loading && link == app.settings.manifestURL)
    }

    private func connect() {
        guard canConnect else { return }
        app.settings.manifestURL = link
        Task { await app.connect() }
    }
}

private struct HomeSettings: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var s = app.settings
        let hidden = app.watch.stats.notInterested.count
        VStack(alignment: .leading, spacing: 26) {
            SettingsGroup {
                SwitchRow(title: "Recommended for You",
                          detail: "A row picked from what you've watched. Nothing leaves your Mac except the lookups (AniList for anime, Wikidata for the rest).",
                          isOn: $s.showRecommendations)
                if hidden > 0 {
                    RowDivider()
                    SettingRow(title: "\(hidden) hidden recommendation\(hidden == 1 ? "" : "s")") {
                        Button("Show Again") {
                            app.watch.clearNotInterested()
                            Task { await app.loadRecommendations(force: true) }
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Rows").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                    Text("Drag to reorder, untick to hide").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Button("Show All") { app.settings.hiddenCatalogs = []; app.rebuildRows() }
                        .disabled(app.settings.hiddenCatalogs.isEmpty)
                    Button("Reset Order") { app.settings.catalogOrder = []; app.rebuildRows() }
                        .disabled(app.settings.catalogOrder.isEmpty)
                }
                .padding(.leading, 4)
                if app.orderedCatalogs.isEmpty {
                    Text("Your addon's catalogs show up here once it's connected.")
                        .font(.system(size: 13)).foregroundStyle(Theme.textSecondary).padding(.leading, 4)
                    Spacer(minLength: 0)
                } else {
                    list
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.055)))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
    }

    private var list: some View {
        List {
            // By type+id: some addons reuse an id across types ("Netflix" movies and
            // series), and rows keyed on the id alone toggled the wrong one.
            ForEach(app.orderedCatalogs, id: \.key) { def in
                let visible = !app.settings.hiddenCatalogs.contains(def.key)
                // Only the checkbox is a button; the rest of the row is free for
                // dragging (a row-wide button swallowed the drag).
                HStack(spacing: 10) {
                    Button { app.setCatalog(def, visible: !visible) } label: {
                        Image(systemName: visible ? "checkmark.square.fill" : "square")
                            .font(.system(size: 15))
                            .foregroundStyle(visible ? Theme.accent : Theme.textTertiary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(visible ? "Hide from Home" : "Show on Home")
                    .accessibilityLabel(visible ? "Hide \(def.name) from Home" : "Show \(def.name) on Home")
                    Text(def.name).foregroundStyle(visible ? Theme.textPrimary : Theme.textTertiary)
                    Text(def.displayType).foregroundStyle(visible ? Theme.textSecondary : Theme.textTertiary).font(.system(size: 12))
                    Spacer()
                    Image(systemName: "line.3.horizontal")
                        .foregroundStyle(Theme.textTertiary)
                        .help("Drag to reorder")
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
                .contextMenu {
                    Button("Move to Top") { app.moveCatalog(def, toTop: true) }
                    Button("Move to Bottom") { app.moveCatalog(def, toTop: false) }
                }
            }
            .onMove { app.moveCatalogs(from: $0, to: $1) }
        }
        .scrollContentBackground(.hidden)
    }
}

private struct PlaybackSettings: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var s = app.settings
        VStack(alignment: .leading, spacing: 26) {
            SettingsGroup(title: "Episodes") {
                SwitchRow(title: "Play the next episode automatically", isOn: $s.autoplayNext)
                RowDivider()
                SwitchRow(title: "Skip intros and recaps automatically",
                          detail: "When off, a Skip button appears. Times come from the file's chapters, IntroDB, or AniSkip for anime.",
                          isOn: $s.autoSkipIntros)
            }
            SettingsGroup(title: "Player") {
                SwitchRow(title: "Play in a separate window",
                          detail: "Shaped to the video, so you can keep browsing. When off, videos play over the whole app.",
                          isOn: $s.playerInWindow)
                RowDivider()
                MenuRow(title: "Skip forward and back by", selection: $s.skipInterval,
                        options: [5, 10, 15, 30].map { ($0, "\($0) seconds") })
                RowDivider()
                SwitchRow(title: "Thumbnails on the timeline",
                          detail: "Opens a second, silent connection to the stream to grab frames as you hover.",
                          isOn: $s.scrubPreviews)
            }
            SettingsGroup(title: "Streaming") {
                MenuRow(title: "Buffer",
                        detail: "Disk downloads far ahead, so skipping forward is instant and a shaky connection won't interrupt you. It uses more bandwidth, and disk space until the video closes.",
                        selection: $s.streamBuffer, options: StreamBuffer.allCases.map { ($0, $0.label) })
            }
            SettingsGroup(title: "Picture") {
                SwitchRow(title: "HDR on HDR screens",
                          detail: "HDR10, HLG and most Dolby Vision files play in real HDR where the screen supports it. Elsewhere they're converted to standard range.",
                          isOn: $s.hdrOutput)
                RowDivider()
                SwitchRow(title: "Smooth out color banding", detail: "Debanding, for gradients in low-bitrate videos.", isOn: $s.deband)
                RowDivider()
                SwitchRow(title: "Hardware decoding", detail: "Uses VideoToolbox, which saves a lot of battery.", isOn: $s.hardwareDecoding)
            }
            NextVideoNote()
        }
    }
}

private struct AudioSettings: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var s = app.settings
        VStack(alignment: .leading, spacing: 26) {
            SettingsGroup(title: "Language") {
                SwitchRow(title: "Prefer the original language",
                          detail: "Japanese for anime, Korean for K-dramas, and so on. Looked up for each title on Wikidata.",
                          isOn: $s.preferOriginalAudio)
                RowDivider()
                LanguageRow(title: s.preferOriginalAudio ? "Otherwise prefer" : "Preferred languages",
                            detail: "Tried in order. With none, the file's own default plays.",
                            list: $s.preferredAudioLanguages)
            }
            SettingsGroup(title: "Output") {
                MenuRow(title: "Channels", selection: $s.audioChannels, options: AudioChannels.allCases.map { ($0, $0.label) })
                RowDivider()
                SwitchRow(title: "Even out volume when downmixing", detail: "Keeps surround sound from clipping on fewer speakers.",
                          isOn: $s.normalizeDownmix)
            }
            SettingsGroup(title: "Home theater") {
                SwitchRow(title: "Passthrough to a receiver",
                          detail: "Sends Dolby Digital, DD+, DTS and TrueHD over HDMI or optical for your receiver to decode. Lossless TrueHD and DTS-HD usually can't pass through on macOS, and play as lossless multichannel PCM instead.",
                          isOn: $s.passthrough)
                RowDivider()
                SwitchRow(title: "Exclusive use of the audio device",
                          detail: "Can help passthrough and bit-perfect output, but other apps go silent while a video plays.",
                          isOn: $s.exclusiveAudio)
            }
            NextVideoNote()
        }
    }
}

private struct SubtitleSettings: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var s = app.settings
        VStack(alignment: .leading, spacing: 26) {
            SettingsGroup(title: "Look") {
                SubtitlePreview(size: s.subtitleSize, style: s.subtitleStyle,
                                picture: app.ambientImage ?? app.continueRow.first?.title.background)
                    .padding(10)
                MenuRow(title: "Size", selection: $s.subtitleSize, options: SubtitleSize.allCases.map { ($0, $0.label) })
                RowDivider()
                MenuRow(title: "Font", detail: "Styled subtitles, like most anime's, keep their own fonts.",
                        selection: $s.subtitleStyle, options: SubtitleStyle.allCases.map { ($0, $0.label) })
            }
            SettingsGroup(title: "Language") {
                SwitchRow(title: "Turn on subtitles automatically", isOn: $s.subtitlesOnByDefault)
                RowDivider()
                LanguageRow(title: "Preferred languages", detail: "Tried in order.", list: $s.preferredSubtitleLanguages)
                RowDivider()
                MenuRow(title: "Subtitles from your addon",
                        detail: "Extra tracks in your preferred languages, such as OpenSubtitles through AIOStreams.",
                        selection: $s.addonSubtitleLimit,
                        options: [(0, "Off"), (4, "Up to 4"), (8, "Up to 8"), (16, "Up to 16"), (Int.max, "All")])
            }
            NextVideoNote()
        }
    }
}

/// The bottom of a video with a subtitle on it, to the player's proportions (its sizes are for
/// a picture 720 high; see MPVController).
private struct SubtitlePreview: View {
    let size: SubtitleSize
    let style: SubtitleStyle
    let picture: String?

    /// The player loads Encore Sans itself; the rest of the app has to be given it.
    private static let registered: Bool = {
        guard let dir = MPVController.bundledFontsDir else { return false }
        return CTFontManagerRegisterFontsForURL(dir.appendingPathComponent("EncoreSans-Regular.ttf") as CFURL, .process, nil)
    }()

    var body: some View {
        GeometryReader { geo in
            let unit = geo.size.width * 9 / 16 / 720
            ZStack(alignment: .bottom) {
                LinearGradient(colors: [Color(red: 0.16, green: 0.24, blue: 0.34), Color(red: 0.46, green: 0.42, blue: 0.4)],
                               startPoint: .top, endPoint: .bottom)
                if let picture {
                    RemoteImage(url: picture, maxPixel: 1400, showsEmpty: false)
                        .frame(width: geo.size.width, height: geo.size.height)
                }
                line(unit)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 34 * unit)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(height: 190)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel("Subtitle preview")
    }

    @ViewBuilder
    private func line(_ unit: CGFloat) -> some View {
        let text = Text("I told you we'd make it.\nWe always do.")
        // mpv's size covers the whole line, not just the letters.
        let points = 38 * size.rawValue * unit * 0.84
        switch style {
        case .standard:
            let edge = 2.5 * unit
            let styled = text.font(.system(size: points, weight: .regular))
            ZStack {
                ForEach(0..<12, id: \.self) { i in
                    let a = Double(i) * .pi / 6
                    styled.foregroundStyle(.black).offset(x: cos(a) * edge, y: sin(a) * edge)
                }
                styled.foregroundStyle(.white)
            }
        case .clean:
            let _ = Self.registered
            text.font(.custom(MPVController.cleanFont, size: points))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.45), radius: 0.8, x: 0.8 * unit, y: 0.8 * unit)
        }
    }
}

private struct SyncSettings: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var s = app.settings
        VStack(alignment: .leading, spacing: 26) {
            SettingsGroup(title: "AIOStreams") {
                SwitchRow(title: "Sync watch progress",
                          detail: "Shares it with apps that use your AIOStreams as a Jellyfin server (Odin, Infuse, Swiftfin…), as one of its profiles. Whichever app played something last sets where you resume.",
                          isOn: $s.jellyfinSync)
                    .onChange(of: s.jellyfinSync) { app.jellyfin.refreshStatus() }
                if s.jellyfinSync {
                    RowDivider()
                    JellyfinSignIn().padding(16)
                }
            }
            SettingsGroup(title: "Simkl") {
                SwitchRow(title: "Track what you watch",
                          detail: "Adds it to your Simkl history. If your AIOStreams already sends history to Simkl and you sync with it above, leave this off so plays aren't counted twice.",
                          isOn: $s.simklSync)
                    .onChange(of: s.simklSync) { app.simkl.refreshStatus() }
                if s.simklSync {
                    RowDivider()
                    SimklSignIn().padding(16)
                }
            }
        }
    }
}

private struct UpdateSettings: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var s = app.settings
        VStack(alignment: .leading, spacing: 26) {
            SettingsGroup {
                HStack(spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 60, height: 60)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Encore \(app.updater.currentVersion)").font(.system(size: 17, weight: .semibold))
                        status.font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    if let r = app.updater.availableRelease {
                        Button("Install \(r.version) & Relaunch") { Task { await app.updater.install(r) } }
                    } else if let f = app.updater.failedInstall {
                        Button("Try Installing \(f.release.version) Again") { Task { await app.updater.install(f.release) } }
                    }
                    Button("Check for Updates") { Task { await app.updater.check(userInitiated: true) } }
                        .disabled(app.updater.state == .checking)
                }
                .padding(16)
                RowDivider()
                SwitchRow(title: "Check for updates automatically",
                          detail: "New versions come from github.com/\(Updater.repo). Installing one replaces Encore and reopens it; your settings and history stay.",
                          isOn: $s.autoUpdateCheck)
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch app.updater.state {
        case .checking: Text("Checking…")
        case .upToDate: Text("Up to date")
        case .available(let r): Text("\(r.version) is available · \(r.behindText)").foregroundStyle(Theme.accent)
        case .downloading(let done): Text("Downloading… \(Int(done * 100))%")
        case .installing: Text("Installing…")
        case .failed(let message): Text(message).lineLimit(2)
        case .idle: EmptyView()
        }
    }
}

// MARK: Addon and accounts

/// The connected addon: name, version and what it provides, with Configure
/// (the addon's own settings page) and Copy Link.
private struct AddonRow: View {
    let manifest: Manifest
    @Environment(AppState.self) private var app

    private var configureURL: URL? {
        let raw = app.settings.manifestURL
        guard raw.hasSuffix("manifest.json") else { return nil }
        return URL(string: String(raw.dropLast("manifest.json".count)) + "configure")
    }

    var body: some View {
        HStack(spacing: 12) {
            RemoteImage(url: manifest.logo, contentMode: .fit, maxPixel: 120)
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(manifest.name).font(.system(size: 14, weight: .semibold))
                Text(["v\(manifest.version ?? "?")", manifest.resources.map(\.name).joined(separator: ", "), "\(manifest.catalogs.count) catalogs"]
                        .filter { !$0.isEmpty }.joined(separator: "  ·  "))
                    .font(.system(size: 12)).foregroundStyle(Theme.textTertiary).lineLimit(1)
            }
            Spacer()
            if let configureURL {
                Button("Configure") { NSWorkspace.shared.open(configureURL) }
            }
        }
        .padding(10)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(app.settings.manifestURL, forType: .string)
            }
            if let configureURL { Button("Configure") { NSWorkspace.shared.open(configureURL) } }
            Button("Reload") { Task { await app.connect() } }
        }
    }
}

private struct JellyfinSignIn: View {
    @Environment(AppState.self) private var app
    @State private var password = ""

    var body: some View {
        @Bindable var s = app.settings
        VStack(alignment: .leading, spacing: 8) {
            switch app.jellyfin.status {
            case .signedIn(let name):
                HStack {
                    Label("Signed in as \(name)", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.rating)
                    Spacer()
                    Button("Sync Now") { Task { await app.pullSync() } }
                    Button("Sign Out") { app.jellyfin.signOut() }
                }
                .font(.system(size: 13))
            default:
                do {
                    LabeledContent("Profile name") {
                        TextField("", text: $s.jellyfinProfile, prompt: Text("the profile you picked in the other app"))
                            .textFieldStyle(.roundedBorder)
                    }
                    LabeledContent("Password") {
                        SecureField("", text: $password, prompt: Text(app.jellyfin.hasSavedPassword
                            ? "leave blank to keep current"
                            : "your AIOStreams password (password/PIN if it has a PIN)"))
                            .textFieldStyle(.roundedBorder)
                    }
                    HStack {
                        Button("Sign In") { Task { await app.jellyfin.signIn(password: password); password = "" } }
                            .disabled(s.jellyfinProfile.isEmpty || (password.isEmpty && !app.jellyfin.hasSavedPassword)
                                      || app.jellyfin.status == .signingIn)
                        if app.jellyfin.status == .signingIn { ProgressView().controlSize(.small) }
                    }
                }
                if case .failed(let msg) = app.jellyfin.status {
                    Text(msg).foregroundStyle(.red).font(.system(size: 12))
                }
            }
        }
        // First sync right after signing in.
        .onChange(of: app.jellyfin.status) { _, new in
            if case .signedIn = new { Task { await app.pullSync() } }
        }
    }
}

private struct SimklSignIn: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var s = app.settings
        VStack(alignment: .leading, spacing: 8) {
            switch app.simkl.status {
            case .signedIn:
                HStack {
                    Label("Signed in to Simkl", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.rating)
                    Spacer()
                    Button("Sign Out") { app.simkl.signOut() }
                }
                .font(.system(size: 13))
            case .waitingForCode(let code, let url):
                HStack(spacing: 10) {
                    Text("Enter").foregroundStyle(Theme.textSecondary)
                    Text(code).font(.system(size: 18, weight: .bold, design: .monospaced)).textSelection(.enabled)
                    Text("at").foregroundStyle(Theme.textSecondary)
                    Link(url.host ?? url.absoluteString, destination: url)
                    ProgressView().controlSize(.small)
                }
            default:
                HStack {
                    Button("Sign In with Simkl") { app.simkl.signIn() }
                    if case .failed(let msg) = app.simkl.status {
                        Text(msg).foregroundStyle(.red).font(.system(size: 12))
                    }
                }
                Text("Opens simkl.com to approve Encore; tracking starts as soon as you do.")
                    .font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
            }
        }
        .onChange(of: app.simkl.status) { _, new in
            if new == .signedIn { Task { await app.pullSync() } }
        }
    }
}
