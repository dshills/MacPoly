// Q11. Author, reopen, revise, evaluate and save the portable record player.
import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyStorage

typealias V = SIMD3<Double>
private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

struct Player {
    var scene = DocumentSnapshot.makeEmpty(name: "Side A")
    let hinge = ObjectID()
    let guide = ObjectID()
    let grip = ObjectID()

    mutating func finish(_ name: String, _ rgb: V, _ metallic: Double, _ roughness: Double) -> MaterialID {
        let m = MaterialResource(name: name, baseColorFactor: SIMD4(rgb, 1), metallicFactor: metallic,
                                 roughnessFactor: roughness, doubleSided: true)
        scene.materials[m.id] = m
        return m.id
    }

    @discardableResult
    mutating func add(_ name: String, _ kind: ObjectKind, at p: V, _ angles: V = .zero, parent: ObjectID? = nil,
                      id: ObjectID = ObjectID(), hidden: Bool = false, transform: Transform? = nil) -> ObjectID {
        let root = scene.rootCollectionID
        let tr = transform ?? Transform(translation: p, rotation: .fromEulerXYZDegrees(angles))
        scene.objects[id] = SceneObject(id: id, name: name, collectionID: root, parentID: parent,
            childOrder: scene.objectOrder.count, transform: tr, viewportVisible: !hidden, renderVisible: !hidden, kind: kind)
        scene.collections[root]?.objectIDs.append(id)
        scene.objectOrder.append(id)
        return id
    }

    @discardableResult
    mutating func part(_ name: String, _ mesh: MeshHandle, _ material: MaterialID, _ p: V, _ angles: V = .zero,
                       parent: ObjectID? = nil, mods: [ModifierSpec] = [], id: ObjectID = ObjectID(),
                       hidden: Bool = false) -> ObjectID {
        scene.meshes[mesh.meshID] = mesh
        scene.meshNames[mesh.meshID] = name
        let data = MeshObjectData(meshID: mesh.meshID, materialSlots: [material], modifiers: mods)
        return add(name, .mesh(data), at: p, angles, parent: parent, id: id, hidden: hidden)
    }

    @discardableResult
    mutating func box(_ name: String, _ size: V, _ material: MaterialID, _ p: V,
                      edge: Double = 0, angles: V = .zero, parent: ObjectID? = nil) -> ObjectID {
        let mods = edge > 0 ? [ModifierSpec(kind: .bevel(width: edge, segments: 3, filter: .angle, angleDegrees: 30))] : []
        return part(name, .cube(size: size), material, p, angles, parent: parent, mods: mods)
    }

    mutating func disc(_ name: String, _ r: Double, _ h: Double, _ material: MaterialID, _ p: V,
                       _ angles: V = .zero, parent: ObjectID? = nil) {
        part(name, .cylinder(radius: r, height: h, segments: r > 0.5 ? 112 : 36), material, p, angles, parent: parent)
    }

