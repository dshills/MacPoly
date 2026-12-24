import XCTest
import simd
import PolyCore
import PolyEvaluation
@testable import PolyExchange

/// Files of a figure that was moved, turned and resized after it was made hold the same motion as the scene.
final class MovedCharacterExportTests: XCTestCase {
    private func moved(_ spot: Transform, moves: [HumanMove] = [.walk]) throws -> (scene: DocumentSnapshot, id: ObjectID, clip: ClipID) {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID()
        let made = try empty.characterCommand(.init(), name: "Hero", objectID: id, moves: .init(moves: moves))
        let first = try DocumentReducer.apply(command: made.command, to: empty, selection: .init()).get().snapshot
        var scene = try DocumentReducer.apply(command: .setTransform(objectID: id, transform: spot), to: first, selection: .init()).get().snapshot
        scene.renderSettings.activeClipID = made.moves[0].clipID
        return (scene, id, made.moves[0].clipID)
    }

    private let spots = [Transform(translation: [3, 0, -2], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 130)), Transform(translation: [-1, 0.5, 2], scale: SIMD3(repeating: 1.5))]

    /// The farthest that a point of one skin lies from the other skin's points.
    private func off(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>]) -> Double {
        a.isEmpty || b.isEmpty ? .infinity : a.map { p in b.map { simd_distance(p, $0) }.min()! }.max()!
    }

    private func skin(_ scene: DocumentSnapshot, _ clip: ClipID?, _ tick: Int64) throws -> [SIMD3<Double>] {
        let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: clip, tick: tick, quality: .full)
        let instance = try XCTUnwrap(packet.instances.first { $0.name.hasPrefix("Hero") }), mesh = try XCTUnwrap(packet.meshes[instance.contentKey]).displayMesh
        return withExtendedLifetime(mesh) {
            var seen = Set<UInt64>()
            return mesh.vertices.filter { seen.insert($0.vertexID).inserted }.map { instance.worldMatrix.transformPoint([Double($0.position.x), Double($0.position.y), Double($0.position.z)]) }
        }
    }

    private func compare(_ copy: DocumentSnapshot, with scene: DocumentSnapshot, _ clip: ClipID, _ place: String, within: Double = 1e-3, line: UInt = #line) throws {
        let other = try XCTUnwrap(copy.clips.values.first, line: line).id
        for frame in [0, 6, 13] {
            // The copy may count its frames at another rate, so both are read at the same time.
            let tick = scene.clips[clip]!.tick(atFrame: frame), a = try skin(scene, clip, tick), b = try skin(copy, other, tick)
            XCTAssertLessThan(max(off(a, b), off(b, a)), within, "\(place) \(frame)", line: line)
        }
    }

    func testGLBAndFBXKeepTheMotion() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for spot in spots {
            let (scene, id, clip) = try moved(spot)
            for format in [ExchangeFormat.glb, .fbx] {
                let file = folder.appendingPathComponent("Hero.\(format.rawValue)"), chosen = SelectionState(selectedObjectIDs: [id])
                let report = ExchangeRegistry.preflight(format, snapshot: scene, selection: chosen)
                XCTAssertEqual(report.errors.map(\.message), [], "\(format)")
                try ExchangeRegistry.write(format, snapshot: scene, to: file, selection: chosen, approved: report.requiredLossCodes, overwrite: true)
                try compare(try ExchangeRegistry.read(format, from: file).snapshot, with: scene, clip, "\(format) \(spot.scale.x)")
            }
        }
    }

    /// Skin under clothes is left out with Hide Part. The rest keeps its bones, and hidden expressions stay in the list.
    func testAHiddenPartLeavesTheRestOnItsBones() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, heights) in [("middle", 0.5...1.2), ("head", 1.3...9.0)] {
            var (scene, id, clip) = try moved(spots[0])
            var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
            let mesh = try XCTUnwrap(scene.meshes[data.meshID])
            let points = mesh.vertices.filter { heights.contains($0.position.y) }.map(\.id)
            let group = VertexGroup(name: "Covered", weights: VertexWeights(Dictionary(uniqueKeysWithValues: points.map { ($0, Float(1)) })))
            data.vertexGroups.append(group)
            data.modifiers.append(ModifierSpec(kind: .shape(.hide), reach: .init(.group(group.id))))
            scene.objects[id]?.kind = .mesh(data)
            let shown = try skin(scene, clip, 0).count
            XCTAssertLessThan(shown, mesh.vertexCount - 20, name)
            for format in [ExchangeFormat.glb, .fbx] {
                let file = folder.appendingPathComponent("\(name).\(format.rawValue)"), chosen = SelectionState(selectedObjectIDs: [id])
                let report = ExchangeRegistry.preflight(format, snapshot: scene, selection: chosen)
                XCTAssertEqual(report.errors.map(\.message), [], "\(format) \(name)")
                try ExchangeRegistry.write(format, snapshot: scene, to: file, selection: chosen, approved: report.requiredLossCodes, overwrite: true)
                let copy = try ExchangeRegistry.read(format, from: file).snapshot
                try compare(copy, with: scene, clip, "\(format) \(name)")
                XCTAssertEqual(copy.skeletons.count, 1, "\(format) \(name)")
                let back = try XCTUnwrap(copy.objects.values.compactMap(\.kind.meshData).first { $0.skinBinding != nil })
                XCTAssertEqual(back.shapeKeys.map(\.name), data.shapeKeys.map(\.name), "\(format) \(name)")
            }
            // A weight for a point that never existed is still an error.
            let some = data.skinBinding?.vertexWeights.values.first
            data.skinBinding?.vertexWeights[UInt64.max - 7] = some
            scene.objects[id]?.kind = .mesh(data)
            XCTAssertFalse(ExchangeRegistry.preflight(.glb, snapshot: scene, selection: .init(selectedObjectIDs: [id])).errors.isEmpty)
        }
    }

    /// USD files hold one pose of a figure with goals for its hands and feet, as before. It stands where the figure stands.
    func testUSDKeepsThePose() throws {
        for spot in spots { for format in [ExchangeFormat.usda, .usdz] {
            let (scene, id, clip) = try moved(spot), file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + format.rawValue)
            defer { try? FileManager.default.removeItem(at: file) }
            try ExchangeRegistry.write(format, snapshot: scene, to: file, selection: SelectionState(selectedObjectIDs: [id]), frame: 6, approved: Set(ExchangeLossCode.allCases))
            let a = try skin(scene, clip, scene.clips[clip]!.tick(atFrame: 6)), b = try skin(try ExchangeRegistry.read(format, from: file).snapshot, nil, 0)
            XCTAssertLessThan(max(off(a, b), off(b, a)), 1e-3, "\(format)")
        } }
    }

    func testOnlyTheFigureAndItsBonesGoIntoTheFile() throws {
        let (scene, id, _) = try moved(spots[0])
        XCTAssertGreaterThan(scene.objects.count, 1, "The goals of hands and feet stand below the figure.")
        for format in [ExchangeFormat.glb, .fbx] {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + format.rawValue), chosen = SelectionState(selectedObjectIDs: [id])
            defer { try? FileManager.default.removeItem(at: file) }
            try ExchangeRegistry.write(format, snapshot: scene, to: file, selection: chosen, approved: Set(ExchangeLossCode.allCases))
            XCTAssertEqual(try ExchangeRegistry.read(format, from: file).snapshot.objects.values.map(\.name), ["Hero"], "\(format)")
        }
    }

    func testBlenderKeepsTheMotion() throws {
        for spot in spots {
            let (scene, _, clip) = try moved(spot), file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".blend")
            defer { try? FileManager.default.removeItem(at: file) }
            // Writing also reads the file back and compares every bone.
            try BlendSave.write(snapshot: scene, to: file, acceptLosses: true)
            try compare(try BlendProject(source: file, data: Data(contentsOf: file)).convert(acceptLosses: true), with: scene, clip, "blend")
        }
    }

    func testAFigureOnAPathTravelsInTheFile() throws {
        var (scene, id, clip) = try moved(spots[0])
        for (frame, place) in [(0, SIMD3<Double>(3, 0, -2)), (13, SIMD3<Double>(3, 1, 4))] {
            let key = Keyframe(tick: scene.clips[clip]!.tick(atFrame: frame), value: .vec3(place))
            scene = try DocumentReducer.apply(command: .insertKeyframe(clipID: clip, target: .objectTranslation(id), keyframe: key, replaceExisting: true), to: scene, selection: .init()).get().snapshot
        }
        for format in [ExchangeFormat.glb, .fbx] {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + format.rawValue)
            defer { try? FileManager.default.removeItem(at: file) }
            try ExchangeRegistry.write(format, snapshot: scene, to: file, selection: SelectionState(selectedObjectIDs: [id]), approved: Set(ExchangeLossCode.allCases))
            try compare(try ExchangeRegistry.read(format, from: file).snapshot, with: scene, clip, "\(format) on a path")
        }
    }

    /// In the scene every figure goes on with its own move. A clip in a file holds the figure it was made for.
    func testClipsInAFileDoNotPickUpOtherFigures() throws {
        let (first, id, clip) = try moved(spots[0]), tall = ObjectID()
        let more = try first.characterCommand(.init(.tall), name: "Tall", objectID: tall, at: [2, 0, 0], moves: .init(moves: [.run]))
        let scene = try DocumentReducer.apply(command: more.command, to: first, selection: .init()).get().snapshot
        for format in [ExchangeFormat.glb, .fbx] {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + format.rawValue)
            defer { try? FileManager.default.removeItem(at: file) }
            try ExchangeRegistry.write(format, snapshot: scene, to: file, selection: SelectionState(selectedObjectIDs: [id, tall]), approved: Set(ExchangeLossCode.allCases))
            let copy = try ExchangeRegistry.read(format, from: file).snapshot
            for made in copy.clips.values {
                let moving = copy.skeletons.values.filter { rig in
                    made.tracks.contains { track in
                        guard case .jointRotation(rig.id, _) = track.target, let first = track.keyframes.first else { return false }
                        return track.keyframes.contains { $0.value != first.value }
                    }
                }
                XCTAssertEqual(moving.count, 1, "\(format) \(made.name): \(moving.map(\.name))")
            }
            XCTAssertEqual(copy.clips.count, 2)
        }
        _ = clip
    }

    func testAStretchedFigureIsRefusedInPlainWords() throws {
        let (scene, id, _) = try moved(Transform(scale: [1, 1.5, 1]))
        for format in [ExchangeFormat.glb, .fbx] {
            let errors = ExchangeRegistry.preflight(format, snapshot: scene, selection: SelectionState(selectedObjectIDs: [id])).errors.map(\.message)
            XCTAssertTrue(errors.contains { $0.contains("‘Hero’ is stretched") }, "\(format): \(errors)")
        }
    }
}
