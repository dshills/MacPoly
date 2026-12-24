import AppKit
import Observation
import PolyCore
import PolyStorage

/// The artist's libraries and what is in them, shared by all windows.
@MainActor
@Observable
final class AssetShelf {
    static let shared = AssetShelf()

    private(set) var libraries: AssetLibraries
    private(set) var entries = [AssetEntry]()
    private(set) var unreadable = [URL]()
    private(set) var isReading = false
    /// How assets come in, remembered between launches.
    var method: AssetMethod { didSet { defaults.set(method.rawValue, forKey: "assetMethod") } }
    /// Offered for the next asset, because most libraries have one author.
    var author: String { didSet { defaults.set(author, forKey: "assetAuthor") } }

    @ObservationIgnored private let file: URL
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let index = AssetIndex()
    @ObservationIgnored private var reading: Task<Void, Never>?

    init(file: URL? = nil) {
        let isolated = ProcessInfo.processInfo.environment["MACPOLY_ISOLATED_DEFAULTS"] == "1" || UserPreferences.shared.isIsolated
        let folder = isolated ? FileManager.default.temporaryDirectory.appending(path: "MacPoly-\(ProcessInfo.processInfo.processIdentifier)")
            : URL.applicationSupportDirectory.appending(path: "MacPoly")
        self.file = file ?? folder.appending(path: "AssetLibraries.json")
        defaults = isolated ? UserDefaults(suiteName: "MacPoly-Assets-\(ProcessInfo.processInfo.processIdentifier)") ?? .standard : .standard
        libraries = AssetLibraries.load(from: self.file)
        method = defaults.string(forKey: "assetMethod").flatMap(AssetMethod.init) ?? .reuse
        author = defaults.string(forKey: "assetAuthor") ?? ""
    }

    /// Looks through the libraries again. Projects that did not change are not read again.
    @discardableResult
    func refresh() -> Task<Void, Never> {
        reading?.cancel()
        isReading = true
        let libraries = libraries, index = index
        let task = Task {
            let look = Task.detached(priority: .userInitiated) { await index.entries(in: libraries.allProjects(shipped: AssetLibraries.shippedFolder)) }
            let found = await withTaskCancellationHandler { await look.value } onCancel: { look.cancel() }
            guard !Task.isCancelled else { return }
            entries = found.entries
            unreadable = found.unreadable
            isReading = false
        }
        reading = task
        return task
    }

    func add(_ urls: [URL]) { change { for url in urls { $0.add(url) } } }
    func remove(_ url: URL) { change { $0.remove(url) } }

    /// A project with assets joins the library when it is saved, unless the artist took it out before.
    func projectWasSaved(_ url: URL, hasAssets: Bool) {
        let known = libraries.projects.contains(url.standardizedFileURL)
        if hasAssets && !known { change { $0.add(url, asked: false) } } else if hasAssets || known { refresh() }
    }

    private func change(_ edit: (inout AssetLibraries) -> Void) {
        var next = libraries
        edit(&next)
        guard next != libraries else { return }
        libraries = next
        do { try next.save(to: file) } catch { NSApp.presentError(error) }
        refresh()
    }
}

extension AssetMethod {
    var title: String {
        switch self {
        case .reuse: "Append and Reuse"
        case .append: "Append"
        case .link: "Link"
        }
    }
    var detail: String {
        switch self {
        case .reuse: "Adds a copy that shares meshes, materials and pictures with copies already here."
        case .append: "Adds a copy with everything of its own."
        case .link: "Stays connected to its project, so you can bring in later changes."
        }
    }
}
