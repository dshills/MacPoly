import AppKit
import SwiftUI
import PolyCore
import AVKit

// MARK: - Help

/// Help for the first day: what to click to make, color, light, animate, picture and share something.
/// The names in bold are the names on the buttons. When a button gets a new name, its step changes with it.
public struct HelpTutorialView: View {
    public let onOpenWindmillExample: () -> Void
    public let onOpenShortcuts: () -> Void

    @State private var selectedSection: SectionKind?
    private let contextPage: String
    private let openExample: (URL) -> Void
    @State private var library: HelpManual.Library?
    @State private var query = ""
    @State private var results: [HelpManual.Page] = []
    @State private var pendingPage: String?
    @State private var route = HelpManual.home
    @State private var history: [String] = []
    @State private var movie: URL?
    @State private var linkError = false

    public enum SectionKind: String, CaseIterable, Identifiable, Sendable {
        case tutorial = "Your First Day"
        case around = "Looking Around"
        case recovery = "Keeping Your Work Safe"
        case guide = "Studio Guide"
        case academy = "Academy"
        case examples = "Scene Gallery"
        case context = "Current Tool"
        case reference = "The Whole Manual"

        public var id: String { rawValue }

        var symbol: String {
            switch self {
            case .tutorial: "sun.horizon"
            case .around: "hand.draw"
            case .recovery: "lifepreserver"
            case .reference: "book"
            case .guide: "books.vertical"
            case .academy: "graduationcap"
            case .examples: "photo.on.rectangle"
            case .context: "cursorarrow.click"
            }
        }
    }

    public init(
        initialSection: SectionKind = .tutorial,
        contextPage: String = "docs/studio/reference/model.md",
        openExample: @escaping (URL) -> Void = { _ in },
        onOpenWindmillExample: @escaping () -> Void,
        onOpenShortcuts: @escaping () -> Void
    ) {
        self.contextPage = contextPage
        self.openExample = openExample
        self._route = State(initialValue: Self.startPage(initialSection, context: contextPage))
        self.onOpenWindmillExample = onOpenWindmillExample
        self.onOpenShortcuts = onOpenShortcuts
        self._selectedSection = State(initialValue: initialSection)
    }

    public var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                TextField("Search all guides", text: $query)
                    .textFieldStyle(.roundedBorder).padding([.horizontal, .top], 10)
                    .accessibilityIdentifier("macpoly.help.search")
                List(SectionKind.allCases, selection: $selectedSection) { section in
                    Label(section.rawValue, systemImage: section.symbol).tag(section)
                }
                .listStyle(.sidebar)
                .onChange(of: selectedSection) { _, section in
                    query = ""
                    history = []
                    route = pendingPage ?? Self.startPage(section, context: contextPage)
                    pendingPage = nil
                }

