import Foundation
import PolyCore
import PolyStorage
import XCTest

final class CompositeGraphStorageTests: XCTestCase {
    func testPackageAndRecoveryRestoreGraphAndLegacyGrade() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let package = folder.appendingPathComponent("Shot.macpoly")
        let canvas = CompositeCanvas(width: 120, height: 72)
        var doc = DocumentSnapshot.makeDefault()
        doc.compositeGraph = .legacy(.studioDefault, canvas: canvas)
        let output = try PackageWriter().write(snapshot: doc, to: package)
        XCTAssertEqual(output.manifest.minimumReaderVersion, "1.9.0")
        XCTAssertTrue(output.manifest.requiredFeatures.contains("composite-graph.v1"))
        let first = try PackageReader().read(at: package).snapshot
        XCTAssertEqual(first.compositeGraph, doc.compositeGraph)
        XCTAssertFalse(first.isReadOnly)
        XCTAssertEqual(first.semanticHash(), doc.semanticHash())
        doc.compositeGraph = .shot(canvas: canvas)
        let mgr = RecoveryManager(baseDirectory: folder.appendingPathComponent("Recovery"))
        _ = try await mgr.writeCheckpoint(for: doc, isUntitled: true)
        let candidates = try await mgr.discoverRecoverableDocuments()
        let restored = try await mgr.openRecoveredCopy(from: XCTUnwrap(candidates.first)).snapshot
        XCTAssertEqual(restored.compositeGraph, doc.compositeGraph)
        doc.compositeGraph?.formatVersion = 100
        XCTAssertThrowsError(try PackageWriter().write(snapshot: doc, to: package))
        XCTAssertEqual(try PackageReader().read(at: package).snapshot.compositeGraph, first.compositeGraph)
    }
}

extension CompositeGraphStorageTests {
    func testDenoiseReaderIncludesIsolatedGuideReadersAndGroupMembers() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let canvas = CompositeCanvas(width: 64, height: 64)
        let plain = CompositeNode(.solid(.one))
        var graphs: [CompositeGraph] = [.denoising(canvas: canvas), .denoising(canvas: canvas, guidance: .both)]
        for socket in [CompositeSocket.normal, .albedo] {
            let isolated = CompositeNode(.input(.init("Render", pass: socket.rawValue, socket: socket)))
            graphs.append(.init(canvas: canvas, nodes: [plain, isolated], links: [],
                                outputs: [.init("Beauty", node: plain.id)]))
        }
        let group = CompositeNode(.group(name: "Filter", operations: [
            .denoise(radius: 1, strength: 0.5, guidance: .image)
        ]))
        graphs.append(.init(canvas: canvas, nodes: [plain, group], links: [plain.link(to: group)],
                            outputs: [.init("Beauty", node: group.id)]))
        for (index, graph) in graphs.enumerated() {
            let package = folder.appendingPathComponent("Graph-\(index).macpoly")
            var doc = DocumentSnapshot.makeDefault()
            doc.compositeGraph = graph
            let manifest = try PackageWriter().write(snapshot: doc, to: package).manifest
            XCTAssertEqual(manifest.minimumReaderVersion, "1.12.0")
            XCTAssertTrue(manifest.requiredFeatures.contains("composite-denoise.v1"))
            XCTAssertTrue(manifest.requiredFeatures.contains("composite-graph.v1"))
            let loaded = try PackageReader().read(at: package).snapshot
            XCTAssertEqual(loaded.compositeGraph, graph)
            XCTAssertEqual(loaded.semanticHash(), doc.semanticHash())
            XCTAssertFalse(loaded.isReadOnly)
        }
    }
}

