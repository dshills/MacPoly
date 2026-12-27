import XCTest
import simd
import PolyCore
import PolyEvaluation

final class GeometrySpreadsheetTests: XCTestCase {
    private func previewScene(_ graph: GeometryNodeGraph) throws -> (DocumentSnapshot, ObjectID, MeshHandle, AnimationClip) {
        var doc = DocumentSnapshot.makeDefault()
        let host = try XCTUnwrap(doc.objects.values.first { $0.kind.meshData != nil })
        let mesh = try XCTUnwrap(host.kind.meshData.flatMap { doc.meshes[$0.meshID] })
        doc = try DocumentReducer.apply(command: .setGeometryGraph(objectID: host.id, graph: graph), to: doc, selection: .init()).get().snapshot
        let clip = AnimationClip(name: "Grow", fps: 30, endFrame: 18)
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = nil // The editor falls back to the timeline's shown clip.
        return (doc, host.id, mesh, clip)
    }

    func testPreviewProjectsTheFrameOntoANestedFieldReplacement() throws {
        var height = GeometryFieldProgram(nodes: [.init("p", .position), .init("y", .y, inputs: ["vector": "p"])], outputs: ["value": "y"])
        var root = GraphSketch(nodes: [
            ("Cube", .primitiveCube, ["size": .float(1)], nil),
            ("Lift", .transform, ["translation": .vec3([0, 0.375, 0])], nil),
            ("Stamp", .storeValue, ["name": .string("Height")], height), ("Out", .groupOutput, [:], nil)
        ], links: ["Cube.Geometry > Lift.Geometry", "Lift.Geometry > Stamp.Geometry", "Stamp.Geometry > Out.Geometry"]).graph()
        let cube = try XCTUnwrap(root.nodes.first { $0.name == "Cube" })
        let stamp = try XCTUnwrap(root.nodes.first { $0.name == "Stamp" })
        try root.expose(.init(cube.id, key: "size"), name: "Size")
        let inner = NodeID(), outer = NodeID()
        try root.makeGroup(of: [stamp.id], name: "Field", as: inner)
        try root.makeGroup(of: Set(root.nodes.map(\.id)), name: "Shape", as: outer)
        let (source, host, mesh, clip) = try previewScene(root)
        var doc = source
        doc.propertyAnimation = .init(curves: [.init(clipID: clip.id,
            target: .init(host.rawValue, .geometryInput, element: root.id.rawValue, key: "size"),
            keys: [(3, 1.5), (8, 3.0), (15, 2.0)].map { .init(tick: clip.tick(atFrame: $0.0), value: .scalar($0.1), interpolation: .linear) })])
        let saved = doc
        let group = try XCTUnwrap(root.groups.first { $0.name == "Field" })
        let body = group.body(with: [])
        let local = try XCTUnwrap(body.nodes.first { $0.name == "Stamp" })
        let unfolded = local.id.inside(inner.inside(outer)).inside(outer)
        XCTAssertEqual(unfolded, stamp.id)
        height.nodes += [.init("ten", .constant, value: .float(10)), .init("shift", .add, inputs: ["a": "y", "b": "ten"])]
        height.outputs["value"] = "shift"
        let edited = try body.replacingFields(of: local.id, with: height)
        let draft = root.replacing([.init(body: edited)])
        let before = draft
        let evaluator = SceneEvaluator()
        for (frame, halfSize) in [(3, 0.75), (5, 1.05), (8, 1.5), (15, 1.0)] {
            let preview = try GeometrySpreadsheet.previewInputs(for: host, draft: draft, snapshot: doc, frame: frame, evaluator: evaluator)
            XCTAssertNil(preview.scene)
            XCTAssertEqual(preview.graph.id, root.id)
            XCTAssertEqual(preview.graph.groups, draft.groups)
            let page = try GeometrySpreadsheet.inspect(graph: preview.graph, input: mesh, nodeID: unfolded, domain: .face, frame: frame)
            let values = page.rows.compactMap { $0.values["value"]?.floatValue }
            XCTAssertEqual(values.count, 6)
            XCTAssertEqual(try XCTUnwrap(values.min()), 10.375 - halfSize, accuracy: 1e-6)
            XCTAssertEqual(try XCTUnwrap(values.max()), 10.375 + halfSize, accuracy: 1e-6)
        }
        XCTAssertEqual(draft, before)
        XCTAssertEqual(doc, saved)
        doc.propertyAnimation = nil
        XCTAssertEqual(try GeometrySpreadsheet.previewInputs(for: host, draft: draft, snapshot: doc, frame: 8, evaluator: evaluator).graph, draft)
    }

