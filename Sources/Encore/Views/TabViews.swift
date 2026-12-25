import SwiftUI

// MARK: Search

struct SearchView: View {
    @Environment(AppState.self) private var app
    @State private var query = ""
    @State private var sections: [SearchService.Section] = []
    @State private var addonResults: [(CatalogDef, [Meta])] = []
    @State private var searching = false
    @State private var searchingAddon = false
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.textSecondary)
                    TextField("Movies, shows, anime…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 22, weight: .medium))
                        .focused($focused)
                    if searching { ProgressView().controlSize(.small) }
                    if !query.isEmpty {
                        Button {
                            query = ""
                            focused = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(Theme.textSecondary)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Clear search")
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .glass(cornerRadius: 16)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
                .padding(.top, 100)

                ForEach(sections) { section in
                    resultRow(section.title, section.items)
                }
                ForEach(addonResults, id: \.0.key) { def, metas in
                    resultRow("\(def.name) · \(def.displayType)", metas)
                }

                if query.trimmingCharacters(in: .whitespaces).count >= 2, !searching {
                    VStack(spacing: 10) {
                        if sections.isEmpty && addonResults.isEmpty {
                            Text("No results for “\(query)”.").foregroundStyle(Theme.textSecondary)
                        }
                        if addonResults.isEmpty, !app.addonSearchCatalogs.isEmpty {
                            Button {
                                Task { await searchAddon(query) }
                            } label: {
                                HStack(spacing: 8) {
                                    if searchingAddon { ProgressView().controlSize(.small) }
                                    Text(searchingAddon ? "Searching your addon…" : "Also search your addon's catalogs")
                                }
                            }
                            .buttonStyle(PillButtonStyle())
                            .disabled(searchingAddon)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 40)
        }
        .onAppear { focused = true }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            addonResults = []
            // Cleared (or too short) mid-search: the cancelled search never turns its spinner off.
            guard q.count >= 2 else { sections = []; searching = false; return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            searching = true
            let found = await SearchService.search(q)
            guard !Task.isCancelled else { return }
            sections = found
            searching = false
        }
    }

    private func resultRow(_ title: String, _ metas: [Meta]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 18) {
                    ForEach(metas) { PosterCard(meta: $0) }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 12)
            }
        }
    }

    /// The addon's own search, on request: slower, but finds addon-only content.
    private func searchAddon(_ q: String) async {
        guard let client = app.client else { return }
        searchingAddon = true
        defer { searchingAddon = false }
        let catalogs = app.addonSearchCatalogs
        var found: [String: [Meta]] = [:]
        await withTaskGroup(of: (String, [Meta]).self) { group in
            for c in catalogs {
                group.addTask { (c.key, (try? await client.catalog(c, search: q)) ?? []) }
            }
            for await (key, metas) in group where !metas.isEmpty {
                found[key] = metas
                addonResults = catalogs.compactMap { c in found[c.key].map { (c, $0) } }
            }
        }
    }
}

// MARK: Library

struct LibraryView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                Text("Library")
                    .font(.system(size: 34, weight: .bold))
                    .padding(.horizontal, Theme.gutter)
                    .padding(.top, 100)

                ScreenTimeSection()

                let continuing = app.continueRow
                if !continuing.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: "Continue Watching")
                        PagedRow(items: continuing, itemWidth: Theme.landscapeWidth, spacing: 22, verticalPadding: 12) { ContinueCard(entry: $0) }
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "My List")
                    if app.watch.favorites.isEmpty {
                        Text("Use the + button on a title to save it here.")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.textTertiary)
                            .padding(.horizontal, Theme.gutter)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: Theme.posterWidth, maximum: Theme.posterWidth + 10), spacing: 22, alignment: .top)],
                                  alignment: .leading, spacing: 26) {
                            ForEach(app.watch.favorites) { SavedPoster(title: $0) }
                        }
                        .padding(.horizontal, Theme.gutter)
                        .padding(.vertical, 12)
                    }
                }

                let history = app.watch.watchHistory
                if !history.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: "History")
                        PagedRow(items: Array(history.prefix(60)), itemWidth: 260, verticalPadding: 12) { HistoryCard(item: $0) }
                    }
                }

                let dropped = app.watch.droppedTitles
                if !dropped.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: "Dropped")
                        PagedRow(items: dropped, itemWidth: Theme.posterWidth, spacing: 22, verticalPadding: 12) { title in
                            SavedPoster(title: title)
                                .opacity(0.6)
                                .contextMenu { DropButton(metaId: title.id) }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 40)
        }
    }
}

struct SavedPoster: View {
    let title: SavedTitle
    @Environment(AppState.self) private var app

    var body: some View {
        Button { app.open(title) } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    PosterFallback(name: title.name)
                    RemoteImage(url: title.poster ?? backupPoster(title.id.hasPrefix("tt") ? title.id : nil), maxPixel: 450,
                                fallbackURL: title.poster == nil ? nil : backupPoster(title.id.hasPrefix("tt") ? title.id : nil), showsEmpty: false)
                }
                    .frame(width: Theme.posterWidth, height: Theme.posterHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .hoverLift()
                Text(title.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
                    .frame(width: Theme.posterWidth, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: Onboarding

struct OnboardingView: View {
    @Environment(AppState.self) private var app
    @State private var url = ""

    var body: some View {
        VStack(spacing: 22) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 132, height: 132)
                .shadow(color: Theme.accent.opacity(0.35), radius: 30)
            Text("Welcome to Encore").font(.system(size: 36, weight: .bold))
            Text("Paste your AIOStreams manifest URL to load your catalogs and streams.")
                .font(.system(size: 15)).foregroundStyle(Theme.textSecondary)
            HStack {
                TextField("https://…/manifest.json", text: $url)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .glass(cornerRadius: 12)
                    .onSubmit(connect)
                Button("Connect", action: connect)
                    .buttonStyle(PillButtonStyle(kind: .primary))
                    .disabled(url.isEmpty || app.connection == .loading)
            }
            .frame(width: 620)
            switch app.connection {
            case .loading: ProgressView()
            case .failed(let m): Text(m).foregroundStyle(.red).font(.system(size: 13)).frame(width: 620)
            default: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func connect() {
        guard !url.isEmpty else { return }
        app.settings.manifestURL = url
        Task { await app.connect() }
    }
}
