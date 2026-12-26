import AppKit
import ImageIO
import PolyCore
import PolyJobs
import PolyStorage
import SwiftUI

private extension OnlineAssetKind {
    var label: String {
        switch self {
        case .model: "Models"
        case .material: "Materials"
        case .environment: "Environments"
        case .character: "Characters"
        case .animation: "Animations"
        case .pack: "Packs"
        }
    }
    var symbol: String {
        switch self {
        case .model: "cube"
        case .material: "paintpalette"
        case .environment: "sun.horizon"
        case .character: "figure.stand"
        case .animation: "figure.walk.motion"
        case .pack: "shippingbox"
        }
    }
}

private struct OnlineRow: Identifiable, Sendable {
    let provider: any OnlineAssetProvider
    let asset: OnlineAsset
    let resolution: Int?
    var id: String { Self.key(provider.id, asset.id, resolution) }
    static func key(_ provider: String, _ asset: String, _ resolution: Int?) -> String {
        "\(provider.utf8.count):\(provider)-\(resolution ?? 0)-\(asset)"
    }

    // Alternate providers and kinds so that a small window also shows the range of results.
    static func results(_ providers: [any OnlineAssetProvider], query: String, kind: OnlineAssetKind?,
                        category: String?, limit: Double?, resolution: Int?) -> [Self] {
        var groups = [[Self]]()
        for provider in providers {
            let matches = OnlineAssets.search(provider, query: query, category: category, maxSize: limit, kind: kind)
            let grouped = Dictionary(grouping: matches, by: \.kind)
            for type in OnlineAssetKind.allCases {
                guard let items = grouped[type] else { continue }
                groups.append(items.compactMap { asset in
                    if let resolution, !asset.resolutions.contains(resolution) { return nil }
                    return Self(provider: provider, asset: asset, resolution: resolution ?? asset.defaultResolution)
                })
            }
        }
        var rows = [Self]()
        for index in 0..<(groups.map(\.count).max() ?? 0) {
            for group in groups where index < group.count { rows.append(group[index]) }
        }
        return rows
    }
}

@MainActor @Observable private final class ModelDownloads {
    var entries = [String: AssetEntry]()
    var current: OnlineRow?
    var fraction = 0.0
    var notice: String?
    @ObservationIgnored var task: Task<Void, Never>?


    func install(_ pack: OnlineAssetPack, from provider: any OnlineAssetProvider) {
        guard current == nil, let first = pack.assets.first else { return }
        current = OnlineRow(provider: provider, asset: first, resolution: nil)
        fraction = 0
        notice = nil
        task = Task {
            defer { current = nil; task = nil }
            do {
                try await pack.install(from: provider) { index, value in
                    Task { @MainActor in
                        guard self.current != nil, !Task.isCancelled else { return }
                        let progress = (Double(index) + value) / Double(pack.assets.count)
                        guard progress >= self.fraction else { return }
                        self.current = OnlineRow(provider: provider, asset: pack.assets[index], resolution: nil)
                        self.fraction = progress
                    }
                } completed: { asset, entry in
                    await MainActor.run {
                        self.entries[OnlineRow.key(provider.id, asset.id, asset.defaultResolution)] = entry
                    }
                }
            } catch {
                if !Task.isCancelled { notice = "Pack installation stopped. Downloaded assets are ready to use.\n\n\(error.localizedDescription)" }
            }
        }
    }

    func download(_ row: OnlineRow) {
        let asset = row.asset
        guard current == nil else { return }
        current = row
        fraction = 0
        notice = nil
        task = Task {
            defer { current = nil; task = nil }
            do {
                let result = try await OnlineAssetStore.shared.prepare(asset, from: row.provider, resolution: row.resolution) { value in
                    Task { @MainActor in
                        guard self.current?.id == row.id else { return }
                        self.fraction = max(self.fraction, min(value, 1))
                    }
                }
                entries[row.id] = result.entry
                if !result.warnings.isEmpty {
                    notice = (["“\(asset.name)” is ready with some changes."] + result.warnings).joined(separator: "\n\n")
                }
            } catch {
                if !Task.isCancelled { notice = "Couldn’t download “\(asset.name)”.\n\n\(error.localizedDescription)" }
            }
        }
    }
}

