import PolyCore
import PolyEvaluation
import SwiftUI

/// How large the images are and what the pattern lies on.
struct MaterialSurfaceControls: View {
    let editor: DocumentEditorState
    let id: MaterialID
    let graph: ShaderNodeGraph
    var stacked = false
    @State private var explains = false

    private var session: MaterialNodeSession { editor.materialNodes }
    private var maps: ShaderNodeMaps { graph.maps ?? ShaderNodeMaps() }

    /// Objects that wear the material, and the one that is followed now.
    private var objects: [SceneObject] {
        editor.snapshot.objectOrder.compactMap { editor.snapshot.objects[$0] }.filter {
            $0.kind.meshData?.materialSlots.contains(id) == true || $0.id == maps.surface?.objectID && $0.kind.meshData != nil
        }
    }

    static let explanation = "On the flat UV map, a pattern is drawn like a printed sheet. It fits every object, but can break where the sheet is cut. "
        + "On the shape of an object, the pattern runs through the object like the grain in a block of wood, so it has no breaks. Those images fit only that object."

    var body: some View {
        let picks = Group {
            Picker("Image size", selection: Binding(get: { maps.resolution }, set: { size in change("Change Image Size") { $0.resolution = size } })) {
                ForEach(ShaderNodeMaps.resolutions, id: \.self) { Text("\(String($0)) px").tag($0) }
            }
            .fixedSize(horizontal: !stacked, vertical: true)
            .help("Larger images show finer detail and take longer to make")
            .accessibilityIdentifier("macpoly.nodeEditor.imageSize")
            Picker("Pattern on", selection: Binding(get: { maps.surface?.objectID }, set: { object in
                change("Change Pattern Surface") { $0.surface = object.map { .init(objectID: $0) } }
            })) {
                Text("Flat UV Map").tag(ObjectID?.none)
                ForEach(objects) { Text("Shape of ‘\($0.name)’").tag(Optional($0.id)) }
                if let missing = maps.surface?.objectID, !objects.contains(where: { $0.id == missing }) { Text("Missing Object").tag(Optional(missing)) }
            }
            .fixedSize(horizontal: !stacked, vertical: true)
            .help(objects.isEmpty ? "Put the material on an object to let the pattern follow its shape" : Self.explanation)
            .accessibilityIdentifier("macpoly.nodeEditor.followShape")
        }
        Group {
            if stacked {
                picks
                StudioHint(maps.surface == nil ? "The pattern lies on the flat UV map. Choose an object to let it run around the shape without breaks."
                                               : "The pattern runs through the object without breaks. Its images fit only this object.")
            } else {
                HStack(spacing: 10) {
                    picks
                    Button("What is this?", systemImage: "questionmark.circle") { explains.toggle() }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("What the pattern can lie on")
                        .popover(isPresented: $explains) { StudioHint(Self.explanation).padding(14).frame(width: 300) }
                    MaterialNodeStatus(session: session, id: id)
                }
            }
        }
        .controlSize(.small).font(.system(size: 11.5))
    }

    private func change(_ label: String, _ body: (inout ShaderNodeMaps) -> Void) {
        session.edit(id, label: label) { graph in
            var maps = graph.maps ?? ShaderNodeMaps()
            body(&maps)
            graph.maps = maps
        }
    }
}

/// A quiet word on whether the material shows the nodes as they are now.
struct MaterialNodeStatus: View {
    let session: MaterialNodeSession
    let id: MaterialID

    var body: some View {
        HStack(spacing: 5) {
            if session.working.contains(id) {
                ProgressView().controlSize(.mini)
                Text("Updating…")
            } else if session.drafts[id]?.problem != nil {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text("Not applied")
            } else if session.surfaces[id] == .outOfDate {
                Image(systemName: "clock.arrow.circlepath").foregroundStyle(.orange)
                Text("Out of date")
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Up to date")
            }
        }
        .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("macpoly.nodeEditor.status")
    }
}

/// What the artist should know or decide: a failed change, an object without a UV map, a changed shape.
struct MaterialNodeNotices: View {
    let editor: DocumentEditorState
    let id: MaterialID

    private var session: MaterialNodeSession { editor.materialNodes }

    var body: some View {
        if let draft = session.drafts[id], let problem = draft.problem {
            if draft.needsUnwrap { unwrapOffer(problem) } else { failure(problem) }
        } else if session.drafts[id] == nil {
            switch session.surfaces[id] {
            case .outOfDate?: outOfDate
            case .missing(let reason)?:
                notice("The shape cannot be followed", reason, "questionmark.square.dashed", .orange) { flatButton }
            default:
                if let notes = session.notes[id], !notes.isEmpty {
                    Label(notes.joined(separator: " "), systemImage: "info.circle").font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("macpoly.nodeEditor.notes")
                }
            }
        }
    }

