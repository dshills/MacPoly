import AppKit
import SwiftUI

// MARK: - Help

/// Help for the first day: what to click to make, color, light, animate, picture and share something.
/// The names in bold are the names on the buttons. When a button gets a new name, its step changes with it.
public struct HelpTutorialView: View {
    public let onOpenWindmillExample: () -> Void
    public let onOpenShortcuts: () -> Void

    @State private var selectedSection: SectionKind?
    @State private var manual: [HelpManual.Block] = []

    public enum SectionKind: String, CaseIterable, Identifiable, Sendable {
        case tutorial = "Your First Day"
        case around = "Looking Around"
        case recovery = "Keeping Your Work Safe"
        case reference = "The Whole Manual"

        public var id: String { rawValue }

        var symbol: String {
            switch self {
            case .tutorial: "sun.horizon"
            case .around: "hand.draw"
            case .recovery: "lifepreserver"
            case .reference: "book"
            }
        }
    }

    public init(
        initialSection: SectionKind = .tutorial,
        onOpenWindmillExample: @escaping () -> Void,
        onOpenShortcuts: @escaping () -> Void
    ) {
        self.onOpenWindmillExample = onOpenWindmillExample
        self.onOpenShortcuts = onOpenShortcuts
        self._selectedSection = State(initialValue: initialSection)
    }

    public var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                List(SectionKind.allCases, selection: $selectedSection) { section in
                    Label(section.rawValue, systemImage: section.symbol).tag(section)
                }
                .listStyle(.sidebar)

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

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    switch selectedSection ?? .tutorial {
                    case .tutorial: firstDay
                    case .around: lookingAround
                    case .recovery: safety
                    case .reference: wholeManual
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(selectedSection)
        }
        .frame(minWidth: 780, minHeight: 600)
        .onAppear { manual = HelpManual.load() }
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

    // MARK: The Whole Manual

    @ViewBuilder
    private var wholeManual: some View {
        if manual.isEmpty {
            Text("The manual is missing from this copy of MacPoly. Installing MacPoly again brings it back.")
        }
        ForEach(manual) { HelpBlockView(block: $0) }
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

    var body: some View {
        switch block.kind {
        case .heading(let level):
            Text(HelpManual.styled(block.text)).font([.title.weight(.bold), .title2.weight(.semibold)].dropFirst(level - 1).first ?? .headline)
                .padding(.top, level == 1 ? 0 : 10).accessibilityAddTraits(.isHeader)
        case .text: Text(HelpManual.styled(block.text)).textSelection(.enabled)
        case .item(let mark):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(mark).foregroundStyle(.secondary).monospacedDigit()
                Text(HelpManual.styled(block.text)).textSelection(.enabled)
            }
        case .row:
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                let cells = block.text.components(separatedBy: "\u{1}")
                ForEach(cells.indices, id: \.self) { index in
                    Text(HelpManual.styled(cells[index])).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        case .code:
            Text(block.text).font(.system(.callout, design: .monospaced)).textSelection(.enabled).padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        case .rule: Divider()
        }
    }
}