    func testPreviewKeysOverrideOnlyTheAnimatedSocketAndDriveScatter() throws {
        var root = GeometryNodeGraph.makeForestPreset(count: 6, coverage: 1, density: 0.5)
        let scatter = try XCTUnwrap(root.nodes.first { $0.kind == .distributePointsOnFaces })
        let forest = try XCTUnwrap(root.nodes.first { $0.kind == .instanceOnPoints })
        try root.expose(.init(scatter.id, .field, key: "density"), name: "Density")
        try root.expose(.init(scatter.id, key: "count"), name: "Count")
        let (source, host, mesh, clip) = try previewScene(root)
        var doc = source
        let other = AnimationClip(name: "Other")
        doc.clips[other.id] = other
        doc.renderSettings.activeClipID = clip.id
        let density = AnimatedPath(host.rawValue, .geometryInput, element: root.id.rawValue, key: "density")
        let count = AnimatedPath(host.rawValue, .geometryInput, element: root.id.rawValue, key: "count")
        doc.propertyAnimation = .init(curves: [
            .init(clipID: clip.id, target: density, keys: [.init(tick: clip.tick(atFrame: 8), value: .scalar(1.125))]),
            .init(clipID: other.id, target: density, keys: [.init(tick: other.tick(atFrame: 8), value: .scalar(2))])
        ], drivers: [.init(target: count, expression: "d * 8 - 1", variables: ["d": density])])
        let saved = doc
        var fields = try XCTUnwrap(scatter.fields)
        try fields.editSocket(id: "density", value: .float(2))
        fields.nodes.append(.init("draft", .constant, value: .float(42)))
        fields.outputs["draft"] = "draft"
        let draft = try root.replacingFields(of: scatter.id, with: fields)
        let evaluator = SceneEvaluator()
        let edited = try GeometrySpreadsheet.previewInputs(for: host, draft: draft, snapshot: doc, frame: 8, evaluator: evaluator)
        let faces = try GeometrySpreadsheet.inspect(graph: edited.graph, input: mesh, nodeID: scatter.id, domain: .face, frame: 8)
        XCTAssertEqual(faces.rows.first?.values["density"], .float(1.125))
        XCTAssertEqual(faces.rows.first?.values["draft"], .float(42))
        XCTAssertEqual(draft.inputValues["density"], .float(2))
        XCTAssertEqual(try root.replacingFields(of: scatter.id, with: fields), draft)
        // Unedited point and instance requests use the original root, without replacing fields.
        let original = try GeometrySpreadsheet.previewInputs(for: host, draft: root, snapshot: doc, frame: 8, evaluator: evaluator)
        XCTAssertEqual(original.graph.inputValues["count"], .int(8))
        for (id, domain) in [(scatter.id, GeometryFieldDomain.point), (forest.id, .instance)] {
            func page(offset: Int = 0, limit: Int = 64, pin: UInt64? = nil) throws -> GeometrySpreadsheet {
                try GeometrySpreadsheet.inspect(graph: original.graph, input: mesh, nodeID: id, domain: domain, frame: 8,
                                                offset: offset, limit: limit, stableID: pin)
            }
            let full = try page()
            XCTAssertEqual(full.total, 9)
            XCTAssertEqual(try page(offset: 2, limit: 3).rows, Array(full.rows.dropFirst(2).prefix(3)))
            let row = try XCTUnwrap(full.rows.last)
            XCTAssertEqual(try page(pin: row.id).rows, [row])
        }
        XCTAssertEqual(doc, saved)
    }

