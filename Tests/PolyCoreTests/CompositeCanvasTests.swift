@testable import PolyCore
import PolyAutomation
import XCTest

final class CompositeCanvasTests: XCTestCase {
    private let canvas = CompositeCanvas(width: 960, height: 540)

    private func effect(_ kind: CompositeEffectKind, _ values: [String: NodeValue] = [:]) -> CompositeOperation { .effect(.init(kind, values)) }

    /// The source keeps naming the camera, so its card can say what is missing, and undo brings everything back. A render says to choose another one.
    func testDeletingACameraKeepsTheSourceThatReadsIt() throws {
        var scene = DocumentSnapshot.makeEmpty(name: "Shot")
        let camera = SceneObject(name: "Side", collectionID: scene.rootCollectionID, kind: .camera(.init()))
        var graph = CompositeGraph.starter(canvas: .init(width: 64, height: 48))
        graph.sources = ["Render": .render(scene: nil, layer: nil, camera: camera.id)]
        for command in [DocumentCommand.addObject(object: camera, mesh: nil), .setCompositeGraph(graph), .deleteObjects(objectIDs: [camera.id], keepChildren: false)] {
            scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        }
        XCTAssertNil(scene.objects[camera.id])
        XCTAssertEqual(scene.compositeGraph?.sources, graph.sources)
        XCTAssertNoThrow(try scene.compositeGraph?.validateStructure())
    }

    func testOlderGraphsKeepTheirBytes() throws {
        struct Before: Encodable {
            let formatVersion: Int, canvas: CompositeCanvas, nodes: [CompositeNode], links: [NodeLink], outputs: [CompositeOutput]
        }
        for graph in [CompositeGraph.shot(canvas: canvas), .denoising(canvas: canvas, guidance: .both), .legacy(.studioDefault, canvas: canvas)] {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let old = try encoder.encode(Before(formatVersion: 1, canvas: graph.canvas, nodes: graph.nodes, links: graph.links, outputs: graph.outputs))
            XCTAssertEqual(try graph.encoded(), old)
            XCTAssertFalse(graph.usesCanvasFeatures)
            XCTAssertFalse(graph.needsResolving)
        }
    }

    func testNewFieldsSurviveAndEncodeTheSameWayEveryTime() throws {
        var graph = try CompositeLook.cinema.graph(canvas: canvas)
        graph.isActive = true
        try graph.setMuted(true, Set(graph.nodes.dropFirst().map(\.id)))
        graph.sources?["Sky"] = .picture(ImageID())
        graph.sources?["Other"] = .render(scene: SceneID(), layer: ViewLayerID(), camera: ObjectID())
        let data = try graph.encoded(), again = try JSONDecoder().decode(CompositeGraph.self, from: data)
        XCTAssertEqual(again, graph)
        for _ in 0..<20 { XCTAssertEqual(try JSONDecoder().decode(CompositeGraph.self, from: data).encoded(), data) }
        XCTAssertTrue(graph.usesCanvasFeatures)
    }