                VStack(alignment: .leading, spacing: 8) {
                    Button("Open Windmill Example", action: onOpenWindmillExample)
                        .accessibilityIdentifier("macpoly.help.openExample")
                    Button("Keyboard Shortcuts", action: onOpenShortcuts)
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                        Text("MacPoly \(version)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .controlSize(.small)
                .padding(12)
            }
            .frame(width: 210)

            Divider()

            VStack(spacing: 0) {
                if !query.isEmpty {
                    searchResults
                } else if let section = selectedSection, [.tutorial, .around, .recovery].contains(section) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if section == .tutorial { firstDay }
                            else if section == .around { lookingAround }
                            else { safety }
                        }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
                    }.id(section)
                } else {
                    reader
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 800, minHeight: 600)
        .task {
            guard let root = Bundle.main.resourceURL?.appendingPathComponent("Docs") else { return }
            library = await Task.detached { HelpManual.Library(root: root) }.value
        }
        .task(id: query + (library == nil ? "0" : "1")) {
            guard let library, !query.isEmpty else { results = []; return }
            let words = query
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            let hits = await Task.detached { library.search(words) }.value
            if !Task.isCancelled { results = hits }
        }
        .sheet(isPresented: Binding(get: { movie != nil }, set: { if !$0 { movie = nil } })) {
            if let movie { GuideMovie(url: movie) }
        }
        .alert("This resource is missing from this copy of MacPoly.", isPresented: $linkError) {
            Button("OK", role: .cancel) {}
        }
        .accessibilityIdentifier("macpoly.help.root")
    }

    // MARK: Your First Day

    @ViewBuilder
    private var firstDay: some View {
        title("Welcome to MacPoly!", "Seven small steps. Try them in any order, and undo anything with ⌘Z.")
        step("plus", "Make something", """
            Click **Add** at the top and pick a shape. Choose **Move** on the left and drag the arrows. **Rotate** and **Scale** are right below it.

            To change the shape itself, press **Tab** and then **3**. Click a side, press **E**, pull it out with the pointer and press **Return**. **Tab** brings you back.
            """)
        step("paintpalette", "Color it", """
            Click your shape, open **Materials** at the bottom and pick one: metal, wood, glass and many more.
            """)
        step("sun.max", "Light it", """
            Open **Lighting** at the bottom and pick a sky. **Light It for Me** sets up finished lights for you.
            """)
        step("figure.run", "Move a character", """
            Click **Add** and pick one of the **Characters That Move**. The first one in a project starts moving right away.

            Click **Timeline** at the bottom right. The menu at its left end holds the moves, such as a walk and a run. **Space** plays and stops.
            """)
        step("camera.shutter.button", "Take a picture", """
            Turn the view until you like it. Open **Picture** at the bottom, choose a size and quality, and click **Save Picture…**.

            For a movie, click **Export** at the top and choose **Movie**.
            """)
        step("gamecontroller", "Bring it into a game", """
            Click **Export** at the top and choose **Game Engine or Web**. You get one GLB file with shapes, materials and moves. If something can’t go along, MacPoly tells you first.
            """)
        step("sparkles", "Let an AI help", """
            Choose **MacPoly > Settings** and open **Agents**. Connect the AI you use, then ask it for something, such as “Build me a small cabin at sunset in MacPoly.”

            You can watch it build. **Pause** and **Take Over** are always there, so you stay in charge.
            """)
        Text("Not sure what comes next? The line at the bottom of the window always has a tip.")
            .foregroundStyle(.secondary).padding(.top, 4)
    }

    // MARK: Looking Around

    @ViewBuilder
    private var lookingAround: some View {
        title("Looking Around", "A trackpad or any mouse is all you need.")
        VStack(alignment: .leading, spacing: 10) {
            key("⌥ drag", "Turn the view")
            key("Two fingers", "Slide the view. **⇧⌥ drag** does it with a mouse")
            key("Pinch", "Zoom in and out. A mouse wheel works too")
            key("F", "Bring the selected object close")
            key("⇧F", "See everything")
            key("⌘K", "Find any command by its name")
            key("⌘Z", "Undo the last step")
            key("Space", "Play and stop the animation")
        }
        Text(.init("The **compass** at the top right shows where you are looking from. Click one of its ends to look from there."))
        Text(.init("The buttons above the view change how it is drawn: **Solid** is best for building, **Material** shows the colors, and **Ray Traced** is the final look."))
    }

    // MARK: Keeping Your Work Safe

    @ViewBuilder
    private var safety: some View {
        title("Keeping Your Work Safe", "MacPoly looks after your work, even when something goes wrong.")
        step("square.and.arrow.down", "Save your project", """
            Press **⌘S**. Everything stays in one project file on this Mac. An example you change gets a place of its own when you save it.
            """)
        step("arrow.counterclockwise", "If MacPoly closed unexpectedly", """
            While you work, MacPoly keeps a safety copy of what you haven’t saved. After a crash it shows what it found. Choose **Open Recovered Copy**. It opens as a new project, and your saved file stays as it was.
            """)
        step("doc.on.doc", "If the file changed somewhere else", """
            When another program changed your project file, MacPoly asks before it saves. **Reload from Disk** takes the other version. **Save Copy…** keeps yours in a new file.
            """)
        step("photo.badge.exclamationmark", "If a picture is missing", """
            Open **UV & Materials**, find the picture and click **Find File…**. Your shapes and settings are still there.
            """)
    }

    private static func startPage(_ section: SectionKind?, context: String) -> String {
        switch section {
        case .reference: "docs/HELP.md"
        case .academy: HelpManual.academy
        case .examples: HelpManual.gallery
        case .context: context
        default: HelpManual.home
        }
    }

    private func visit(_ target: String) {
        if route != target { history.append(route) }
        route = target
    }

    private var searchResults: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("\(results.count) guides").font(.headline)
                Spacer()
                Button("Clear") { query = "" }
            }.padding()
            List(results) { page in
                Button {
                    let match = HelpManual.blocks(page.source).first {
                        $0.text.localizedCaseInsensitiveContains(query)
                    }
                    let destination = page.id + (match.map { "#block-\($0.id)" } ?? "")
                    query = ""
                    if selectedSection == .guide { visit(destination) }
                    else { pendingPage = destination; selectedSection = .guide }
                } label: {
                    VStack(alignment: .leading) {
                        Text(page.title).font(.headline)
                        Text(page.id).font(.caption).foregroundStyle(.secondary)
                    }
                }.buttonStyle(.plain)
            }
        }
    }

    private var reader: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Back", systemImage: "chevron.left") {
                    if let previous = history.popLast() { route = previous }
                }.disabled(history.isEmpty)
                Button("Contents") { visit(Self.startPage(selectedSection, context: contextPage)) }
                Spacer()
                Button("First Picture") { visit("docs/studio/start.md") }
            }.padding(12)
            Divider()
            if let library {
                if route == HelpManual.gallery {
                    gallery
                } else if let page = library.pages[String(route.prefix { $0 != "#" })] {
                    GuideArticle(page: page, route: route, open: open)
                        .id(route)
                        .environment(\.openURL, OpenURLAction { open($0) })
                } else {
                    ContentUnavailableView("Guide unavailable", systemImage: "book.closed")
                }
            } else { ProgressView() }
        }
    }

    private var gallery: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 215))], spacing: 15) {
                ForEach(ExampleDescriptions.all.keys.sorted(), id: \.self) { key in
                    let item = ExampleDescriptions.entry(for: key)
                    Button {
                        if let url = HelpManual.resolve("/Examples/\(key).macpoly", on: route) { _ = open(url) }
                    } label: {
                        VStack(alignment: .leading) {
                            if let path = Bundle.main.url(forResource: key, withExtension: "webp", subdirectory: "Docs/studio/thumbs"),
                               let image = NSImage(contentsOf: path) {
                                Image(nsImage: image).resizable().scaledToFit()
                            }
                            Text(item.title).font(.headline)
                            Text(item.detail).lineLimit(3).foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain).accessibilityHint("Open example")
                }
            }.padding()
        }
    }

    private func open(_ url: URL) -> OpenURLAction.Result {
        if url.scheme == "https" { return .systemAction }
        guard url.scheme == "studio-guide", url.host == "local" else { return .discarded }
        let path = String(url.path.dropFirst())
        if library?.pages[path] != nil {
            visit(path + (url.fragment.map { "#" + $0 } ?? ""))
        } else if [HelpManual.gallery, "docs/studio/gallery.html", "Examples", "Examples/"].contains(path) {
            visit(HelpManual.gallery)
        } else if let file = HelpManual.asset(url) {
            if file.pathExtension == "mp4" { movie = file }
            else if ["macpoly","cadlink"].contains(file.pathExtension) { openExample(file) }
            else { NSWorkspace.shared.open(file) }
        } else if url.pathExtension == "macpoly" || url.pathExtension == "cadlink" {
            linkError = true
        } else if let remote = URL(string: "https://github.com/dshills/MacPoly/blob/main/" + path
                                     + (url.fragment.map { "#" + $0 } ?? "")) {
            return .systemAction(remote)
        }
        return .handled
    }
    // MARK: Parts

    private func title(_ text: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text).font(.title.weight(.bold)).accessibilityAddTraits(.isHeader)
            Text(detail).font(.title3).foregroundStyle(.secondary)
        }
        .padding(.bottom, 6)
    }

    private func step(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium)).foregroundStyle(.tint)
                .frame(width: 38, height: 38)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                ForEach(text.components(separatedBy: "\n\n"), id: \.self) { Text(.init($0)).lineSpacing(2) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func key(_ keys: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            StudioKeycap(keys).frame(width: 96, alignment: .trailing)
            Text(.init(text))
        }
        .accessibilityElement(children: .combine)
    }
}