struct OnlineAssetsPage: View {
    let editor: DocumentEditorState
    let chrome: StudioChrome
    let search: String
    @State private var catalog = OnlineAssets.providers
    @State private var sketchfab = SketchfabBrowser()
    @State private var license = OnlineLicenseFilter.all
    @State private var showCredits = false
    @State private var semantic = false
    @State private var showPlanner = false
    @State private var index: AssetDiscovery?
    @State private var providerID: String?
    @State private var selectedPack: String?
    @State private var confirmPack = false
    @State private var kind: OnlineAssetKind?
    @State private var resolution: Int?
    @State private var matches = [OnlineRow]()
    @State private var loading = true
    @State private var category: String?
    @State private var limit: Double?
    @State private var localOnly = false
    @State private var downloads = ModelDownloads()
    @State private var showNotice = false

    private var providers: [any OnlineAssetProvider] {
        if providerID == "sketchfab", !localOnly, let page = sketchfab.page { return [page] }
        return catalog.filter { providerID == nil || $0.id == providerID }
    }

    private var packs: [String] {
        Set(providers.flatMap { $0.catalog.compactMap(\.pack) }).sorted()
    }

    private func remaining(in provider: any OnlineAssetProvider, name: String) -> OnlineAssetPack? {
        let done = Set(provider.catalog.filter {
            downloads.entries[OnlineRow.key(provider.id, $0.id, $0.defaultResolution)] != nil
        }.map(\.id))
        return OnlineAssetPack(provider: provider, name: name, excluding: done)
    }

    @ViewBuilder private var packPicker: some View {
        if !packs.isEmpty {
            Picker("Pack", selection: $selectedPack) {
                Text("All Packs").tag(nil as String?)
                ForEach(packs, id: \.self) { Text($0).tag(Optional($0)) }
            }
            .frame(maxWidth: 245)
            .onChange(of: selectedPack) { _, _ in kind = nil; category = nil; resolution = nil; limit = nil }
            if let selectedPack, let origin = providers.first(where: { $0.catalog.contains { $0.pack == selectedPack } }),
               origin.id != "smithsonian", let plan = remaining(in: origin, name: selectedPack) {
                let size = ByteCountFormatter.string(fromByteCount: plan.bytes, countStyle: .file)
                Button(plan.assets.isEmpty ? "Installed" : "Install Pack · \(size)") { confirmPack = true }
                    .fixedSize().disabled(plan.assets.isEmpty || downloads.current != nil)
                    .alert("Install \(selectedPack)?", isPresented: $confirmPack) {
                        Button("Cancel", role: .cancel) {}
                        Button("Install Pack") { downloads.install(plan, from: origin) }
                    } message: {
                        Text("Prepare all \(plan.assets.count) remaining items from \(origin.name), including any hidden by filters. Up to \(size) to download. Converted files use additional disk space. You can cancel and resume.")
                    }
            }
        }
    }