    func testEveryOperationIsDescribedAndTakesItsOwnValues() throws {
        let types: [CompositeOperation] = CompositeOperation.menu(canvas: canvas) + ["numberMask", "namedMask", "grade", "simpleKey", "despill", "simpleGlare", "simpleDefocus", "track",
            "simpleDistortion", "removeOpacity", "applyOpacity", "gradeWithoutOpacity", "toDisplay", "classicGrade", "fromDisplay", "toColor"].map { CompositeOperation.named($0, canvas: canvas)! }
            + [.group(name: "Both", operations: [.exposure(stops: 1), .blur(radius: 3, edge: .transparent)])]
        XCTAssertEqual(Set(types.map(\.typeName)).count, types.count)
        XCTAssertTrue(CompositeEffectKind.allCases.allSatisfy { kind in types.contains { $0.typeName == kind.rawValue } })
        for operation in types {
            let info = operation.info
            XCTAssertFalse(info.title.isEmpty || info.help.isEmpty)
            XCTAssertEqual(info.ports.map(\.name), operation.ports.map(\.name))
            XCTAssertEqual(info.output, operation.socket)
            XCTAssertEqual(Set(info.settings.map(\.key)).count, info.settings.count, info.title)
            for setting in info.settings where setting.control == .plain || setting.control == .source {
                var copy = operation
                XCTAssertNoThrow(try copy.set(setting.key, operation.value(setting.key)), "\(info.title) \(setting.key)")
                XCTAssertEqual(copy.value(setting.key), operation.value(setting.key), "\(info.title) \(setting.key)")
                if case .effect = operation {} else { XCTAssertEqual(copy, operation, "\(info.title) \(setting.key)") }
                XCTAssertThrowsError(try copy.set(setting.key, .float(.nan)))
                if let range = setting.range, case .float = setting.standard {
                    XCTAssertThrowsError(try copy.set(setting.key, .float(range.upperBound * 2 + 1)))
                    // The middle avoids values that older operations exclude, such as a scale of zero.
                    let value = NodeValue.float((range.upperBound - range.lowerBound) * 0.25 + range.lowerBound)
                    try copy.set(setting.key, value)
                    XCTAssertEqual(copy.value(setting.key).floatValue!, value.floatValue!, accuracy: 1e-3 * max(1, abs(value.floatValue!)), "\(info.title) \(setting.key)")
                }
                XCTAssertEqual(setting.standard, setting.converted(setting.standard))
            }
            var copy = operation
            XCTAssertThrowsError(try copy.set("nothing", .float(1)))
        }
    }

    func testRampsCurvesAndChoicesRoundTripAndRefuseNonsense() throws {
        var ramp = CompositeEffect(.colorRamp)
        XCTAssertEqual(ramp.stops.map(\.position), [0, 1])
        ramp.stops = [.init(0.8, [1, 0, 0, 1]), .init(0.2, [0, 0, 1, 0.5])]
        XCTAssertEqual(ramp.stops.map(\.position), [0.2, 0.8])
        XCTAssertNoThrow(try ramp.validate(stored: true))
        for (key, value) in [("stop1", NodeValue?.none), ("at0", .float(2)), ("stop40", .color(.one)), ("stopCount", .int(99)), ("stop01", .color(.one)), ("stop0", .color([-1, 0, 0, 1]))] {
            var bad = ramp
            bad.values[key] = value
            XCTAssertThrowsError(try bad.validate(stored: true), key)
        }
        ramp.stops = []
        XCTAssertNoThrow(try ramp.validate(stored: true))
        XCTAssertEqual(ramp.stops.count, 2)
        var curves = CompositeEffect(.curves)
        curves[curve: .red] = [[0, 0.1], [0.5, 0.7], [1, 0.9]]
        XCTAssertEqual(curves[curve: .red].count, 3)
        XCTAssertEqual(curves[curve: .blue], [[0, 0], [1, 1]])
        XCTAssertEqual(curves.curveValue(0.5, .red), 0.7, accuracy: 1e-12)
        XCTAssertNoThrow(try curves.validate(stored: true))
        curves.values["red1"] = .vec3([0.5, 3, 0])
        XCTAssertThrowsError(try curves.validate(stored: true))
        var mask = CompositeEffect(.objectMask)
        let ids = [UUID(), UUID()]
        mask.targets = ids + ids
        XCTAssertEqual(mask.targets, ids)
        mask.values["id0"] = .string("Cube")
        XCTAssertThrowsError(try mask.validate(stored: true))
    }

