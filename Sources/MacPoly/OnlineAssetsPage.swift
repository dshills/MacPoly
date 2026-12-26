import AppKit
import ImageIO
import PolyCore
import PolyJobs
import PolyStorage
import SwiftUI

/// The Library's online tab. Each provider has its own search results and download state.
struct OnlineAssetsPage: View {
    let editor: DocumentEditorState
    let chrome: StudioChrome
    let search: String
    @State private var selected = OnlineAssets.providers.first?.id ?? ""

    var body: some View {
        let providers = OnlineAssets.providers
        if providers.count > 1 {
            Picker("Provider", selection: $selected) {
                ForEach(providers, id: \.id) { Text($0.name).tag($0.id) }
            }.fixedSize()
        }
        if let provider = providers.first(where: { $0.id == selected }) {
            ProviderBrowser(editor: editor, chrome: chrome, provider: provider, search: search)
                .id(provider.id)
        }
    }
}

@MainActor @Observable private final class ModelDownloads {
    var entries = [String: AssetEntry]()
    var current: OnlineAsset?
    var fraction = 0.0
    var notice: String?
    @ObservationIgnored var task: Task<Void, Never>?

    func download(_ asset: OnlineAsset, from provider: any OnlineAssetProvider) {
        guard current == nil else { return }
        current = asset
        fraction = 0
        notice = nil
        task = Task {
            defer { current = nil; task = nil }
            do {
                let result = try await OnlineAssetStore.shared.prepare(asset, from: provider) { value in
                    Task { @MainActor in
                        guard self.current?.id == asset.id else { return }
                        self.fraction = max(self.fraction, min(value, 1))
                    }
                }
                entries[asset.id] = result.entry
                if !result.warnings.isEmpty {
                    notice = (["“\(asset.name)” is ready with some changes."] + result.warnings).joined(separator: "\n\n")
                }
            } catch {
                if !Task.isCancelled { notice = "Couldn’t download “\(asset.name)”.\n\n\(error.localizedDescription)" }
            }
        }
    }
}

private struct ProviderBrowser: View {
    let editor: DocumentEditorState
    let chrome: StudioChrome
    let provider: any OnlineAssetProvider
    let search: String
    @State private var category: String?
    @State private var limit: Double?
    @State private var localOnly = false
    @State private var downloads = ModelDownloads()
    @State private var showNotice = false

    private var filters: some View {
        HStack(spacing: 12) {
            Picker("Category", selection: $category) {
                Text("All Categories").tag(nil as String?)
                ForEach(Set(provider.catalog.map(\.category)).sorted(), id: \.self) { Text($0).tag(Optional($0)) }
            }
            .labelsHidden().accessibilityLabel("Category")
            Picker("Longest side", selection: $limit) {
                Text("Any Size").tag(nil as Double?)
                ForEach([0.1, 0.25, 0.5, 1, 2, 5], id: \.self) { length in
                    Text("Up to \(length.formatted()) m").tag(Optional(length))
                }
            }
            .labelsHidden().accessibilityLabel("Longest side").help("Limit the model’s longest side. Models with unknown sizes are excluded.")
            Toggle("Downloaded", isOn: $localOnly).toggleStyle(.checkbox).fixedSize()
        }
        .controlSize(.small)
    }