    func testDraftLookupUsesTheShownClipAndOriginalSceneDriverInputs() throws {
        var root = GeometryNodeGraph.makeForestPreset(density: 0.5)
        let scatter = try XCTUnwrap(root.nodes.first { $0.kind == .distributePointsOnFaces })
        try root.expose(.init(scatter.id, .field, key: "density"), name: "Density")
        let (source, host, mesh, clip) = try previewScene(root)
        let cube = MeshHandle.cube(size: .one)
        let wall = SceneObject(name: "Wall", collectionID: source.rootCollectionID, kind: .mesh(.init(meshID: cube.meshID)))
        var doc = try DocumentReducer.apply(command: .addObject(object: wall, mesh: cube), to: source, selection: .init()).get().snapshot
        let density = AnimatedPath(host.rawValue, .geometryInput, element: root.id.rawValue, key: "density")
        doc.propertyAnimation = .init(curves: [.init(clipID: clip.id, target: .init(wall.id.rawValue, .locationX),
            keys: [.init(tick: 0, value: .scalar(0)), .init(tick: clip.tick(atFrame: 8), value: .scalar(4))])],
            drivers: [.init(target: .init(wall.id.rawValue, .locationY), expression: "d", variables: ["d": density])])
        var fields = try XCTUnwrap(scatter.fields)
        try fields.editSocket(id: "density", value: .float(2))
        fields.nodes += [.init("p", .position), .init("gap", .nearestDistance, inputs: ["vector": "p"], key: wall.id.uuidString)]
        fields.outputs["gap"] = "gap"
        let draft = try root.replacingFields(of: scatter.id, with: fields)
        let preview = try GeometrySpreadsheet.previewInputs(for: host, draft: draft, snapshot: doc, frame: 8, evaluator: SceneEvaluator())
        let world = try XCTUnwrap(preview.scene?.objects[wall.id]?.world)
        XCTAssertEqual(world.columns.3.x, 4, accuracy: 1e-6)
        XCTAssertEqual(world.columns.3.y, 0.5, accuracy: 1e-6)
        let page = try GeometrySpreadsheet.inspect(graph: preview.graph, input: mesh, nodeID: scatter.id, domain: .face,
                                                   frame: 8, scene: preview.scene)
        XCTAssertEqual(page.rows.first?.values["density"], .float(2))
        XCTAssertNotNil(page.rows.first?.values["gap"]?.floatValue)
    }

    func testPreviewResumeRequiresCompatibleProjectedFields() throws {
        var root = GeometryNodeGraph.makeForestPreset()
        let scatter = try XCTUnwrap(root.nodes.first { $0.kind == .distributePointsOnFaces })
        try root.expose(.init(scatter.id, .field, key: "density"), name: "Density")
        let (source, host, mesh, clip) = try previewScene(root)
        var doc = source
        doc.propertyAnimation = .init(curves: [.init(clipID: clip.id,
            target: .init(host.rawValue, .geometryInput, element: root.id.rawValue, key: "density"),
            keys: [.init(tick: clip.tick(atFrame: 8), value: .scalar(0.5)), .init(tick: clip.tick(atFrame: 15), value: .scalar(2))])])
        let draft = try root.replacingFields(of: scatter.id, with: .growingForest())
        let evaluator = SceneEvaluator()
        func page(_ frame: Int, resume: GeometryFieldCheckpoint? = nil) throws -> GeometrySpreadsheet {
            let preview = try GeometrySpreadsheet.previewInputs(for: host, draft: draft, snapshot: doc, frame: frame, evaluator: evaluator)
            return try GeometrySpreadsheet.inspect(graph: preview.graph, input: mesh, nodeID: scatter.id, domain: .face,
                                                   frame: frame, resume: resume, scene: preview.scene)
        }
        let checkpoint = try XCTUnwrap(page(3).checkpoint)
        XCTAssertEqual(try page(8, resume: checkpoint).rows, try page(8).rows)
        XCTAssertThrowsError(try page(15, resume: checkpoint))
        XCTAssertNotNil(try page(15).checkpoint)
    }