    func testOpenInputsPassThePictureThrough() throws {
        let render = CompositeNode(.input(.init("Render"))), tint = CompositeNode(effect(.hueSaturation, ["saturation": .float(0)]))
        let blend = CompositeNode(effect(.blend)), key = CompositeNode(effect(.combineMasks)), far = CompositeNode(effect(.depthMask))
        let output = [CompositeOutput("Image", node: blend.id)]
        let graph = CompositeGraph(canvas: canvas, nodes: [render, tint, blend, key, far],
                                   links: [render.link(to: tint), tint.link(to: blend), far.link(to: key, port: "A"), key.link(to: blend, port: "Mask")], outputs: output)
        XCTAssertThrowsError(try graph.validate(), "The strict check still asks for every input.")
        XCTAssertNoThrow(try graph.validateStructure())
        XCTAssertTrue(graph.usesCanvasFeatures)
        let ready = try graph.resolution(for: canvas)
        XCTAssertEqual(ready.graph.outputs[0].node, tint.id)
        XCTAssertEqual(ready.graph.nodes.map(\.id), [render.id, tint.id])
        XCTAssertEqual(ready.graph.nodes[1].operation.ports.map(\.name), ["Image"], "A missing mask means everywhere.")
        XCTAssertEqual(ready.requirements.map(\.passes), [["Combined"]])
        XCTAssertFalse(ready.graph.needsResolving)
        XCTAssertNoThrow(try ready.graph.validate())

        let alone = CompositeGraph(canvas: canvas, nodes: [tint], links: [], outputs: [.init("Image", node: tint.id)])
        let empty = try alone.resolved(for: canvas)
        XCTAssertEqual(empty.nodes.map(\.operation), [.solid(.zero)])
    }

    func testOlderOperationsAcceptOpenInputsToo() throws {
        let a = CompositeNode(.input(.init("Render"))), b = CompositeNode(.input(.init("Other")))
        func left(_ operation: CompositeOperation, _ links: [(CompositeNode, String)]) throws -> CompositeOperation? {
            let node = CompositeNode(operation)
            let graph = CompositeGraph(canvas: canvas, nodes: [a, b, node], links: links.map { $0.0.link(to: node, port: $0.1) }, outputs: [.init("Image", node: node.id)])
            let ready = try graph.resolved(for: canvas)
            return ready.nodes.first { $0.id == ready.outputs[0].node }?.operation
        }
        XCTAssertEqual(try left(.over, [(a, "Front")]), a.operation)
        XCTAssertEqual(try left(.over, [(b, "Back")]), b.operation)
        XCTAssertEqual(try left(.mix(factor: 0.2), [(b, "B")]), b.operation)
        XCTAssertEqual(try left(.mask, [(a, "Image")]), a.operation)
        XCTAssertEqual(try left(.depthCombine, [(a, "A"), (b, "B")]), .over)
        XCTAssertEqual(try left(.defocus(focus: 1, aperture: 1, radius: 4), [(a, "Image")]), a.operation)
        XCTAssertEqual(try left(.denoise(radius: 2, strength: 1, guidance: .both), [(a, "Image")]), .denoise(radius: 2, strength: 1, guidance: .image))
        XCTAssertEqual(try left(.exposure(stops: 1), []), .solid(.zero))
    }

    func testMutingAndConversion() throws {
        let render = CompositeNode(.input(.init("Render"))), bright = CompositeNode(effect(.brightnessContrast, ["brightness": .float(1)]))
        let mask = CompositeNode(effect(.refineMask)), depth = CompositeNode(.input(.init("Render", pass: "Depth", socket: .depth)))
        var graph = CompositeGraph(canvas: canvas, nodes: [render, bright, mask, depth],
                                   links: [render.link(to: bright), render.link(to: mask, port: "Mask"), mask.link(to: bright, port: "Mask")],
                                   outputs: [.init("Image", node: bright.id), .init("Mask", node: mask.id), .init("Distance", node: depth.id)])
        let ready = try graph.resolution(for: canvas)
        XCTAssertEqual(ready.requirements.map(\.passes), [["Combined", "Depth"]])
        XCTAssertTrue(ready.graph.outputs.allSatisfy { end in ready.graph.nodes.first { $0.id == end.node }?.operation.socket == .color })
        XCTAssertEqual(try graph.resolved(for: canvas).nodes, ready.graph.nodes, "Cached results rely on stable identities.")

        try graph.setMuted(true, [bright.id])
        XCTAssertEqual(try graph.resolution(for: canvas).results[bright.id], render.id)
        XCTAssertEqual(try graph.resolution(for: canvas, showing: bright.id).graph.nodes.map(\.id), [render.id], "What only the muted card read is left out.")
        try graph.setMuted(false, [bright.id])
        XCTAssertNil(graph.muted)
        graph.muted = [NodeID()]
        XCTAssertThrowsError(try graph.validateStructure())
    }

