import Foundation
import PolyCore
import simd

public extension StudioCharacter {
    /// Neutral starting recipe before the portrait frame is measured. The portrait supplies
    /// its own complexion, hair, eyes, teeth and authored expression channels.
    static var portraitBody: Self {
        var actor = Self(.theo)
        actor.name = "Portrait body"
        // The bust is sized chin-to-crown. Leave enough room between the
        // shoulders for an adult neck without the broad hero silhouette.
        actor.width = 0.89
        actor.head = 0.146
        actor.fittings.waist = 0.42
        actor.fittings.hips = -0.2
        actor.motion = .walk
        actor.wearsHair = false
        actor.autoBlink = false
        actor.fittings.outerwear = .shirt
        actor.fittings.sleeves = 0.94
        actor.fittings.ease = 0.12
        actor.bottom = [0.07, 0.083, 0.105]
        actor.shoes = [0.049, 0.042, 0.039]
        return actor
    }

    /// Retain all portrait IDs. The carrier is the figure for wardrobe and pose
    /// tools. Its child is the original surface for the portrait editor.
    func makeWithPortrait(_ portrait: ObjectID, in base: DocumentSnapshot,
                          at place: SIMD3<Double> = .zero) throws -> Result {
        try assemble(portrait, in: base, at: place, crew: false)
    }

    /// The Add body default. Explicit Studio recipes keep their requested
    /// measurements and garment cut, even if they equal the neutral recipe.
    static func makePortraitBody(_ portrait: ObjectID, in base: DocumentSnapshot,
                                 at place: SIMD3<Double> = .zero) throws -> Result {
        guard !base.isReadOnly else { throw PolyCoreError.readOnlyDocument }
        let actor = try PortraitNeck.frame(in: base, head: portrait)
        return try actor.assemble(portrait, in: base, at: place, crew: true)
    }

    private func assemble(_ portrait: ObjectID, in base: DocumentSnapshot,
                          at place: SIMD3<Double>, crew: Bool) throws -> Result {
        guard !base.isReadOnly else { throw PolyCoreError.readOnlyDocument }
        guard !base.collectionChainLocked(base.rootCollectionID), place.isFinite,
              supportsPortraitMaterials, outfit == .fitted else {
            throw PolyCoreError.invalidOperation("Use a natural, fitted Studio body at medium or high detail in an unlocked scene.")
        }
        try validate()
        let parts = try PortraitParts(in: base, head: portrait)
        var actor = self
        actor.name = sceneName(in: base)
        actor.wearsHair = false
        actor.strandHair = nil
        actor.teeth = false
        actor.portraitMaterials = nil
        actor.portraitStudy = nil
        actor.autoBlink = false
        if actor.fittings.outerwear == .none { actor.fittings.outerwear = .shirt }
        actor.skin = parts.complexion
        if top == Self.portraitBody.top, let cloth = parts.cotton { actor.top = cloth }
        if fittings.trim == Self.portraitBody.fittings.trim {
            actor.fittings.trim = actor.top * 0.68
        }
        try Task.checkCancellation()
        let made = try actor.make(in: base, at: place)
        guard let motion = made.clipID, let skeleton = made.scene.skeletons[made.skeletonID] else {
            throw PolyCoreError.invalidOperation("The portrait needs a body with a movement take.")
        }
        var scene = made.scene
        let local = try PortraitNeck.fit(in: &scene, body: made.bodyID, head: portrait, rig: made.skeletonID, crew: crew)
        if crew { try PortraitNeck.crewNeck(in: &scene, body: made.bodyID, height: height) }
        try parts.attach(in: &scene, skeleton: skeleton, body: made.bodyID, local: local)
        let take = try PortraitPerformance.combine(in: &scene, rig: made.skeletonID, head: portrait,
                                                   face: parts.face, motion: motion)
        scene.renderSettings.activeClipID = take
        try parts.frame(in: &scene, body: made.bodyID, local: local, place: place, height: height)
        try Task.checkCancellation()
        let label = "Add body to portrait"
        let command = DocumentCommand.batch(commands: [
            .requireRevision(documentID: base.documentID, revision: base.revision),
            base.change(to: scene, label: label),
            .selectObjects(ids: [made.bodyID])
        ], label: label)
        return Result(scene: scene, bodyID: made.bodyID, skeletonID: made.skeletonID,
                      clipID: take, command: command, fittedLayers: [])
    }
}