    func testQ13SeededForestReplayAndInspectionAcrossDomains() throws {
        let terrain = MeshHandle.plane(width: 6, depth: 6, segX: 8, segZ: 8)
        let graph = GeometryNodeGraph.makeForestPreset(count: 32)
        let distribution = try XCTUnwrap(graph.nodes.first { $0.kind == .distributePointsOnFaces })
        let first = try GeometrySpreadsheet.inspect(graph: graph, input: terrain, nodeID: distribution.id,
                                                    domain: .instance, limit: 8)
        XCTAssertEqual(first.rows.count, 8)
        XCTAssertEqual(first.total, 32)
        XCTAssertEqual(first.rows.map(\.id), first.rows.map(\.id).sorted())
        let same = GeometryNodeGraph.makeForestPreset(count: 32)
        let replay = try GeometrySpreadsheet.inspect(graph: same, input: terrain, nodeID: distribution.id,
                                                     domain: .instance, limit: 8)
        XCTAssertEqual(first.rows, replay.rows)
        let picked = try GeometrySpreadsheet.inspect(graph: graph, input: terrain, nodeID: distribution.id,
                                                     domain: .instance, stableID: first.rows[5].id)
        XCTAssertEqual(picked.rows, [first.rows[5]])
        let page = try GeometrySpreadsheet.inspect(graph: graph, input: terrain, nodeID: distribution.id,
                                                   domain: .instance, offset: 8, limit: 8)
        XCTAssertTrue(Set(first.rows.map(\.id)).isDisjoint(with: page.rows.map(\.id)))
        for domain in GeometryFieldDomain.allCases {
            let sheet = try GeometrySpreadsheet.inspect(graph: graph, input: terrain, nodeID: distribution.id, domain: domain)
            XCTAssertFalse(sheet.rows.isEmpty)
            XCTAssertFalse(sheet.columns.isEmpty)
        }
        XCTAssertThrowsError(try GeometrySpreadsheet.inspect(graph: graph, input: terrain, nodeID: distribution.id,
                                                            domain: .instance, limit: 257))
        var colored = graph
        let trees = try XCTUnwrap(graph.nodes.first { $0.kind == .instanceOnPoints })
        try colored.editNode(trees.id) { $0.fields = .scatter(seed: 457, coverage: 1) }
        let points = try GeometrySpreadsheet.inspect(graph: colored, input: terrain, nodeID: trees.id, domain: .point)
        XCTAssertEqual(points.total, 32)
        XCTAssertNotNil(points.rows.first?.values["field.color"]?.colorValue)
        XCTAssertNotNil(points.rows.first?.values["field.sample"]?.floatValue)
    }

    func testQ13GroupSocketRenamePreservesLinksAndCheckpointReplay() throws {
        let terrain = MeshHandle.plane(width: 6, depth: 6, segX: 8, segZ: 8)
        var graph = GeometryNodeGraph.makeForestPreset(count: 16)
        let id = try XCTUnwrap(graph.nodes.first { $0.kind == .distributePointsOnFaces }?.id)
        var growth = GeometryFieldProgram.growingForest()
        let originalLinks = growth.nodes.map(\.inputs)
        try growth.editSocket(id: "rate", group: "growth", label: "Step increase", value: .float(0.02))
        XCTAssertEqual(growth.nodes.map(\.inputs), originalLinks)
        XCTAssertThrowsError(try growth.editSocket(id: "rate", group: "growth", value: .bool(true)))
        try graph.editNode(id) { $0.fields = growth }
        let first = try GeometrySpreadsheet.inspect(graph: graph, input: terrain, nodeID: id, domain: .face, frame: 2)
        let checkpoint = try XCTUnwrap(first.checkpoint)
        let reopened = try JSONDecoder().decode(GeometryNodeGraph.self, from: graph.canonicalData())
        let replay = try GeometrySpreadsheet.inspect(graph: reopened, input: terrain, nodeID: id, domain: .face,
                                                     frame: 7, resume: checkpoint)
        let full = try GeometrySpreadsheet.inspect(graph: graph, input: terrain, nodeID: id, domain: .face, frame: 7)
        XCTAssertEqual(replay.rows, full.rows)
        XCTAssertEqual(try XCTUnwrap(full.rows.first?.values["density"]?.floatValue), 1.18, accuracy: 1e-10)
        XCTAssertEqual(full.rows.first?.values["paint"]?.floatValue, 0)
        try growth.editSocket(id: "density", value: .float(0.5))
        try graph.editNode(id) { $0.fields = growth }
        XCTAssertThrowsError(try GeometrySpreadsheet.inspect(graph: graph, input: terrain, nodeID: id,
                                                             domain: .face, frame: 7, resume: checkpoint))
        let before = graph
        growth.nodes.append(.init("bad", .add, inputs: ["a": "bad", "b": "rate"]))
        XCTAssertThrowsError(try graph.editNode(id) { $0.fields = growth })
        XCTAssertEqual(graph, before)
    }