    mutating func author() throws {
        let green = finish("Bottle green", V(0.014, 0.125, 0.107), 0.1, 0.35)
        let ink = finish("Graphite", V(0.008, 0.012, 0.016), 0.08, 0.5)
        let vinyl = finish("Vinyl", V(0.012, 0.018, 0.027), 0.32, 0.18)
        let gold = finish("Brushed brass", V(0.82, 0.452, 0.148), 0.88, 0.23)
        let cream = finish("Linen", V(0.83, 0.69, 0.47), 0.05, 0.66)
        let orange = finish("Vermilion", V(0.81, 0.078, 0.032), 0.10, 0.3)
        let brown = finish("Cognac", V(0.28, 0.059, 0.021), 0.0, 0.55)
        let paper = finish("Slate sweep", V(0.105, 0.154, 0.19), 0, 0.7)
        box("Studio", V(800, 0.1, 800), paper, V(0, -0.05, 0))
        box("Shell", V(4.6, 0.92, 3.2), green, V(0, 0.57, 0), edge: 0.12)
        box("Brass lip", V(4.57, 0.066, 3.16), gold, V(0, 1.005, 0), edge: 0.025)
        box("Turntable deck", V(4.37, 0.09, 3), cream, V(0, 1.064, 0), edge: 0.032)
        add("Hinge pivot", .empty, at: V(0, 1.09, -1.54), V(-100, 0, 0), id: hinge)
        box("Lid", V(4.6, 0.38, 3.2), green, V(0, 0.22, 1.55), edge: 0.095, parent: hinge)
        box("Lid trim", V(4.5, 0.045, 3.09), gold, V(0, 0.032, 1.55), edge: 0.018, parent: hinge)
        box("Lid insert", V(4.25, 0.075, 2.86), cream, V(0, -0.014, 1.55), edge: 0.029, parent: hinge)
        // A sunburst in the lid. All parts rotate with the pivot.
        for (i, r) in [0.88, 0.81, 0.73, 0.67].enumerated() {
            disc("Medallion", r, 0.012, [gold, green, gold, orange][i], V(0, -0.061-0.012*Double(i), 1.62), parent: hinge)
        }
        for i in 0..<36 {
            let angle = Double(i) * 10
            let a = angle * .pi / 180
            let length = min(1.75, 1.02 / max(abs(cos(a)), 0.01)) - 0.92
            let radius = 0.92 + length/2
            box("Sunray", V(0.023, 0.016, length), gold, V(radius*sin(a), -0.062, 1.62+radius*cos(a)),
                angles: V(0, angle, 0), parent: hinge)
        }
        for i in -5...5 {
            let dx = Double(i)*0.082
            let h = 0.15 + 0.54*abs(cos(Double(i)*1.1))*(1-abs(dx))
            box("Waveform", V(0.046, 0.026, h), cream, V(dx, -0.117, 1.62), edge: 0.01, parent: hinge)
        }
        for s in [-1.0, 1.0] {
            disc("Pivot pin", 0.094, 0.84, gold, V(s*1.5, 1.1, -1.5), V(0,0,90))
            for z in [-1.26, 1.26] { disc("Foot", 0.145, 0.13, ink, V(s*1.98, 0.065, z)) }
            box("Catch", V(0.32, 0.51, 0.11), gold, V(s*1.78, 0.79, 1.61), edge: 0.046)
            box("Lever", V(0.19, 0.27, 0.055), brown, V(s*1.78, 0.82, 1.68), edge: 0.025)
            disc("Handle boss", 0.16, 0.086, gold, V(s*0.9, 0.58, 1.64), V(90,0,0))
        }
        for (i, r) in [1.39, 1.33, 1.3, 0.446, 0.403, 0.103, 0.049].enumerated() {
            disc("Platter", r, 0.055, [ink, gold, vinyl, cream, orange, cream, gold][i],
                 V(-0.54, 1.122 + 0.039*Double(i), 0))
        }
        for i in 0..<18 {
            part("Groove", .torus(majorRadius: 0.52+0.042*Double(i), minorRadius: 0.003,
                                   majorSegments: 112, minorSegments: 6), ink, V(-0.54, 1.228, 0))
        }
        disc("Arm mount", 0.237, 0.16, gold, V(1.55, 1.185, -0.99))
        disc("Counterweight", 0.155, 0.224, ink, V(1.55, 1.33, -0.99))
        let arm = CurveSource(points: [CurvePoint(V(1.55,1.4,-0.99)), CurvePoint(V(1.58,1.4,0.23)),
            CurvePoint(V(1.35,1.4,0.48)), CurvePoint(V(1.26,1.4,0.69))], basis: .nurbs, bevelRadius: 0.051)
        let armMesh = try arm.generateMesh()
        scene.geometrySources[armMesh.meshID] = .curve(arm)
        part("Tonearm", armMesh, gold, .zero)
        box("Cartridge", V(0.21, 0.19, 0.33), ink, V(1.24, 1.36, 0.72), edge: 0.04, angles: V(0,-21,0))
        for x in [1.47, 1.91] {
            disc("Dial bezel", 0.169, 0.08, ink, V(x, 1.145, 1.13))
            disc("Dial", 0.141, 0.129, gold, V(x, 1.236, 1.13))
            box("Indicator", V(0.016,0.01,0.105), ink, V(x,1.302,1.08))
        }
        try handle(brown, gold)
        try ports(gold, ink)
        scene.environment = EnvironmentSettings(backgroundColor: V(0.24,0.29,0.36), exposureStops: -0.65, ambientIntensity: 0.32)
        let target = V(0,1.72,-0.23)
        let cam = add("Product view", .camera(.init(projection: .perspective(focalLengthMM: 43))), at: .zero,
                      transform: CameraMath.cameraWorldTransform(eye: V(5.6,6.25,10.7), target: target))
        scene.renderSettings = .init(width: 1600, height: 1000, activeCameraID: cam)
        for (p, color, intensity) in [(V(-3,7,4), V(1,0.86,0.68), 110.0), (V(4,4,2), V(0.72,0.86,1), 76.0), (V(0,1.5,6), V(0.85,0.95,1), 42.0),
                                      (V(0,6,-4), V(1,0.7,0.4), 125.0)] {
            let light = LightData(kind: .area(width: 3, height: 3), color: color, intensity: intensity / 16)
            add("Softbox", .light(light), at: p, transform: CameraMath.cameraWorldTransform(eye: p, target: target))
        }
    }