private struct HelpBlockView: View {
    let block: HelpManual.Block
    let page: String

    private func styled(_ text: String) -> AttributedString {
        HelpManual.styled(text, page: page)
    }

    var body: some View {
        switch block.kind {
        case .heading(let level):
            Text(styled(block.text)).font([.title.weight(.bold), .title2.weight(.semibold)].dropFirst(level - 1).first ?? .headline)
                .padding(.top, level == 1 ? 0 : 10).accessibilityAddTraits(.isHeader)
        case .text: Text(styled(block.text)).textSelection(.enabled)
        case .item(let mark):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(mark).foregroundStyle(.secondary).monospacedDigit()
                Text(styled(block.text)).textSelection(.enabled)
            }
        case .row:
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                let cells = block.text.components(separatedBy: "\u{1}")
                ForEach(cells.indices, id: \.self) { index in
                    Text(styled(cells[index])).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        case .code:
            Text(block.text).font(.system(.callout, design: .monospaced)).textSelection(.enabled).padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        case .picture(let source):
            if let url = HelpManual.resolve(source, on: page),
               let file = HelpManual.asset(url), let image = NSImage(contentsOf: file) {
                Image(nsImage: image).resizable().scaledToFit().accessibilityLabel(block.text)
                Text(block.text).font(.callout).foregroundStyle(.secondary)
            } else { Text(block.text) }
        case .rule: Divider()
        }
    }
}