    func testQ14InstanceSelectionIdentityMuteAndPartialRealization() throws {
        let host = ObjectID(), other = ObjectID()
        var selection = SelectionState(selectedObjectIDs: [host], activeObjectID: host, activePlacementID: UInt64.max)
        XCTAssertEqual(try JSONDecoder().decode(SelectionState.self, from: JSONEncoder().encode(selection)), selection)
        selection.selectedObjectIDs.append(other)
        XCTAssertNil(selection.activePlacementID)
        selection.activePlacementID = 49
        selection.activeObjectID = other
        XCTAssertNil(selection.activePlacementID)
        selection.activePlacementID = 7
        selection.selectSingleObject(other)
        XCTAssertNil(selection.activePlacementID)
        let terrain = MeshHandle.plane(width: 6, depth: 6, segX: 8, segZ: 8)
        var graph = GeometryNodeGraph.makeForestPreset(count: 16)
        XCTAssertThrowsError(try graph.insertRealization(start: -1))
        try graph.insertRealization(start: 2, count: 3)
        let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get()
        XCTAssertGreaterThan(result.mesh.faceCount, terrain.faceCount)
        XCTAssertEqual(result.instanceSets.reduce(0) { $0 + $1.placements.count }, 13)
        let id = try XCTUnwrap(graph.nodes.first(where: { $0.kind == .realizeInstances })?.id)
        var zero = graph
        try zero.editNode(id) { $0.parameters["count"] = .int(0) }
        let shared = try GeometryNodeEvaluator.evaluate(graph: zero, inputMesh: terrain).get()
        XCTAssertEqual(shared.instanceSets.reduce(0) { $0 + $1.placements.count }, 16)
        XCTAssertEqual(shared.mesh.faceCount, terrain.faceCount)
        try graph.editNode(id) { $0.muted = true }
        let muted = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get()
        XCTAssertEqual(muted.instanceSets.reduce(0) { $0 + $1.placements.count }, 16)
        XCTAssertEqual(muted.mesh.faceCount, terrain.faceCount)
        let half = GeometryNodeGraph.makeForestPreset(count: 16, density: 0.5)
        let sparse = try GeometryNodeEvaluator.evaluate(graph: half, inputMesh: terrain).get()
        XCTAssertEqual(sparse.instanceSets.reduce(0) { $0 + $1.placements.count }, 8)
    }

    private func curveCopies(_ program: GeometryFieldProgram? = .growingAlongCurve()) -> GeometryNodeGraph {
        GraphSketch(nodes: [
            ("Line", .curveLine, [:], nil),
            ("Points", .curveToPoints, ["mode": .string("count"), "count": .int(16)], nil),
            ("Box", .primitiveCube, [:], nil), ("Copies", .instanceOnPoints, [:], program),
            ("Out", .groupOutput, [:], nil)
        ], links: ["Line.Curve > Points.Curve", "Points.Points > Copies.Points",
                   "Box.Geometry > Copies.Instance", "Copies.Geometry > Out.Geometry"]).graph()
    }

