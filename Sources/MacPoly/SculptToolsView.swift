import AppKit
import SwiftUI
import PolyCore

/// Colored parts of the sculpt: make, choose, hide and change them.
struct SculptFaceSetsSection: View {
    @Bindable var editor: DocumentEditorState
    @Environment(\.studioColors) private var colors
    @State private var angle = 30.0
    private static let rowLimit = 200

    var body: some View {
        let sets = editor.sculptTool.faceSets(in: editor)
        StudioSection("Face Sets", systemImage: "paintpalette", count: sets.count, open: true, identifier: "macpoly.sculpt.faceSets") {
            if let obstacle {
                StudioHint(obstacle)
            } else {
                StudioHint(sets.isEmpty ? "Divide the surface into colored parts. Paint them with the Face Set brush, or start from what is there."
                                        : "Choose a set to paint more of it. Hidden sets stay in the object and in its exports.")
                Menu("Make Sets From") {
                    Button("The Protected Area") { editor.sculptTool.edit(.fromMask, in: editor) }
                    Button("Separate Parts") { editor.sculptTool.edit(.fromParts, in: editor) }
                    Button("Texture Cuts") { editor.sculptTool.edit(.fromUVs, in: editor) }
                    Button("Sharp Edges, Above \(Int(angle))°") { editor.sculptTool.edit(.fromSharpEdges(angle: angle), in: editor) }
                    Button("Materials") { editor.sculptTool.edit(.fromMaterials, in: editor) }
                }
                .help("The protected area adds one set. The others divide the whole surface again.")
                .accessibilityIdentifier("macpoly.sculpt.faceSets.make")
                StudioSlider(title: "Sharp angle", value: angle, range: 5...120, format: { "\(Int($0.rounded()))°" }) { angle = $0.rounded() }
                    .help("Edges that bend more than this divide two sets")
                if !sets.isEmpty {
                    VStack(spacing: 2) {
                        row(chosen: editor.sculptSettings.faceSet.map { id in !sets.contains { $0.id == id } } ?? true, action: { choose(nil) }) {
                            Image(systemName: "plus.circle").frame(width: 14)
                            Text("A new set with every stroke")
                            Spacer(minLength: 0)
                        }
                        .accessibilityLabel("Paint a new set with every stroke")
                        .accessibilityIdentifier("macpoly.sculpt.faceSets.new")
                        ForEach(sets.prefix(Self.rowLimit)) { set in setRow(set) }
                    }
                    if sets.count > Self.rowLimit { StudioHint("\((sets.count - Self.rowLimit).formatted()) more sets are not listed.") }
                    HStack {
                        Button("Show All") { editor.sculptTool.edit(.showAll, in: editor) }
                            .disabled(!editor.sculptTool.hidesFaces(in: editor))
                            .help(editor.sculptTool.hidesFaces(in: editor) ? "Bring every hidden part back" : "Nothing is hidden")
                            .accessibilityIdentifier("macpoly.sculpt.faceSets.showAll")
                        Button("Remove All") { editor.sculptTool.edit(.clear, in: editor) }
                            .help("Removes the colors and shows everything. The shape stays")
                            .accessibilityIdentifier("macpoly.sculpt.faceSets.clear")
                    }
                }
            }
        }
        .disabled(editor.sculptTool.isBusy)
    }

    private var obstacle: String? {
        guard let id = editor.activeMeshObjectData?.meshID else { return "Select a shape to divide." }
        if editor.snapshot.sculpts[id]?.activeLevel == 0 { return "Choose a detail level above the base first." }
        return nil
    }

    private func choose(_ id: UInt32?) {
        editor.sculptSettings.faceSet = id
        editor.sculptSettings.brush = .faceSet
        editor.sculptTool.stop(editor: editor)
    }

