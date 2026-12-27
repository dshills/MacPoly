import SwiftUI
import PolyCore
import PolyAutomation
import simd

/// The settings of a curve object, in the order an artist needs them: its points, its path, how thick it is, and its cross-section.
struct CurveInspector: View {
    @Bindable var editor: DocumentEditorState
    let objectID: ObjectID
    let curve: CurveSource
    @Environment(\.studioColors) private var colors

    private var desk: CurveDesk { editor.curves }
    private var unit: LengthUnit { editor.snapshot.displayUnit }

    var body: some View {
        let obstacle = desk.obstacle(objectID, editor)
        VStack(alignment: .leading, spacing: 8) {
            start(obstacle)
            Group {
                if editor.curve.owns(editor) { CurvePointSection(editor: editor, curve: curve) }
                path
                if !curve.fill { thickness }
                if !curve.fill { CurveProfileSection(editor: editor, objectID: objectID, curve: curve) }
            }
            .disabled(obstacle != nil)
            // During a drag in the canvas the values follow along. Dimming them would make the panel flicker.
            .allowsHitTesting(!editor.hasActivePreview || desk.dragged != nil)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Curve")
        .accessibilityIdentifier("macpoly.inspector.curve")
    }

    // MARK: Points

    private func start(_ obstacle: String?) -> some View {
        let editing = editor.curve.owns(editor)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button { editor.setInteractionMode(editing ? .object : .edit) } label: {
                    Label(editing ? "Done" : "Edit Points", systemImage: editing ? "checkmark" : "point.topleft.down.to.point.bottomright.curvepath")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.studioPrimary)
                .disabled(obstacle != nil || editor.hasActivePreview)
                .help(tip(editing ? "Go back to the whole object" : "Show the points and handles in the canvas", editor.shortcut("mode.toggleEdit")))
                .accessibilityIdentifier("geometry.editSource")
                convert
            }
            Text(summary).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary).accessibilityIdentifier("macpoly.curve.summary")
            if let obstacle {
                Label(obstacle, systemImage: "lock.fill").font(.system(size: 11.5)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("macpoly.curve.obstacle")
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var summary: String {
        var parts = ["\(curve.points.count) points", curve.cyclic ? "closed" : "open"]
        if let length = try? curve.measuredLength() { parts.append("\(unit.format(length, maxFractionDigits: 2)) long") }
        return parts.joined(separator: ", ")
    }

    private var convert: some View {
        Menu {
            Button("Loft a Copy", systemImage: "square.stack.3d.up") { loft() }
            Divider()
            Button("Convert Copy to Mesh", systemImage: "cube") { editor.commit(.convertGeometry(objectID: objectID)) }
            Button("Convert in Place", systemImage: "cube.fill") { editor.commit(.convertGeometry(objectID: objectID, duplicate: false)) }
        } label: { Text("Convert") }
        .fixedSize()
        .disabled(editor.hasActivePreview || editor.snapshot.isReadOnly)
        .help("Turn the curve into another kind of object")
        .accessibilityIdentifier("macpoly.curve.convert")
    }

    private func loft() {
        guard let object = editor.snapshot.objects[objectID] else { return }
        let loft = LoftSource(sections: [curve, curve.translated(by: SIMD3(0, 0, 1))],
                              intervals: min(256, max(3, curve.points.count * curve.resolution)), capEnds: curve.closed)
        let data = MeshObjectData(meshID: MeshID(), materialSlots: object.kind.meshData?.materialSlots ?? [])
        editor.commit(.addGeometry(object: SceneObject(name: editor.makeUniqueName("Loft " + object.name), collectionID: object.collectionID,
                                                       parentID: object.parentID, transform: object.transform, kind: .mesh(data)), source: .loft(loft)))
    }

    // MARK: Path

    private var path: some View {
        StudioSection("Path", systemImage: "point.topleft.down.to.point.bottomright.curvepath", open: true, identifier: "macpoly.curve.path") {
            StudioSegments(items: [
                .init(value: CurveSource.Basis.poly, title: "Straight", systemImage: nil, help: "Straight lines from point to point", identifier: "macpoly.curve.basis.poly"),
                .init(value: .bezier, title: "Bézier", systemImage: nil, help: "Each point has two handles that bend the curve", identifier: "macpoly.curve.basis.bezier"),
                .init(value: .nurbs, title: "NURBS", systemImage: nil, help: "Points pull a flowing curve toward them", identifier: "macpoly.curve.basis.nurbs")
            ], selection: curve.basis, height: 24, fill: true) { if $0 != curve.basis { desk.setBasis($0, editor) } }
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityElement(children: .contain).accessibilityLabel("Curve Type")
            if curve.basis != .poly {
                CurveSlider(title: "Smoothness", value: Double(curve.resolution), range: 1...64, step: 1, number: .plain,
                            help: "Steps between two points. More steps look rounder and make a heavier mesh", identifier: "macpoly.curve.resolution") { value, moving in
                    desk.revise("Change Smoothness", moving: moving, editor) { $0.resolution = min(128, max(1, Int(value.rounded()))) }
                } release: { desk.endDrag(editor) }
            }
            if curve.basis == .nurbs {
                Stepper("Degree \(curve.degree)", value: Binding(get: { curve.degree }, set: { value in desk.revise("Change Degree", editor) { $0.degree = value } }),
                        in: 1...max(1, min(8, curve.points.count - 1)))
                    .help("Higher degrees flow more softly past the points").accessibilityIdentifier("macpoly.curve.degree")
                if !curve.cyclic {
                    toggle("Reach the End Points", curve.knots == .clamped, "Start and stop exactly at the first and last point", "macpoly.curve.clamped") { on in
                        desk.revise("Change Curve Ends", editor) { $0.knots = on ? .clamped : .uniform }
                    }
                }
            }
            let closing = CurveCommand.close.obstacle(desk.situation(editor))
            toggle("Closed", curve.cyclic, closing ?? "Connect the last point to the first", "macpoly.curve.closed") { _ in
                editor.curve.toggleClosed(editor: editor)
            }
            .disabled(closing != nil)
            if curve.closed || curve.fill {
                toggle("Fill as a Flat Shape", curve.fill, "Make a flat face inside the outline instead of a tube", "macpoly.curve.fill") { on in
                    desk.revise(on ? "Fill Curve" : "Unfill Curve", editor) { $0.fill = on }
                }
            }
            if curve.fill { StudioHint("A flat shape has no thickness or profile. Turn Fill off to make a tube.") }
        }
    }

    private func toggle(_ title: String, _ value: Bool, _ help: String, _ identifier: String, set: @escaping (Bool) -> Void) -> some View {
        HStack {
            Text(title).font(.system(size: 12))
            Spacer()
            Toggle(title, isOn: Binding(get: { value }, set: { set($0) })).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                .accessibilityLabel(title).accessibilityIdentifier(identifier)
        }
        .help(help)
    }

    // MARK: Thickness

    private var thickness: some View {
        StudioSection("Thickness", systemImage: "circle.and.line.horizontal", open: true, identifier: "macpoly.curve.thickness") {
            CurveSlider(title: "Radius", value: curve.bevelRadius, range: 0.001...2, isLogarithmic: true, number: .length(unit),
                        help: "Half the thickness of the tube", identifier: "macpoly.curve.radius") { value, moving in
                desk.revise("Change Thickness", moving: moving, editor) { $0.bevelRadius = value }
            } release: { desk.endDrag(editor) }
            CurveThicknessStrip(curve: curve) { edit, moving in desk.revise("Shape Thickness", moving: moving, editor, edit) }
            HStack(spacing: 6) {
                cell("Start", curve.taperStart, "macpoly.curve.taperStart") { value in desk.revise("Taper Start", editor) { $0.taperStart = value } }
                    .disabled(curve.closed)
                cell("End", curve.taperEnd, "macpoly.curve.taperEnd") { value in desk.revise("Taper End", editor) { $0.taperEnd = value } }
                    .disabled(curve.closed)
                cell("Show From", curve.trimStart, "macpoly.curve.trimStart") { value in desk.revise("Trim Curve", editor) { $0.trimStart = value } }
                cell("To", curve.trimEnd, "macpoly.curve.trimEnd") { value in desk.revise("Trim Curve", editor) { $0.trimEnd = value } }
            }
            if curve.closed {
                StudioHint("A closed curve has no ends to taper. Change the thickness of single points instead.")
            } else if curve.profile?.cyclic != false {
                toggle("Close the Ends", curve.capEnds, "Cover both ends of the tube", "macpoly.curve.capEnds") { on in
                    desk.revise("Change Curve Ends", editor) { $0.capEnds = on }
                }
            }
        }
    }

    private func cell(_ title: String, _ value: Double, _ identifier: String, set: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
            CurveField(title: title, value: value, number: .percent, identifier: identifier, apply: set)
        }
    }
}

// MARK: - Profile

/// What the cross-section is: round, ready-made, drawn, or taken from another curve.
struct CurveProfileSection: View {
    @Bindable var editor: DocumentEditorState
    let objectID: ObjectID
    let curve: CurveSource