    func testPointFieldsAtTheGrowthFrontDoNotRequireValidPlacements() throws {
        let graph = curveCopies()
        let copies = try XCTUnwrap(graph.nodes.first { $0.kind == .instanceOnPoints })
        let points = try XCTUnwrap(graph.nodes.first { $0.kind == .curveToPoints })
        let input = MeshHandle.cube(size: .one)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func page(_ frame: Int, resume: GeometryFieldCheckpoint? = nil, disk: Bool = false) throws -> GeometrySpreadsheet {
            try .inspect(graph: graph, input: input, nodeID: copies.id, domain: .point, frame: frame, resume: resume,
                         simulationCache: disk ? SimulationCache(directory: folder) : nil)
        }
        let prior = try XCTUnwrap(page(31).checkpoint)
        let fresh = try page(32)
        let raw = try GeometrySpreadsheet.inspect(graph: graph, input: input, nodeID: points.id, domain: .point, frame: 32)
        XCTAssertEqual(fresh.total, 16)
        XCTAssertEqual(fresh.rows.map(\.id), raw.rows.map(\.id))
        let front = try XCTUnwrap(fresh.rows.first { row in
            guard let z = row.values["position"]?.vec3Value?.z else { return false }
            return abs(z - 1.6) < 1e-9
        })
        let scale = try XCTUnwrap(front.values["field.scale"]?.floatValue)
        XCTAssertGreaterThan(scale, 0)
        XCTAssertLessThan(scale, Transform.minScaleMagnitude)
        XCTAssertEqual(front.values["field.selection"], .bool(false))
        for other in [try page(32, resume: prior), try page(32, disk: true), try page(32, disk: true)] {
            XCTAssertEqual(other.rows, fresh.rows)
            XCTAssertEqual(other.checkpoint, fresh.checkpoint)
        }
        let final = try GeometrySpreadsheet.inspect(graph: graph, input: input, nodeID: copies.id, domain: .instance, frame: 32)
        XCTAssertEqual(final.total, 12)
    }

    func testSavedPositiveScaleRuleStillRequiresValidPlacements() throws {
        // Saved and hand-edited programs can still select every positive value.
        var program = GeometryFieldProgram.growingAlongCurve()
        program.nodes.append(.init("positive", .greaterThan, inputs: ["a": "grown", "b": "zero"]))
        program.outputs["selection"] = "positive"
        let data = try curveCopies(program).canonicalData()
        let graph = try JSONDecoder().decode(GeometryNodeGraph.self, from: data)
        let copies = try XCTUnwrap(graph.nodes.first { $0.kind == .instanceOnPoints })
        XCTAssertEqual(copies.fields, program)
        let input = MeshHandle.cube(size: .one)
        let points = try GeometrySpreadsheet.inspect(graph: graph, input: input, nodeID: copies.id, domain: .point, frame: 32)
        let tiny = try XCTUnwrap(points.rows.first { row in
            guard let scale = row.values["field.scale"]?.floatValue else { return false }
            return scale > 0 && scale < Transform.minScaleMagnitude
        })
        XCTAssertEqual(tiny.values["field.selection"], .bool(true))
        XCTAssertThrowsError(try GeometrySpreadsheet.inspect(graph: graph, input: input, nodeID: copies.id, domain: .instance, frame: 32)) {
            XCTAssertTrue($0.localizedDescription.contains("below minimum allowed"))
        }
    }