    private var filters: some View {
        let catalog = providers.flatMap(\.catalog).filter { selectedPack == nil || $0.pack == selectedPack }
        let isSketchfab = providerID == "sketchfab"
        let kinds = Set(catalog.map(\.kind))
        let relevant = catalog.filter { kind == nil || kind == $0.kind }
        let resolutions = Set(relevant.flatMap(\.resolutions)).sorted()
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Picker("Provider", selection: $providerID) {
                    Text("All Providers").tag(nil as String?)
                    ForEach(self.catalog, id: \.id) { Text($0.name).tag(Optional($0.id)) }
                }
                .onChange(of: providerID) { _, _ in sketchfab.reset(); selectedPack = nil; kind = nil; category = nil; resolution = nil; limit = nil }
                Picker("Type", selection: $kind) {
                    Text("All Types").tag(nil as OnlineAssetKind?)
                    ForEach(OnlineAssetKind.allCases.filter(kinds.contains), id: \.self) { type in
                        Text(type.label).tag(Optional(type))
                    }
                }
                .onChange(of: kind) { _, _ in category = nil; resolution = nil; limit = nil }
                Picker("Category", selection: $category) {
                    Text("All Categories").tag(nil as String?)
                    ForEach(isSketchfab ? SketchfabProvider.categories : Set(relevant.map(\.category)).sorted(), id: \.self) { Text($0).tag(Optional($0)) }
                }
                Picker("License", selection: $license) {
                    ForEach(OnlineLicenseFilter.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            }.labelsHidden()
            if isSketchfab && !localOnly {
                SketchfabToolbar(browser: sketchfab, query: search, category: category)
            }
            HStack(spacing: 12) {
                packPicker
                if !resolutions.isEmpty {
                    Picker("Resolution", selection: $resolution) {
                        Text("Auto").tag(nil as Int?)
                        ForEach(resolutions, id: \.self) { Text("\($0)K").tag(Optional($0)) }
                    }.fixedSize().help("Auto prefers 2K. Choosing a size filters to assets that offer it.")
                }
                if selectedPack == nil, relevant.contains(where: { $0.dimensions.count == 3 }) {
                    Picker("Longest side", selection: $limit) {
                        Text("Any Size").tag(nil as Double?)
                        ForEach([0.1, 0.25, 0.5, 1, 2, 5], id: \.self) { length in
                            Text("Up to \(length.formatted()) m").tag(Optional(length))
                        }
                    }.fixedSize().help("Assets without known three-dimensional bounds are excluded when a limit is set.")
                }
                Spacer(minLength: 2)
                Toggle("Downloaded", isOn: $localOnly).toggleStyle(.checkbox).fixedSize()
            }
        }.controlSize(.small)
    }

    private struct Query: Equatable {
        let license: OnlineLicenseFilter
        let remote: [String]?
        let local: Bool, semantic: Bool, cacheCount: Int
        let provider: String?, pack: String?, kind: OnlineAssetKind?, category: String?, limit: Double?, resolution: Int?, search: String
    }