    var body: some View {
        let matches = OnlineAssets.search(provider, query: search, category: category, maxSize: limit)
        let shown = localOnly ? matches.filter { downloads.entries[$0.id] != nil } : matches
        VStack(alignment: .leading, spacing: 10) {
            filters
            ScrollView {
                if shown.isEmpty {
                    ContentUnavailableView(localOnly ? "No matching downloads" : "No matching models",
                                           systemImage: localOnly ? "arrow.down.circle" : "magnifyingglass",
                                           description: Text(localOnly ? "Turn off Downloaded to browse the catalog." : "Try another search, category or size."))
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 174), spacing: 14)], spacing: 16) {
                        ForEach(shown) { asset in
                            OnlineModelTile(provider: provider, asset: asset, entry: downloads.entries[asset.id], editor: editor, chrome: chrome,
                                            isBusy: downloads.current != nil) { downloads.download(asset, from: provider) }
                        }
                    }
                    .padding(2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 10) {
                Text(shown.count == 1 ? "1 model" : "\(shown.count) models").foregroundStyle(.secondary).fixedSize()
                Spacer(minLength: 6)
                if let current = downloads.current {
                    Text(current.name).lineLimit(1)
                    ProgressView(value: downloads.fraction).frame(width: 110).accessibilityLabel("Preparing \(current.name)")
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
                    Label("Credits and license terms on each model", systemImage: "info.circle").foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 12)).controlSize(.small).frame(height: 22)
        }
        .task {
            let cached = await OnlineAssetStore.shared.cachedEntries(from: provider)
            if !Task.isCancelled { downloads.entries.merge(cached) { current, _ in current } }
        }
        .onDisappear { downloads.task?.cancel() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.assets.online")
    }
}

private struct OnlineModelTile: View {
    let provider: any OnlineAssetProvider
    let asset: OnlineAsset
    let entry: AssetEntry?
    let editor: DocumentEditorState
    let chrome: StudioChrome
    let isBusy: Bool
    let download: () -> Void
    @State private var showInfo = false
    @State private var notes: [String] = []
    @State private var image: NSImage?
    @State private var hovering = false

    private var dimensions: String {
        guard asset.dimensions.count == 3 else { return "Size unknown" }
        let lengths = asset.dimensions.map { $0.formatted(.number.precision(.fractionLength(0...3))) }
        return lengths.joined(separator: " × ") + " m"
    }

    private var action: String {
        if entry != nil { return "Add to Scene" }
        if asset.bytes <= 0 { return "Download" }
        return "Download " + ByteCountFormatter.string(fromByteCount: asset.bytes, countStyle: .file)
    }

    private var picture: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(Color.primary.opacity(hovering ? 0.1 : 0.055))
            .frame(height: 118)
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(3)
                } else {
                    Image(systemName: "cube").font(.title).foregroundStyle(.tertiary)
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
                                    hint: "Click to add, or drag onto a surface.") { use(item) }
                }
            } else {
                Button(action: download) { picture }.buttonStyle(.plain).disabled(isBusy)
                    .accessibilityLabel("\(action) • \(asset.name)")
            }
            Text(asset.name).font(.system(size: 12, weight: .medium)).lineLimit(1).help(asset.name)
            Text(dimensions).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).help("Width × height × depth")
            HStack {
                Button(action, systemImage: entry == nil ? "icloud.and.arrow.down" : "plus") {
                    if let entry { use(LibraryItem(title: asset.name, kind: entry.target.kind, origin: .downloaded(entry))) }
                    else { download() }
                }
                .disabled(isBusy && entry == nil)
                .accessibilityLabel("\(action) • \(asset.name)")
                Spacer(minLength: 0)
                Button("Model Information", systemImage: "info.circle") { showInfo = true }
                    .labelStyle(.iconOnly).buttonStyle(.plain).help("Credits, license and source")
                    .accessibilityLabel("Information for \(asset.name)")
                    .popover(isPresented: $showInfo) { information }
            }.controlSize(.small)
        }
        .task(id: asset.thumbnail) {
            image = nil
            guard let url = asset.thumbnail, url.scheme == "https" else { return }
            let small = await Self.preview(url)
            if !Task.isCancelled, let small { image = NSImage(cgImage: small, size: .zero) }
        }
    }

    private var information: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(asset.name).font(.headline)
            Text("\(asset.category)  ·  \(dimensions)").foregroundStyle(.secondary)
            Text(entry?.summary ?? asset.credit).textSelection(.enabled).font(.callout)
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
            guard entry != nil else { return }
            notes = await OnlineAssetStore.shared.cachedResult(asset, from: provider)?.warnings ?? []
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
        let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 20)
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