    private func row<Content: View>(chosen: Bool, action: @escaping () -> Void, @ViewBuilder content: () -> Content) -> some View {
        Button(action: action) {
            HStack(spacing: 8) { content() }
                .font(.system(size: 12, weight: chosen ? .semibold : .regular))
                .foregroundStyle(chosen ? colors.onAccent : Color.primary)
                .padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading).frame(height: 26)
                .background(chosen ? colors.accent : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func setRow(_ set: FaceSetSummary) -> some View {
        HStack(spacing: 4) {
            row(chosen: editor.sculptSettings.faceSet == set.id, action: { choose(set.id) }) {
                RoundedRectangle(cornerRadius: 3).fill(Color(red: set.color.x, green: set.color.y, blue: set.color.z))
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.primary.opacity(0.25), lineWidth: 0.5))
                    .frame(width: 14, height: 14)
                Text(set.name).lineLimit(1)
                Spacer(minLength: 4)
                Text(set.faceCount.formatted()).font(.system(size: 11).monospacedDigit()).opacity(0.75)
            }
            .help("Paint more of \(set.name)")
            .accessibilityLabel("\(set.name), \(set.faceCount) faces\(set.hidden ? ", hidden" : "")")
            .accessibilityIdentifier("macpoly.sculpt.faceSets.row.\(set.id)")
            Button { editor.sculptTool.edit(set.hidden ? .show(set.id) : .hide(set.id), in: editor) } label: {
                Image(systemName: set.hidden ? "eye.slash" : "eye").frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(set.hidden ? Color.secondary : Color.primary)
            .help(set.hidden ? "Show \(set.name)" : "Hide \(set.name)")
            .accessibilityLabel(set.hidden ? "Show \(set.name)" : "Hide \(set.name)")
            .accessibilityIdentifier("macpoly.sculpt.faceSets.eye.\(set.id)")
            Menu {
                Button("Show Only This") { editor.sculptTool.edit(.isolate(set.id), in: editor) }
                Button("Grow") { editor.sculptTool.edit(.grow(set.id), in: editor) }
                Button("Shrink") { editor.sculptTool.edit(.shrink(set.id), in: editor) }
                Divider()
                Button("Remove Set") { editor.sculptTool.edit(.remove(set.id), in: editor) }
            } label: { Image(systemName: "ellipsis") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 22)
            .help("Grow, shrink, show only or remove \(set.name)")
            .accessibilityLabel("More for \(set.name)")
            .accessibilityIdentifier("macpoly.sculpt.faceSets.more.\(set.id)")
        }
    }
}

/// The painted mask, outline masks, automatic protection and the masked part as an object.
struct SculptProtectSection<Basics: View>: View {
    @Bindable var editor: DocumentEditorState
    @ViewBuilder let basics: Basics
    @State private var thickness: Double?

    var body: some View {
        StudioSection("Protect Areas", systemImage: "theatermask.and.paintbrush") {
            StudioHint("Paint with the Mask brush or draw an outline. Other brushes leave the protected area alone.")
            Button("Draw an Outline…") { editor.sculptTool.start(.init(purpose: .mask, isLasso: true), editor: editor) }
                .disabled(mesh == nil)
                .help("Protect an area with a lasso or a box in the canvas")
                .accessibilityIdentifier("macpoly.sculpt.mask.outline")
            basics
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                change("Grow", .grow, "Move the border of the protected area outward")
                change("Shrink", .shrink, "Move the border of the protected area inward")
                change("Add Hollows", .cavities, "Also protect grooves and hollows")
                change("Soften", .blur, "Blur the border")
                change("Sharpen", .sharpen, "Make the border hard")
                change("Add Edges", .edges, "Also protect raised edges")
            }
            .disabled(mesh == nil || editor.sculptTool.isBusy)
            Divider()
            StudioCaption("While you use a brush")
            protect("Stay inside the face set", .faceSet, "Only the set where the stroke starts changes")
            protect("Stay on the connected part", .connected, "Only the part where the stroke starts changes")
            protect("Leave open borders alone", .openBorders, "Points along holes and borders stay where they are")
            protect("Leave hollows alone", .cavities, "Grooves and hollows keep their shape")
            protect("Leave raised edges alone", .edges, "Ridges and corners keep their shape")
            if !editor.sculptSettings.options.autoMask.isDisjoint(with: [.cavities, .edges]) {
                StudioSlider(title: "Amount", value: editor.sculptSettings.options.creaseAmount, range: 0...1,
                             format: { "\(Int(($0 * 100).rounded()))%" }) { editor.sculptSettings.options.creaseAmount = $0 }
                    .help("How strongly hollows and edges are protected")
            }
            if !editor.sculptSettings.brush.takesAutoMask { StudioHint("The Face Set brush ignores these.") }
            if editor.sculptSettings.brush == .pose { StudioHint("Pose uses only the first two. It moves the whole limb, so borders, hollows and edges bend with it.") }
            Divider()
            StudioCaption("Protected part as an object")
            StudioSlider(title: "Thickness", value: chosenThickness, range: size * 0.002...size * 0.25,
                         format: { editor.snapshot.displayUnit.format($0) }) { thickness = $0 }
            Button("Make an Object") { editor.sculptTool.extractMask(thickness: chosenThickness, in: editor) }
                .disabled(mesh == nil || editor.sculptTool.isBusy)
                .help("Copies the protected faces into a new closed shape, such as a sleeve or a mask")
                .accessibilityIdentifier("macpoly.sculpt.mask.extract")
        }
    }