    private enum Choice: Equatable { case round, shape(CurveProfile.Shape), drawn, linked }

    private var desk: CurveDesk { editor.curves }

    private static let shapes: [(shape: CurveProfile.Shape, outline: [SIMD2<Double>], closed: Bool)] = CurveProfile.Shape.allCases.map {
        let profile = CurveProfile($0)
        return ($0, (try? profile.outline()) ?? [], profile.cyclic)
    }
    private static let circle = (0..<40).map { i in SIMD2(cos(Double(i) * .pi / 20), sin(Double(i) * .pi / 20)) }

    private var choice: Choice {
        guard let profile = curve.profile else { return .round }
        if profile.link != nil { return .linked }
        return CurveProfile.Shape.allCases.first { shape in
            var ready = CurveProfile(shape)
            ready.scale = profile.scale
            return ready == profile
        }.map(Choice.shape) ?? .drawn
    }

    var body: some View {
        let choice = choice
        StudioSection("Profile", systemImage: "seal", open: true, identifier: "macpoly.curve.profile") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 8) {
                CurveOutlineTile(title: "Round", outline: Self.circle, chosen: choice == .round, help: "A round tube", identifier: "macpoly.curve.profile.round") { set(nil) }
                ForEach(Self.shapes, id: \.shape) { item in
                    CurveOutlineTile(title: Self.short(item.shape), outline: item.outline, closed: item.closed, chosen: choice == .shape(item.shape),
                                     help: item.shape.title, identifier: "macpoly.curve.profile.\(item.shape.rawValue)") { set(CurveProfile(item.shape)) }
                }
                CurveOutlineTile(title: "Draw", outline: choice == .drawn ? try? curve.profile?.outline() : nil, closed: curve.profile?.cyclic ?? true,
                                 symbol: "scribble.variable", chosen: choice == .drawn, help: "Draw your own shape, starting from the current one",
                                 identifier: "macpoly.curve.profile.draw", action: startDrawing)
                follow(choice == .linked)
            }
            switch choice {
            case .round:
                CurveSlider(title: "Sides", value: Double(curve.profileSides), range: 3...64, step: 1, number: .plain,
                            help: "More sides look rounder and make a heavier mesh", identifier: "macpoly.curve.sides") { value, moving in
                    desk.revise("Change Sides", moving: moving, editor) { $0.profileSides = min(128, max(3, Int(value.rounded()))) }
                } release: { desk.endDrag(editor) }
            case .linked:
                linked
                size
            case .shape, .drawn:
                size
                if curve.profile?.basis != .poly { divisions }
                ProfilePad(editor: editor, objectID: objectID, curve: curve).id(objectID)
            }
        }
    }

    private static func short(_ shape: CurveProfile.Shape) -> String {
        switch shape {
        case .rounded: "Rounded"
        case .ribbon: "Ribbon"
        default: shape.title
        }
    }

    private func set(_ profile: CurveProfile?) {
        guard profile != curve.profile else { return }
        desk.revise("Change Profile", editor) { curve in
            var next = profile
            // A new shape keeps the size, unless that size belonged to another curve.
            if let old = curve.profile, old.link == nil { next?.scale = old.scale }
            curve.profile = next
        }
    }

    /// A linked shape becomes the artist's own. The others are already open on the pad.
    private func startDrawing() {
        guard choice == .round || choice == .linked else { return }
        set(ProfileSketch(curve.profile).profile)
    }

    // MARK: Another curve

    private func follow(_ chosen: Bool) -> some View {
        let others = desk.sources(for: objectID, editor)
        return Menu {
            if others.isEmpty { Text("Add another curve to use its shape") }
            ForEach(others) { other in
                Toggle(other.name, isOn: Binding(get: { other.kind.meshData?.meshID == curve.profile?.link }, set: { _ in desk.useProfile(of: other.id, editor) }))
            }
        } label: {
            CurveTileFace(title: "Curve", outline: chosen ? try? curve.profile?.outline() : nil, closed: curve.profile?.cyclic ?? true, symbol: "link", chosen: chosen)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .help("Take the shape of another curve and follow it")
        .accessibilityLabel("Another Curve")
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("macpoly.curve.profile.link")
    }

    @ViewBuilder private var linked: some View {
        if let link = curve.profile?.link {
            HStack(spacing: 8) {
                Image(systemName: "link").foregroundStyle(.secondary)
                Text("Follows \(desk.name(of: link, editor))").font(.system(size: 12, weight: .medium)).lineLimit(1)
                Spacer(minLength: 4)
                Button("Unlink") { desk.revise("Unlink Profile", editor) { $0.profile?.link = nil } }
                    .controlSize(.small).help("Keep this shape and stop following").accessibilityIdentifier("macpoly.curve.profile.unlink")
            }
            StudioHint("Changes to that curve show here at once.")
        }
    }

    // MARK: Size and detail

    /// A followed curve counts from its real size, every other shape from the radius of the tube.
    private var size: some View {
        let isLinked = curve.profile?.link != nil, unit = isLinked ? 1 / curve.bevelRadius : 1
        return CurveSlider(title: "Size", value: (curve.profile?.scale ?? 1) / unit, range: 0.05...10, isLogarithmic: true, number: .percent,
                           help: isLinked ? "Compared with the curve it follows" : "Compared with a round tube", identifier: "macpoly.curve.profile.size") { value, moving in
            desk.revise("Resize Profile", moving: moving, editor) { $0.profile?.scale = value * unit }
        } release: { desk.endDrag(editor) }
    }

    private var divisions: some View {
        CurveSlider(title: "Roundness", value: Double(curve.profile?.resolution ?? 1), range: 1...24, step: 1, number: .plain,
                    help: "Steps in each bend of the shape", identifier: "macpoly.curve.profile.resolution") { value, moving in
            desk.revise("Change Profile Roundness", moving: moving, editor) { $0.profile?.resolution = min(128, max(1, Int(value.rounded()))) }
        } release: { desk.endDrag(editor) }
    }
}