    var body: some View {
        let query = Query(license: license, remote: sketchfab.page?.catalog.map { $0.id + $0.revision }, local: localOnly, semantic: semantic, cacheCount: localOnly && semantic ? downloads.entries.count : 0, provider: providerID, pack: selectedPack, kind: kind, category: category, limit: limit, resolution: resolution, search: search)
        let shown = localOnly ? matches.filter { downloads.entries[$0.id] != nil } : matches
        VStack(alignment: .leading, spacing: 10) {
            filters
            ScrollView {
                if loading && shown.isEmpty {
                    ProgressView().padding()
                } else if shown.isEmpty {
                    ContentUnavailableView(providerID == "sketchfab" && !localOnly && sketchfab.page == nil ? "Search Sketchfab to browse models" : localOnly ? "No matching downloads" : "No matching assets",
                                           systemImage: localOnly ? "arrow.down.circle" : "magnifyingglass",
                                           description: Text(localOnly ? "Turn off Downloaded to browse the catalog." : "Try another search, category or size."))
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 174), spacing: 14)], spacing: 16) {
                        ForEach(shown) { row in
                            OnlineModelTile(provider: row.provider, asset: row.asset, resolution: row.resolution, entry: downloads.entries[row.id], editor: editor, chrome: chrome,
                                            isBusy: downloads.current != nil) { downloads.download(row) }
                        }
                    }
                    .padding(2)
                }
            }
            .id(String(describing: query))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 10) {
                Button("Plan Scene", systemImage: "square.3.layers.3d") { showPlanner = true }
                    .disabled(downloads.current != nil)
                    .sheet(isPresented: $showPlanner) {
                        LibraryScenePanel(editor: editor, chrome: chrome, providers: catalog, license: license, prompt: search)
                    }
                Button("Model Credits", systemImage: "person.text.rectangle") { showCredits = true }
                    .sheet(isPresented: $showCredits) { ModelCreditsPanel(snapshot: editor.snapshot) }
                Text(shown.count == 1 ? "1 asset" : "\(shown.count) assets").foregroundStyle(.secondary).fixedSize()
                Spacer(minLength: 6)
                if let current = downloads.current {
                    Text(current.asset.name).lineLimit(1)
                    ProgressView(value: downloads.fraction).frame(width: 110).accessibilityLabel("Preparing \(current.asset.name)")
                    Button("Cancel") { downloads.task?.cancel() }
                } else if let notice = downloads.notice {
                    Label(notice.components(separatedBy: "\n").first ?? notice, systemImage: "exclamationmark.triangle").lineLimit(1)
                    Button("Details") { showNotice = true }
                        .popover(isPresented: $showNotice) {
                            ScrollView { Text(notice).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                                .frame(width: 380, height: 220).padding()
                        }
                    Button("Dismiss", systemImage: "xmark.circle.fill") { downloads.notice = nil }.labelStyle(.iconOnly).buttonStyle(.plain)
                } else {
                    if sketchfab.page == nil || providerID != "sketchfab" || localOnly {
                        Toggle("Semantic Search", isOn: $semantic).toggleStyle(.checkbox)
                            .help("Find related words in local catalogs. Shows the 200 closest matches.")
                    }
                }
            }
            .font(.system(size: 12)).controlSize(.small).frame(height: 22)
        }
        .task(id: query) {
            let list = providers
            let live = providerID == "sketchfab" && !localOnly && sketchfab.page != nil
            let ranked = query.semantic && !live && !query.search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if ranked {
                try? await Task.sleep(for: .milliseconds(170))
                guard !Task.isCancelled else { return }
                if index == nil {
                    let all = catalog
                    let prepared = await Task.detached(priority: .userInitiated) { AssetDiscovery(providers: all) }.value
                    guard !Task.isCancelled else { return }
                    index = prepared
                }
            }
            let engine = ranked ? index : nil
            let cached = query.local ? Set(downloads.entries.keys) : nil
            let results = await Task.detached(priority: .userInitiated) {
                let rows = OnlineRow.results(list, query: live || ranked ? "" : query.search, kind: query.kind, category: live ? nil : query.category,
                                  limit: query.limit, resolution: query.resolution).filter { query.license.allows($0.asset) && (query.pack == nil || $0.asset.pack == query.pack) }
                guard let engine else { return rows }
                let scores = engine.search(query.search, kind: query.kind, providerID: query.provider,
                                           license: query.license, limit: list.reduce(0) { $0 + $1.catalog.count })
                var byID = [String: OnlineRow]()
                for row in rows where cached?.contains(row.id) != false { byID[row.id] = row }
                return Array(scores.lazy.compactMap { match in
                    byID[OnlineRow.key(match.providerID, match.asset.id, query.resolution ?? match.asset.defaultResolution)]
                }.prefix(200))
            }.value
            guard !Task.isCancelled else { return }
            matches = results
            loading = false
        }
        .task(id: resolution) {
            let selected = resolution
            for provider in catalog {
                let cached = await OnlineAssetStore.shared.cachedEntries(from: provider, resolution: selected)
                guard !Task.isCancelled else { return }
                for asset in provider.catalog {
                    if let entry = cached[asset.id] {
                        downloads.entries[OnlineRow.key(provider.id, asset.id, selected ?? asset.defaultResolution)] = entry
                    }
                }
            }
        }
        .onChange(of: search) { _, _ in sketchfab.reset() }
        .onChange(of: category) { _, _ in sketchfab.reset() }
        .onChange(of: downloads.current?.id) { old, new in
            if new == nil, let old, downloads.entries[old] != nil, old.hasPrefix("9:sketchfab-") {
                index = nil
                catalog = OnlineAssets.providers
            }
        }
        .onDisappear { downloads.task?.cancel(); sketchfab.reset() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.assets.online")
    }
}

