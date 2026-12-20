import PolyCore
import AppKit
import SwiftUI
import PolyStorage

// MARK: - Offline Help, 5-Minute Guided Prop Tutorial & Recovery Guide (UI-04 / SHIP-01)

public struct HelpTutorialView: View {
    public let initialSection: SectionKind
    public let onOpenWindmillExample: () -> Void
    public let onOpenShortcuts: () -> Void

    @State private var selectedSection: SectionKind
    @State private var bundledHelpMarkdown: String?

    public enum SectionKind: String, CaseIterable, Identifiable, Sendable {
        case tutorial = "5-Minute Prop Tutorial"
        case recovery = "Recovery & File Safety"
        case reference = "Full Offline Manual"
        case versionInfo = "Version & Limits"

        public var id: String { rawValue }
    }

    public init(
        initialSection: SectionKind = .tutorial,
        onOpenWindmillExample: @escaping () -> Void,
        onOpenShortcuts: @escaping () -> Void
    ) {
        self.initialSection = initialSection
        self.onOpenWindmillExample = onOpenWindmillExample
        self.onOpenShortcuts = onOpenShortcuts
        self._selectedSection = State(initialValue: initialSection)
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Label("MacPoly Help & Documentation", systemImage: "book.fill")
                    .font(.headline)
                Spacer()
                Button("Open Windmill Example") {
                    onOpenWindmillExample()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityIdentifier("macpoly.help.openExample")

                Button("Keyboard Shortcuts") {
                    onOpenShortcuts()
                }
                .controlSize(.small)
            }
            .padding(12)

            Divider()

            HStack(spacing: 0) {
                List(SectionKind.allCases, selection: $selectedSection) { section in
                    Text(section.rawValue).tag(section)
                }
                .listStyle(.sidebar)
                .frame(width: 200)

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        switch selectedSection {
                        case .tutorial:
                            tutorialContent
                        case .recovery:
                            recoveryGuideContent
                        case .reference:
                            if let md = bundledHelpMarkdown {
                                Text(md)
                                    .font(.system(.callout, design: .default))
                                    .textSelection(.enabled)
                            } else {
                                tutorialContent
                            }
                        case .versionInfo:
                            versionLimitsContent
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(width: 760, height: 540)
        .onAppear {
            bundledHelpMarkdown = Self.loadBundledHelpMarkdown()
        }
        .accessibilityIdentifier("macpoly.help.root")
    }

    private var tutorialContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("5-Minute Guided Prop Build (Hard-Surface Windmill)")
                .font(.title2.weight(.bold))
            Text("Every step works offline on a trackpad—no middle mouse button or numeric keypad needed.")
                .foregroundStyle(.secondary)

            stepCard(1, "Start & Shape the Tower",
                     "Begin with the default 2 m Cube. Press Tab to enter Edit mode, press 3 for Face domain, select the top face, press I to Inset, then E to Extrude upward. Press Return to commit each live preview.")
            stepCard(2, "Add Non-Destructive Modifiers",
                     "Press Tab to return to Object mode. In the trailing Inspector, add a Bevel or Mirror modifier. Use 'Apply Through Here' only when you want to bake a prefix into a unique editable base mesh.")
            stepCard(3, "Linked Blades & Pivot",
                     "Create a blade mesh, then press Option-D (Duplicate Linked) to share base mesh data across all 4 blades. Editing one blade updates all four simultaneously.")
            stepCard(4, "Unwrap UVs & Assign PBR Material",
                     "Switch to the UV & Materials workspace. Mark UV seams on edges, click Unwrap (LSCM) and Pack 2048² (4px), then import a PNG texture into the Image Well and assign it to Base Color.")
            stepCard(5, "Animate & Deliver",
                     "Switch to Animate, create a 48-frame 24 fps clip (frames 0…47 with terminal loop key at 48), press K to keyframe rotation, then export self-contained GLB (File → Export GLB) or render PNG frames in the Render workspace.")
        }
    }

    private var recoveryGuideContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Crash Recovery & Durable Save Protection")
                .font(.title2.weight(.bold))
            Text("• Independent Checkpoints: MacPoly automatically writes verified recovery checkpoints within 30 seconds of edits and whenever the app moves to the background.")
            Text("• Two-Checkpoint Safety: Up to two verified checkpoints are retained per open document with deduplicated image blobs. If the newest checkpoint was interrupted, MacPoly falls back to the previous verified checkpoint.")
            Text("• Safe Recovery Copies: Opening a recovered project always creates a new unsaved copy—it never silently overwrites a saved .macpoly file on disk.")
            Text("• External Conflict Guard: If another process modifies your saved package on disk, MacPoly presents Reload, Save Copy, or Cancel.")
            Text("• Repair Mode: If an image inside a package is missing or corrupt, MacPoly opens in Repair Mode with Relink/Replace buttons and blocks normal save & final render until repaired.")
        }
    }

    private var versionLimitsContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("MacPoly \(PolyStorageModule.version) · Format & Conversion Limits")
                .font(.title2.weight(.bold))
            Text("• Package Format: .macpoly v\(PolyStorageModule.currentSchemaMajor).\(PolyStorageModule.currentSchemaMinor) (\(PolyStorageModule.packageFormatTag))")
            Text("• Security & Resource Limits: 256 hierarchy levels, 100,000 objects, 64 MiB per JSON member, 8 GiB payload, 8192 px max texture axis, 1 GiB decoded textures, up to \(MeshBudget.triangles) triangles per evaluated mesh. Modifier growth also depends on available memory.")
            Text("• GLB Interchange (glTF 2.0): Core PBR Metal/Roughness, 1 UV set, embedded PNG/JPEG, perspective & ortho cameras, TRS animations (STEP/LINEAR + baked cubic). Skins, morph targets, and external URIs are rejected in 1.0.")
            Text("• Final Rendering: Full-quality Metal raster PBR (16..4096 px, 1× or 4× rotated-grid samples, color-tagged 8-bit sRGB PNG, optional straight alpha). Path tracing is planned for a future release.")
        }
    }

    private func stepCard(_ num: Int, _ title: String, _ detail: String) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 4) {
                Text("Step \(num): \(title)").font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private static func loadBundledHelpMarkdown() -> String? {
        if let resURL = Bundle.main.url(forResource: "HELP", withExtension: "md", subdirectory: "Docs"),
           let text = try? String(contentsOf: resURL, encoding: .utf8) {
            return text
        }
        let cwdURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("docs/HELP.md")
        return try? String(contentsOf: cwdURL, encoding: .utf8)
    }
}