    func testCurveGrowthSelectsTheMinimumValidScaleInclusively() throws {
        // At frame one with unit fade the first point has smoothstep(speed).
        // This speed rounds to the exact threshold. Its two neighbors straddle it.
        let crossing = 0.0005774614337920399
        let minimum = Transform.minScaleMagnitude
        let input = MeshHandle.cube(size: .one)
        for speed in [crossing.nextDown, crossing, crossing.nextUp] {
            var program = GeometryFieldProgram.growingAlongCurve()
            try program.editSocket(id: "speed", value: .float(speed))
            try program.editSocket(id: "fade", value: .float(1))
            let graph = curveCopies(program)
            let copies = try XCTUnwrap(graph.nodes.first { $0.kind == .instanceOnPoints })
            let page = try GeometrySpreadsheet.inspect(graph: graph, input: input, nodeID: copies.id, domain: .point, frame: 1)
            let first = try XCTUnwrap(page.rows.first { $0.values["position"] == .vec3(.zero) })
            let scale = try XCTUnwrap(first.values["field.scale"]?.floatValue)
            if speed < crossing { XCTAssertLessThan(scale, minimum) }
            if speed == crossing { XCTAssertEqual(scale, minimum) }
            if speed > crossing { XCTAssertGreaterThan(scale, minimum) }
            XCTAssertEqual(first.values["field.selection"], .bool(speed >= crossing))
            let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: input, frame: 1).get()
            XCTAssertEqual(result.instanceSets.flatMap(\.placements).count, speed >= crossing ? 1 : 0)
        }
    }

    func testGrowAlongCurveKeepsPositionsScaleAndIdentityThroughTheFront() throws {
        let graph = curveCopies()
        let input = MeshHandle.cube(size: .one)
        func placements(_ frame: Int) throws -> [RenderPlacement] {
            try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: input, frame: frame).get().instanceSets.flatMap(\.placements)
        }
        let mature = try placements(48)
        XCTAssertEqual(mature.count, 16)
        for frame in 0...48 {
            let placed = try placements(frame)
            let expected = (0..<16).map { index -> Double in
                let age = Double(frame) / 40 - Double(index) / 15
                let t = min(1, max(0, age / 0.15))
                return t * t * (3 - 2 * t)
            }.filter { $0 >= Transform.minScaleMagnitude }
            XCTAssertEqual(placed.count, expected.count, "Frame \(frame)")
            XCTAssertEqual(placed.map(\.stableID), mature.prefix(expected.count).map(\.stableID))
            for (index, (item, scale)) in zip(placed, expected).enumerated() {
                let m = item.localMatrix
                XCTAssertEqual(m.columns.3.x, 0)
                XCTAssertEqual(m.columns.3.y, 0)
                XCTAssertEqual(Double(m.columns.3.z), 2 * Double(index) / 15, accuracy: 1e-6)
                XCTAssertEqual(Double(simd_length(m.columns.0)), scale, accuracy: 1e-6)
            }
        }
    }

    func testPointResumeSpendsOnlyTheRemainingSimulationSteps() throws {
        let graph = curveCopies()
        let copies = try XCTUnwrap(graph.nodes.first { $0.kind == .instanceOnPoints })
        let input = MeshHandle.cube(size: .one)
        func page(_ frame: Int, from checkpoint: GeometryFieldCheckpoint? = nil) throws -> GeometrySpreadsheet {
            try .inspect(graph: graph, input: input, nodeID: copies.id, domain: .point, frame: frame, resume: checkpoint)
        }
        let first = try XCTUnwrap(page(2048).checkpoint)
        let last = try XCTUnwrap(page(4096, from: first).checkpoint)
        let next = try page(4097, from: last)
        XCTAssertEqual(next.checkpoint?.frame, 4097)
        XCTAssertEqual(next.checkpoint, try page(4097, from: first).checkpoint)
        XCTAssertThrowsError(try page(4097)) { XCTAssertTrue($0.localizedDescription.contains("4096")) }
        XCTAssertThrowsError(try page(4095, from: last))
    }

    func testPointInspectionSkipsDownstreamAndPrototypeButValidatesItsInput() throws {
        var graph = curveCopies()
        let input = MeshHandle.cube(size: .one)
        let copies = try XCTUnwrap(graph.nodes.first { $0.kind == .instanceOnPoints })
        let out = try XCTUnwrap(graph.nodes.first { $0.kind == .groupOutput })
        func page(_ frame: Int, from checkpoint: GeometryFieldCheckpoint? = nil) throws -> GeometrySpreadsheet {
            try .inspect(graph: graph, input: input, nodeID: copies.id, domain: .point, frame: frame, resume: checkpoint)
        }
        let prior = try XCTUnwrap(page(50).checkpoint)
        let expected = try page(51)
        // Subdivide can't edit the shared result. The points are still readable.
        let bad = GeometryNode.fresh(.subdivide)
        graph.nodes.append(bad)
        graph.links.removeAll { $0.toNodeID == out.id }
        graph.links.append(.init(fromNodeID: copies.id, fromSocket: "Geometry", toNodeID: bad.id, toSocket: "Geometry"))
        graph.links.append(.init(fromNodeID: bad.id, fromSocket: "Geometry", toNodeID: out.id, toSocket: "Geometry"))
        try graph.validateForEvaluation()
        XCTAssertThrowsError(try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: input, frame: 51).get())
        XCTAssertEqual(try page(51, from: prior).rows, expected.rows)
        graph.links.removeAll { $0.toSocket == "Instance" }
        XCTAssertEqual(try page(51).rows, expected.rows)
        let prototype = GeometryNode.fresh(.curveToMesh)
        graph.nodes.append(prototype)
        graph.links.append(.init(fromNodeID: prototype.id, fromSocket: "Geometry", toNodeID: copies.id, toSocket: "Instance"))
        XCTAssertEqual(try page(51, from: prior).checkpoint, expected.checkpoint)
        let points = try XCTUnwrap(graph.nodes.firstIndex { $0.kind == .curveToPoints })
        graph.nodes[points].parameters["count"] = .int(15)
        XCTAssertThrowsError(try page(51, from: prior)) { XCTAssertTrue($0.localizedDescription.contains("checkpoint does not match")) }
        graph.links.removeAll { $0.toSocket == "Curve" }
        XCTAssertThrowsError(try page(51)) { XCTAssertTrue($0.localizedDescription.contains("Connect a curve to “Points”")) }
        graph.links.removeAll { $0.toSocket == "Points" }
        XCTAssertThrowsError(try page(51)) { XCTAssertTrue($0.localizedDescription.contains("connected point")) }
    }

    func testPointPagePreservesStatelessCurveFieldsAndStableIDs() throws {
        let field = GeometryFieldProgram(nodes: [.init("along", .curveParameter), .init("dir", .curveTangent)],
                                         outputs: ["parameter": "along", "tangent": "dir"])
        let graph = curveCopies(field)
        let copies = try XCTUnwrap(graph.nodes.first { $0.kind == .instanceOnPoints })
        let points = try XCTUnwrap(graph.nodes.first { $0.kind == .curveToPoints })
        let input = MeshHandle.cube(size: .one)
        let full = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: input).get()
        let page = try GeometrySpreadsheet.inspect(graph: graph, input: input, nodeID: copies.id, domain: .point)
        let reference = full.distributedPoints.sorted { $0.stableID < $1.stableID }
        XCTAssertEqual(page.rows.map(\.id), reference.map(\.stableID))
        for (row, point) in zip(page.rows, reference) {
            let curve = try XCTUnwrap(point.curve)
            XCTAssertEqual(row.values["field.parameter"], .float(curve.parameter))
            XCTAssertEqual(row.values["field.tangent"], .vec3(curve.tangent))
        }
        let id = try XCTUnwrap(page.rows.last?.id)
        let one = try GeometrySpreadsheet.inspect(graph: graph, input: input, nodeID: copies.id, domain: .point, stableID: id)
        XCTAssertEqual(one.rows, Array(page.rows.suffix(1)))
        let plain = try graph.replacingFields(of: copies.id, with: nil)
        let source = try GeometrySpreadsheet.inspect(graph: plain, input: input, nodeID: points.id, domain: .point)
        let raw = try GeometrySpreadsheet.inspect(graph: plain, input: input, nodeID: copies.id, domain: .point)
        XCTAssertEqual(raw.rows, source.rows)
        XCTAssertNil(raw.checkpoint)
        let checkpoint = try XCTUnwrap(page.checkpoint)
        XCTAssertThrowsError(try GeometrySpreadsheet.inspect(graph: plain, input: input, nodeID: copies.id, domain: .point,
                                                              resume: checkpoint)) { XCTAssertTrue($0.localizedDescription.contains("field domain")) }
    }
}
