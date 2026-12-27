import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyExchange

/// Every file either holds what the nodes made, with its materials, or says that it cannot.
final class GeometrySceneExportTests: XCTestCase {
    func testNestedFieldGLBExportOnWorker() async throws {
        // Reverse each dependency chain to exercise the full supported group depth.
        let groups = (0..<12).map { i -> GeometryFieldGroup in
            var nodes: [GeometryFieldNode] = [
                i == 11 ? .init("n0", .add, inputs: ["a": "v", "b": "v"])
                        : .init("n0", .group, inputs: ["v": "v"], key: "g\(i + 1)")
            ]
            for j in 1...6 {
                nodes.append(.init("n\(j)", .absolute, inputs: ["value": "n\(j - 1)"]))
            }
            return .init(id: "g\(i)", name: "Nested", sockets: [.init(id: "v", name: "v", value: .float(0))],
                         nodes: nodes.reversed() + [.init("v", .input, key: "v")], output: "n6")
        }
        let program = GeometryFieldProgram(nodes: [
            .init("move", .combine, inputs: ["x": "g", "y": "one", "z": "one"]),
            .init("g", .group, inputs: ["v": "one"], key: "g0"),
            .init("one", .constant, value: .float(1))
        ], groups: groups, outputs: ["translation": "move"])
        var graph = GeometryStarter.radial.graph()
        let spiral = try XCTUnwrap(graph.nodes.first { $0.name == "Spiral" })
        graph = try graph.replacingFields(of: spiral.id, with: program)
        let doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube()
        let host = SceneObject(name: "Host", collectionID: doc.rootCollectionID,
                               kind: .mesh(.init(meshID: mesh.meshID, geometryGraph: graph)))
        let scene = try DocumentReducer.apply(command: .addObject(object: host, mesh: mesh),
                                              to: doc, selection: .init()).get().snapshot
        let data = try await Task.detached {
            try GLBExporter.exportGLB(snapshot: scene, options: .init(approvedLosses: Set(ExchangeLossCode.allCases))).data
        }.value
        let reopened = try importGLB(data: data).snapshot
        XCTAssertEqual(reopened.objects.values.filter { $0.kind.meshData != nil }.count, 16)
    }