    mutating func handle(_ leather: MaterialID, _ brass: MaterialID) throws {
        let placement = V(0,0.58,1.63)
        let curve = CurveSource(points: [
            CurvePoint(V(-0.90,0,0), outgoing: V(-0.9,0,0.39)),
            CurvePoint(V(-0.60,0,0.44), incoming: V(-0.89,0,0.44), outgoing: V(-0.26,0,0.44)),
            CurvePoint(V(0.60,0,0.44), incoming: V(0.26,0,0.44), outgoing: V(0.89,0,0.44)),
            CurvePoint(V(0.90,0,0), incoming: V(0.9,0,0.39))
        ], basis: .bezier, resolution: 26, bevelRadius: 0.098, profileSides: 24)
        let mesh = try curve.generateMesh()
        scene.geometrySources[mesh.meshID] = .curve(curve)
        part("Editable handle form", mesh, brass, placement, id: guide, hidden: true)
        var retopo = curve
        retopo.resolution = 9
        retopo.profileSides = 12
        retopo.bevelRadius = 0.094
        let cage = try retopo.generateMesh()
        let projection = ModifierSpec(kind: .surface(.shrinkwrap(.init(target: guide, strength: 0.86))))
        var fit = try LatticeSource.fitting(cage, resolutionU: 3)
        for i in fit.lattice.offsets.indices where i % 3 == 1 {
            fit.lattice.offsets[i].z = 0.09
        }
        let shape = ModifierSpec(kind: .surface(.lattice(.init(source: fit.lattice, transform: fit.transform))))
        part("Leather grip", cage, leather, placement, mods: [projection,shape], id: grip)
        for s in [-1.0, 1.0] {
            disc("Ferrule", 0.113, 0.167, brass, V(s*0.897,0.58,1.77), V(90,0,0))
        }
    }

    mutating func ports(_ brass: MaterialID, _ ink: MaterialID) throws {
        let p = V(2.326,0.575,-0.84)
        box("Speaker backing", V(0.021,0.49,1.81), ink, V(2.307,0.575,0), edge: 0.009)
        let cutter = part("Port cutter", .cylinder(radius: 0.075, height: 0.19, segments: 16),
                          ink, p, V(0,0,90), hidden: true)
        let cut = ModifierSpec(kind: .boolean(operation: .difference, targetObjectID: cutter))
        let row = ModifierSpec(kind: .array(count: 9, offset: V(0,0,0.21), rotationDegrees: .zero, scale: .one))
        part("Perforated grille", .cube(size: V(0.039,0.39,0.202)), brass, p, mods: [cut,row])
    }

