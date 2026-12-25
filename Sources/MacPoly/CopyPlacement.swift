import SwiftUI
import PolyCore
import PolyEvaluation
import simd

extension DocumentEditorState {
    /// The bounds of objects as they look now, or of all that can be seen. A light or a camera is a box without size.
    func boxes(of chosen: [ObjectID]? = nil) -> [ObjectID: BoundingBox3d] {
        guard let packet = currentPacket else { return [:] }
        let wanted = Set(chosen ?? snapshot.selectableObjects + snapshot.objectOrder.filter { snapshot.effectiveLocked(objectID: $0) && snapshot.effectiveViewportVisible(objectID: $0) })
        var result = [ObjectID: BoundingBox3d]()
        for instance in packet.instances where wanted.contains(instance.objectID) && instance.worldBounds.isValid {
            result[instance.objectID] = (result[instance.objectID] ?? .empty).union(instance.worldBounds)
        }
        for volume in packet.volumes where wanted.contains(volume.objectID) {
            result[volume.objectID] = VolumeBox(world: volume.world, size: volume.volume.size).corners.reduce(result[volume.objectID] ?? .empty) { $0.expanded(by: $1) }
        }
        let quiet = snapshot.quietHelpers
        for id in wanted where result[id] == nil && quiet[id] == nil {
            if let world = packet.worldMatrices[id] { result[id] = BoundingBox3d(points: [world.transformPoint(.zero)]) }
        }
        return result
    }

    /// Copies objects and puts the copies beside them, at a distance that fits their size.
    func duplicate(_ ids: [ObjectID], linked: Bool) {
        guard !ids.isEmpty else { return }
        var way = SIMD3(RestingPlace.aside(Array(boxes(of: snapshot.withCompanions(ids)).values), among: Array(boxes().values)), 0, 0)
        // A parent that is turned or scaled would bend the way.
        let parents = Set(ids.map { snapshot.objects[$0]?.parentID })
        if parents.count == 1, let parent = parents.first ?? nil, let world = currentPacket?.worldMatrices[parent], abs(world.determinant) > 1e-12 {
            let local = world.inverse.transformDirection(way)
            if local.isFinite { way = local }
        }
        guard commit(.duplicateObjects(objectIDs: ids, linked: linked, offset: way)) else { return }
        bringIntoView(selection.selectedObjectIDs)
    }
}

/// What a character is for, near the top of the inspector.
struct FigureSection: View {
    @Bindable var editor: DocumentEditorState
    let object: SceneObject
    @State private var showsMoves = false

    var body: some View {
        if let rig = object.kind.meshData?.skinBinding?.skeletonID, editor.snapshot.skeletons[rig] != nil {
            StudioSection("Character", systemImage: "figure.walk", open: true) {
                VStack(alignment: .leading, spacing: 6) {
                    Button { showsMoves.toggle() } label: { Label("Walks and Other Moves…", systemImage: "figure.walk").frame(maxWidth: .infinity) }
                        .help("Give this character ready moves, or check its motion").accessibilityIdentifier("macpoly.inspector.character.moves")
                        .popover(isPresented: $showsMoves, arrowEdge: .leading) { RigPanel(kind: .moves, editor: editor) }
                    Button { editor.rig.startPosing(rig, editor: editor) } label: { Label("Pose Bones", systemImage: "figure.arms.open").frame(maxWidth: .infinity) }
                        .help("Click and turn bones in the canvas").accessibilityIdentifier("macpoly.inspector.character.pose")
                    Button { NSApp.sendAction(#selector(StudioWindowController.fewerBonesAction(_:)), to: nil, from: nil) } label: { Label("Fewer Bones for a Game…", systemImage: "gamecontroller").frame(maxWidth: .infinity) }
                        .help("Take away bones that nobody will miss, and see how far the surface moves").accessibilityIdentifier("macpoly.inspector.character.fewerBones")
                    DrawFigureButton(identifier: "macpoly.inspector.character.draw", action: editor.drawChosenFigure)
                }
            }
        }
    }
}