extension CompositeGraphStorageTests {
    func testCompositeToolsOnlyRequestTheirOwnFeatures() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let canvas = CompositeCanvas(width: 120, height: 72)
        let source = CompositeNode(.input(.init("Render")))
        for name in ["blur", "gaussianBlur", "filter", "liftGammaGain", "offsetPowerSlope"] {
            var op = try XCTUnwrap(CompositeOperation.named(name, canvas: canvas))
            if name == "gaussianBlur" { try op.set("radiusY", .float(2.75)) }
            if name == "liftGammaGain" { try op.set("gamma", .vec3([1.1, 1, 0.9])) }
            if name == "offsetPowerSlope" { try op.set("offset", .vec3([-0.02, 0.05, 0])) }
            if name == "filter" { try op.set("type", .string("shadow")) }
            let node = CompositeNode(op)
            var doc = DocumentSnapshot.makeDefault()
            doc.compositeGraph = CompositeGraph(canvas: canvas, nodes: [source, node], links: [source.link(to: node)],
                                                outputs: [.init("Beauty", node: node.id)])
            let file = folder.appendingPathComponent(name + ".macpoly")
            let manifest = try PackageWriter().write(snapshot: doc, to: file).manifest
            XCTAssertEqual(manifest.requiredFeatures.contains("gaussian-blur.v1"), name == "gaussianBlur")
            XCTAssertEqual(manifest.requiredFeatures.contains("color-grading.v1"), name == "liftGammaGain" || name == "offsetPowerSlope")
            XCTAssertEqual(manifest.requiredFeatures.contains("composite-filter.v1"), name == "filter")
            let loaded = try PackageReader().read(at: file).snapshot
            XCTAssertEqual(loaded.compositeGraph, doc.compositeGraph)
            XCTAssertFalse(loaded.isReadOnly)
        }
    }

    func testCanvasFeatureIsAskedForOnlyWhereItIsUsed() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let canvas = CompositeCanvas(width: 960, height: 540), old = CompositeGraph.denoising(canvas: canvas)
        var active = old, open = old, muted = old
        active.isActive = false
        open.links.removeAll()
        muted.muted = [old.outputs[0].node]
        var graphs = [(old, false), (active, true), (open, true), (muted, true)]
        graphs += try CompositeLook.allCases.map { (try $0.graph(canvas: canvas, options: .init(objects: [ObjectID()])), true) }
        for (index, (graph, isNew)) in graphs.enumerated() {
            let package = folder.appendingPathComponent("\(index).macpoly")
            var doc = DocumentSnapshot.makeDefault()
            doc.compositeGraph = graph
            let manifest = try PackageWriter().write(snapshot: doc, to: package).manifest
            XCTAssertEqual(manifest.requiredFeatures.contains("composite-canvas.v1"), isNew, "\(index)")
            XCTAssertEqual(manifest.minimumReaderVersion, isNew ? "1.17.0" : "1.12.0")
            let loaded = try PackageReader().read(at: package).snapshot
            XCTAssertEqual(loaded.compositeGraph, graph)
            XCTAssertEqual(loaded.semanticHash(), doc.semanticHash())
            XCTAssertFalse(loaded.isReadOnly)
        }
        var bad = active
        bad.muted = [NodeID()]
        var doc = DocumentSnapshot.makeDefault()
        doc.compositeGraph = bad
        XCTAssertThrowsError(try PackageWriter().write(snapshot: doc, to: folder.appendingPathComponent("Bad.macpoly")))
    }
}

extension CompositeGraphStorageTests {
    /// Another value of the same kind that the setting accepts.
    private func other(_ setting: CompositeSetting) -> [NodeValue] {
        func number(_ x: Double) -> [Double] {
            guard let range = setting.range else { return [x + 0.25, x - 0.25] }
            return [range.lowerBound + (range.upperBound - range.lowerBound) * 0.37, min(range.upperBound, x + 1), max(range.lowerBound, x - 1)].filter { $0 != x }
        }
        return switch setting.standard {
        case .float(let x): number(x).map { .float($0) }
        case .int(let n): number(Double(n)).map { $0.rounded() }.filter { $0 != Double(n) }.map { .int(Int($0)) }
        case .bool(let on): [.bool(!on)]
        case .vec3(let v): number(v.x).map { .vec3([$0, v.y, v.z]) }
        case .color(let c): number(c.x).map { .color([$0, c.y, c.z, 0.5]) }
        case .string(let text): setting.choices.isEmpty ? [.string(text + " B")] : setting.choices.map { .string($0.value) }.filter { $0 != .string(text) }
        }
    }

    /// Whatever a card can hold comes back from a file, and an agent hears that it changed.
    func testEveryCompositingSettingSurvivesSavingAndIsReported() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var doc = DocumentSnapshot.makeDefault()
        let canvas = CompositeCanvas(width: 960, height: 540), camera = try XCTUnwrap(doc.objects.values.first { $0.kind.cameraData != nil }).id
        let object = try XCTUnwrap(doc.objects.values.first { $0.kind.meshData != nil }).id, material = MaterialResource(name: "Paint")
        doc.materials[material.id] = material
        var kinds = CompositeOperation.menu(canvas: canvas)
        kinds += ["numberMask", "namedMask", "grade", "simpleKey", "despill", "simpleGlare", "simpleDefocus", "track", "simpleDistortion", "removeOpacity", "applyOpacity",
                  "gradeWithoutOpacity", "toDisplay", "classicGrade", "fromDisplay", "toColor"].compactMap { CompositeOperation.named($0, canvas: canvas) }
        var graph = CompositeGraph.starter(canvas: canvas)
        for kind in kinds {
            var operation = kind
            // The source of an input has to exist, so sources get values of their own below.
            for setting in kind.info.settings where setting.control == .plain && !(kind.typeName == "input" && ["source", "pass", "layer", "socket"].contains(setting.key)) {
                let old = operation.value(setting.key)
                for value in other(setting) where operation.value(setting.key) == old { try? operation.set(setting.key, value) }
                XCTAssertNotEqual(operation.value(setting.key), old, "\(kind.typeName).\(setting.key) never changed")
            }
            if case .effect(var effect) = operation {
                switch effect.kind {
                case .colorRamp: effect.stops = [.init(0.1, [0.2, 0.3, 0.4, 0.5]), .init(0.7, [4, 3, 2, 1]), .init(0.9, [0, 1, 0, 1])]
                case .curves: for (i, channel) in CompositeEffect.Channel.allCases.enumerated() { effect[curve: channel] = [[0, 0.1], [0.4, 0.2 + Double(i) / 10], [1, 0.9]] }
                case .objectMask: effect.targets = [object.rawValue]
                case .materialMask: effect.targets = [material.id.rawValue]
                default: break
                }
                operation = .effect(effect)
            }
            let id = try graph.add(operation, name: "My \(kind.typeName)", at: [Double(graph.nodes.count) * 40.5, -12.25])
            if graph.nodes.count.isMultiple(of: 3) { try graph.setMuted(true, [id]) }
        }
        let glare = try XCTUnwrap(graph.nodes.first { $0.operation.typeName == "glare" }).id, mask = try XCTUnwrap(graph.nodes.first { $0.operation.typeName == "objectMask" }).id
        try graph.connect(graph.nodes[0].id, to: glare, port: "Image")
        try graph.connect(mask, to: glare, port: "Mask")
        graph.outputs[0].node = glare
        let pass = try XCTUnwrap(graph.nodes.first { $0.name == "My input" }).id
        try graph.read(try XCTUnwrap(CompositeRenderPass.all(custom: []).first { $0.pass == "Normal" }), on: pass)
        try graph.use(.render(scene: doc.sceneLayout?.activeSceneID, layer: nil, camera: camera), named: "Side", on: mask)
        graph.isActive = true
        doc.compositeGraph = graph