    func revise(_ url: URL) throws {
        _ = try PackageWriter().write(snapshot: scene, to: url)
        let history = TransactionHistory(initialSnapshot: try PackageReader().read(at: url).snapshot)
        let evaluator = SceneEvaluator()
        func packet() throws -> RenderPacket {
            let value = evaluator.evaluate(snapshot: history.committedSnapshot, frame: 0, quality: .full)
            guard !value.hasBlockingErrors else { throw Failure("Evaluation failed: \(value.diagnostics.prefix(8))") }
            return value
        }
        func content(_ p: RenderPacket, _ id: ObjectID) throws -> MeshHandle {
            guard let i = p.instances.first(where: { $0.objectID == id }), let mesh = p.meshes[i.contentKey] else {
                throw Failure("Missing mesh for \(id)")
            }
            return mesh.meshHandle
        }
        func change(_ command: DocumentCommand) throws {
            let result = history.commit(command: command)
            if !result.isCommitted { throw Failure("Could not commit \(command): \(result)") }
        }
        let first = try packet()
        let reopened = history.committedSnapshot
        guard let data = reopened.objects[guide]?.kind.meshData, case .curve(var curve) = reopened.geometrySources[data.meshID],
              let stack = reopened.objects[grip]?.kind.meshData?.modifiers, stack.count == 2,
              var pivot = reopened.objects[hinge]?.transform else { throw Failure("Missing editable drivers") }
        curve.bevelRadius = 0.105
        try change(.reviseGeometry(objectID: guide, source: .curve(curve)))
        let moved = try packet()
        let changed = Set(moved.instances.filter { instance in
            first.instances.first(where: { $0.objectID == instance.objectID })?.contentKey != instance.contentKey
        }.map(\.objectID))
        guard changed.contains(grip), changed.isSubset(of: [grip,guide]) else { throw Failure("Wrong dependencies: \(changed)") }
        try change(.reorderModifier(objectID: grip, modifierID: stack[1].id, toIndex: 0))
        var disabled = stack[0]
        disabled.enabled = false
        try change(.updateModifier(objectID: grip, modifier: disabled))
        let baked = try content(packet(), grip)
        try change(.applyModifiersThrough(objectID: grip, modifierID: stack[1].id, evaluatedMesh: baked.clone(withNewID: MeshID())))
        let applied = history.committedSnapshot
        let appliedGrip = try content(packet(), grip)
        _ = try history.undo().get()
        _ = try history.redo().get()
        guard history.committedSnapshot.objects[grip] == applied.objects[grip],
              try content(packet(), grip).contentHashHex == appliedGrip.contentHashHex else {
            throw Failure("Redo did not restore the applied grip")
        }
        for _ in 0..<3 { _ = try history.undo().get() }
        let after = try content(packet(), grip)
        let report = try after.inspect().get()
        guard report.isValid, report.isWatertight, report.nonManifoldEdges.isEmpty,
              report.degenerateFaces.isEmpty, report.intersectingFaces.isEmpty,
              try content(moved, grip).contentHashHex == after.contentHashHex else {
            throw Failure("Invalid revised grip: \(report)")
        }
        pivot.rotation = .fromEulerXYZDegrees(V(-104,0,0))
        try change(.setTransform(objectID: hinge, transform: pivot))
        _ = try PackageWriter().write(snapshot: history.committedSnapshot, to: url)
        let restored = try PackageReader().read(at: url).snapshot
        guard !restored.isReadOnly, restored.objects[hinge]?.transform == pivot,
              restored.objects[grip]?.kind.meshData?.modifiers == stack,
              restored.geometrySources[data.meshID] == .curve(curve) else { throw Failure("Reopen lost a driver") }
        let reference = SceneEvaluator(mode: .reference).evaluate(snapshot: restored, frame: 0, quality: .full)
        guard !reference.hasBlockingErrors, try content(reference, grip).contentHashHex == after.contentHashHex else {
            throw Failure("Clean solve differs")
        }
        print("PASS \(restored.objects.count) objects, \(reference.stats.visibleTriangleCount) triangles, \(after.vertexCount) grip vertices")
    }
}

#if !ARTIST_CASE
@main enum Enclosure {
    static func main() {
        do {
            guard CommandLine.arguments.count == 2 else { throw Failure("Usage: enclosure output.macpoly") }
            let url = URL(fileURLWithPath: CommandLine.arguments[1])
            guard !FileManager.default.fileExists(atPath: url.path) else { throw Failure("Choose a new output path") }
            var player = Player()
            try player.author()
            try player.revise(url)
        } catch {
            FileHandle.standardError.write(Data("Q11 failed: \(error)\n".utf8))
            exit(1)
        }
    }
}
#endif