    private func scene(shared: Bool = false, moving: Bool = false, keyed: Bool = false) throws -> (DocumentSnapshot, host: ObjectID, source: ObjectID, red: MaterialID) {
        var doc = DocumentSnapshot.makeEmpty()
        let red = MaterialResource(name: "Red Paint")
        let cube = MeshHandle.cube(size: .one), wide = MeshHandle.cube(size: [4, 1, 1])
        let host = SceneObject(name: "Host", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: cube.meshID)))
        let source = SceneObject(name: "Source", collectionID: doc.rootCollectionID, transform: Transform(translation: [0, 3, 0]), renderVisible: false,
                                 kind: .mesh(.init(meshID: wide.meshID, materialSlots: [red.id])))
        var info = GeometryNode.fresh(.objectInfo)
        info.parameters["object"] = .string(source.id.uuidString)
        info.parameters["asInstance"] = .bool(shared)
        let out = GeometryNode(name: "Out", kind: .groupOutput)
        var graph = GeometryNodeGraph(nodes: [info, out], links: [NodeLink(fromNodeID: info.id, fromSocket: "Geometry", toNodeID: out.id, toSocket: "Geometry")], formatVersion: 2)
        if keyed {
            let move = GeometryNode.fresh(.setPosition)
            graph.nodes.append(move)
            graph.links = [NodeLink(fromNodeID: info.id, fromSocket: "Geometry", toNodeID: move.id, toSocket: "Geometry"),
                           NodeLink(fromNodeID: move.id, fromSocket: "Geometry", toNodeID: out.id, toSocket: "Geometry")]
            try graph.expose(.init(move.id, key: "offset"), name: "Offset")
        }
        doc = try DocumentReducer.apply(command: .batch(commands: [
            .createMaterial(material: red), .addObject(object: host, mesh: cube), .addObject(object: source, mesh: wide),
            .setGeometryGraph(objectID: host.id, graph: graph)], label: "Set up"), to: doc, selection: .init()).get().snapshot
        if moving || keyed {
            let clip = AnimationClip(name: "Move", endFrame: 24)
            let end = clip.tick(atFrame: 24)
            let move = keyed ? DocumentCommand.setPropertyAnimation(.init(curves: [
                .init(clipID: clip.id, target: .init(host.id.rawValue, .geometryInput, element: graph.id.rawValue, key: "offset/x"),
                      keys: [.init(tick: 0, value: .scalar(0), interpolation: .linear), .init(tick: end, value: .scalar(2), interpolation: .linear)])]))
                : .batch(commands: [0, 1].map { i in
                    .insertKeyframe(clipID: clip.id, target: .objectTranslation(source.id),
                                    keyframe: .init(tick: i == 0 ? 0 : end, value: .vec3([Double(i) * 2, 3, 0]), interpolation: .linear))
                }, label: "Move")
            doc = try DocumentReducer.apply(command: .batch(commands: [.createClip(clip: clip), move], label: "Animate"), to: doc, selection: .init()).get().snapshot
            doc.renderSettings.activeClipID = clip.id
        }
        return (doc, host.id, source.id, red.id)
    }

    func testFilesHoldTheSourceShapeAndItsMaterial() throws {
        for shared in [false, true] {
            let made = try scene(shared: shared)
            let data = try exportGLB(snapshot: made.0, options: .init(selectedObjectIDs: [made.host], approvedLosses: Set(ExchangeLossCode.allCases))).data
            let glb = try importGLB(data: data).snapshot
            XCTAssertTrue(glb.meshes.values.contains { abs($0.bounds.max.x - 2) < 1e-5 }, "shared \(shared)")
            XCTAssertEqual(glb.materials.values.filter { $0.name == "Red Paint" }.count, 1, "shared \(shared)")
            XCTAssertTrue(glb.objects.values.contains { object in
                object.kind.meshData?.materialSlots.contains { $0.flatMap { glb.materials[$0]?.name } == "Red Paint" } == true
            }, "shared \(shared)")

            let usd = try USDExporter.exportUSDA(snapshot: made.0, options: .init(selectedObjectIDs: [made.host])).usdaString
            XCTAssertTrue(usd.contains("Red_Paint"), "shared \(shared)")
            XCTAssertTrue(usd.contains("material:binding"), "shared \(shared)")

            let fbx = FBXExporter(made.0, options: .init(selection: [made.host], convention: .unreal))
            XCTAssertFalse(fbx.report.isBlocked, "\(fbx.report.errors)")
            XCTAssertFalse(fbx.scene.geometries.isEmpty)
        }
    }

    func testAMovingSourceOrKeyedInputIsNamedAndASinglePoseIsAccepted() throws {
        for keyed in [false, true] {
            let made = try scene(moving: !keyed, keyed: keyed)
            for report in [preflightGLBExport(snapshot: made.0), USDExporter.preflightUSDExport(snapshot: made.0), FBXExporter(made.0, options: .init(convention: .unreal)).report] {
                if keyed {
                    // Keys on nodes follow the rule for every other keyed property. The file holds a still shape, and says so.
                    XCTAssertTrue(report.losses.contains { $0.message.localizedCaseInsensitiveContains("propert") }, "\(report.losses)")
                } else {
                    XCTAssertTrue(report.isBlocked)
                    XCTAssertTrue(report.errors.contains { $0.message.contains("geometry nodes that follow a moving object on 'Host'") }, "\(report.errors)")
                }
            }
            let posed = try exportGLB(snapshot: made.0, options: .init(selectedObjectIDs: [made.host], currentPoseFrame: 12,
                                                                       approvedLosses: Set(ExchangeLossCode.allCases))).data
            XCTAssertTrue(try importGLB(data: posed).snapshot.meshes.values.contains { abs($0.bounds.max.x - 3) < 1e-4 }, "keyed \(keyed)")
        }
    }

    func testACollectionExportNamesWhatTheNodesRead() throws {
        let made = try scene()
        let id = made.0.rootCollectionID.uuidString
        let plan = try CollectionExportPlan(snapshot: made.0, recipe: .init(jobs: [.init(collection: id, stem: "Kit", format: .glb)]))
        XCTAssertEqual(plan.report.entries.first?.members, [made.host])
        XCTAssertEqual(plan.report.entries.first?.externalDependencies, [made.source])
        XCTAssertTrue(BlendSave.preflight(snapshot: made.0).isBlocked)
    }
}