    private var flatButton: some View {
        Button("Use the Flat UV Map") { session.edit(id, label: "Change Pattern Surface") { $0.maps?.surface = nil } }
    }

    func unwrapOffer(_ problem: String) -> some View {
        notice("The object needs a UV map", problem + " MacPoly can make one. Images already on the object stay where they are.", "square.grid.3x3.square", .blue) {
            Button("Make a UV Map") { session.retry(id, unwrap: true) }.buttonStyle(.studioPrimary).accessibilityIdentifier("macpoly.nodeEditor.unwrap")
            flatButton
        }
    }

    func failure(_ problem: String) -> some View {
        notice("The last change is not on the material yet", problem, "exclamationmark.triangle.fill", .orange) {
            Button("Try Again") { session.retry(id) }
            Button("Take It Back") { session.discard(id) }.help("Returns to the nodes as they were before the change")
        }
    }

    var outOfDate: some View {
        notice("The images are out of date", "The shape or a picture changed after these images were made.", "clock.arrow.circlepath", .orange) {
            Button("Update") { session.refresh(id) }.buttonStyle(.studioPrimary)
                .help("Makes the images again for the present shape").accessibilityIdentifier("macpoly.nodeEditor.update")
        }
    }

    private func notice<Actions: View>(_ title: String, _ text: String, _ symbol: String, _ tint: Color, @ViewBuilder actions: () -> Actions) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: symbol).foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 12, weight: .semibold))
                    Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            HStack(spacing: 8) { actions() }.controlSize(.small)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.nodeEditor.notice")
    }
}

extension MaterialNodeSession {
    /// Puts a ready material on `id`, or on a new material when the project has none.
    func use(_ starter: MaterialNodeStarter, on id: MaterialID?) {
        guard let editor, !isChoosing else { return }
        let scene = editor.snapshot, object = id.map { scene.objectsUsingMaterial($0).first } ?? editor.selection.activeObjectID
        var graph = starter.graph()
        guard let object, id.map({ (self.graph(for: $0)?.maps ?? scene.materials[$0]?.shaderGraph?.maps) == nil }) ?? true else {
            return put(graph, on: id, name: starter.title, label: "Apply \(starter.title)")
        }
        isChoosing = true
        Task {
            // Measuring a detailed shape can take a moment.
            let surface = await Task.detached(priority: .userInitiated) { MaterialNodeBaker.startingSurface(object, material: id, in: scene) }.value
            isChoosing = false
            // A new material goes to the selected object, which may be another one by now.
            graph.maps = ShaderNodeMaps(surface: id != nil || editor.selection.activeObjectID == object ? surface : nil)
            put(graph, on: id, name: starter.title, label: "Apply \(starter.title)")
        }
    }

    func put(_ graph: ShaderNodeGraph, on id: MaterialID?, name: String, label: String, notes: [String] = [],
             adding: [DocumentCommand] = []) {
        guard let editor else { return }
        var graph = graph
        // Older ready graphs were laid out for smaller cards.
        if graph.hasOverlaps(pictures: true) { graph.tidy(pictures: true) }
        if let id, let old = editor.snapshot.materials[id] {
            // The size and the shape belong to the object, not to the look.
            if let maps = self.graph(for: id)?.maps ?? old.shaderGraph?.maps { graph.maps = maps }
            editor.activeNodeShaderMaterialID = id
            return apply(graph, to: id, label: label, setup: adding, again: true, notes: notes)
        }
        guard !isMaking else { return }
        let made = MaterialResource(name: name)
        var setup: [DocumentCommand] = adding + [.createMaterial(material: made)]
        if let object = editor.selection.activeObjectID, editor.snapshot.objects[object]?.kind.meshData != nil {
            setup.append(.assignMaterial(objectID: object, slotIndex: 0, materialID: made.id))
        }
        editor.activeNodeShaderMaterialID = made.id
        apply(graph, to: made.id, label: label, setup: setup)
    }

    func begin(on material: MaterialResource) { 
        let images = images(for: material.id)
        put(.beginning(with: material, images: images), on: material.id, name: material.name, label: "Add Material Nodes", notes: ShaderNodeGraph.leftOut(of: material, images: images))
    }
}