private struct OnlineModelTile: View {
    let provider: any OnlineAssetProvider
    let asset: OnlineAsset
    let resolution: Int?
    let entry: AssetEntry?
    let editor: DocumentEditorState
    let chrome: StudioChrome
    let isBusy: Bool
    let download: () -> Void
    @State private var showInfo = false
    @State private var transferSize: Int64?
    @State private var notes: [String] = []
    @State private var image: NSImage?
    @State private var hovering = false

    private var dimensions: String {
        let prefix = resolution.map { "\($0)K · " } ?? ""
        if asset.tileSize.count == 2 {
            return prefix + asset.tileSize.map { $0.formatted(.number.precision(.fractionLength(0...2))) }.joined(separator: " × ") + " m"
        }
        guard asset.dimensions.count == 3 else { return prefix + (asset.pack ?? asset.category) }
        let lengths = asset.dimensions.map { $0.formatted(.number.precision(.fractionLength(0...3))) }
        return prefix + lengths.joined(separator: " × ") + " m"
    }

    private var action: String {
        if let entry {
            if asset.kind == .animation { return "Add Figure" }
            switch entry.target.kind {
            case .world: return "Set Environment"
            case .material: return "Apply Material"
            default: return "Add to Scene"
            }
        }
        let bytes = transferSize ?? asset.byteCount(at: resolution)
        if bytes <= 0 { return "Download" }
        return "Download " + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private var picture: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(Color.primary.opacity(hovering ? 0.1 : 0.055))
            .frame(height: 118)
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(3)
                } else {
                    Image(systemName: asset.kind.symbol).font(.title).foregroundStyle(.tertiary)
                }
            }
            .overlay(alignment: .topTrailing) {
                if entry != nil {
                    Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .green).padding(6)
                }
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let entry {
                let item = LibraryItem(title: asset.name, kind: entry.target.kind, origin: .downloaded(entry))
                picture.accessibilityHidden(true).overlay {
                    AssetDragSource(item: item, picture: { image }, editor: editor, chrome: chrome,
                                    hint: entry.target.kind == .material ? "Apply to the selected mesh or drag onto another." : "Click to use, or drag into the scene.") { use(item) }
                }
            } else {
                Button(action: requestDownload) { picture }.buttonStyle(.plain).disabled(isBusy)
                    .accessibilityLabel("\(action) • \(asset.name)")
            }
            if provider is SketchfabProvider {
                HStack(spacing: 5) {
                    Link(asset.author, destination: asset.source).lineLimit(1)
                    Spacer(minLength: 2)
                    Link(asset.license, destination: asset.licenseURL).fixedSize()
                }.font(.system(size: 11))
            }
            Text(asset.name).font(.system(size: 12, weight: .medium)).lineLimit(1).help(asset.name)
            HStack(spacing: 4) {
                Image(systemName: asset.kind.symbol).accessibilityLabel(asset.kind.rawValue)
                Text(provider.name).fixedSize()
                Text("· " + dimensions).lineLimit(1)
            }.font(.system(size: 11)).foregroundStyle(.secondary).help("\(provider.name) · \(asset.kind.rawValue) · \(dimensions)")
            HStack {
                Button(action, systemImage: entry == nil ? "icloud.and.arrow.down" : "plus") {
                    if let entry { use(LibraryItem(title: asset.name, kind: entry.target.kind, origin: .downloaded(entry))) }
                    else { requestDownload() }
                }
                .disabled(isBusy && entry == nil)
                .accessibilityLabel("\(action) • \(asset.name)")
                Spacer(minLength: 0)
                if let entry, asset.kind == .animation {
                    Menu("Apply") {
                        if editor.snapshot.skeletons.isEmpty {
                            Text("Add a character first")
                        }
                        ForEach(editor.snapshot.skeletons.values.sorted { $0.name < $1.name }, id: \.id) { rig in
                            Button("Apply to “\(rig.name)”") { apply(entry, to: rig.id) }
                        }
                    }.fixedSize().help("Retarget this clip without adding the preview figure.")
                }
                Button("Asset Information", systemImage: "info.circle") { showInfo = true }
                    .labelStyle(.iconOnly).buttonStyle(.plain).help("Credits, license and source")
                    .accessibilityLabel("Information for \(asset.name)")
                    .popover(isPresented: $showInfo) { information }
            }.controlSize(.small)
        }
        .task(id: asset.id) {
            image = nil
            if let data = provider.previewData(asset), let picture = NSImage(data: data) {
                image = picture
                return
            }
            guard let url = asset.thumbnail, url.scheme == "https" else { return }
            let small = await Self.preview(url)
            if !Task.isCancelled, let small { image = NSImage(cgImage: small, size: .zero) }
        }
    }

    private func requestDownload() {
        if provider is SketchfabProvider { showInfo = true } else { download() }
    }

    private var information: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(asset.name).font(.headline)
            Text("\(asset.category)  ·  \(dimensions)").foregroundStyle(.secondary)
            if let bytes = transferSize ?? (asset.byteCount(at: resolution) > 0 ? asset.byteCount(at: resolution) : nil), bytes > 0 {
                Text("Source download · " + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
            }
            if let pack = asset.pack { Text(pack).font(.callout) }
            Text(entry?.summary ?? asset.credit).textSelection(.enabled).font(.callout)
            if provider is SketchfabProvider, entry == nil {
                Text("Use your connected Sketchfab account to download. Include the required credits when sharing.").font(.caption)
                Button(action) { showInfo = false; download() }.disabled(isBusy)
            }
            if !notes.isEmpty {
                Label("Import Notes", systemImage: "exclamationmark.triangle").font(.headline)
                ScrollView {
                    Text(notes.joined(separator: "\n\n")).textSelection(.enabled).font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 150)
            }
            HStack {
                Link("Source", destination: asset.source)
                Link(asset.license, destination: asset.licenseURL)
                Spacer()
                Button("Copy Credit") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(asset.credit, forType: .string)
                }
            }
        }
        .padding().frame(width: 360)
        .task(id: entry?.id) {
            guard entry != nil else {
                if asset.byteCount(at: resolution) == 0 {
                    transferSize = try? await provider.downloadSize(asset, resolution: resolution)
                }
                return
            }
            notes = await OnlineAssetStore.shared.cachedResult(asset, from: provider, resolution: resolution)?.warnings ?? []
        }
    }

    private func apply(_ entry: AssetEntry, to skeleton: SkeletonID) {
        let before = editor.snapshot
        chrome.panel = nil
        Task {
            do {
                let move = try await Task.detached(priority: .userInitiated) {
                    try OnlineAnimation.transfer(entry, to: skeleton, in: before)
                }.value
                guard !editor.hasActivePreview, editor.snapshot.documentID == before.documentID, editor.snapshot.revision == before.revision else {
                    throw LibraryError("The scene changed. Apply the motion again.")
                }
                if editor.commit(move.command) {
                    editor.statusBannerMessage = (["Applied “\(move.clip.name)”"] + move.notes).joined(separator: " ")
                }
            } catch { editor.reportTransientError(error.localizedDescription) }
        }
    }

    private func use(_ item: LibraryItem) {
        editor.add(item)
        chrome.panel = nil
    }

    /// Previews do not require sign-in. Keep their cache, credentials and cookies separate from the browser.
    private nonisolated static let previews: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = URLCache(memoryCapacity: 48 << 20, diskCapacity: 0)
        return URLSession(configuration: config)
    }()

    /// Request only the thumbnails in view. Keep scrolling responsive even with oversized source pictures.
    private nonisolated static func preview(_ url: URL) async -> CGImage? {
        var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 20)
        request.setValue("MacPoly/\(PolyCoreModule.version) (3D asset library)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await previews.data(for: request), !Task.isCancelled,
              (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 8 << 20,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 384
        ] as CFDictionary)
    }
}
