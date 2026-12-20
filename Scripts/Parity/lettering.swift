// Q12. Author an enamel counter sign, reopen it, revise two dimensions,
// retain an independent conversion and verify two scenes sharing one sign.
import Foundation
import PolyCore
import PolyStorage
import simd

private typealias V = SIMD3<Double>
private struct Failure: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}

private func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw Failure(reason: message) }
}

@main private enum Lettering {
    static func main() {
        do {
            let args = CommandLine.arguments
            try require(args.count == 2, "Supply a new .macpoly package path.")
            let url = URL(fileURLWithPath: args[1])
            try require(url.pathExtension == "macpoly" && !FileManager.default.fileExists(atPath: url.path),
                        "Use a new .macpoly path. Existing packages are left untouched.")
            try build(url: url)
        } catch {
            FileHandle.standardError.write(Data("Q12 failed. \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    static func build(url: URL) throws {
        var scene = DocumentSnapshot.makeEmpty(name: "Alpine · Enamel Works")
        let sign = CollectionID(), studio = CollectionID(), archive = CollectionID()
        let camera = ObjectID()
        scene.renderSettings = RenderSettings(width: 1440, height: 1080, activeCameraID: camera)
        scene.environment = EnvironmentSettings(preset: .studio, backgroundColor: V(0.027, 0.04, 0.069),
                                                 exposureStops: -0.18, ambientIntensity: 0.27)
        func finish(_ name: String, _ color: V, metal: Double = 0, rough: Double = 0.28,
                    coat: Double = 0, glow: Double = 0) -> MaterialID {
            let m = MaterialResource(name: name, baseColorFactor: SIMD4(color, 1),
                metallicFactor: metal, roughnessFactor: rough, emissiveFactor: color * glow,
                doubleSided: true, clearcoatFactor: coat, clearcoatRoughness: 0.18)
            scene.materials[m.id] = m
            return m.id
        }
        let brass = finish("Satin brass", V(0.90, 0.47, 0.14), metal: 0.73, rough: 0.25)
        let pale = finish("Champagne foil", V(1.00, 0.71, 0.32), metal: 0.43, rough: 0.27)
        let cream = finish("Ivory porcelain", V(0.98, 0.83, 0.54), rough: 0.24, coat: 0.36, glow: 0.035)
        let pine = finish("Forest enamel", V(0.009, 0.095, 0.102), metal: 0.16, rough: 0.28, coat: 0.35)
        let night = finish("Inkwell lacquer", V(0.006, 0.023, 0.041), metal: 0.24, rough: 0.3, coat: 0.32)
        let lake = finish("Glacier", V(0.055, 0.385, 0.346), rough: 0.32, coat: 0.25)
        let shadow = finish("Mountain shadow", V(0.016, 0.145, 0.18), rough: 0.34)
        let coral = finish("Vermilion glass", V(1.0, 0.18, 0.048), rough: 0.3, coat: 0.45, glow: 0.15)
        let stage = finish("Velvet cyclorama", V(0.022, 0.037, 0.065), metal: 0.08, rough: 0.55)

        var history = TransactionHistory(initialSnapshot: scene)
        @discardableResult func commit(_ command: DocumentCommand) throws -> TransactionOutcome {
            switch history.commit(command: command) {
            case .committed(_, _, let outcome): return outcome
            case .requiresConfirmation(let warning): throw Failure(reason: warning.message)
            case .failed(let error): throw error
            }
        }
        try commit(.createCollection(name: "Alpine · Sign", id: sign))
        try commit(.createCollection(name: "Softbox studio", id: studio))
        try commit(.createCollection(name: "Machining proof", id: archive))

        @discardableResult func authored(_ name: String, _ source: GeometrySource, _ material: MaterialID,
                                         _ at: V, rotation: Quatd = .identity, scale: V = V(repeating: 1),
                                         collection: CollectionID? = nil) throws -> SceneObject {
            let object = SceneObject(name: name, collectionID: collection ?? sign,
                transform: Transform(translation: at, rotation: rotation, scale: scale),
                kind: .mesh(MeshObjectData(meshID: MeshID(), materialSlots: [material])))
            try commit(.addGeometry(object: object, source: source))
            return object
        }
        func solid(_ name: String, _ mesh: MeshHandle, _ material: MaterialID, _ at: V,
                   rotation: Quatd = .identity, scale: V = V(repeating: 1)) throws {
            let obj = SceneObject(name: name, collectionID: sign,
                transform: Transform(translation: at, rotation: rotation, scale: scale),
                kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material])))
            try commit(.addObject(object: obj, mesh: mesh))
        }
        func loft(_ profile: [(Double, Double)]) -> LoftSource {
            LoftSource(sections: profile.map { CurveSource.circle(radius: $0.0).translated(by: V(0, 0, $0.1)) },
                       intervals: 144, capEnds: true)
        }
        let center = 2.63
        func ring(_ name: String, _ radius: Double, _ width: Double, _ z: Double, _ material: MaterialID) throws {
            var curve = CurveSource.circle(radius: radius)
            curve.bevelRadius = width
            curve.profileSides = 16
            try authored(name, .curve(curve), material, V(0, center, z))
        }
        func line(_ name: String, _ a: V, _ b: V, _ width: Double, _ material: MaterialID) throws {
            let curve = CurveSource(points: [CurvePoint(a), CurvePoint(b)], bevelRadius: width)
            try authored(name, .curve(curve), material, V(0, center, 0))
        }
        func inlay(_ name: String, _ coords: [(Double, Double)], _ z: Double, _ material: MaterialID,
                   thickness: Double = 0.032) throws {
            let points = coords.map { SIMD2<Float>(Float($0.0), Float($0.1)) }
            let mesh = try MeshHandle.extrude2DPolygons(polygons: [points], depth: thickness, bevelSize: 0.004).get()
            try solid(name, mesh, material, V(0, center, z))
        }
        let faceRotation = Quatd(axis: V(1, 0, 0), angleDegrees: 90)
        let body = loft([(2.10, -0.20), (2.18, -0.16), (2.18, 0.16), (2.10, 0.20)])
        let casing = try authored("Spun brass shell", .loft(body), brass, V(0, center, 0))
        try authored("Deep green dial", .loft(loft([(2.10, 0.19), (2.10, 0.219), (2.07, 0.24)])),
                     pine, V(0, center, 0))
        try ring("Outer rolled edge", 2.11, 0.060, 0.218, brass)
        try ring("Fine gilding", 2.005, 0.012, 0.248, pale)
        try ring("Rear bead", 2.155, 0.039, -0.143, pale)
        try ring("Case pinstripe", 2.178, 0.015, 0.09, night)
        try solid("Night sky", .cylinder(radius: 1.335, height: 0.036, segments: 144),
                  night, V(0, center, 0.253), rotation: faceRotation)
        try ring("Portal bezel", 1.338, 0.031, 0.269, brass)
        try ring("Portal pinstripe", 1.283, 0.009, 0.272, pale)

        // The clockwise cubic path starts at three o'clock. Its upper arc is
        // centered at 3/4 turn, 1/4 turn after the text's center anchor.
        let path = CurveSource.circle(radius: 1.422)
        let frames = try path.frames()
        guard let start = frames.first, let end = frames.last else { throw Failure(reason: "No path frames.") }
        try require(simd_distance(start.position, end.position) < 1e-9 &&
                    simd_distance(start.tangent, end.tangent) < 1e-7, "Cyclic endpoint or tangent mismatch.")
        var lettering = TextSource(text: "MACPOLY", fontName: "AvenirNext-Heavy", heightMeters: 0.455,
            depth: 0.072, bevelSize: 0.006, baseline: path, offsetMeters: end.distance * 0.25)
        try require(lettering.fontDiagnostic == nil, "Avenir Next Heavy must be available for this fixture.")
        let title = try authored("MACPOLY · Raise", .text(lettering), cream, V(0, center, 0.281))
        try authored("Workshop signature", .text(TextSource(text: "S T U D I O", fontName: "AvenirNext-Bold",
            heightMeters: 0.197, depth: 0.046, bevelSize: 0.004)), pale, V(0, center - 1.73, 0.259))

        // A miniature cloisonné landscape with independent relief layers.
        try solid("Persimmon sun", .cylinder(radius: 0.364, height: 0.061, segments: 72),
                  coral, V(0.245, center + 0.46, 0.297), rotation: faceRotation)
        for i in 0...12 {
            let angle = Double(i) * .pi / 12
            func ray(_ r: Double) -> V { V(0.245 + r * cos(angle), 0.46 + r * sin(angle), 0.294) }
            try line("Sunbeam \(i + 1)", ray(0.422), ray(i.isMultiple(of: 2) ? 0.595 : 0.51), 0.011, pale)
        }
        try inlay("Far ridge", [(-1.14,-0.25),(-0.76,0.18),(-0.38,-0.20),(0.53,0.36),
            (1.16,-0.25),(0.87,-0.54),(-0.96,-0.54)], 0.334, shadow)
        try inlay("Main summit", [(-1.10,-0.50),(-0.235,0.681),(0.74,-0.50)], 0.370, lake)
        try inlay("East face", [(-0.235,0.681),(-0.055,-0.50),(0.74,-0.50)], 0.395, pine)
        try inlay("Snow line", [(-0.57,0.225),(-0.235,0.681),(0.166,0.195),(-0.076,0.322),
            (-0.166,0.186),(-0.295,0.347)], 0.42, cream)
        try inlay("Low shoulder", [(0.025,-0.50),(0.592,0.135),(1.12,-0.50)], 0.444, shadow)
        try inlay("Glacier edge", [(0.40,-0.080),(0.592,0.135),(0.782,-0.095),(0.62,-0.04),
            (0.543,-0.114)], 0.466, cream)
        for i in 0..<5 {
            let y = -0.545 - Double(i) * 0.12, x = sqrt(1.218 * 1.218 - y * y)
            try line("Lake reflection \(i + 1)", V(-x,y,0.319), V(x,y,0.319), i == 0 ? 0.021 : 0.014,
                     i.isMultiple(of: 2) ? pale : lake)
        }
        for side in [-1.0, 1.0] {
            let x = side * 1.674
            try inlay("Compass star", [(x,0.23),(x+0.042,0.049),(x+0.165,0),(x+0.042,-0.049),
                (x,-0.23),(x-0.042,-0.049),(x-0.165,0),(x-0.042,0.049)], 0.263, pale)
            for j in 0..<10 {
                let angle = (13.0 + Double(j) * 5.5) * .pi / 180
                let radius = j.isMultiple(of: 3) ? 0.037 : 0.020
                try solid("Rivet", .uvSphere(radius: radius, segments: 18, rings: 10), brass,
                          V(side * 1.67 * cos(angle), center - 1.67 * sin(angle), 0.245))
            }
            let foot = CurveSource(points: [
                CurvePoint(V(side * 0.86, 0.28, 0), outgoing: V(side * 0.86, 0.51, 0)),
                CurvePoint(V(side * 1.21, 0.91, 0), incoming: V(side * 1.27, 0.48, 0))
            ], basis: .bezier, resolution: 24, bevelRadius: 0.081, profileSides: 20)
            try authored("Scrolled support", .curve(foot), brass, .zero)
        }
        let baseRotation = Quatd(axis: V(1, 0, 0), angleDegrees: -90)
        let oval = V(1, 0.55, 1)
        try authored("Foot · brass", .loft(loft([(1.38, 0), (1.42, 0.04), (1.42, 0.08), (1.36, 0.105)])),
                     brass, .zero, rotation: baseRotation, scale: oval)
        try authored("Foot · ink", .loft(loft([(1.345,0.09), (1.345,0.202), (1.25,0.26)])), night,
                     .zero, rotation: baseRotation, scale: oval)
        try authored("Foot · collar", .loft(loft([(1.246, 0.25), (1.246, 0.278), (1.192, 0.318)])),
                     brass, .zero, rotation: baseRotation, scale: oval)

        let sweep = CurveSource(points: [
            CurvePoint(V(0,0,15)), CurvePoint(V(0,0,-2), outgoing: V(0,0,-4.21)),
            CurvePoint(V(0,4,-6), incoming: V(0,1.79,-6)), CurvePoint(V(0,14,-6))
        ], basis: .bezier)
        try authored("Seamless backdrop", .loft(LoftSource(sections: [
            sweep.translated(by: V(20,0,0)), sweep.translated(by: V(-20,0,0))
        ], intervals: 224)), stage, .zero, collection: studio)
        func box(_ name: String, _ at: V, _ target: V, _ size: SIMD2<Double>, _ color: V, _ power: Double) throws {
            let light = LightData(kind: .area(width: size.x, height: size.y), color: color, intensity: power)
            try commit(.addObject(object: SceneObject(name: name, collectionID: studio,
                transform: CameraMath.cameraWorldTransform(eye: at, target: target), kind: .light(light))))
        }
        let look = V(0, 2.43, 0)
        try box("Warm key", V(-3.9, 6.9, 5.1), look, SIMD2(3,4), V(1,0.82,0.62), 10.5)
        try box("Cool fill", V(4.2,4.2,3), look, SIMD2(2.8,3.5), V(0.5,0.78,1), 4.3)
        try box("Brass rim", V(-1.0,5.7,-2.35), look, SIMD2(3.4,1.2), V(1.0,0.66,0.34), 14)
        try box("Blue wash", V(0,2.6,-2.1), V(-1,2.8,-5), SIMD2(3.6,2.3), V(0.12,0.48,1), 4.7)
        try commit(.addObject(object: SceneObject(id: camera, name: "Porcelain", collectionID: studio,
            transform: CameraMath.cameraWorldTransform(eye: V(3.36, 4.04, 14.03), target: look),
            kind: .camera(CameraData(projection: .perspective(focalLengthMM: 68))))))

        let first = SceneDefinition(name: "Showroom", placements: [sign: .identity, studio: .identity, archive: .identity],
            layer: SceneViewLayer(name: "Beauty", collections: [archive: LayerCollectionState(viewportVisible: false, renderVisible: false)]))
        let proof = SceneDefinition(name: "Turned study", placements: [
            sign: Transform(rotation: Quatd(axis: V(0,1,0), angleDegrees: -30)), studio: .identity, archive: .identity
        ], layer: SceneViewLayer(name: "Plate", collections: [archive: LayerCollectionState(viewportVisible: true, renderVisible: false)]))
        var layout = SceneLayout(scene: first)
        layout.scenes.append(proof)
        try commit(.setSceneLayout(layout))
        let writer = PackageWriter(), reader = PackageReader()
        let draft = try writer.write(snapshot: history.currentSnapshot, to: url)
        let opened = try reader.read(at: url).snapshot
        try require(!opened.isReadOnly && opened.semanticHash() == history.currentSnapshot.semanticHash(), "Source round trip failed.")
        history = TransactionHistory(initialSnapshot: opened)

        guard let mesh = title.kind.meshData?.meshID, let shell = casing.kind.meshData?.meshID,
              let prior = opened.meshes[mesh], let oldBody = opened.meshes[shell] else {
            throw Failure(reason: "Missing sign or lettering.")
        }
        lettering.depth = 0.094
        try commit(.reviseGeometry(objectID: title.id, source: .text(lettering)))
        var revised = body
        revised.sections[0] = revised.sections[0].translated(by: V(0,0,-0.044))
        try commit(.reviseGeometry(objectID: casing.id, source: .loft(revised)))
        let copy = try commit(.convertGeometry(objectID: title.id))
        guard let proofID = copy.createdObjectIDs.first,
              let copyMesh = copy.snapshot.objects[proofID]?.kind.meshData?.meshID else {
            throw Failure(reason: "Conversion did not create a new object.")
        }
        try commit(.moveObjectToCollection(objectIDs: [proofID], targetCollectionID: archive))
        try commit(.setTransform(objectID: proofID, transform: Transform(translation: V(4.25, center, 0.28))))
        layout.activeSceneID = proof.id
        try commit(.setSceneLayout(layout))
        try require(history.currentSnapshot.effectiveViewportVisible(objectID: proofID)
                    && !history.currentSnapshot.effectiveRenderVisible(objectID: proofID)
                    && history.currentSnapshot.effectiveRenderVisible(objectID: title.id), "Study visibility failed.")
        _ = try history.undo().get()
        let final = try writer.write(snapshot: history.currentSnapshot, to: url,
            options: PackageWriteOptions(expectedGeneration: draft.manifest.generation))
        let last = try reader.read(at: url).snapshot
        guard let raised = last.meshes[mesh], let newBody = last.meshes[shell], let baked = last.meshes[copyMesh] else {
            throw Failure(reason: "Missing reopened geometry.")
        }
        try require(last.semanticHash() == history.currentSnapshot.semanticHash() &&
                    last.geometrySources[mesh] == .text(lettering) && last.geometrySources[shell] == .loft(revised)
                    && last.geometrySources[copyMesh] == nil && copyMesh != mesh && baked.vertexCount == raised.vertexCount,
                    "Editable masters or converted proof changed on reopen.")
        try require(last.sceneLayout?.activeSceneID == first.id && !last.effectiveViewportVisible(objectID: proofID)
                    && !last.effectiveRenderVisible(objectID: proofID), "Proof is visible in the beauty scene.")
        let depthChange = raised.bounds.extents.z - prior.bounds.extents.z
        let bodyChange = newBody.bounds.extents.z - oldBody.bounds.extents.z
        try require(abs(depthChange - 0.022) < 1e-6 && abs(bodyChange - 0.044) < 1e-6, "Dimension edits did not survive.")
        // Seven independent solids, with one counter in each of A, P, O.
        let euler = raised.vertexCount - raised.edgeCount + raised.faceCount
        try require(euler == 2 * (7 - 3), "Letter counters were not preserved.")
        let report: [String: Any] = [
            "fixture": "Q12", "package": url.path, "generation": final.manifest.generation,
            "camera": "Porcelain", "width": 1440, "height": 1080, "features": final.manifest.requiredFeatures,
            "authoredResources": last.geometrySources.count, "objects": last.objects.count,
            "scenes": last.sceneLayout?.scenes.count ?? 0, "titleEuler": euler,
            "letterDepthDelta": depthChange, "loftDepthDelta": bodyChange, "semanticHash": last.semanticHash()
        ]
        print(String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self))
    }
}