private struct PortraitParts {
    typealias Point = SIMD3<Double>
    let face: ClipID
    let hair: [ObjectID]
    let neckline: ObjectID
    let lighting: [ObjectID]
    let complexion: Point
    let cotton: Point?

    init(in base: DocumentSnapshot, head: ObjectID) throws {
        guard let object = base.objects[head], let data = object.kind.meshData, data.skinBinding == nil,
              !StudioPortraitFoundation.studyControls(in: data.shapeKeys).isEmpty,
              let first = data.materialSlots.first, let id = first, let pigment = base.materials[id],
              let texture = pigment.baseColorTexture, let image = base.images[texture.imageID],
              let original = base.renderSettings.activeClipID, let clip = base.clips[original],
              clip.tracks.contains(where: { if case .shapeKeyWeight(head, _) = $0.target { return true }; return false }) else {
            throw PolyCoreError.invalidOperation("Start with a fitted portrait and select its original facial performance.")
        }
        face = original
        var hosts = [ObjectID](), collars = [ObjectID](), stage = [ObjectID]()
        // Only adopt parts in an intact portrait set. Never collect other
        // figures, clothes, or unrelated lighting by a name prefix alone.
        for id in base.objectOrder {
            guard let part = base.objects[id] else { continue }
            if base.effectiveLocked(objectID: id) { throw PolyCoreError.objectLocked(id) }
            guard part.parentID == nil, part.constraints.isEmpty else {
                throw PolyCoreError.invalidOperation("Start with unparented, unconstrained portrait parts.")
            }
            switch part.kind {
            case .camera, .light: stage.append(id)
            case .mesh(let mesh):
                guard mesh.skinBinding == nil, part.transform == .identity, mesh.modifiers.isEmpty else {
                    throw PolyCoreError.invalidOperation("Use the original portrait mesh transforms and topology.")
                }
                if id == head { continue }
                if part.name == "Cotton • neckline" { collars.append(id) }
                else if base.grooms[id] != nil && part.name.hasPrefix("Hair • ") { hosts.append(id) }
                else { throw PolyCoreError.invalidOperation("Use a standalone portrait before combining it with other meshes.") }
            case .empty: throw PolyCoreError.invalidOperation("Use a standalone portrait before adding other objects.")
            }
        }
        guard collars.count == 1, let collar = collars.first, !hosts.isEmpty,
              let pixels = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: true, width: 64, height: 64) else {
            throw PolyCoreError.invalidOperation("Restore the portrait neckline, scalp guides and skin map first.")
        }
        hair = hosts
        neckline = collar
        lighting = stage
        cotton = base.objects[collar]?.kind.meshData?.materialSlots.compactMap { $0 }
            .first.flatMap { base.materials[$0] }.map { Self.rgb($0.baseColorFactor) }
        // The lower center of the complexion UV island lies below the chin
        // and above the lip/ear swatches. Average linear reflectance, not display RGB.
        var color = Point.zero
        for y in 40..<48 {
            for x in 24..<40 {
                for channel in 0..<3 {
                    let value = pixels.bytes[(64 * y + x) * 4 + channel]
                    color[channel] += Double(ColorService.sRGBToLinear(Float(value) / 255))
                }
            }
        }
        complexion = simd_clamp(color / 128 * Self.rgb(pigment.baseColorFactor), .zero, Point(repeating: 1))
    }

    private static func rgb(_ color: SIMD4<Double>) -> Point { [color.x, color.y, color.z] }

    func attach(in scene: inout DocumentSnapshot, skeleton: SkeletonResource, body: ObjectID, local: Transform) throws {
        let bone = try HumanBones(skeleton).head
        guard let index = skeleton.joints.firstIndex(where: { $0.id == bone }), let joint = UInt16(exactly: index) else {
            throw PolyCoreError.invalidOperation("The selected rig needs a head joint.")
        }
        let weight = VertexSkinInfluence(jointIndices: [joint,0,0,0])
        for id in hair {
            try Task.checkCancellation()
            guard var host = scene.objects[id], var data = host.kind.meshData,
                  let mesh = scene.meshes[data.meshID] else { throw PolyCoreError.objectNotFound(id) }
            host.transform = local
            host.parentID = body
            data.skinBinding = MeshSkinBinding(skeletonID: skeleton.id, vertexWeights:
                Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, weight) }))
            host.kind = .mesh(data)
            scene.objects[id] = host
        }
        // Preserve the bust prop for undo and inspection. Only the full
        // garment is rendered on the walking character.
        scene.objects[neckline]?.viewportVisible = false
        scene.objects[neckline]?.renderVisible = false
    }

    func frame(in scene: inout DocumentSnapshot, body: ObjectID, local: Transform,
               place: Point, height: Double) throws {
        let root = scene.rootCollectionID
        func add(_ name: String, _ kind: ObjectKind, _ transform: Transform) -> ObjectID {
            let obj = SceneObject(name: name, collectionID: root, childOrder: scene.objectOrder.count,
                                  transform: transform, kind: kind)
            scene.objects[obj.id] = obj
            scene.objectOrder.append(obj.id)
            scene.collections[root]?.objectIDs.append(obj.id)
            return obj.id
        }
        // A shared parent carries animated cameras without rewriting a single
        // camera key. Keep the lights fixed in the studio while the subject moves.
        guard let carrier = scene.objects[body] else { throw PolyCoreError.objectNotFound(body) }
        var stand = local
        stand.translation = carrier.transform.matrix.transformPoint(local.translation)
        let mount = add("Portrait stage", .empty, stand)
        for id in lighting { scene.objects[id]?.parentID = mount }
        // The original softboxes are less than a metre from the face. Two low
        // strips reveal the hands and fabric without flooding the eyes.
        func strip(_ title: String, _ offset: Point, _ color: Point, _ power: Double) {
            let center = place + Point(0, 0.37 * height, 0)
            _ = add(title, .light(.init(kind: .area(width: 0.64, height: 1.54), color: color, intensity: power)),
                    CameraMath.cameraWorldTransform(eye: center + offset, target: center))
        }
        strip("Body • silk", [-1.34, 0.24, 1.1], [1, 0.93, 0.87], 21)
        strip("Body • edge", [1.21, 0.22, -0.85], [0.75, 0.86, 1], 25)
        // Sweep the floor into a matte backdrop so the horizon never
        // cuts across the face during a head turn.
        var sweep = [Point](), indices = [UInt32]()
        func crossSection(_ y: Double, _ z: Double) {
            let i = UInt32(sweep.count)
            if i >= 2 { indices += [i - 2, i - 1, i + 1, i] }
            sweep += [[-6, y, z], [6, y, z]]
        }
        crossSection(0, 6)
        for segment in 0...32 {
            let angle = Double(segment) * .pi / 64
            crossSection(1 - cos(angle), -1.25 - sin(angle))
        }
        crossSection(6, -2.25)
        let ground = try MeshHandle.buildFromRaw(positions: sweep,
            faceCornerCounts: Array(repeating: 4, count: indices.count / 4), faceVertexIndices: indices).get().mesh
        let matte = MaterialResource(name: "Studio • floor", baseColorFactor: [0.105, 0.122, 0.155, 1], roughnessFactor: 0.84)
        scene.meshes[ground.meshID] = ground
        scene.materials[matte.id] = matte
        _ = add("Studio • floor", .mesh(.init(meshID: ground.meshID, materialSlots: [matte.id])), Transform(translation: place - Point(0,0.003,0)))
        let aim = place + Point(0, height * 0.5, 0)
        let eye = aim + Point(0.80, 0.16, 2.45) * height
        let camera = add("Full length", .camera(.init(projection: .perspective(focalLengthMM: 92))),
                         CameraMath.cameraWorldTransform(eye: eye, target: aim))
        scene.renderSettings.activeCameraID = camera
        let close = place + Point(0, height * 0.884, 0)
        _ = add("Portrait • motion", .camera(.init(projection: .perspective(focalLengthMM: 96))),
                CameraMath.cameraWorldTransform(eye: close + Point(0.282, 0.056, 0.793) * height, target: close))
    }
}