// MARK: - Points

/// Exact values of the chosen points. The canvas does the same by hand.
struct CurvePointSection: View {
    @Bindable var editor: DocumentEditorState
    let curve: CurveSource
    private var desk: CurveDesk { editor.curves }

    var body: some View {
        let chosen = editor.curve.selection(in: editor), touched = chosen.touched, now = desk.situation(editor)
        StudioSection("Points", systemImage: "smallcircle.filled.circle", count: touched.count, open: true, identifier: "macpoly.curve.points") {
            HStack(spacing: 6) {
                Button("Previous Point", systemImage: "chevron.left") { step(-1, from: chosen) }.labelStyle(.iconOnly).accessibilityIdentifier("macpoly.curve.point.previous")
                Text(title(touched, chosen.active)).font(.system(size: 12, weight: .medium)).monospacedDigit().frame(maxWidth: .infinity)
                    .accessibilityIdentifier("macpoly.curve.point.title")
                Button("Next Point", systemImage: "chevron.right") { step(1, from: chosen) }.labelStyle(.iconOnly).accessibilityIdentifier("macpoly.curve.point.next")
            }
            .controlSize(.small)
            if let index = chosen.active ?? touched.last, !touched.isEmpty, curve.points.indices.contains(index) {
                let point = curve.points[index]
                if touched.count == 1 {
                    HStack(spacing: 5) {
                        ForEach(0..<3, id: \.self) { axis in
                            CurveField(title: "Position \(["X", "Y", "Z"][axis])", value: point.position[axis], number: .length(editor.snapshot.displayUnit),
                                       axis: axis, identifier: "macpoly.curve.point.position.\(axis)") { move(index, axis, to: $0) }
                        }
                    }
                }
                if curve.basis == .bezier { CurveHandlePicker(editor: editor, curve: curve) }
                if !curve.fill {
                    CurveSlider(title: "Thickness", value: point.radius, range: 0.01...5, isLogarithmic: true, number: .percent,
                                help: "Compared with the radius of the whole curve", identifier: "macpoly.curve.point.radius") { value, moving in
                        set(touched, "Change Point Thickness", moving) { $0.radius = value }
                    } release: { desk.endDrag(editor) }
                    CurveSlider(title: "Tilt", value: point.tilt, range: -Double.pi...Double.pi, number: .degrees,
                                help: "Turns the profile around the path", identifier: "macpoly.curve.point.tilt") { value, moving in
                        set(touched, "Tilt Curve Points", moving) { $0.tilt = value }
                    } release: { desk.endDrag(editor) }
                }
                if curve.basis == .nurbs {
                    CurveSlider(title: "Pull", value: point.weight, range: 0.05...20, isLogarithmic: true, number: .plain,
                                help: "How strongly the point pulls the curve", identifier: "macpoly.curve.point.weight") { value, moving in
                        set(touched, "Change Point Pull", moving) { $0.weight = value }
                    } release: { desk.endDrag(editor) }
                }
            } else {
                StudioHint("Click a point in the canvas, or step through them here.")
            }
            HStack(spacing: 6) {
                ForEach([(CurveCommand.insert, "Insert"), (.split, "Split"), (.delete, "Delete")], id: \.0) { command, title in
                    CurveCommandButton(title, command, now, editor).frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func title(_ touched: [Int], _ active: Int?) -> String {
        switch touched.count {
        case 0: "No point chosen"
        case 1: "Point \(touched[0] + 1) of \(curve.points.count)"
        default: "\(touched.count) points chosen"
        }
    }

    private func step(_ way: Int, from chosen: CurveSelection) {
        let count = curve.points.count
        let next = chosen.active.map { ($0 + way + count) % count } ?? (way > 0 ? 0 : count - 1)
        editor.curve.select(.init(points: [next], active: next), editor: editor)
    }

    private func move(_ index: Int, _ axis: Int, to value: Double) {
        var offset = SIMD3<Double>.zero
        offset[axis] = value - curve.points[index].position[axis]
        guard offset != .zero, let (id, curve) = desk.active(editor) else { return }
        do {
            // Handles move along with their point.
            let next = try curve.applying(.transform(MeshEditTransform(.move(offset), pivot: .zero), world: matrix_identity_double4x4), to: .init(points: [index])).0
            desk.change(id, to: .curve(next), label: "Move Curve Point", moving: false, editor)
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    private func set(_ points: [Int], _ label: String, _ moving: Bool, _ edit: (inout CurvePoint) -> Void) {
        desk.revise(label, moving: moving, editor) { curve in for i in points { edit(&curve.points[i]) } }
    }
}

/// The handle type of the chosen points. Nothing is filled while they differ.
struct CurveHandlePicker: View {
    let editor: DocumentEditorState
    let curve: CurveSource
    var height: CGFloat = 22
    var fill = true

    private var kind: CurveCommand? {
        let kinds = Set(editor.curve.selection(in: editor).items.filter { curve.points.indices.contains($0.index) }.flatMap { item -> [CurveHandle?] in
            let point = curve.points[item.index]
            return switch item.part {
            case .point: [point.incomingKind, point.outgoingKind]
            case .incoming: [point.incomingKind]
            case .outgoing: [point.outgoingKind]
            }
        })
        // Handles without a type stay where they are, which is what Free does.
        guard kinds.count == 1, let only = kinds.first else { return nil }
        return [CurveCommand.smooth, .aligned, .free, .straight].first { $0.handle == only ?? .free }
    }

    var body: some View {
        StudioSegments(items: [(CurveCommand.smooth, "Smooth"), (.aligned, "Aligned"), (.free, "Free"), (.straight, "Straight")].map { command, title in
            .init(value: Optional(command), title: title, systemImage: nil, help: command.tooltip, label: command.title, identifier: "macpoly." + command.rawValue)
        }, selection: kind, height: height, fill: fill, inset: fill ? 5 : 10) { if let command = $0 { editor.executeCommand(id: command.rawValue) } }
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .contain).accessibilityLabel("Handles")
    }
}

/// Runs a curve command. When it cannot run, the tooltip says why.
struct CurveCommandButton: View {
    let title: String
    let command: CurveCommand
    let now: CurveSituation
    let editor: DocumentEditorState

    init(_ title: String, _ command: CurveCommand, _ now: CurveSituation, _ editor: DocumentEditorState) {
        self.title = title
        self.command = command
        self.now = now
        self.editor = editor
    }

    var body: some View {
        let obstacle = command.obstacle(now)
        Button(title) { editor.executeCommand(id: command.rawValue) }
            .controlSize(.small)
            .disabled(obstacle != nil)
            .help(obstacle ?? tip(command.tooltip, editor.shortcut(command.rawValue)))
            .accessibilityLabel(command.title)
            .accessibilityIdentifier("macpoly." + command.rawValue)
    }
}