    private var mesh: MeshHandle? { editor.activeMeshHandle }
    private var size: Double { max(1e-4, mesh.map { $0.bounds.extents.max() } ?? 1) }
    private var chosenThickness: Double { min(max(thickness ?? size * 0.03, size * 0.002), size * 0.25) }

    private func change(_ title: String, _ edit: SculptMaskEdit, _ help: String) -> some View {
        Button { editor.sculptTool.editMask(edit, in: editor) } label: { Text(title).lineLimit(1).minimumScaleFactor(0.85).frame(maxWidth: .infinity) }
            .help(help)
            .accessibilityIdentifier("macpoly.sculpt.mask.\(edit.rawValue)")
    }

    private func protect(_ title: String, _ part: SculptAutoMask, _ help: String) -> some View {
        Toggle(title, isOn: .init(get: { editor.sculptSettings.options.autoMask.contains(part) }, set: { on in
            if on { editor.sculptSettings.options.autoMask.insert(part) } else { editor.sculptSettings.options.autoMask.remove(part) }
        }))
        .help(help)
        .accessibilityIdentifier("macpoly.sculpt.protect.\(part.rawValue)")
    }
}

/// A grayscale picture that shapes the brush.
struct SculptStampSection: View {
    @Bindable var editor: DocumentEditorState
    @Environment(\.studioColors) private var colors