        let package = folder.appendingPathComponent("All.macpoly")
        _ = try PackageWriter().write(snapshot: doc, to: package)
        let loaded = try PackageReader().read(at: package).snapshot
        let read = try XCTUnwrap(loaded.compositeGraph)
        for node in graph.nodes { XCTAssertEqual(read.nodes.first { $0.id == node.id }, node, node.name) }
        XCTAssertEqual(read.links, graph.links)
        XCTAssertEqual(read.outputs, graph.outputs)
        XCTAssertEqual(read.layout, graph.layout)
        XCTAssertEqual(read.muted, graph.muted)
        XCTAssertEqual(read.sources, graph.sources)
        XCTAssertEqual(read.isActive, true)
        XCTAssertEqual(read, graph)
        XCTAssertEqual(loaded.semanticHash(), doc.semanticHash())
        XCTAssertFalse(loaded.isReadOnly)

        // Each part counts for the hash and for what an agent is told.
        let changes: [(String, (inout CompositeGraph) -> Void)] = [
            ("switch", { $0.isActive = false }), ("place", { $0.layout?[glare] = [1, 2] }), ("mute", { $0.muted?.formSymmetricDifference([glare]) }),
            ("source", { $0.sources?["Render"] = .render(scene: nil, layer: nil, camera: camera) }), ("name", { $0.nodes[1].name = "Else" }), ("wire", { $0.links.removeLast() })]
        for (name, change) in changes {
            var next = doc
            change(&next.compositeGraph!)
            XCTAssertNotEqual(next.semanticHash(), doc.semanticHash(), name)
            let report = SceneChanges(from: doc, to: next)
            XCTAssertEqual(report.lines, ["Changed the compositing"], name)
            XCTAssertFalse(report.touched.isEmpty, name)
        }
        var without = doc
        without.compositeGraph = nil
        XCTAssertEqual(SceneChanges(from: doc, to: without).lines, ["Removed the compositing"])
    }
}

extension CompositeGraphStorageTests {
    /// Projects without compositing do not know that it exists.
    func testAProjectWithoutCompositingStaysAsItWas() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var doc = DocumentSnapshot.makeDefault()
        let plain = folder.appendingPathComponent("Plain.macpoly"), hash = doc.semanticHash()
        let manifest = try PackageWriter().write(snapshot: doc, to: plain).manifest
        XCTAssertFalse(manifest.requiredFeatures.contains { $0.hasPrefix("composite") })
        for file in try FileManager.default.subpathsOfDirectory(atPath: plain.path) where file.hasSuffix(".json") {
            let text = try String(contentsOf: plain.appendingPathComponent(file), encoding: .utf8)
            XCTAssertFalse(text.lowercased().contains("composite"), file)
        }
        // A graph that was there for a while leaves nothing behind.
        doc.compositeGraph = try CompositeLook.cinema.graph(canvas: .init(width: 64, height: 64), options: .init())
        let used = try PackageWriter().write(snapshot: doc, to: folder.appendingPathComponent("Used.macpoly")).manifest
        XCTAssertEqual(used.minimumReaderVersion, "1.17.0")
        XCTAssertEqual(Set(used.requiredFeatures).subtracting(manifest.requiredFeatures), ["composite-graph.v1", "composite-canvas.v1"])
        doc.compositeGraph = nil
        XCTAssertEqual(doc.semanticHash(), hash)
        let again = try PackageWriter().write(snapshot: doc, to: folder.appendingPathComponent("Again.macpoly")).manifest
        XCTAssertEqual(again.requiredFeatures, manifest.requiredFeatures)
        XCTAssertEqual(again.minimumReaderVersion, manifest.minimumReaderVersion)
        for name in ["scene.json", "render.json"] {
            XCTAssertEqual(again.inventory.first { $0.path == name }?.sha256, manifest.inventory.first { $0.path == name }?.sha256, name)
        }
    }
}