    func testMasksByIdentityBecomeRequirements() throws {
        let object = ObjectID(), look = try CompositeLook.objectInColor.graph(canvas: canvas, options: .init(objects: [object]))
        let ready = try look.resolution(for: canvas)
        XCTAssertEqual(ready.requirements.count, 1)
        XCTAssertEqual(ready.requirements[0].binding, .shot)
        XCTAssertEqual(ready.requirements[0].passes, ["Combined"])
        let mask = try XCTUnwrap(ready.requirements[0].masks.first)
        XCTAssertEqual(mask.objects, [object])
        XCTAssertTrue(ready.graph.inputs.contains { $0.pass == mask.pass && $0.socket == .mask })
        XCTAssertTrue(try CompositeLook.objectInColor.graph(canvas: canvas).resolution(for: canvas).requirements[0].masks.isEmpty)
    }

    func testLengthsFollowTheSizeOfTheRender() throws {
        let render = CompositeNode(.input(.init("Render"))), glow = CompositeNode(effect(.glare, ["size": .float(200)])), blur = CompositeNode(.blur(radius: 10, edge: .clamp))
        let shape = CompositeNode(.ellipse(center: [480, 270], radii: [100, 50], feather: 0.1, velocity: [2, 0])), cut = CompositeNode(.mask)
        let graph = CompositeGraph(canvas: canvas, nodes: [render, glow, blur, shape, cut],
                                   links: [render.link(to: glow), glow.link(to: blur), blur.link(to: cut), shape.link(to: cut, port: "Mask")], outputs: [.init("Image", node: cut.id)])
        let twice = try graph.resolved(for: .init(width: 1920, height: 1080))
        XCTAssertEqual(twice.nodes.first { $0.id == glow.id }?.operation.value("size"), .float(400), "Beyond the slider, because the picture is larger.")
        XCTAssertEqual(twice.nodes.first { $0.id == blur.id }?.operation, .blur(radius: 20, edge: .clamp))
        XCTAssertEqual(twice.nodes.first { $0.id == shape.id }?.operation, .ellipse(center: [960, 540], radii: [200, 100], feather: 0.1, velocity: [4, 0]))
        let square = try graph.resolved(for: .init(width: 540, height: 540))
        XCTAssertEqual(square.nodes.first { $0.id == shape.id }?.operation, .ellipse(center: [270, 270], radii: [100, 50], feather: 0.1, velocity: [2, 0]))
        let same = try graph.resolved(for: canvas)
        XCTAssertEqual(same.nodes.count, graph.nodes.count)
        for node in graph.nodes {
            var expected = node.operation
            if case .effect(var effect) = expected {
                effect.open = ["Mask"]
                expected = .effect(effect)
            }
            XCTAssertEqual(same.nodes.first { $0.id == node.id }?.operation, expected)
        }
    }