    var body: some View {
        StudioSection("Stamp", systemImage: "seal", identifier: "macpoly.sculpt.stamp") {
            let brush = editor.sculptSettings.brush
            if !brush.takesStamp {
                StudioHint("\(brush.displayName) does not use a stamp. Choose another brush.")
            } else {
                StudioHint("Prints a pattern into the surface. Light parts have the most effect.")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                    tile("None", image: nil, chosen: stamp == nil) { editor.sculptSettings.useStamp(nil) }
                    ForEach(SculptStampPattern.allCases, id: \.self) { pattern in
                        tile(pattern.displayName, image: StampImages.image(pattern), chosen: stamp?.pattern == pattern && picture == nil) {
                            editor.sculptSettings.useStamp(pattern)
                        }
                    }
                    if let picture {
                        tile(picture.name, image: StampImages.image(picture), chosen: true) { editor.sculptTool.choosePicture(in: editor) }
                    }
                }
                Button(editor.sculptTool.isLoadingPicture ? "Reading the Picture…" : "Choose a Picture…") { editor.sculptTool.choosePicture(in: editor) }
                    .disabled(editor.sculptTool.isLoadingPicture)
                    .help("Use a grayscale picture of your own")
                    .accessibilityIdentifier("macpoly.sculpt.stamp.choose")
                if let stamp { settings(stamp, brush) }
            }
        }
    }

    private var stamp: SculptStamp? { editor.sculptSettings.options.stamp }
    private var picture: StampPicture? { editor.sculptSettings.stampPicture }

    @ViewBuilder
    private func settings(_ stamp: SculptStamp, _ brush: SculptBrushKind) -> some View {
        Picker("Placement", selection: .init(get: { stamp.placement }, set: { editor.sculptSettings.placeStamp($0) })) {
            Text("Repeat Upright").tag(SculptStamp.Placement.upright)
            Text("Repeat and Follow the Stroke").tag(SculptStamp.Placement.along)
            Text("Roll Along the Stroke").tag(SculptStamp.Placement.rolled)
            Text("Drag to Place One").tag(SculptStamp.Placement.drag)
        }
        .accessibilityIdentifier("macpoly.sculpt.stamp.placement")
        if stamp.placement == .drag {
            StudioHint(brush.needsMotion ? "\(brush.displayName) follows the pointer, so it cannot place a stamp by dragging. It works without the stamp until you choose another placement."
                                         : "Press where the stamp belongs and drag outward. The drag sets its size and turn.")
        } else {
            StudioSlider(title: "Pattern size", value: stamp.scale, range: 0.2...4, format: { "\(Int(($0 * 100).rounded()))%" }) { editor.sculptSettings.options.stamp?.scale = $0 }
        }
        StudioSlider(title: "Turn", value: stamp.angle, range: -180...180, format: { "\(Int($0.rounded()))°" }) { editor.sculptSettings.options.stamp?.angle = $0 }
        if stamp.placement == .upright || stamp.placement == .along {
            StudioSlider(title: "Random turn", value: stamp.randomTurn, range: 0...1, format: { "\(Int(($0 * 100).rounded()))%" }) { editor.sculptSettings.options.stamp?.randomTurn = $0 }
            if !brush.needsMotion {
                StudioSlider(title: "Spacing", value: editor.sculptSettings.options.spacing ?? 1, range: 0.1...4,
                             format: { "\(Int(($0 * 100).rounded()))%" }) { editor.sculptSettings.options.spacing = $0 }
                    .help("Distance between prints, compared with the brush size")
            }
        }
        if picture != nil { StudioHint("Your picture stays until you close the window. Saved brushes keep ready-made patterns only.") }
    }

    private func tile(_ title: String, image: NSImage?, chosen: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Group {
                    if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) }
                    else { Image(systemName: "circle.slash").font(.system(size: 16)).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity).frame(height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(title).font(.system(size: 10.5, weight: chosen ? .semibold : .medium)).lineLimit(1)
                    .foregroundStyle(chosen ? colors.onAccent : Color.primary.opacity(0.85))
            }
            .padding(4)
            .background(chosen ? colors.accent : Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("macpoly.sculpt.stamp.\(title)")
    }
}

struct SculptTrimSection: View {
    @Bindable var editor: DocumentEditorState

    var body: some View {
        let obstacle = editor.sculptTool.trimObstacle(in: editor)
        StudioSection("Trim", systemImage: "scissors", identifier: "macpoly.sculpt.trim") {
            StudioHint(obstacle ?? "Draw an outline in the canvas to cut a part away or fill it. It goes straight through, and the shape stays closed.")
            HStack {
                Button("Cut Away…") { editor.sculptTool.start(.init(purpose: .trim, isLasso: true), editor: editor) }
                    .accessibilityIdentifier("macpoly.sculpt.trim.cut")
                Button("Fill…") { editor.sculptTool.start(.init(purpose: .trim, isLasso: true, fills: true), editor: editor) }
                    .accessibilityIdentifier("macpoly.sculpt.trim.fill")
            }
            .disabled(obstacle != nil)
            .help(obstacle ?? "Works with a lasso or a box")
        }
    }
}

@MainActor private enum StampImages {
    private static var made: [StampPicture: NSImage] = [:]

    static func image(_ pattern: SculptStampPattern) -> NSImage? { image(pattern.picture) }

    static func image(_ picture: StampPicture) -> NSImage? {
        if let image = made[picture] { return image }
        // Thumbnails need no more than this.
        let step = max(1, max(picture.width, picture.height) / 256), w = picture.width / step, h = picture.height / step
        guard w > 0, h > 0 else { return nil }
        var bytes = Data(capacity: w * h)
        for y in 0..<h { for x in 0..<w { bytes.append(UInt8(max(0, min(1, picture.pixels[y * step * picture.width + x * step])) * 255)) } }
        guard let provider = CGDataProvider(data: bytes as CFData),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        if made.count > 16 { made.removeAll() }
        let result = NSImage(cgImage: image, size: NSSize(width: w, height: h))
        made[picture] = result
        return result
    }
}