private struct GuideArticle: View {
    let page: HelpManual.Page
    let route: String
    let open: (URL) -> OpenURLAction.Result

    var body: some View {
        let blocks = HelpManual.blocks(page.source)
        let target = route.split(separator: "#", maxSplits: 1).dropFirst().first.map(String.init)
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if let source = Self.lessons[page.id],
                       let url = HelpManual.resolve("/" + source, on: page.id) {
                        Button("Open Example", systemImage: "folder") { _ = open(url) }
                            .accessibilityIdentifier("macpoly.help.openLesson")
                    }
                    ForEach(blocks) { block in
                        HelpBlockView(block: block, page: page.id).id(block.id)
                    }
                }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
            }.onAppear {
                guard let target, let match = blocks.first(where: {
                    if target == "block-\($0.id)" { return true }
                    if case .heading = $0.kind { return HelpManual.anchor($0.text) == target }
                    return false
                }) else { return }
                reader.scrollTo(match.id, anchor: .top)
            }
        }
    }

    static let lessons: [String: String] = {
        var paths = ["docs/studio/start.md": "Examples/Windmill.macpoly"]
        for (id, name) in ["windmill":"Windmill", "marbles":"MarbleRun", "perfume":"PerfumeBottle",
                           "dragon":"EmberDragon", "lantern":"LanternExplorer", "library":"RainyLibrary",
                           "hummingbird":"Hummingbird"] {
            paths["docs/studio/academy/\(id).md"] = "Examples/\(name).macpoly"
        }
        paths["docs/studio/academy/clockwork.md"] = "docs/milestones/Clockwork.macpoly"
        paths["docs/studio/academy/studio.md"] = "Fixtures/Parity/cad/Before.cadlink"
        return paths
    }()
}

private struct GuideMovie: View {
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer

    init(url: URL) { _player = State(initialValue: AVPlayer(url: url)) }

    var body: some View {
        VStack {
            VideoPlayer(player: player).frame(width: 620, height: 380)
            Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
        }.padding().onAppear { player.play() }.onDisappear { player.pause() }
    }
}