    func testRefusals() throws {
        var graph = CompositeGraph.starter(canvas: canvas)
        let render = graph.nodes[0].id
        func refuses(_ change: (inout CompositeGraph) -> Void, _ message: String, line: UInt = #line) {
            var bad = graph
            change(&bad)
            XCTAssertThrowsError(try bad.validateStructure(), message, line: line)
            XCTAssertThrowsError(try bad.encoded(), message, line: line)
        }
        refuses({ $0.layout = [NodeID(): .zero] }, "layout")
        refuses({ $0.layout = [render: [.infinity, 0]] }, "far away")
        refuses({ $0.sources = ["": .shot] }, "name")
        refuses({ $0.outputs[0].node = NodeID() }, "output")
        refuses({ g in for i in 1...8 { g.nodes.append(.init(.input(.init("Render", frameOffset: i)))) } }, "nine renders")
        refuses({ $0.nodes.append(.init(.effect(.init(.glare, ["size": .float(1000)])))) }, "size")
        refuses({ $0.nodes.append(.init(.effect(.init(.glare, ["type": .string("rays")])))) }, "type")
        refuses({ $0.nodes.append(.init(.effect(.init(.toColor, ["from": .string("crypto")])))) }, "from")
        refuses({ g in
            var open = CompositeEffect(.glare)
            open.open = ["Mask"]
            g.nodes.append(.init(.effect(open)))
        }, "open")
        XCTAssertThrowsError(try graph.resolution(for: .init(width: 0, height: 5)))
        XCTAssertThrowsError(try graph.resolution(for: canvas, showing: NodeID()))
        XCTAssertThrowsError(try CompositeLook.depthHaze.graph(canvas: canvas, options: .init(distance: .nan)))

        let before = graph
        XCTAssertThrowsError(try graph.remove([render]), "It is the output.")
        let a = try graph.add(effect(.vignette)), b = try graph.add(effect(.vignette)), shade = try graph.add(effect(.evenMask))
        try graph.connect(render, to: a, port: "Image")
        try graph.connect(a, to: b, port: "Image")
        let linked = graph
        XCTAssertThrowsError(try graph.connect(b, to: a, port: "Image"), "circle")
        XCTAssertThrowsError(try graph.connect(b, to: a, port: "Depth"), "no such input")
        XCTAssertThrowsError(try graph.add(effect(.blend, ["amount": .float(3)])))
        XCTAssertEqual(graph, linked)
        try graph.connect(shade, to: b, port: "Mask")
        graph.outputs[0].node = b
        let copies = try graph.duplicate([a, b])
        XCTAssertEqual(graph.links.first { $0.toNodeID == copies[b] && $0.toSocket == "Image" }?.fromNodeID, copies[a])
        try graph.remove(Set(copies.values))
        try graph.remove([a])
        XCTAssertEqual(graph.links.first { $0.toNodeID == b && $0.toSocket == "Image" }?.fromNodeID, render)
        try graph.remove([b, shade])
        XCTAssertEqual(graph.outputs[0].node, render)
        XCTAssertEqual(graph.nodes, before.nodes)
        XCTAssertTrue(graph.links.isEmpty)
    }

    func testPicturesOfTheGraphStayInTheProject() throws {
        var doc = DocumentSnapshot.makeDefault()
        let image = ImageResource(id: ImageID(), name: "Sky", format: .png, width: 1, height: 1, encodedBytes: Data([1, 2, 3]))
        var graph = CompositeGraph.starter(canvas: canvas)
        graph.sources?["Sky"] = .picture(image.id)
        func apply(_ command: DocumentCommand) throws { doc = try DocumentReducer.apply(command: command, to: doc, selection: doc.defaultInitialSelection).get().snapshot }
        XCTAssertThrowsError(try apply(.setCompositeGraph(graph)))
        XCTAssertNil(doc.compositeGraph)
        doc.images[image.id] = image
        try apply(.setCompositeGraph(graph))
        try apply(.removeUnusedResources)
        XCTAssertNotNil(doc.images[image.id])
        try apply(.setCompositeGraph(nil))
        try apply(.removeUnusedResources)
        XCTAssertNil(doc.images[image.id])
    }

    /// The two older windows are gone, and whoever looks for them finds the canvas.
    func testTheCommandSearchFindsCompositingByItsOldNames() throws {
        let registry = CommandRegistry.makeStandard()
        for words in ["Compositing", "compositor", "Combine Render Layers", "render layers", "AOV", "glow"] {
            XCTAssertTrue(registry.paletteResults(query: words, keymap: Keymap()).contains { $0.id == "render.compositing" }, words)
        }
        XCTAssertEqual(registry.descriptor(for: "render.compositing")?.title, "Compositing")
        XCTAssertTrue(registry.evaluateAvailability(commandID: "render.compositing", context: CommandContext()).isEnabled)
        XCTAssertFalse(registry.evaluateAvailability(commandID: "render.compositing", context: CommandContext(hasActivePreview: true)).isEnabled)
        XCTAssertFalse(registry.evaluateAvailability(commandID: "render.compositing", context: CommandContext(hasMetalDevice: false)).isEnabled)
    }
}
