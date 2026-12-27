import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd
import XCTest
@testable import PolyExchange

/// USD files with binary layers, from this app, from Blender's USD library and from nowhere good.
final class USDFilesTests: XCTestCase {
    private struct Measure: Decodable { let meshes: Int, points: Int, low: [Double], high: [Double] }

    private static let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let fixtures = project.appendingPathComponent("Fixtures/Parity/usd")

    private func sandbox() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private static func measures(_ file: String) throws -> [String: Measure] {
        try JSONDecoder().decode([String: Measure].self, from: Data(contentsOf: fixtures.appendingPathComponent(file)))
    }

    /// Bounds from placed points, as the fixture script takes them.
    private static func bounds(_ snapshot: DocumentSnapshot) throws -> (low: SIMD3<Double>, high: SIMD3<Double>) {
        var low = SIMD3<Double>(repeating: .infinity), high = -low
        for object in snapshot.objects.values {
            guard let id = object.kind.meshData?.meshID else { continue }
            let world = try snapshot.worldMatrix(objectID: object.id), mesh = try XCTUnwrap(snapshot.meshes[id])
            let (a, b, c, d) = world.columns
            // Plain numbers, because the largest examples have millions of vertices.
            for axis in 0..<3 {
                let x = a[axis], y = b[axis], z = c[axis], w = d[axis]
                var least = low[axis], most = high[axis]
                for vertex in mesh.vertices {
                    let p = vertex.position, value = x * p.x + y * p.y + z * p.z + w
                    if value < least { least = value }
                    if value > most { most = value }
                }
                low[axis] = least
                high[axis] = most
            }
        }
        return (low, high)
    }

    private static func problem(_ result: USDImportResult, _ expected: Measure) throws -> String? {
        guard result.importedMeshCount == expected.meshes else { return "\(result.importedMeshCount) meshes instead of \(expected.meshes): \(result.warnings)" }
        let (low, high) = try bounds(result.snapshot)
        let error = max(simd_distance(low, SIMD3(expected.low)), simd_distance(high, SIMD3(expected.high)))
        let size = simd_distance(SIMD3(expected.low), SIMD3(expected.high))
        return error > 1e-5 * max(1, size) ? "bounds are off by \(error)" : nil
    }

    // MARK: - Files

    /// Mesh counts and bounds were taken with the USD library, not with this reader.
    func testEveryBundledExampleReopens() throws {
        let expected = try Self.measures("examples.json"), folder = Self.project.appendingPathComponent("Examples")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".usdz") }
        XCTAssertEqual(Set(files), Set(expected.keys), "Run Scripts/Parity/usd_blender.py after changing the examples.")
        // The largest first, so that no lane ends up alone with one.
        let ordered = files.sorted { expected[$0]?.points ?? 0 > expected[$1]?.points ?? 0 }
        let lock = NSLock()
        nonisolated(unsafe) var failures = [String](), next = 0
        // Each lane can hold over a gigabyte of text and geometry.
        DispatchQueue.concurrentPerform(iterations: min(8, max(2, ProcessInfo.processInfo.activeProcessorCount / 2))) { _ in
            while let name = lock.withLock({ () -> String? in
                defer { next += 1 }
                return next < ordered.count ? ordered[next] : nil
            }) {
                autoreleasepool {
                    var problem: String?
                    do {
                        let result = try ExchangeRegistry.read(.usdz, from: folder.appendingPathComponent(name))
                        let meshes = result.snapshot.objects.values.count { $0.kind.meshData != nil }
                        let value = USDImportResult(snapshot: result.snapshot, importedObjectCount: 0, importedMeshCount: meshes, importedMaterialCount: 0,
                                                    importedImageCount: 0, warnings: result.report.warnings.map(\.message))
                        problem = try Self.problem(value, expected[name]!)
                    } catch { problem = error.localizedDescription }
                    if let problem { lock.withLock { failures.append("\(name): \(problem)") } }
                }
            }
        }
        XCTAssertEqual(failures, [], "\(FileFault.recent)")
    }

    /// Centimetres with Z up, pivots, matrices, copies of a second binary layer, and images, all inside one archive.
    func testLayeredArchiveFromAnotherWriter() throws {
        let url = Self.fixtures.appendingPathComponent("layers.usdz")
        let result = try USDLayerExchange.read(from: url), scene = result.snapshot
        // The measures hold meshes only, so the built-in sphere is checked on its own.
        let ball = try XCTUnwrap(scene.objects.values.first { $0.name == "Ball" }), sphere = try XCTUnwrap(ball.kind.meshData.flatMap { scene.meshes[$0.meshID] })
        XCTAssertEqual(sphere.vertices.map { simd_length(SIMD3($0.position.x, $0.position.y, $0.position.z)) }.max() ?? 0, 0.05, accuracy: 1e-9, "Five centimetres.")
        var meshes = scene
        meshes.objects[ball.id] = nil
        let counted = USDImportResult(snapshot: meshes, importedObjectCount: 0, importedMeshCount: result.importedMeshCount - 1, importedMaterialCount: 0, importedImageCount: 0, warnings: result.warnings)
        XCTAssertNil(try Self.problem(counted, XCTUnwrap(Self.measures("expected.json")["layers.usdz"])))

        func object(_ name: String) throws -> SceneObject { try XCTUnwrap(scene.objects.values.first { $0.name == name }, name) }
        func data(_ name: String) throws -> MeshObjectData { try XCTUnwrap(object(name).kind.meshData, name) }
        // The copies share one mesh and one material, with every image in its place.
        let copies = try ["Copy0", "Copy1", "Copy2"].map(data)
        XCTAssertEqual(Set(copies.map(\.meshID)).count, 1)
        let material = try XCTUnwrap(copies[0].materialSlots.first.flatMap { $0 }.flatMap { scene.materials[$0] })
        XCTAssertEqual(material.name, "Painted")
        XCTAssertEqual(material.baseColorFactor, [0.5, 0.25, 1, 1])
        XCTAssertEqual(material.clearcoatFactor, 0.35, accuracy: 1e-6)
        for (binding, name) in [(material.baseColorTexture, "color"), (material.metallicRoughnessTexture, "packed"), (material.normalTexture, "bump"), (material.emissiveTexture, "glow")] {
            let binding = try XCTUnwrap(binding, name)
            XCTAssertEqual(scene.images[binding.imageID]?.name, name)
            XCTAssertEqual(scene.images[binding.imageID]?.width, 2)
            XCTAssertEqual(binding.wrapS, .clampToEdge)
            XCTAssertEqual(binding.wrapT, .mirroredRepeat)
        }
        let block = try XCTUnwrap(scene.meshes[copies[0].meshID])
        XCTAssertEqual(block.uvLayers.map(\.name), ["UVMap"])
        XCTAssertFalse(block.isReadOnlyPreview)

        let tint = try XCTUnwrap(data("Mesh").materialSlots.first.flatMap { $0 }.flatMap { scene.materials[$0] })
        XCTAssertEqual(tint.baseColorFactor.y, 0.4, accuracy: 1e-6)
        XCTAssertFalse(try object("Hidden").renderVisible)
        guard case .camera(let camera) = try object("Lens").kind, case .perspective(let length) = camera.projection else { return XCTFail("No camera") }
        XCTAssertEqual(camera.optics.fullFrameFocalLengthMM(length, aspectRatio: 1), 72, accuracy: 0.01, "The file's own sensor keeps the same view.")
        XCTAssertEqual(camera.nearClip, 0.1, accuracy: 1e-6)
        guard case .light(let lamp) = try object("Lamp").kind, case .area(let width, let height) = lamp.kind else { return XCTFail("No light") }
        XCTAssertEqual([width, height, lamp.intensity], [2, 1, 12])

        // This box is wound outwards, which turns it inside out in a left-handed mesh.
        let mirrored = try XCTUnwrap(scene.meshes[data("Mirrored").meshID]).triangulateDisplay().get().displayMesh
        let v = mirrored.vertices, i = mirrored.indices
        func point(_ k: Int) -> SIMD3<Float> { let p = v[Int(i[k])].position; return [p.x, p.y, p.z] }
        XCTAssertLessThan(simd_dot(simd_cross(point(1) - point(0), point(2) - point(0)), point(0) + point(1) + point(2)), 0)

        XCTAssertFalse(result.warnings.contains { $0.contains("Ball") }, "\(result.warnings)")
        let clip = try XCTUnwrap(scene.clips.values.first), moving = try object("Moving").id, reset = try object("Reset").id
        XCTAssertTrue(clip.tracks.contains { $0.target == .objectTranslation(moving) })
        XCTAssertTrue(clip.tracks.contains { $0.target == .objectTranslation(reset) }, "It stands still in the world, so it moves against its parent.")
    }

    /// An external arc names one prim of a layer, which need not be its default prim.
    /// SimReady uses both the reference and payload forms inside other references.
    func testTargetedLayerArcsKeepChoicesAndRespectAuthorizedRoot() throws {
        let directory = try sandbox(), folder = directory.appendingPathComponent("asset")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let instances = """
        #usda 1.0
        def Scope "Parts" {
            def Cube "Crate" (
                assetInfo = { asset identifier = @./product.usda@ }
                variants = { string style = "Small" }
                prepend variantSets = "style"
            ) {
                variantSet "style" = {
                    "Small" {
                        double size = 20
                    }
                    "Large" {
                        double size = 40
                    }
                }
            }
        }
        """
        for destination in [folder, directory] {
            try Data(instances.utf8).write(to: destination.appendingPathComponent("parts.usda"))
        }
        let url = folder.appendingPathComponent("product.usda")
        for arc in ["references", "payload"] {
            func write(_ file: String) throws {
                let text = """
                #usda 1.0
                (
                    metersPerUnit = 0.01
                    upAxis = "Z"
                )
                def Xform "Assembly" {
                    def "Bin" (
                        prepend \(arc) = @\(file)@</Parts/Crate>
                    ) {
                        double3 xformOp:translate = (0, 0, 100)
                        uniform token[] xformOpOrder = ["xformOp:translate"]
                    }
                }
                """
                try Data(text.utf8).write(to: url)
            }
            try write("./parts.usda")
            XCTAssertThrowsError(try USDLayerExchange.read(from: url))
            let result = try USDLayerExchange.read(from: url, authorizedRoot: folder, variants: ["/Assembly/Bin{style}": "Large"])
            XCTAssertEqual(result.variants.first?.selected, "Large")
            let scene = result.snapshot
            let bin = try XCTUnwrap(scene.objects.values.first { $0.name == "Bin" })
            XCTAssertEqual(bin.parentID.flatMap { scene.objects[$0]?.name }, "Assembly")
            let bounds = try Self.bounds(scene)
            XCTAssertLessThan(simd_distance(bounds.low, [-0.2, 0.8, -0.2]), 1e-6)
            XCTAssertLessThan(simd_distance(bounds.high, [0.2, 1.2, 0.2]), 1e-6)
            try write("../parts.usda")
            XCTAssertThrowsError(try USDLayerExchange.read(from: url, authorizedRoot: folder))
        }
    }

    func testBinaryLayerThroughEveryEntry() throws {
        let folder = try sandbox(), scene = DocumentSnapshot.makeDefault()
        let options = USDExportOptions(approvedLosses: Set(ExchangeLossCode.allCases))
        let url = folder.appendingPathComponent("Scene.usdc")
        _ = try USDLayerExchange.write(scene, to: url, options: options)
        let bytes = try Data(contentsOf: url)
        XCTAssertTrue(bytes.starts(with: "PXR-USDC".utf8))
        let archive = USDZArchiveWriter.buildArchive(entries: [(name: "Scene.usdc", data: bytes)])
        XCTAssertEqual(try USDImporter.importUSD(data: bytes).importedMeshCount, scene.meshes.count)
        XCTAssertEqual(try USDImporter.importUSD(data: archive).importedMeshCount, scene.meshes.count)
        // The bytes decide, not the extension.
        let other = folder.appendingPathComponent("Other.usd")
        try archive.write(to: other)
        XCTAssertEqual(try ExchangeRegistry.read(.usd, from: other).snapshot.meshes.count, scene.meshes.count)
    }

    /// The kernel's ticks and seconds differ on Apple silicon, so compare with a count that is in seconds.
    func testProcessorTimeIsCountedInSeconds() throws {
        func system() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        }
        let goal = system() + 0.3
        while system() < goal {}
        let before = system(), counted = try XCTUnwrap(ConverterLimit.processorSeconds(of: getpid())), after = system()
        XCTAssertGreaterThan(counted, before - 0.05)
        XCTAssertLessThan(counted, after + 0.05)
    }

    /// A busy Mac must not stop a small file, and a tool that never ends must stop on any Mac.
    func testConverterIsStoppedByItsWorkOrAStandstill() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func time(_ script: String, _ limit: ConverterLimit, says text: String) throws -> TimeInterval {
            let tool = folder.appendingPathComponent(UUID().uuidString)
            try Data("#!/bin/sh\n\(script)\n".utf8).write(to: tool)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
            let start = ProcessInfo.processInfo.systemUptime
            try USDLayerExchange.$converter.withValue(tool.path) {
                try USDLayerExchange.$converterLimit.withValue(limit) {
                    XCTAssertThrowsError(try USDLayerExchange.read(from: Self.fixtures.appendingPathComponent("layers.usdz"))) {
                        XCTAssertTrue($0.localizedDescription.contains(text), $0.localizedDescription)
                    }
                }
            }
            return ProcessInfo.processInfo.systemUptime - start
        }
        // One endless loop cannot use half a second of work in less than that.
        XCTAssertGreaterThan(try time("while :; do :; done", .init(processorSeconds: 0.5, clockSeconds: 120), says: "processor time"), 0.45)
        XCTAssertGreaterThan(try time("exec sleep 300", .init(processorSeconds: 60, clockSeconds: 1), says: "did not finish"), 1)
        // Waiting is not work: a slow tool gets as far as its own error.
        XCTAssertGreaterThan(try time("sleep 2; echo stop >&2", .init(processorSeconds: 1, clockSeconds: 120), says: "reported an error"), 2)
    }

    func testMissingConverterSaysWhatToDo() throws {
        let archive = Self.fixtures.appendingPathComponent("layers.usdz")
        try USDLayerExchange.$converter.withValue("/usr/bin/no-such-usdcat") {
            XCTAssertThrowsError(try USDLayerExchange.read(from: archive)) {
                let text = $0.localizedDescription
                XCTAssertTrue(text.contains("/usr/bin/no-such-usdcat"), text)
                XCTAssertTrue(text.contains("macOS") && text.contains(".usda"), text)
            }
            // Text without other layers never needs it.
            let result = try USDImporter.importUSD(data: Data(Self.triangle.utf8))
            XCTAssertEqual(result.importedMeshCount, 1)
        }
    }

    // MARK: - Text

    private static let triangle = """
    #usda 1.0
    (
      metersPerUnit = 1
      upAxis = "Y"
    )
    def Mesh "Leaf" {
      int[] faceVertexCounts = [3]
      int[] faceVertexIndices = [0, 1, 2]
      point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1e0, -0.0)]
    }

    """

    func testFoldingReferencedCopiesIgnoresResourcesButKeepsHiddenObjects() throws {
        let text = """
        #usda 1.0
        over "Part" {
            def Mesh "Block" {
                point3f[] points = [(0,0,0), (1,0,0), (0,1,0)]
                int[] faceVertexCounts = [3]
                int[] faceVertexIndices = [0,1,2]
                rel material:binding = </Part/Looks/Painted>
                def Scope "Shaders" { def Shader "Unused" {} }
            }
            def "Looks" { def Material "Painted" {} }
        }
        def Xform "Copy0" (references = </Part>) {}
        def Xform "Copy1" (references = </Part>) {
            double3 xformOp:translate = (10,0,0)
            uniform token[] xformOpOrder = ["xformOp:translate"]
        }
        def Xform "Copy2" (references = </Part>) {
            double3 xformOp:translate.timeSamples = { 0: (20,0,0), 24: (25,0,0) }
            uniform token[] xformOpOrder = ["xformOp:translate"]
        }
        def Xform "Assembly" (references = </Part>) {
            def Xform "Marker" { token visibility = "invisible" }
        }
        """
        let result = try USDImporter.importUSD(data: Data(text.utf8)), scene = result.snapshot
        func object(_ name: String) throws -> SceneObject { try XCTUnwrap(scene.objects.values.first { $0.name == name }, name) }
        let copies = try ["Copy0", "Copy1", "Copy2"].map(object)
        XCTAssertEqual(scene.objects.count, 6)
        XCTAssertEqual(copies.map { $0.transform.translation.x }, [0, 10, 20])
        for copy in copies {
            XCTAssertEqual(result.authoredNames[copy.id], "\"\(copy.name)\".\"Block\"")
            let data = try XCTUnwrap(copy.kind.meshData)
            XCTAssertEqual(data.meshID, try object("Block").kind.meshData?.meshID)
            XCTAssertEqual(data.materialSlots.first.flatMap { $0 }.flatMap { scene.materials[$0]?.name }, "Painted")
        }
        XCTAssertEqual(scene.clips.values.first?.tracks.map(\.target), [.objectTranslation(copies[2].id)])
        let group = try object("Assembly"), marker = try object("Marker")
        XCTAssertNil(group.kind.meshData)
        XCTAssertEqual(try object("Block").parentID, group.id)
        XCTAssertEqual(marker.parentID, group.id)
        XCTAssertFalse(marker.renderVisible)
    }

    func testMeshLabelSurvivesAnAccessoryWithoutFoldingItsParent() throws {
        let text = """
        #usda 1.0
        class Mesh "Shape" {
            point3f[] points = [(0,0,0), (1,0,0), (0,1,0)]
            int[] faceVertexCounts = [3]
            int[] faceVertexIndices = [0,1,2]
        }
        def Xform "Hero" (displayName = "Héro") {
            def Xform "Hair" { def Mesh "Mesh" (references = </Shape>) {} }
            def Mesh "Mesh" (references = </Shape>) {}
        }
        def Xform "Prop" {
            def Mesh "Mesh" (
                displayName = "Blade"
                references = </Shape>
            ) {}
            def Xform "Grip" {}
        }
        def Xform "Placed" {
            def Mesh "Mesh" (references = </Shape>) {
                double3 xformOp:translate = (4,0,0)
                uniform token[] xformOpOrder = ["xformOp:translate"]
            }
            def Xform "Marker" {}
        }
        """
        let result = try USDImporter.importUSD(data: Data(text.utf8)), scene = result.snapshot
        let meshes = scene.objects.values.filter { $0.kind.meshData != nil }
        XCTAssertEqual(meshes.map(\.name).sorted(), ["Blade", "Hair", "Héro", "Mesh"])
        let body = try XCTUnwrap(meshes.first { $0.name == "Héro" })
        let hair = try XCTUnwrap(meshes.first { $0.name == "Hair" })
        let group = try XCTUnwrap(body.parentID.flatMap { scene.objects[$0] })
        XCTAssertEqual(hair.parentID, group.id)
        XCTAssertNil(group.kind.meshData)
        XCTAssertNotEqual(group.name, body.name)
        XCTAssertEqual(result.authoredNames[group.id], #""Hero""#)
        XCTAssertEqual(result.authoredNames[body.id], #""Mesh""#)
        XCTAssertEqual(result.authoredNames[hair.id], #""Hair"."Mesh""#)
        XCTAssertEqual(meshes.first { $0.name == "Mesh" }?.transform.translation.x, 4)
    }

    func testTextOutsideTheUsualLayout() throws {
        let text = """
        #usda 1.0
        (
            doc = \"\"\"Braces } and ( in text, and me@example.com\"\"\"
            customLayerData = { string note = "}" , dictionary inner = { double n = 1 } }
            upAxis = "Z"
            metersPerUnit = 0.01
        )
        # def Xform "Comment" {
        class Mesh "Hull" {
            int[] faceVertexCounts = [3, 2, 3]
            int[] faceVertexIndices = [0, 1, 2, 0, 1, 1, 3, 2]
            point3f[] points.timeSamples = {
                0: [(0, 0, 0), (100, 0, 0), (0, 100, 0),
                    (100, 100, 0)],
                10: [(0, 0, 5), (100, 0, 5), (0, 100, 5), (100, 100, 5)],
            }
            color3f[] primvars:displayColor = [(1, 0, 0), (0, 1, 0), (0, 0, 1), (1, 1, 1)] ( interpolation = "vertex" )
        }
        def "Untyped" ( kind = "component" )
        {
            double3 xformOp:translate.timeSamples = {
                0: (100, 0, 200),
                10: (0, 0, 0),
            }
            uniform token[] xformOpOrder = ["xformOp:translate"]
            def Mesh "Copy" ( prepend references = </Hull> ) { }
            def Mesh "Off" ( active = false references = </Hull> ) { }
            over "Nothing" { }
        }
        def Mesh "Loop" ( references = </Loop> ) { }

        """
        let result = try USDImporter.importUSD(data: Data(text.utf8)), scene = result.snapshot
        XCTAssertEqual(Set(scene.objects.values.map(\.name)), ["Untyped", "Loop"])
        XCTAssertEqual(result.importedMeshCount, 1)
        let mesh = try XCTUnwrap(scene.meshes.values.first)
        XCTAssertEqual(mesh.vertexCount, 4)
        XCTAssertEqual(mesh.faceCount, 2, "A face with two corners is no face.")
        XCTAssertEqual(mesh.colorLayers.map(\.name), ["displayColor"])
        let placed = try XCTUnwrap(scene.objects.values.first { $0.name == "Untyped" })
        let corner = try scene.worldMatrix(objectID: placed.id) * SIMD4(0, 1, 0, 1)
        XCTAssertLessThan(simd_distance(corner, [1, 2, -1, 1]), 1e-6)
        XCTAssertEqual(scene.meshCaches.keys.sorted(), [placed.id], "The moving points play on the copy.")
        XCTAssertEqual(scene.clips.values.first?.tracks.map(\.target), [.objectTranslation(placed.id)])
        XCTAssertTrue(result.warnings.contains { $0.contains("‘Loop’") })
    }

    func testNumbersReadExactly() throws {
        var generator = SystemRandomNumberGenerator()
        var values = [0, -0.0, 1, 0.1, 1e22, 1e23, 1.7976931348623157e308, 5e-324, 123456789012345680000, 0.000001234]
        for _ in 0..<2000 { values.append(Double(bitPattern: UInt64.random(in: 0...UInt64.max, using: &generator))) }
        values = values.filter(\.isFinite)
        let text = "#usda 1.0\ndef \"A\" {\n double[] v = [" + values.map { "\($0)" }.joined(separator: ", ") + "]\n}\n"
        let reader = try USDReader(Data(text.utf8))
        let range = try XCTUnwrap(reader.prims["/A"]?.properties["v"]?.value)
        XCTAssertEqual(reader.numbers(range, limit: .max), values)
        let words = try USDReader(Data("#usda 1.0\ndef \"A\" {\n double[] v = [None, inf, 2, nan, 3]\n}\n".utf8))
        let odd = try words.numbers(XCTUnwrap(words.prims["/A"]?.properties["v"]?.value))
        XCTAssertEqual(odd.count, 4)
        XCTAssertEqual([odd[0], odd[1], odd[3]], [.infinity, 2, 3])
    }

    // MARK: - Files that must not get in

    func testArchiveStaysInsideItself() throws {
        func archive(_ reference: String, _ others: [(name: String, data: Data)] = []) -> Data {
            let text = "#usda 1.0\ndef \"A\" ( references = @\(reference)@ ) { }\n"
            return USDZArchiveWriter.buildArchive(entries: [(name: "scene.usda", data: Data(text.utf8))] + others)
        }
        let leaf = Data(Self.triangle.replacingOccurrences(of: "upAxis", with: "\n defaultPrim = \"Leaf\"\n upAxis").utf8)
        XCTAssertEqual(try USDImporter.importUSDZ(data: archive("parts/leaf.usda", [("parts/leaf.usda", leaf)])).importedMeshCount, 1)
        // A linked file of another kind is left out, also when the layers are joined first.
        let sound = leaf + Data("def \"Paint\" {\n asset inputs:file = @../../secret.exr@\n}\n".utf8)
        let joined = try USDImporter.importUSDZ(data: archive("leaf.usda", [("leaf.usda", sound)]))
        XCTAssertEqual(joined.importedMeshCount, 1)
        XCTAssertTrue(joined.warnings.contains { $0.contains("secret.exr") }, "\(joined.warnings)")
        for reference in ["../leaf.usda", "/etc/leaf.usda", "missing.usda", "scene.usda", "https://example.com/leaf.usda", "other.usdz", "model.abc"] {
            XCTAssertThrowsError(try USDImporter.importUSDZ(data: archive(reference)), reference)
        }
        XCTAssertThrowsError(try USDImporter.importUSDZ(data: USDZArchiveWriter.buildArchive(entries: [(name: "a.png", data: Data([1]))])))
        XCTAssertThrowsError(try USDImporter.importUSD(data: Data("#usda 1.0\n( subLayers = [@other.usda@] )\n".utf8)))
        XCTAssertThrowsError(try USDImporter.importUSD(data: Data("#usda 1.0\ndef \"A\" ( clips = { dictionary a = { string templateAssetPath = \"/x.#.usd\" } } ) { }\n".utf8)))
    }

    func testConnectedPreviewAndTextureTransformsBakePerFaceBeforeFlippingV() throws {
        let text = """
        #usda 1.0
        def Mesh "Label" {
            int[] faceVertexCounts = [3, 3]
            int[] faceVertexIndices = [0,1,2, 0,2,3]
            point3f[] points = [(0,0,0), (1,0,0), (1,1,0), (0,1,0)]
            texCoord2f[] primvars:st = [(0,0), (1,0), (1,1), (0,1)] ( interpolation = "vertex" )
            rel material:binding = </Paint>
            def GeomSubset "Plain" {
                int[] indices = [1]
                rel material:binding = </Paper>
            }
        }
        def Material "Paper" {
            def Shader "Plain" {
                token info:id = "UsdPreviewSurface"
            }
        }
        def Material "Paint" {
            token outputs:surface.connect = </Paint/Chosen.outputs:surface>
            def Shader "Unused" {
                token info:id = "UsdPreviewSurface"
            }
            def Shader "Chosen" {
                token info:id = "UsdPreviewSurface"
                color3f inputs:diffuseColor.connect = </Paint/T.outputs:rgb>
                float inputs:metallic.connect = </Paint/T.outputs:b>
                float inputs:roughness.connect = </Paint/T.outputs:g>
            }
            def Shader "T" {
                token info:id = "UsdUVTexture"
                asset inputs:file = @image.png@
                float2 inputs:st.connect = </Paint/Mapping.outputs:result>
            }
            def Shader "Mapping" {
                token info:id = "UsdTransform2d"
                float2 inputs:in.connect = </Paint/UV.outputs:result>
                float2 inputs:scale = (2,3)
                float inputs:rotation = 90
                float2 inputs:translation = (0.25,0.5)
            }
            def Shader "UV" {
                token info:id = "UsdPrimvarReader_float2"
                string inputs:varname = "st"
            }
        }
        """
        let image = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="))
        let archive = USDZArchiveWriter.buildArchive(entries: [(name: "scene.usda", data: Data(text.utf8)), (name: "image.png", data: image)])
        let result = try USDImporter.importUSDZ(data: archive)
        XCTAssertEqual(result.warnings, [])
        let paint = try XCTUnwrap(result.snapshot.materials.values.first { $0.name == "Paint" })
        XCTAssertNotNil(paint.baseColorTexture)
        XCTAssertEqual(paint.metallicRoughnessTexture?.imageID, paint.baseColorTexture?.imageID)
        let mesh = try XCTUnwrap(result.snapshot.meshes.values.first)
        let uv = try XCTUnwrap(mesh.uvCoordinates(layerID: XCTUnwrap(mesh.uvLayers.first).id))
        let expected: [SIMD2<Float>] = [[0.25,0.5], [0.25,-1.5], [-2.75,-1.5], [0,1], [1,0], [0,0]]
        XCTAssertEqual(uv.count, expected.count)
        for (a, b) in zip(uv, expected) { XCTAssertLessThan(simd_distance(a, b), 1e-5) }
    }

    func testWarpedQuadThatCrossesInTheKernelProjectionStillImports() throws {
        // The last edge crosses the second only when projected down Z.
        let text = """
        #usda 1.0
        def Mesh "Flap" {
            int[] faceVertexCounts = [4]
            int[] faceVertexIndices = [0,1,2,3]
            point3f[] points = [(0,0,0), (4,0,0), (3,2,0), (4,2,1)]
            texCoord2f[] primvars:st = [(0,0), (1,0), (1,1), (0,1)]
        }
        """
        let result = try USDImporter.importUSD(data: Data(text.utf8))
        let mesh = try XCTUnwrap(result.snapshot.meshes.values.first)
        XCTAssertEqual(mesh.faceCount, 2)
        XCTAssertEqual(mesh.vertexCount, 4)
        let uv = try XCTUnwrap(mesh.uvCoordinates(layerID: XCTUnwrap(mesh.uvLayers.first).id))
        XCTAssertEqual(uv.count, 6)
        XCTAssertEqual(Set(uv), [[0,0], [1,0], [1,1], [0,1]])
    }

    func testSingleChannelRoughnessAndConstantMetallic() throws {
        let text = """
        #usda 1.0
        def Material "Bottle" {
            def Shader "Surface" {
                token info:id = "UsdPreviewSurface"
                float inputs:roughness.connect = </Bottle/Image.outputs:r>
                float inputs:metallic = 0.6
            }
            def Shader "Image" {
                token info:id = "UsdUVTexture"
                asset inputs:file = @rough.png@
                float4 inputs:scale = (0.4,1,1,1)
            }
        }
        """
        let image = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([42,14,17,255]), width: 1, height: 1, isSRGB: false).get()
        let archive = USDZArchiveWriter.buildArchive(entries: [(name: "scene.usda", data: Data(text.utf8)), (name: "rough.png", data: image)])
        let result = try USDImporter.importUSDZ(data: archive)
        XCTAssertEqual(result.warnings, [])
        let surface = try XCTUnwrap(result.snapshot.materials.values.first)
        XCTAssertEqual(surface.roughnessFactor, 0.4, accuracy: 1e-6)
        XCTAssertEqual(surface.metallicFactor, 0.6, accuracy: 1e-6)
        let converted = try XCTUnwrap(surface.metallicRoughnessTexture.flatMap { result.snapshot.images[$0.imageID] })
        XCTAssertEqual(ColorService.decodeRGBA8(data: converted.encodedBytes, isSRGB: false)?.bytes, [42,42,255,255])
    }

    func testPhysicsComesThroughTheLibraryWithTheModel() throws {
        let text = """
        #usda 1.0
        (
            metersPerUnit = 0.01
            kilogramsPerUnit = 0.001
        )
        def Xform "Crate" (
            apiSchemas = ["PhysicsRigidBodyAPI"]
            variants = { string size = "Small" }
            prepend variantSets = "size"
        ) {
            rel material:binding:physics = </Plastic>
            def Cube "Mesh" (
                apiSchemas = ["PhysicsCollisionAPI", "PhysicsMassAPI"]
            ) {
                float physics:mass = 2800
            }
            variantSet "size" = {
                "Small" {}
                "Large" {
                    over "Mesh" {
                        double size = 40
                    }
                }
            }
        }
        def Material "Plastic" (apiSchemas = ["PhysicsMaterialAPI"]) {
            float physics:dynamicFriction = 0.3
            float physics:staticFriction = 0.6
            float physics:restitution = 0.4
        }
        """
        let result = try USDImporter.importUSD(data: Data(text.utf8), variants: ["/Crate{size}": "Large"])
        XCTAssertEqual(result.warnings, [])
        let scene = result.snapshot
        XCTAssertTrue(scene.materials.isEmpty)
        let root = try XCTUnwrap(scene.objectOrder.first)
        let body = try XCTUnwrap(scene.objects[root]?.physics)
        XCTAssertEqual(body.kind, .rigid)
        XCTAssertEqual(body.shape, .box)
        XCTAssertEqual(body.mass, 2.8, accuracy: 1e-6)
        XCTAssertEqual(body.friction, 0.3, accuracy: 1e-6)
        XCTAssertEqual(body.bounce, 0.4, accuracy: 1e-6)
        let room = DocumentSnapshot.makeEmpty()
        let asset = try AssetImport(.object(root), from: scene, path: "Crate.macpoly", method: .reuse, into: room)
        let placed = try DocumentReducer.apply(command: asset.command, to: room, selection: .init()).get().snapshot
        XCTAssertEqual(placed.objects.values.compactMap(\.physics), [body])
        try placed.validatePhysics()
    }

    func testScaledBodyPreservesColliderAndSiblingWorldPositions() throws {
        let text = """
        #usda 1.0
        def Xform "Box" (apiSchemas = ["PhysicsRigidBodyAPI"]) {
            float3 xformOp:scale = (2, 3, 4)
            uniform token[] xformOpOrder = ["xformOp:scale"]
            def Cube "Body" (apiSchemas = ["PhysicsCollisionAPI"]) {
                double3 xformOp:translate = (1, 2, 3)
                uniform token[] xformOpOrder = ["xformOp:translate"]
            }
            def Xform "Marker" {
                double3 xformOp:translate = (4, 5, 6)
                uniform token[] xformOpOrder = ["xformOp:translate"]
            }
        }
        """
        let scene = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
        let parts = Dictionary(uniqueKeysWithValues: scene.objects.values.map { ($0.name, $0) })
        XCTAssertEqual(parts["Box"]?.transform.scale, .one)
        XCTAssertEqual(parts["Body"]?.physics?.kind, .rigid)
        XCTAssertEqual(parts["Body"]?.transform.translation, [2, 6, 12])
        XCTAssertEqual(parts["Body"]?.transform.scale, [2, 3, 4])
        XCTAssertEqual(parts["Marker"]?.transform.translation, [8, 15, 24])
        XCTAssertEqual(parts["Marker"]?.transform.scale, [2, 3, 4])
    }

    func testCollisionFlagsAndUnsupportedShapes() throws {
        let text = """
        #usda 1.0
        def Sphere "Kinematic" (apiSchemas = ["PhysicsRigidBodyAPI", "PhysicsCollisionAPI"]) {
            bool physics:kinematicEnabled = true
        }
        def Cube "Disabled" (apiSchemas = ["PhysicsCollisionAPI"]) {
            bool physics:collisionEnabled = false
        }
        def Xform "Scene" (apiSchemas = ["PhysicsRigidBodyAPI"]) {
            float physics:mass = 5
            def Xform "Single" {
                def Cube "Collider" (apiSchemas = ["PhysicsCollisionAPI"]) {}
            }
        }
        def Xform "Compound" (apiSchemas = ["PhysicsRigidBodyAPI"]) {
            def Cube "A" (apiSchemas = ["PhysicsCollisionAPI"]) {}
            def Cube "B" (apiSchemas = ["PhysicsCollisionAPI"]) {}
        }
        def Mesh "Hull" (apiSchemas = ["PhysicsRigidBodyAPI", "PhysicsCollisionAPI"]) {
            int[] faceVertexCounts = [3]
            int[] faceVertexIndices = [0,1,2]
            point3f[] points = [(0,0,0), (1,0,0), (0,1,0)]
            token physics:approximation = "convexDecomposition"
            float physics:mass = -4
        }
        """
        let result = try USDImporter.importUSD(data: Data(text.utf8))
        let scene = result.snapshot
        func body(_ name: String) -> ObjectPhysics? { scene.objects.values.first { $0.name == name }?.physics }
        XCTAssertEqual(body("Kinematic")?.kind, .obstacle)
        XCTAssertEqual(body("Kinematic")?.shape, .sphere)
        XCTAssertNil(body("Disabled"))
        XCTAssertEqual(body("Single")?.kind, .rigid)
        XCTAssertEqual(body("Single")?.mass, 5)
        XCTAssertNil(body("A"))
        XCTAssertNil(body("B"))
        XCTAssertTrue(result.warnings.contains { $0.contains("Compound rigid bodies") })
        XCTAssertEqual(body("Hull")?.shape, .hull)
        XCTAssertEqual(body("Hull")?.mass, 1)
        XCTAssertTrue(result.warnings.contains { $0.contains("convex hull") })
        XCTAssertTrue(result.warnings.contains { $0.contains("mass") })
        try scene.validatePhysics()
    }

    func testMissingImageIsNamedAndTheRestOpens() throws {
        let text = Self.triangle + """
        def Material "Paint" {
            token outputs:surface.connect = </Paint/S.outputs:surface>
            def Shader "S" { uniform token info:id = "UsdPreviewSurface"
                color3f inputs:diffuseColor.connect = </Paint/T.outputs:rgb> }
            def Shader "T" { uniform token info:id = "UsdUVTexture"
                asset inputs:file = @gone.png@ }
        }
        """
        let folder = try sandbox(), url = folder.appendingPathComponent("a.usda")
        try Data(text.utf8).write(to: url)
        for root in [nil, folder] {
            let result = try USDLayerExchange.read(from: url, authorizedRoot: root)
            XCTAssertEqual(result.importedMeshCount, 1)
            XCTAssertTrue(result.warnings.contains { $0.contains("gone.png") }, "\(result.warnings)")
        }
    }

    func testDamagedFilesFailCleanly() throws {
        let url = Self.fixtures.appendingPathComponent("layers.usdz"), whole = try Data(contentsOf: url)
        for length in [0, 3, 40, whole.count / 3] { XCTAssertThrowsError(try USDImporter.importUSD(data: whole.prefix(length))) }
        var text = Array(Self.triangle.utf8)
        for bad in ["def", "def Mesh \"A\" {", "def Mesh \"A\" { int[] x = [1", "def \"A\" { } }", "def \"A\" { string s = \"open", "def \"A\" { = }"] {
            XCTAssertThrowsError(try USDImporter.importUSD(data: Data(("#usda 1.0\n" + bad).utf8)), bad)
        }
        let deep = "#usda 1.0\n" + String(repeating: "def Xform \"A\" {", count: 5000) + String(repeating: "}", count: 5000)
        XCTAssertThrowsError(try USDImporter.importUSD(data: Data(deep.utf8)))
        // Any answer is fine except a crash or a hang.
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<1500 {
            let place = Int.random(in: 9..<text.count, using: &generator), old = text[place]
            text[place] = UInt8.random(in: 1...255, using: &generator)
            _ = try? USDImporter.importUSD(data: Data(text))
            text[place] = old
        }
        // References that multiply stop at the object limit.
        var bomb = "#usda 1.0\ndef \"L0\" { def \"a\" { } }\n"
        for level in 1...24 { bomb += "class \"L\(level)\" { def \"a\" ( references = </L\(level - 1)> ) { } def \"b\" ( references = </L\(level - 1)> ) { } }\n" }
        bomb += "def \"Top\" ( references = </L24> ) { }\n"
        XCTAssertThrowsError(try USDImporter.importUSD(data: Data(bomb.utf8)))
    }

    func testCancellationStopsTheConverter() async throws {
        let bytes = try Data(contentsOf: Self.fixtures.appendingPathComponent("layers.usdz"))
        let task = Task { () -> Bool in
            while !Task.isCancelled { await Task.yield() }
            do { _ = try USDImporter.importUSD(data: bytes); return false } catch { return error is CancellationError }
        }
        task.cancel()
        let stopped = await task.value
        XCTAssertTrue(stopped)
    }

    private func readCar(_ url: URL, _ wheels: [(String, String, Int)], staticOnly: Bool = false,
                         title: String = "Car", referenced: Bool = false, x: Int = 0, frontOffset: Int = 0,
                         group: String = "Car") throws -> ExchangeImportResult {
        func wheel(_ name: String, _ label: String, _ width: Int) -> String {
            """
            def Mesh "\(name)" (displayName = "\(label)") {
                double3 xformOp:translate = (\(name == "front" ? frontOffset : 0),0,0)
                uniform token[] xformOpOrder = ["xformOp:translate"]
                point3f[] points = [(0,0,0), (\(width),0,0), (0,1,0), (0,0,1)]
                int[] faceVertexCounts = [3,3,3,3]
                int[] faceVertexIndices = [0,2,1, 0,1,3, 0,3,2, 1,2,3]
            }
            """
        }
        var text = """
        #usda 1.0
        (
            upAxis = "Y"
            metersPerUnit = 1
        )

        """
        if referenced {
            text += """
            class Xform "Assembly" {
                \(wheel("Tire", "Rubber", 1))
            }

            """
        }
        text += "def Xform \"\(group)\" (displayName = \"\(title)\") {\n"
        text += "double3 xformOp:translate = (\(x),0,0)\nuniform token[] xformOpOrder = [\"xformOp:translate\"]\n"
        for (name, label, width) in wheels {
            if referenced {
                text += """
                def Xform "\(name)" (
                    displayName = "\(label)"
                    prepend references = </Assembly>
                ) {
                    double3 xformOp:translate = (\(width),0,0)
                    uniform token[] xformOpOrder = ["xformOp:translate"]
                }

                """
            } else {
                text += wheel(name, label, width) + "\n"
            }
        }
        text += "}\n"
        let bytes = Data(text.utf8)
        try (url.pathExtension == "usdz" ? USDZArchiveWriter.buildArchive(entries: [(name: "Car.usda", data: bytes)]) : bytes).write(to: url)
        var settings = SceneImportSettings()
        settings.staticOnly = staticOnly
        return try settings.read(url)
    }

    private func reopen(_ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        let url = try sandbox().appendingPathComponent("Car.macpoly")
        _ = try PackageWriter().write(snapshot: scene, to: url)
        let stored = try PackageReader().read(at: url).snapshot
        XCTAssertFalse(stored.isReadOnly)
        XCTAssertEqual(stored.semanticHash(), scene.semanticHash())
        return stored
    }

    private func widths(_ ids: [ObjectID], in scene: DocumentSnapshot) throws -> [Double] {
        try ids.map { id in
            let mesh = try XCTUnwrap(scene.objects[id]?.kind.meshData.flatMap { scene.meshes[$0.meshID] })
            let xs = mesh.vertices.map { Double($0.position.x) }
            return try XCTUnwrap(xs.max()) - XCTUnwrap(xs.min())
        }
    }

    func testUSDReplacementKeepsByteDistinctCubeAndMeshGeometry() throws {
        let url = try sandbox().appendingPathComponent("Car.usda")
        // The first pair compares equal as Swift Strings. Index by source
        // order and check the bytes of the stored paths after each reopen.
        for names in [["Caf\u{e9}", "Cafe\u{301}"], ["Bolt", "bolt"], ["Left", "Right"]] {
            let paths = names.map { Data("\"Car\"/\"\($0)\"".utf8) }
            XCTAssertNotEqual(paths[0], paths[1])
            for mesh in [false, true] {
                var saved: DocumentSnapshot?
                var ids = [ObjectID]()
                for step in 1...3 {
                    let sizes = [step, step + 8], order = step == 2 ? [1, 0] : [0, 1]
                    let incoming: ExchangeImportResult
                    if mesh {
                        incoming = try readCar(url, order.map { (names[$0], "Wheel", sizes[$0]) })
                    } else {
                        let cubes = order.map { "def Cube \"\(names[$0])\" (displayName = \"Wheel\") { double size = \(sizes[$0]) }" }
                        incoming = try readAssembly(url, x: 0, parts: cubes.joined(separator: "\n"))
                    }
                    let fresh = incoming.snapshot
                    let parts = fresh.objectOrder.filter { fresh.objects[$0]?.kind.meshData != nil }
                    XCTAssertEqual(try widths(parts, in: fresh), order.map { Double(sizes[$0]) })
                    XCTAssertEqual(Set(parts.compactMap { fresh.objects[$0]?.kind.meshData?.meshID }).count, 2)

                    let next: DocumentSnapshot
                    if let saved {
                        let plan = try SceneImportPlan.add([incoming], to: saved, replacing: [.init(edited: .replace)])
                        let report = try XCTUnwrap(plan.replacements.first)
                        XCTAssertEqual(Set(report.replaced), Set(ids))
                        XCTAssertTrue(report.added.isEmpty && report.missing.isEmpty)
                        next = plan.snapshot
                    } else {
                        ids = parts
                        next = fresh
                    }
                    let scene = try reopen(next)
                    XCTAssertEqual(scene.objectOrder.filter { scene.objects[$0]?.kind.meshData != nil }, ids)
                    XCTAssertEqual(try widths(ids, in: scene), sizes.map(Double.init))
                    XCTAssertEqual(Set(ids.compactMap { scene.objects[$0]?.kind.meshData?.meshID }).count, 2)
                    XCTAssertEqual(ids.map { Data((scene.objects[$0]?.importSource?.part ?? "").utf8) }, paths)
                    XCTAssertEqual(ids.compactMap { scene.objects[$0]?.name }, ["Wheel", "Wheel"])
                    saved = scene
                }
            }
        }
    }

    func testUSDReferencesShareOnlyTheSameSourcePrimBytes() throws {
        let url = try sandbox().appendingPathComponent("Copies.usda")
        let first = "Caf\u{e9}", second = "Cafe\u{301}"
        func triangle(_ name: String, _ width: Int) -> String {
            """
            def Mesh "\(name)" {
                point3f[] points = [(0,0,0), (\(width),0,0), (0,1,0)]
                int[] faceVertexCounts = [3]
                int[] faceVertexIndices = [0,1,2]
            }
            """
        }
        let text = """
        #usda 1.0
        (metersPerUnit = 1)
        class Xform "Shelf" {
            \(triangle(first, 1))
            \(triangle(second, 9))
        }
        def Xform "A" (references = </Shelf>) {}
        def Xform "B" (references = </Shelf>) {}
        def Mesh "C" (references = </Shelf/\(first)>) {}
        def Mesh "D" (references = </Shelf/\(second)>) {}
        """
        try Data(text.utf8).write(to: url)
        let scene = try reopen(SceneImportSettings().read(url).snapshot)
        let objects = scene.objectOrder.filter { scene.objects[$0]?.kind.meshData != nil }
        XCTAssertEqual(try widths(objects, in: scene), [1, 9, 1, 9, 1, 9])
        let meshes = objects.compactMap { scene.objects[$0]?.kind.meshData?.meshID }
        guard meshes.count == 6 else { return XCTFail("Expected both children in each copy and two direct references.") }
        XCTAssertNotEqual(meshes[0], meshes[1])
        XCTAssertEqual(meshes, [meshes[0], meshes[1], meshes[0], meshes[1], meshes[0], meshes[1]])
    }

    private func previewMaterial(_ name: String, red: Bool, parent: String = "") -> String {
        """
        def Material "\(name)" {
            token outputs:surface.connect = <\(parent)/\(name)/Paint.outputs:surface>
            def Shader "Paint" {
                uniform token info:id = "UsdPreviewSurface"
                color3f inputs:diffuseColor = \(red ? "(1,0,0)" : "(0,0,1)")
                float inputs:roughness = \(red ? "0.25" : "0.75")
                token outputs:surface
            }
        }
        """
    }

    private func paintedMesh(_ name: String, path: String, width: Int = 1) -> String {
        """
        def Mesh "\(name)" {
            rel material:binding = <\(path)>
            point3f[] points = [(0,0,0), (\(width),0,0), (0,1,0)]
            int[] faceVertexCounts = [3]
            int[] faceVertexIndices = [0,1,2]
        }
        """
    }

    func testUSDMaterialBytesSurviveReorderingReplacementAndReopen() throws {
        let url = try sandbox().appendingPathComponent("Paint.usda")
        for pair in [["Caf\u{e9}", "Cafe\u{301}"], ["Paint", "paint"], ["Left", "Right"]] {
            let paints = [previewMaterial(pair[0], red: true), previewMaterial(pair[1], red: false)]
            func check(_ scene: DocumentSnapshot) throws -> (objects: [ObjectID], materials: [MaterialID]) {
                var objects = [ObjectID](), materials = [MaterialID]()
                for (index, name) in ["East", "West"].enumerated() {
                    let object = try XCTUnwrap(scene.objects.values.first { $0.name == name })
                    let data = try XCTUnwrap(object.kind.meshData)
                    let mesh = try XCTUnwrap(scene.meshes[data.meshID])
                    XCTAssertEqual(mesh.faces.map(\.materialSlot), [0])
                    let paint = try XCTUnwrap(data.materialSlots.first.flatMap { $0 }.flatMap { scene.materials[$0] })
                    XCTAssertEqual(Data(paint.name.utf8), Data(pair[index].utf8))
                    XCTAssertEqual(paint.baseColorFactor, index == 0 ? [1, 0, 0, 1] : [0, 0, 1, 1])
                    XCTAssertEqual(paint.roughnessFactor, index == 0 ? 0.25 : 0.75)
                    objects.append(object.id)
                    materials.append(paint.id)
                }
                XCTAssertEqual(scene.materials.count, 2)
                XCTAssertNotEqual(materials[0], materials[1])
                return (objects, materials)
            }
            var prior: DocumentSnapshot?
            for step in 0..<4 {
                let parts = [paintedMesh("East", path: "/" + pair[0], width: 1 + step),
                             paintedMesh("West", path: "/" + pair[1], width: 9 + step)]
                let order = step.isMultiple(of: 2) ? paints : Array(paints.reversed())
                let meshes = step < 2 ? parts : Array(parts.reversed())
                let text = "#usda 1.0\n(metersPerUnit = 1)\n" + (order + meshes).joined(separator: "\n")
                try Data(text.utf8).write(to: url)
                let file = try SceneImportSettings().read(url)
                let fresh = try check(file.snapshot)
                let stored = try reopen(file.snapshot)
                let reopened = try check(stored)
                XCTAssertEqual(reopened.objects, fresh.objects)
                XCTAssertEqual(reopened.materials, fresh.materials)
                if let saved = prior {
                    let before = try check(saved)
                    let plan = try SceneImportPlan.add([file], to: saved, replacing: [.init(edited: .replace)])
                    let report = try XCTUnwrap(plan.replacements.first)
                    XCTAssertEqual(Set(report.replaced), Set(before.objects))
                    XCTAssertTrue(report.missing.isEmpty && report.added.isEmpty)
                    let scene = try reopen(plan.snapshot)
                    let after = try check(scene)
                    XCTAssertEqual(after.objects, before.objects)
                    XCTAssertEqual(after.materials, before.materials)
                    prior = scene
                } else { prior = stored }
            }
        }
    }

    func testUSDMaterialAliasMissDoesNotHideOrBorrowAnotherSpelling() throws {
        let url = try sandbox().appendingPathComponent("Aliases.usda")
        let name = "Caf\u{e9}", absent = "Cafe\u{301}"
        let valid = paintedMesh("Alias", path: "/Copy/" + name)
        let missing = paintedMesh("Missing", path: "/Copy/" + absent)
        for firstMiss in [false, true] {
            let text = """
            #usda 1.0
            class Scope "Library" {
                \(previewMaterial(name, red: true, parent: "/Library"))
            }
            def Scope "Copy" (references = </Library>) {}
            \(firstMiss ? missing : valid)
            \(firstMiss ? valid : missing)
            \(paintedMesh("Source", path: "/Library/" + name))
            \(paintedMesh("MissingSource", path: "/Library/" + absent))
            """
            try Data(text.utf8).write(to: url)
            let scene = try reopen(SceneImportSettings().read(url).snapshot)
            func slot(_ object: String) throws -> MaterialID? {
                let part = try XCTUnwrap(scene.objects.values.first { $0.name == object })
                return try XCTUnwrap(part.kind.meshData).materialSlots.first.flatMap { $0 }
            }
            let material = try XCTUnwrap(slot("Source"))
            XCTAssertEqual(try slot("Alias"), material)
            XCTAssertNil(try slot("Missing"))
            XCTAssertNil(try slot("MissingSource"))
            XCTAssertEqual(scene.materials.count, 1)
        }
    }

    func testUSDReplacementUsesPrimPathsThroughReorderAndDisplayNameChanges() throws {
        for ext in ["usda", "usdz"] {
            let url = try sandbox().appendingPathComponent("Car.\(ext)")
            let first = try readCar(url, [("wheel_front", "Wheel", 1), ("wheel_rear", "Wheel", 2)])
            XCTAssertEqual(first.snapshot.objectOrder.compactMap { first.snapshot.objects[$0]?.name }, ["Car", "Wheel", "Wheel"])
            let scene = try reopen(SceneImportPlan.add([first], to: .makeEmpty(name: "Garage")).snapshot)
            let ids = scene.objectOrder.filter { scene.objects[$0]?.kind.meshData != nil }
            XCTAssertEqual(try widths(ids, in: scene), [1, 2])
            let reversed = try readCar(url, [("wheel_rear", "Wheel", 2), ("wheel_front", "Wheel", 1)])
            let same = try SceneImportPlan.add([reversed], to: scene, replacing: [.init()])
            XCTAssertEqual(try widths(ids, in: same.snapshot), [1, 2])
            XCTAssertFalse(try XCTUnwrap(same.replacements.first).changesAnything)
            let changed = try readCar(url, [("wheel_rear", "Rear", 7), ("wheel_front", "Front", 4)], staticOnly: true, title: "Auto")
            XCTAssertEqual(changed.snapshot.objectOrder.compactMap { changed.snapshot.objects[$0]?.name }, ["Auto", "Rear", "Front"])
            let plan = try SceneImportPlan.add([changed], to: scene, replacing: [.init()])
            let report = try XCTUnwrap(plan.replacements.first)
            XCTAssertEqual(Set(report.replaced), Set(ids))
            XCTAssertTrue(report.added.isEmpty && report.missing.isEmpty)
            XCTAssertEqual(try widths(ids, in: reopen(plan.snapshot)), [4, 7])
            XCTAssertEqual(ids.map { plan.snapshot.objects[$0]?.name }, ids.map { scene.objects[$0]?.name })
        }
    }

    func testUSDReplacementFollowsTheSurvivingPrimWhenItsGroupFolds() throws {
        let url = try sandbox().appendingPathComponent("Car.usda")
        let first = try readCar(url, [("wheel_front", "Wheel", 1), ("wheel_rear", "Wheel", 2)])
        let scene = try reopen(first.snapshot)
        let ids = scene.objectOrder.filter { scene.objects[$0]?.kind.meshData != nil }
        guard ids.count == 2 else { return XCTFail("Expected two wheel meshes.") }
        XCTAssertEqual(try widths(ids, in: scene), [1, 2])
        for (index, name) in ["wheel_front", "wheel_rear"].enumerated() {
            let remaining = try readCar(url, [(name, "Wheel", 6)])
            XCTAssertEqual(remaining.snapshot.objects.count, 1)
            XCTAssertEqual(remaining.snapshot.objects.values.first?.name, "Car")
            let plan = try SceneImportPlan.add([remaining], to: scene, replacing: [.init()])
            let report = try XCTUnwrap(plan.replacements.first)
            XCTAssertEqual(report.replaced, [ids[index]])
            XCTAssertTrue(report.missing.contains(ids[1 - index]))
            XCTAssertTrue(report.added.isEmpty)
            XCTAssertEqual(try widths(ids, in: plan.snapshot), index == 0 ? [6, 2] : [1, 6])
        }
        // Both files now fold to one object called Car. Changing the child
        // entirely must not replace the old wheel just because its group fits.
        let folded = try reopen(readCar(url, [("wheel_front", "Wheel", 1)]).snapshot)
        let unrelated = try readCar(url, [("spare", "Wheel", 9)])
        XCTAssertThrowsError(try SceneImportPlan.add([unrelated], to: scene, replacing: [.init()]))
        XCTAssertThrowsError(try SceneImportPlan.add([unrelated], to: folded, replacing: [.init()]))
    }

    func testUSDReplacementDistinguishesInstancesOfOneReferencedPrim() throws {
        let url = try sandbox().appendingPathComponent("Car.usda")
        let first = try readCar(url, [("front", "Wheel", 1), ("rear", "Wheel", 2)], referenced: true)
        let scene = try reopen(first.snapshot)
        let ids = scene.objectOrder.filter { scene.objects[$0]?.kind.meshData != nil }
        XCTAssertEqual(ids.map { scene.objects[$0]?.transform.translation.x }, [1, 2])
        let changed = try readCar(url, [("rear", "Wheel", 7), ("front", "Wheel", 4)], referenced: true)
        let plan = try SceneImportPlan.add([changed], to: scene, replacing: [.init()])
        XCTAssertEqual(ids.map { plan.snapshot.objects[$0]?.transform.translation.x }, [4, 7])
    }

    func testUSDReplacementRefusesLegacyDisplayIdentitiesAndDuplicatePrimPaths() throws {
        let url = try sandbox().appendingPathComponent("Car.usda")
        let initial = try readCar(url, [("wheel_front", "Wheel", 1), ("wheel_rear", "Wheel", 2)])
        let old = try reopen(initial.snapshot.rememberingImport(of: url))
        let changed = try readCar(url, [("wheel_rear", "Wheel", 5), ("wheel_front", "Wheel", 6)])
        XCTAssertThrowsError(try SceneImportPlan.add([changed], to: old, replacing: [.init()]))
        // Even a unique display name can spell another prim's absolute path.
        let misleading = try readCar(url, [("wheel_front", "/Car/wheel_rear", 1), ("wheel_rear", "/Car/wheel_front", 2)])
        let labels = try reopen(misleading.snapshot.rememberingImport(of: url))
        XCTAssertThrowsError(try SceneImportPlan.add([changed], to: labels, replacing: [.init()]))
        let duplicate = try readCar(url, [("wheel_rear", "Rear", 5), ("wheel_rear", "Front", 6)])
        XCTAssertThrowsError(try SceneImportPlan.add([duplicate], to: initial.snapshot, replacing: [.init()]))
    }

    func testUSDReplacementRefusesUnrelatedPrimWithSameLeaf() throws {
        let url = try sandbox().appendingPathComponent("Car.usda")
        for referenced in [false, true] {
            let original = try readCar(url, [("front", "Wheel", 1), ("rear", "Wheel", 2)], referenced: referenced)
            let scene = try reopen(original.snapshot)
            let changed = try readCar(url, [("front", "Wheel", 7), ("rear", "Wheel", 8)], referenced: referenced, group: "Bike")
            let before = scene.semanticHash()
            XCTAssertThrowsError(try SceneImportPlan.add([changed], to: scene, replacing: [.init()])) { error in
                XCTAssertTrue(error.localizedDescription.contains("USD parent"), "\(error)")
            }
            XCTAssertEqual(scene.semanticHash(), before)
        }
    }

    func testUSDReplacementStoresOneLocalComponentPerLevel() throws {
        let url = try sandbox().appendingPathComponent("Deep.usda")
        func bytes(_ depth: Int) throws -> Int {
            let name = String(repeating: "A", count: 20)
            var text = "#usda 1.0\n" + String(repeating: "def Xform \"\(name)\" {\n", count: depth)
            for i in 0..<12 { text += "def Cube \"\(name)_\(i)\" {}\n" }
            text += String(repeating: "}\n", count: depth)
            try Data(text.utf8).write(to: url)
            let read = try SceneImportSettings().read(url)
            let components = try XCTUnwrap(read.authoredNames)
            XCTAssertEqual(components.count, depth + 12)
            XCTAssertTrue(components.values.allSatisfy { $0.utf8.count <= 25 })
            let scene = try reopen(read.snapshot)
            let leaves = scene.objects.values.filter { $0.kind.meshData != nil }
            XCTAssertEqual(leaves.count, 12)
            let sizes = try leaves.map { object in
                let note = try XCTUnwrap(object.importSource)
                return try JSONEncoder().encode(note).count
            }
            return try XCTUnwrap(sizes.max())
        }
        let small = try bytes(16), medium = try bytes(32), deep = try bytes(64)
        XCTAssertLessThan(medium, 3 * small)
        // Bound a larger fanout without allocating thousands of meshes.
        XCTAssertLessThan(1200 * deep, 12 << 20)
    }

    func testUSDReplacementRepeatsAcrossTranslatedGroupFoldsBothWays() throws {
        let url = try sandbox().appendingPathComponent("Car.usda")
        func car(_ single: Bool, _ x: Int, _ width: Int) throws -> ExchangeImportResult {
            var wheels = [("front", "Wheel", width)]
            if !single { wheels.append(("rear", "Wheel", 2)) }
            return try readCar(url, wheels, x: x)
        }
        for single in [false, true] {
            var scene = try reopen(car(single, 10, 1).snapshot)
            let front = try XCTUnwrap(scene.objectOrder.first { scene.objects[$0]?.kind.meshData != nil })
            let parent = scene.objects[front]?.parentID
            let note = scene.objects[front]?.importSource?.part
            for (index, x) in [0, 10, 10, 12, 10].enumerated() {
                let fresh = try car(index < 3 ? !single : single, x, index + 3)
                let plan = try SceneImportPlan.add([fresh], to: scene, replacing: [.init()])
                let report = try XCTUnwrap(plan.replacements.first)
                XCTAssertTrue(report.replaced.contains(front))
                if index != 0 || !single { XCTAssertTrue(report.added.isEmpty) }
                scene = try reopen(plan.snapshot)
                XCTAssertEqual(scene.objects[front]?.parentID, parent)
                XCTAssertEqual(scene.objects[front]?.importSource?.part, note)
                XCTAssertEqual(try widths([front], in: scene), [Double(index + 3)])
                XCTAssertEqual(scene.worldMatrix(objectID: front).columns.3.x, Double(x), accuracy: 1e-6)
                XCTAssertEqual(scene.objects.values.filter { $0.kind.meshData != nil }.count, 2)
            }
        }
    }

    func testUSDReplacementPreservesKeptAndLockedCopiesAcrossFolds() throws {
        let url = try sandbox().appendingPathComponent("Car.usda")
        let original = try readCar(url, [("front", "Wheel", 1), ("rear", "Wheel", 2)], x: 10)
        var scene = try reopen(original.snapshot)
        func apply(_ command: DocumentCommand) throws {
            scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        }
        let front = try XCTUnwrap(scene.objectOrder.first { scene.objects[$0]?.kind.meshData != nil })
        try apply(.duplicateObjects(objectIDs: [front], linked: false, offset: [0, 0, 2]))
        let kept = try XCTUnwrap(scene.objectOrder.last)
        let id = try XCTUnwrap(scene.objects[kept]?.kind.meshData?.meshID), mesh = try XCTUnwrap(scene.meshes[id])
        let wider = try mesh.rebuildingWithPositions(mesh.vertices.map { SIMD3($0.position.x * 8, $0.position.y, $0.position.z) }).get()
        try apply(.replaceMesh(meshID: id, newMesh: wider.clone(withNewID: id), label: "Wider"))
        try apply(.duplicateObjects(objectIDs: [front], linked: false, offset: [0, 0, 4]))
        let locked = try XCTUnwrap(scene.objectOrder.last)
        try apply(.setLocked(objectIDs: [locked], locked: true))
        let single = try readCar(url, [("front", "Wheel", 3)], x: 10)
        let result = try SceneImportPlan.add([single], to: scene, replacing: [.init(edited: .keep)])
        scene = try reopen(result.snapshot)
        XCTAssertEqual(try widths([front, kept, locked], in: scene), [3, 8, 1])
        try apply(.setLocked(objectIDs: [locked], locked: false))
        let revised = try readCar(url, [("front", "Wheel", 4)], x: 12)
        let again = try SceneImportPlan.add([revised], to: scene, replacing: [.init(edited: .replace)])
        XCTAssertEqual(try widths([front, kept, locked], in: again.snapshot), [4, 4, 4])
        XCTAssertEqual([front, kept, locked].map { again.snapshot.worldMatrix(objectID: $0).columns.3.z }, [0, 2, 4])
        XCTAssertEqual([front, kept, locked].map { again.snapshot.worldMatrix(objectID: $0).columns.3.x }, [12, 12, 12])
    }

    func testUSDReplacementRefusesUnsafeFoldBeforeChangingEitherSnapshot() throws {
        let url = try sandbox().appendingPathComponent("Car.usda")
        let single = try readCar(url, [("front", "Wheel", 1)], x: 10)
        let saved = try reopen(single.snapshot)
        let wheels = [("front", "Wheel", 4), ("rear", "Wheel", 2)]
        let offset = try readCar(url, wheels, x: 12, frontOffset: 2)
        let before = saved.semanticHash(), source = offset.snapshot.semanticHash()
        XCTAssertThrowsError(try SceneImportPlan.add([offset], to: saved, replacing: [.init(edited: .replace)]))
        XCTAssertEqual(saved.semanticHash(), before)
        XCTAssertEqual(offset.snapshot.semanticHash(), source)
    }

    func testUSDReplacementRefusesFoldWithReparentedLockedCopy() throws {
        let url = try sandbox().appendingPathComponent("Car.usda")
        let original = try readCar(url, [("front", "Wheel", 1), ("rear", "Wheel", 2)], x: 10)
        var scene = original.snapshot
        let front = try XCTUnwrap(scene.objectOrder.first { scene.objects[$0]?.kind.meshData != nil })
        let duplicate = DocumentCommand.duplicateObjects(objectIDs: [front], linked: false)
        scene = try DocumentReducer.apply(command: duplicate, to: scene, selection: .init()).get().snapshot
        let copy = try XCTUnwrap(scene.objectOrder.last)
        let detach = DocumentCommand.reparentObject(objectID: copy, newParentID: nil)
        scene = try DocumentReducer.apply(command: detach, to: scene, selection: .init()).get().snapshot
        scene = try DocumentReducer.apply(command: .setLocked(objectIDs: [copy], locked: true), to: scene, selection: .init()).get().snapshot
        scene = try reopen(scene)
        XCTAssertNil(scene.objects[copy]?.parentID)
        XCTAssertEqual(scene.objects[copy]?.importSource?.part, scene.objects[front]?.importSource?.part)
        let single = try readCar(url, [("front", "Wheel", 7)], x: 12)
        let before = scene.semanticHash(), source = single.snapshot.semanticHash()
        XCTAssertThrowsError(try single.replacement(in: scene, .init(edited: .keep)))
        XCTAssertThrowsError(try SceneImportPlan.add([single], to: scene, replacing: [.init(edited: .replace)]))
        XCTAssertEqual(scene.semanticHash(), before)
        XCTAssertEqual(single.snapshot.semanticHash(), source)
        XCTAssertEqual(try widths([front, copy], in: scene), [1, 1])
    }

    private func readAssembly(_ url: URL, x: Int, parts: String, anchor: Bool = false, depth: Int = 0) throws -> ExchangeImportResult {
        let wrappers = String(repeating: "def Xform \"ABCDEFGHIJKLMNOPQRST\" {\n", count: depth)
        let text = """
        #usda 1.0
        (
            upAxis = "Y"
            metersPerUnit = 1
        )
        \(wrappers)
        def Xform "Car" {
            double3 xformOp:translate = (\(x),0,0)
            uniform token[] xformOpOrder = ["xformOp:translate"]
            \(parts)
        }
        \(anchor ? "def Cube \"Anchor\" {}" : "")
        \(String(repeating: "}\n", count: depth))
        """
        try Data(text.utf8).write(to: url)
        return try SceneImportSettings().read(url)
    }

    func testUSDReplacementAttachesANewSoleMeshToTheRetainedGroup() throws {
        let url = try sandbox().appendingPathComponent("Car.usda")
        let rear = #"def Cube "rear" {}"#
        let original = try readAssembly(url, x: 10, parts: "def Cube \"front\" {}\n" + rear, anchor: true)
        let first = try readAssembly(url, x: 12, parts: #"def Cube "spare" { double size = 8 }"#, anchor: true)
        let second = try readAssembly(url, x: 15, parts: "def Cube \"spare\" { double size = 9 }\n" + rear, anchor: true)
        let group = try XCTUnwrap(original.snapshot.objects.values.first { $0.name == "Car" }).id
        // Anchor is the common shape even when all of Car's children change.
        for move in [false, true] {
            for lock in [false, true] {
                var start = original.snapshot
                if move {
                    let command = DocumentCommand.setTransform(objectID: group, transform: Transform(translation: [34, 0, 0]))
                    start = try DocumentReducer.apply(command: command, to: start, selection: .init()).get().snapshot
                }
                if lock {
                    start = try DocumentReducer.apply(command: .setLocked(objectIDs: [group], locked: true), to: start, selection: .init()).get().snapshot
                }
                let saved = try reopen(start)
                for (addFirst, addSecond) in [(true, true), (false, true), (true, false), (false, false)] {
                    var scene = saved, spare: ObjectID?
                    for (read, x, width, add) in [(first, 12, 8, addFirst), (second, 15, 9, addSecond), (first, 12, 8, false)] {
                        let plan = try SceneImportPlan.add([read], to: scene, replacing: [.init(edited: .keep, addsNew: add)])
                        let report = try XCTUnwrap(plan.replacements.first)
                        XCTAssertTrue(report.matched.contains(group))
                        XCTAssertEqual(report.added.count, add && spare == nil ? 1 : 0)
                        if let added = report.added.first { spare = added }
                        scene = plan.snapshot
                        let expected = Double(move ? 34 : (lock ? 10 : x))
                        XCTAssertEqual(scene.worldMatrix(objectID: group).columns.3.x, expected, accuracy: 1e-6)
                        XCTAssertEqual(scene.objects.values.filter { $0.kind.meshData != nil }.count, spare == nil ? 3 : 4)
                        if let spare {
                            XCTAssertEqual(scene.objects[spare]?.parentID, group)
                            XCTAssertEqual(scene.worldMatrix(objectID: spare).columns.3.x, expected, accuracy: 1e-6)
                            XCTAssertEqual(try widths([spare], in: scene), [Double(width)])
                        }
                        if x == 12 && add { scene = try reopen(scene) }
                    }
                }
            }
        }
    }

    func testUSDReplacementRefusesNewFoldWhenOnlyTheTailOfItsPathIsVisible() throws {
        let url = try sandbox().appendingPathComponent("Deep.usda")
        let start = try readAssembly(url, x: 10, parts: "def Cube \"front\" {}\ndef Cube \"rear\" {}", anchor: true, depth: 50)
        let single = try readAssembly(url, x: 12, parts: #"def Cube "spare" {}"#, anchor: true, depth: 50)
        var saved = start.snapshot
        let group = try XCTUnwrap(saved.objects.values.first { $0.name == "Car" }).id
        saved.objects[group]?.transform = Transform(translation: [34, 0, 0])
        let scene = try reopen(saved), before = scene.semanticHash()
        XCTAssertThrowsError(try SceneImportPlan.add([single], to: scene, replacing: [.init()]))
        XCTAssertEqual(scene.semanticHash(), before)
    }

    func testUSDReplacementRefusesConflictingFoldedAndSeparateGroups() throws {
        let url = try sandbox().appendingPathComponent("Car.usda")
        let front = #"def Cube "front" {}"#
        let one = try readAssembly(url, x: 10, parts: front, anchor: true)
        let two = try readAssembly(url, x: 12, parts: front + "\ndef Cube \"rear\" {}", anchor: true)
        let spare = try readAssembly(url, x: 15, parts: #"def Cube "spare" {}"#, anchor: true)
        let expanded = try SceneImportPlan.add([two], to: one.snapshot, replacing: [.init()]).snapshot
        let folded = try XCTUnwrap(one.snapshot.objects.values.first { $0.name == "Car" }).id
        let separate = try XCTUnwrap(expanded.objects.values.first { $0.kind.meshData == nil }).id
        for (original, group, changes) in [(one.snapshot, folded, [spare, two]), (expanded, separate, [one, two])] {
            var saved = original
            saved.objects[group]?.locked = true
            let scene = try reopen(saved), before = scene.semanticHash()
            for incoming in changes {
                XCTAssertThrowsError(try SceneImportPlan.add([incoming], to: scene, replacing: [.init(edited: .replace)]))
                XCTAssertEqual(scene.semanticHash(), before)
            }
        }
    }

    private func badgeGroup(_ x: Int, size: Int, offset: Int = 0, knob: Bool = false) -> String {
        """
        def Xform "Fixtures" {
            double3 xformOp:translate = (\(x),0,0)
            uniform token[] xformOpOrder = ["xformOp:translate"]
            def Cube "Badge" {
                double size = \(size)
                double3 xformOp:translate = (\(offset),0,0)
                uniform token[] xformOpOrder = ["xformOp:translate"]
            }
            \(knob ? "def Cube \"Knob\" {}" : "")
        }
        """
    }

    func testUSDReplacementSeparatesSiblingsFromChildrenOfTheMesh() throws {
        let url = try sandbox().appendingPathComponent("Car.usda")
        let sibling = try readAssembly(url, x: 10, parts: "def Cube \"front\" {}\n" + badgeGroup(3, size: 7))
        let nested = try readAssembly(url, x: 12, parts: "def Cube \"front\" {\n\(badgeGroup(6, size: 8))\n}")
        let both = try readAssembly(url, x: 15, parts: """
        \(badgeGroup(9, size: 10))
        def Cube "front" {
            \(badgeGroup(6, size: 8))
        }
        """)
        let changed = try readAssembly(url, x: 20, parts: """
        def Cube "front" {
            \(badgeGroup(1, size: 12))
        }
        \(badgeGroup(4, size: 11))
        """)
        for (initial, other) in [(sibling, nested), (nested, sibling)] {
            let saved = try reopen(initial.snapshot)
            let front = try XCTUnwrap(saved.objects.values.first { $0.name == "front" }).id
            let before = saved.semanticHash(), source = other.snapshot.semanticHash()
            for add in [false, true] {
                XCTAssertThrowsError(try SceneImportPlan.add([other], to: saved, replacing: [.init(edited: .replace, addsNew: add)]))
                XCTAssertEqual(saved.semanticHash(), before)
                XCTAssertEqual(other.snapshot.semanticHash(), source)
                let plan = try SceneImportPlan.add([both], to: saved, replacing: [.init(edited: .keep, addsNew: add)])
                XCTAssertEqual(plan.replacements.first?.added.count, add ? 1 : 0)
                let reopened = try reopen(plan.snapshot)
                let again = try SceneImportPlan.add([changed], to: reopened, replacing: [.init(addsNew: add)])
                XCTAssertEqual(again.replacements.first?.added.count, 0)
                let after = again.snapshot
                let badges = after.objects.values.filter { $0.kind.meshData != nil && $0.id != front }
                XCTAssertEqual(badges.count, add ? 2 : 1)
                for badge in badges {
                    let parent = try XCTUnwrap(badge.parentID.flatMap { after.objects[$0] })
                    let child = parent.kind.meshData != nil
                    XCTAssertEqual(try widths([badge.id], in: after), [child ? 12 : 11])
                    XCTAssertEqual(after.worldMatrix(objectID: badge.id).columns.3.x, child ? 21 : 24, accuracy: 1e-6)
                }
            }
        }
    }

    func testUSDReplacementRefusesLegacyFoldedAncestorBeforeAddingAnotherBadge() throws {
        let url = try sandbox().appendingPathComponent("Car.usda")
        let initial = try readAssembly(url, x: 10, parts: "def Cube \"front\" {}\n" + badgeGroup(3, size: 7))
        let incoming = try readAssembly(url, x: 12, parts: "def Cube \"front\" {}\ndef Cube \"rear\" {}\n" + badgeGroup(6, size: 8, offset: 1))
        // The old reader placed the sibling under the folded front. Its
        // source note is indistinguishable from a true child of front.
        var old = initial.snapshot
        let badge = try XCTUnwrap(old.objects.values.first { $0.name == "Fixtures" }).id
        old.objects[badge]?.importSource?.part = #""Car"."front"/"Fixtures"."Badge""#
        let legacy = try reopen(old)
        XCTAssertThrowsError(try initial.replacement(in: legacy))
        for original in [initial.snapshot, old] {
            let saved = try reopen(original), before = saved.semanticHash()
            for add in [true, false] {
                XCTAssertThrowsError(try SceneImportPlan.add([incoming], to: saved, replacing: [.init(edited: .replace, addsNew: add)]))
                XCTAssertEqual(saved.semanticHash(), before)
                XCTAssertEqual(try widths([badge], in: saved), [7])
            }
        }
    }

    func testUSDReplacementKeepsOneBadgeWhenBothGroupsChange() throws {
        let url = try sandbox().appendingPathComponent("Car.usda")
        let single = try readAssembly(url, x: 10, parts: "def Cube \"front\" {}\n" + badgeGroup(3, size: 7))
        let split = try readAssembly(url, x: 12, parts: "def Cube \"front\" {}\ndef Cube \"rear\" {}\n" + badgeGroup(6, size: 8, knob: true))
        for (initial, other) in [(single, split), (split, single)] {
            let saved = try reopen(initial.snapshot)
            let id = try XCTUnwrap(saved.objects.values.first { $0.kind.meshData != nil && ["Badge", "Fixtures"].contains($0.name) }).id
            for add in [true, false] {
                var scene = saved
                for next in [other, other, initial] {
                    let plan = try SceneImportPlan.add([next], to: scene, replacing: [.init(edited: .replace, addsNew: add)])
                    XCTAssertTrue(try XCTUnwrap(plan.replacements.first).matched.contains(id))
                    scene = try reopen(plan.snapshot)
                    let expectedCount = add || initial.snapshot.objects.count == split.snapshot.objects.count ? 4 : 2
                    XCTAssertEqual(scene.objects.values.filter { $0.kind.meshData != nil }.count, expectedCount)
                    let isSplit = next.snapshot.objects.count == split.snapshot.objects.count
                    XCTAssertEqual(try widths([id], in: scene), [isSplit ? 8 : 7])
                    XCTAssertEqual(scene.worldMatrix(objectID: id).columns.3.x, isSplit ? 18 : 13, accuracy: 1e-6)
                }
            }
        }
    }

    func testUSDReplacementKeepsEditedBadgeUntilReplacementIsChosen() throws {
        let url = try sandbox().appendingPathComponent("Car.usda")
        let top = "def Cube \"front\" {}\n"
        let start = try readAssembly(url, x: 10, parts: top + badgeGroup(3, size: 7))
        let changed = try readAssembly(url, x: 12, parts: top + badgeGroup(6, size: 8, knob: true))
        let badge = try XCTUnwrap(start.snapshot.objects.values.first { $0.name == "Fixtures" })
        let id = try XCTUnwrap(badge.kind.meshData?.meshID)
        let original = try XCTUnwrap(start.snapshot.meshes[id])
        let scale = Transform(scale: SIMD3(repeating: 17.0 / 7.0))
        let wider = try original.applyTransform(scale.matrix).get().mesh
        XCTAssertEqual(wider.uvLayers, original.uvLayers)
        XCTAssertEqual(wider.uvCoordinates(), original.uvCoordinates())
        let edit = DocumentCommand.replaceMesh(meshID: id, newMesh: wider, label: "Wide badge")
        let saved = try DocumentReducer.apply(command: edit, to: start.snapshot, selection: .init()).get().snapshot
        let kept = try SceneImportPlan.add([changed], to: saved, replacing: [.init(edited: .keep)])
        XCTAssertEqual(kept.replacements.first?.edited, [badge.id])
        XCTAssertEqual(try widths([badge.id], in: kept.snapshot), [17])
        let take = try SceneImportPlan.add([changed], to: reopen(kept.snapshot), replacing: [.init(edited: .replace)])
        XCTAssertEqual(take.replacements.first?.added.count, 0)
        XCTAssertEqual(try widths([badge.id], in: take.snapshot), [8])
        XCTAssertEqual(take.snapshot.worldMatrix(objectID: badge.id).columns.3.x, 18, accuracy: 1e-6)
    }

    // A separate common shape makes replacement eligible. In particular there is
    // no second child keeping Panel open in the scale-only transition.
    private let pulse: [(Double, Int)] = [(0, 0), (12, 4), (24, 0), (36, 4), (48, 0)]

    private func motionPanel(_ url: URL, x: Int = 3, group: [(Double, Int)] = [], key: [(Double, Int)] = [],
                             power: [(Double, Int)] = [], fill: [(Double, Int)]? = nil, rate: Int = 24,
                             end: Int = 48, fps: Int = 24) throws -> ExchangeImportResult {
        func placement(_ rest: Int, _ keys: [(Double, Int)]) -> String {
            let values = keys.map { "\($0.0): (\(rest + $0.1),0,0)" }.joined(separator: ", ")
            return """
            double3 xformOp:translate = (\(rest),0,0)
            \(keys.isEmpty ? "" : "double3 xformOp:translate.timeSamples = { \(values) }")
            uniform token[] xformOpOrder = ["xformOp:translate"]
            """
        }
        let levels = power.map { "\($0.0): \(17 + 10 * $0.1)" }.joined(separator: ", ")
        let sibling = fill.map { "def RectLight \"Fill\" {\n\(placement(2, $0))\n}" } ?? ""
        let text = """
        #usda 1.0
        (
            defaultPrim = "Scene"
            upAxis = "Y"
            metersPerUnit = 1
            framesPerSecond = \(fps)
            timeCodesPerSecond = \(rate)
            startTimeCode = 0
            endTimeCode = \(end)
        )
        def Xform "Scene" {
            def Cube "Anchor" {}
            def Xform "Panel" {
                \(placement(x, group))
                def RectLight "Key" {
                    float inputs:intensity = 17
                    \(levels.isEmpty ? "" : "float inputs:intensity.timeSamples = { \(levels) }")
                    \(key.isEmpty ? "" : placement(0, key))
                }
                \(sibling)
            }
        }
        """
        try Data(text.utf8).write(to: url)
        return try SceneImportSettings().read(url)
    }

    private func checkLightFrames(_ scene: DocumentSnapshot, against file: DocumentSnapshot) throws {
        let evaluator = SceneEvaluator()
        let lights = file.objects.values.filter { $0.kind.lightData != nil }
        XCTAssertFalse(lights.isEmpty)
        for halfFrame in 0...96 {
            let tick = TimeClock.frameToTicks(frame: halfFrame, fps: 48)
            let expected = evaluator.evaluate(snapshot: file, clipID: file.renderSettings.activeClipID, tick: tick, quality: .full)
            let actual = evaluator.evaluate(snapshot: scene, clipID: scene.renderSettings.activeClipID, tick: tick, quality: .full)
            for lamp in lights {
                let id = try XCTUnwrap(scene.objects.values.first { $0.importSource?.part == lamp.importSource?.part }?.id)
                let a = try XCTUnwrap(actual.lights.first { $0.objectID == id })
                let b = try XCTUnwrap(expected.lights.first { $0.objectID == lamp.id })
                XCTAssertEqual(a.worldPosition, b.worldPosition, "tick \(tick)")
                XCTAssertEqual(a.intensity, b.intensity, "tick \(tick)")
            }
        }
    }

    func testUSDReplacementRefusesMixedLightMotionAndChangedTiming() throws {
        let url = try sandbox().appendingPathComponent("Motion.usda")
        let reverse = pulse.map { ($0.0, -$0.1) }
        let keyed = try motionPanel(url, key: pulse, fill: [])
        let scene = try reopen(keyed.snapshot)
        let moved = try motionPanel(url, x: 12, key: reverse, fill: [])
        XCTAssertThrowsError(try moved.replacement(in: scene)) { error in
            XCTAssertTrue(error.localizedDescription.contains("animation"), "\(error)")
            XCTAssertTrue(error.localizedDescription.contains("new copy"), "\(error)")
        }
        try assertRefusedPlacement(moved, in: scene)
        try assertRefusedPlacement(motionPanel(url, x: 12, fill: []), in: scene)
        let group = try motionPanel(url, group: pulse, fill: [])
        try assertRefusedPlacement(group, in: scene)
        try assertRefusedPlacement(keyed, in: reopen(group.snapshot))
        let sole = try reopen(motionPanel(url, group: pulse).snapshot)
        try assertRefusedPlacement(motionPanel(url, group: pulse.filter { $0.0 != 24 }), in: sole)
        try assertRefusedPlacement(motionPanel(url, group: pulse, rate: 48), in: sole)
        try assertRefusedPlacement(motionPanel(url), in: sole)
        let plain = try reopen(motionPanel(url).snapshot)
        let half = try motionPanel(url, group: [(0, 0), (23, 0), (23.5, 9), (24, 0), (48, 0)])
        let peak = TimeClock.frameToTicks(frame: 47, fps: 48)
        let track = try XCTUnwrap(half.snapshot.clips.values.first?.tracks.first)
        XCTAssertEqual(track.keyframes.first { $0.tick == peak }?.value, .vec3([12, 0, 0]))
        try assertRefusedPlacement(half, in: plain)
        let bright = try motionPanel(url, power: pulse)
        try assertRefusedPlacement(bright, in: plain)
        let saved = try reopen(bright.snapshot)
        try assertRefusedPlacement(motionPanel(url, power: reverse), in: saved)
        try assertRefusedPlacement(motionPanel(url, x: 12, power: pulse), in: saved)
    }

    func testUSDReplacementRetainsLightKeysAtEquivalentTimesAndMovesTheirStaticParent() throws {
        let url = try sandbox().appendingPathComponent("Motion.usda")
        let first = try motionPanel(url, key: pulse, power: pulse, fill: [])
        var scene = try reopen(first.snapshot)
        let doubled = pulse.map { ($0.0 * 2, $0.1) }
        for file in [try motionPanel(url, key: pulse, power: pulse, fill: []),
                     try motionPanel(url, key: doubled, power: doubled, fill: [], rate: 48, end: 96),
                     try motionPanel(url, x: 12, key: pulse, power: pulse, fill: [], fps: 48)] {
            let plan = try SceneImportPlan.add([file], to: scene, replacing: [.init()])
            scene = try reopen(plan.snapshot)
            XCTAssertEqual(scene.clips, first.snapshot.clips)
            XCTAssertEqual(scene.renderSettings.activeClipID, first.snapshot.renderSettings.activeClipID)
            try checkLightFrames(scene, against: file.snapshot)
        }
    }

    func testUSDReplacementSkipsOnlyOmittedNewLightAnimation() throws {
        let url = try sandbox().appendingPathComponent("Motion.usda")
        let scene = try reopen(motionPanel(url).snapshot)
        let added = try motionPanel(url, fill: pulse)
        let before = scene.semanticHash(), incoming = added.snapshot.semanticHash()
        XCTAssertThrowsError(try added.replacement(in: scene))
        XCTAssertThrowsError(try SceneImportPlan.add([added], to: scene, replacing: [.init()]))
        XCTAssertEqual(scene.semanticHash(), before)
        XCTAssertEqual(added.snapshot.semanticHash(), incoming)
        let plan = try SceneImportPlan.add([added], to: scene, replacing: [.init(addsNew: false)])
        let stored = try reopen(plan.snapshot)
        XCTAssertEqual(stored.objectOrder, scene.objectOrder)
        XCTAssertTrue(stored.clips.isEmpty)
        try checkLightFrames(stored, against: scene)
        let pair = try motionPanel(url, fill: [])
        let split = try reopen(SceneImportPlan.add([pair], to: scene, replacing: [.init()]).snapshot)
        try assertRefusedPlacement(added, in: split)
        try assertRefusedPlacement(motionPanel(url, group: pulse), in: split)
    }

    private func numericPanel(_ url: URL, lens: String?, power: Bool = false, x: Int = 3,
                              group: String = "", focal: Int = 35, support: Bool = true,
                              intensity: Int = 5, exposure: Int = 1, size: Int = 2) throws -> ExchangeImportResult {
        let eye = lens.map { samples in
            """
            def Camera "Lens" {
                float focalLength = \(focal)
                float horizontalAperture = 36
                float horizontalApertureOffset = 0
                float verticalApertureOffset = 0
                float focusDistance = 4
                float fStop = 2
                \(samples)
            }
            """
        } ?? ""
        let stage = """
        #usda 1.0
        (
            metersPerUnit = 1
            upAxis = "Y"
            startTimeCode = 0
            endTimeCode = 24
            timeCodesPerSecond = 24
            framesPerSecond = 24
        )
        def Cube "Anchor" { double size = \(size) }
        def Xform "Panel" {
            double3 xformOp:translate = (\(x),0,0)
            \(group)
            uniform token[] xformOpOrder = ["xformOp:translate"]
            \(support ? "def Cube \"Support\" {}" : "")
            \(eye)
        }
        def RectLight "Lamp" {
            float inputs:intensity = \(intensity)
            float inputs:exposure = \(exposure)
            \(power ? "float inputs:intensity.timeSamples = {-1:5,0:20}\nfloat inputs:exposure.timeSamples = {11:2}" : "")
        }
        """
        try Data(stage.utf8).write(to: url)
        return try SceneImportSettings().read(url)
    }

    // The sample before the playback range leaves a single constant override for frames 0...24.
    private var numericLens: String {
        """
        float focalLength.timeSamples = {-1:35,0:70}
        float horizontalAperture.timeSamples = {10:18,12:18}
        float horizontalApertureOffset.timeSamples = {11:4.5}
        float verticalApertureOffset.timeSamples = {11:-2.25}
        float focusDistance.timeSamples = {11:9}
        float fStop.timeSamples = {11:4}
        """
    }

    private func numericValues(_ scene: DocumentSnapshot) throws -> [[Double]] {
        let lens = try XCTUnwrap(scene.objects.values.first { $0.kind.cameraData != nil })
        let camera = try XCTUnwrap(lens.kind.cameraData)
        guard case .perspective(let rest) = camera.projection else { return [] }
        let lamp = try XCTUnwrap(scene.objects.values.first { $0.kind.lightData != nil })
        let power = try XCTUnwrap(lamp.kind.lightData?.intensity)
        return try (0...48).map { half in
            let tick = TimeClock.frameToTicks(frame: half, fps: 48)
            let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: scene.renderSettings.activeClipID, tick: tick)
            let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
            let optics = CameraOptics.evaluated(camera.optics, of: lens.id, pose: pose, worldMatrices: worlds)
            let focus = try XCTUnwrap(optics.focus)
            let x = try XCTUnwrap(worlds[lens.id])[3].x
            return [pose.cameraFocalLengths[lens.id] ?? rest, optics.shiftX, optics.shiftY, focus.distance,
                    focus.fStop, pose.lightIntensities[lamp.id] ?? power, x]
        }
    }

    func testUSDReplacementReportsRetainedDefaultBrightness() throws {
        let url = try sandbox().appendingPathComponent("Lights.USDA")
        let original = try numericPanel(url, lens: "")
        let scene = try reopen(original.snapshot)
        let lamp = try XCTUnwrap(scene.objects.values.first { $0.kind.lightData != nil })
        let file = try numericPanel(url, lens: "", intensity: 20, exposure: 2)
        XCTAssertEqual(file.snapshot.objects.values.compactMap { $0.kind.lightData?.intensity }, [80])
        for policy in ImportReplacement.Edited.allCases {
            for adds in [false, true] {
                let choice = SceneImportReplace(edited: policy, addsNew: adds)
                let preview = try XCTUnwrap(file.replacement(in: scene, choice))
                XCTAssertFalse(preview.changesAnything)
                XCTAssertEqual(preview.keptLightIntensities, [lamp.id])
                XCTAssertEqual(preview.lines.map(\.symbol), ["lightbulb"])
                let notice = try XCTUnwrap(preview.lines.first?.text)
                for detail in [lamp.name, "brightness", "Add Another Copy"] {
                    XCTAssertTrue(notice.contains(detail), notice)
                }
                let plan = try SceneImportPlan.add([file], to: scene, replacing: [choice])
                XCTAssertEqual(plan.replacements.first?.lines.map(\.text), preview.lines.map(\.text))
                XCTAssertEqual(try reopen(plan.snapshot).objects[lamp.id]?.kind.lightData?.intensity, 10)
            }
        }
        for same in [original, try numericPanel(url, lens: "", intensity: 10, exposure: 0)] {
            let equal = try XCTUnwrap(same.replacement(in: scene))
            XCTAssertTrue(equal.keptLightIntensities.isEmpty)
            XCTAssertEqual(equal.lines.map(\.symbol), ["checkmark.circle"])
            XCTAssertFalse(equal.lines.contains { $0.text.contains("Nothing has changed in this file") })
        }
        let added = try reopen(SceneImportPlan.add([file], to: scene).snapshot)
        XCTAssertEqual(added.objects.values.compactMap { $0.kind.lightData?.intensity }.sorted(), [10, 80])
        let reverse = try XCTUnwrap(original.replacement(in: added))
        XCTAssertEqual(reverse.keptLightIntensities.count, 1)
        XCTAssertEqual(added.objects[try XCTUnwrap(reverse.keptLightIntensities.first)]?.kind.lightData?.intensity, 80)
    }

    func testUSDReplacementReportsLocalBrightnessAlongsideMovesAndShapes() throws {
        let url = try sandbox().appendingPathComponent("Panel.usda")
        let original = try numericPanel(url, lens: "")
        let scene = try reopen(original.snapshot)
        let lamp = try XCTUnwrap(scene.objects.values.first { $0.kind.lightData != nil })
        var data = try XCTUnwrap(lamp.kind.lightData)
        data.intensity = 45
        let edit = DocumentCommand.updateLight(objectID: lamp.id, light: data)
        let local = try reopen(DocumentReducer.apply(command: edit, to: scene, selection: .init()).get().snapshot)
        XCTAssertEqual(try original.replacement(in: local)?.keptLightIntensities, [lamp.id])
        let file = try numericPanel(url, lens: "", x: 12, exposure: 4, size: 4)
        let mixed = try SceneImportPlan.add([file], to: local, replacing: [.init(edited: .replace)])
        let report = try XCTUnwrap(mixed.replacements.first)
        XCTAssertTrue(report.changesAnything)
        XCTAssertEqual(report.replaced.count, 1)
        XCTAssertEqual(report.moved.count, 1)
        XCTAssertEqual(report.keptLightIntensities, [lamp.id])
        XCTAssertTrue(report.lines.contains { $0.symbol == "lightbulb" })
        let stored = try reopen(mixed.snapshot)
        XCTAssertEqual(stored.objects[lamp.id]?.kind.lightData, data)
        XCTAssertEqual(try widths(report.replaced, in: stored), [4])
        XCTAssertEqual(stored.worldMatrix(objectID: try XCTUnwrap(report.moved.first))[3].x, 12)
        XCTAssertEqual(try file.replacement(in: stored)?.lines.map(\.symbol), ["lightbulb"])

        // The notice cannot override the existing camera and animation safeguards.
        try assertRefusedPlacement(numericPanel(url, lens: "", focal: 70, intensity: 40), in: local)
        try assertRefusedPlacement(numericPanel(url, lens: "", power: true, intensity: 30), in: local)
    }

    func testUSDReplacementChecksUntimedOpticsAndKeepsLocalCameraControls() throws {
        let url = try sandbox().appendingPathComponent("Static.usda")
        let original = try numericPanel(url, lens: "")
        let scene = try reopen(original.snapshot)
        let lens = try XCTUnwrap(scene.objects.values.first { $0.kind.cameraData != nil })
        var camera = try XCTUnwrap(lens.kind.cameraData)
        camera.showSafeFrame.toggle()
        let edit = DocumentCommand.updateCamera(objectID: lens.id, camera: camera)
        let local = try reopen(DocumentReducer.apply(command: edit, to: scene, selection: .init()).get().snapshot)
        let moved = try numericPanel(url, lens: "", x: 12)
        let kept = try SceneImportPlan.add([moved], to: local, replacing: [.init()])
        let stored = try reopen(kept.snapshot)
        XCTAssertEqual(stored.objects[lens.id]?.kind.cameraData, camera)
        XCTAssertEqual(stored.worldMatrix(objectID: lens.id)[3].x, 12)
        let changed = try numericPanel(url, lens: "", focal: 70)
        try assertRefusedPlacement(changed, in: scene)
        try assertRefusedPlacement(original, in: reopen(changed.snapshot))
    }

    func testUSDReplacementChecksCameraTracksAndPropertyOnlyTakesBothWays() throws {
        let url = try sandbox().appendingPathComponent("Take.usda")
        let plain = try numericPanel(url, lens: "")
        let start = try reopen(plain.snapshot)
        for samples in ["float focalLength.timeSamples = {-1:35,0:70}",
                        "float fStop.timeSamples = {-1:2,0:4}", numericLens] {
            let keyed = try numericPanel(url, lens: samples)
            let stored = try reopen(keyed.snapshot)
            let clip = try XCTUnwrap(stored.clips.values.first)
            if samples.hasPrefix("float fStop") {
                XCTAssertTrue(clip.tracks.isEmpty)
                XCTAssertEqual(stored.propertyAnimation?.curves.map(\.target.channel), [.cameraFStop])
            }
            try assertRefusedPlacement(keyed, in: start)
            try assertRefusedPlacement(plain, in: stored)
            let same = try numericPanel(url, lens: samples)
            let next = try SceneImportPlan.add([same], to: stored, replacing: [.init()])
            XCTAssertEqual(try reopen(next.snapshot).semanticHash(), stored.semanticHash())
        }
        let absent = try reopen(numericPanel(url, lens: nil).snapshot)
        let added = try numericPanel(url, lens: numericLens)
        XCTAssertThrowsError(try added.replacement(in: absent))
        XCTAssertThrowsError(try SceneImportPlan.add([added], to: absent, replacing: [.init()]))
        let skipped = try SceneImportPlan.add([added], to: absent, replacing: [.init(addsNew: false)])
        XCTAssertEqual(try reopen(skipped.snapshot).semanticHash(), absent.semanticHash())
    }

    func testUSDReplacementChecksEveryOpticalChannelAlongsideLampKeys() throws {
        let url = try sandbox().appendingPathComponent("Optics.usda")
        let start = try reopen(numericPanel(url, lens: numericLens, power: true).snapshot)
        let moved = try numericPanel(url, lens: numericLens, power: true, x: 12)
        let plan = try SceneImportPlan.add([moved], to: start, replacing: [.init()])
        let stored = try reopen(plan.snapshot)
        XCTAssertEqual(stored.clips, start.clips)
        XCTAssertEqual(stored.propertyAnimation, start.propertyAnimation)
        let values = try numericValues(stored)
        XCTAssertEqual(values.count, 49)
        XCTAssertTrue(values.allSatisfy { $0 == [140, 0.25, -0.125, 9, 4, 80, 12] })
        for (sample, value) in [("0:70", "0:50"), ("11:4.5", "11:3"), ("11:-2.25", "11:1"), ("11:9", "11:7"), ("11:4}", "11:8}")] {
            let changed = numericLens.replacingOccurrences(of: sample, with: value)
            let file = try numericPanel(url, lens: changed, power: true, x: 12)
            XCTAssertThrowsError(try file.replacement(in: stored)) { error in
                XCTAssertTrue(error.localizedDescription.contains("camera"), "\(error)")
                XCTAssertTrue(error.localizedDescription.contains("new copy"), "\(error)")
            }
            try assertRefusedPlacement(file, in: stored)
        }
        let plain = try numericPanel(url, lens: "", power: true)
        try assertRefusedPlacement(plain, in: stored)
        try assertRefusedPlacement(moved, in: reopen(plain.snapshot))
    }

    func testUSDReplacementChecksCameraAndParentMotionBetweenFrames() throws {
        let url = try sandbox().appendingPathComponent("Motion.usda")
        let keys = "double3 xformOp:translate.timeSamples = {0:(0,0,0),11:(0,0,0),11.5:(9,0,0),12:(0,0,0),24:(0,0,0)}"
        let own = keys + "\nuniform token[] xformOpOrder = [\"xformOp:translate\"]"
        let start = try numericPanel(url, lens: own)
        let saved = try reopen(start.snapshot)
        let moved = try numericPanel(url, lens: own, x: 12)
        let plan = try SceneImportPlan.add([moved], to: saved, replacing: [.init()])
        let values = try numericValues(reopen(plan.snapshot))
        XCTAssertEqual(values, try numericValues(moved.snapshot))
        XCTAssertEqual(values[23].last, 21)
        let group = try numericPanel(url, lens: "", group: keys)
        let plain = try numericPanel(url, lens: "")
        for file in [group, start] {
            try assertRefusedPlacement(plain, in: reopen(file.snapshot))
            try assertRefusedPlacement(file, in: reopen(plain.snapshot))
        }
        try assertRefusedPlacement(group, in: saved)
        try assertRefusedPlacement(start, in: reopen(group.snapshot))
    }

    func testUSDReplacementKeepsUnrelatedClipsButCannotBorrowLensCurves() throws {
        let url = try sandbox().appendingPathComponent("Clips.usda")
        let file = try numericPanel(url, lens: numericLens, power: true)
        let start = file.snapshot
        let clip = try XCTUnwrap(start.clips.values.first)
        let anchor = try XCTUnwrap(start.objects.values.first { $0.name == "Anchor" })
        let keys = [Keyframe(tick: 0, value: .vec3(.zero)), Keyframe(tick: clip.endTick, value: .vec3([8, 0, 0]))]
        let spare = AnimationClip(name: clip.name, endFrame: 24, tracks: [.init(target: .objectTranslation(anchor.id), keyframes: keys)])
        let copy = try DocumentReducer.apply(command: .createClip(clip: spare), to: start, selection: .init()).get().snapshot
        let scene = try reopen(copy)
        let same = try numericPanel(url, lens: numericLens, power: true)
        let kept = try SceneImportPlan.add([same], to: scene, replacing: [.init()])
        XCTAssertEqual(try reopen(kept.snapshot).semanticHash(), scene.semanticHash())

        var motion = try XCTUnwrap(scene.propertyAnimation)
        let curve = try XCTUnwrap(motion.curves.first)
        func changed(_ edit: PropertyAnimation) throws -> DocumentSnapshot {
            let command = DocumentCommand.setPropertyAnimation(edit)
            return try reopen(DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot)
        }
        motion.curves[0] = PropertyCurve(clipID: spare.id, target: curve.target, keys: curve.keys)
        try assertRefusedPlacement(same, in: changed(motion))
        motion.curves[0] = curve
        motion.curves[0].channel = ActionChannel(trackID: curve.id, modifiers: [.affine(scale: 2, offset: 0)])
        try assertRefusedPlacement(same, in: changed(motion))
    }

    func testUSDReplacementRefusesAChangeOfCameraSpaceEvenWhenAdditionsAreOff() throws {
        let url = try sandbox().appendingPathComponent("Tripod.usda")
        let motion = """
        double3 xformOp:translate.timeSamples = {0:(0,0,0),12:(9,0,0),24:(0,0,0)}
        uniform token[] xformOpOrder = ["xformOp:translate"]
        """
        let still = try numericPanel(url, lens: "", support: false)
        let moving = try numericPanel(url, lens: motion, support: false)
        for (file, other) in [(still, moving), (moving, still)] {
            let saved = try reopen(file.snapshot)
            let camera = try XCTUnwrap(saved.objects.values.first { $0.kind.cameraData != nil })
            let values = try numericValues(saved)
            XCTAssertEqual(values[24].last, camera.parentID == nil ? 3 : 12)
            let kept = try SceneImportPlan.add([file], to: saved, replacing: [.init()])
            XCTAssertEqual(try reopen(kept.snapshot).semanticHash(), saved.semanticHash())
            try assertRefusedPlacement(other, in: saved)
        }
    }

    func testUSDReplacementChecksAGroupAfterItsLastLightWasDeleted() throws {
        let url = try sandbox().appendingPathComponent("Motion.usda")
        let first = try motionPanel(url, group: pulse, fill: [])
        let ids = first.snapshot.objects.values.filter { $0.kind.lightData != nil }.map(\.id)
        XCTAssertEqual(ids.count, 2)
        let command = DocumentCommand.deleteObjects(objectIDs: ids, keepChildren: false)
        let scene = try reopen(DocumentReducer.apply(command: command, to: first.snapshot, selection: .init()).get().snapshot)
        XCTAssertEqual(scene.clips.values.first?.tracks.count, 1)
        let same = try motionPanel(url, group: pulse, fill: [])
        let plan = try SceneImportPlan.add([same], to: scene, replacing: [.init()])
        try checkLightFrames(reopen(plan.snapshot), against: same.snapshot)
        let still = try motionPanel(url, x: 12, fill: [])
        XCTAssertThrowsError(try still.replacement(in: scene))
        XCTAssertThrowsError(try SceneImportPlan.add([still], to: scene, replacing: [.init()]))
    }

    func testUSDReplacementDoesNotBorrowLightKeysFromSpareActions() throws {
        let url = try sandbox().appendingPathComponent("Motion.usda")
        let first = try motionPanel(url, key: pulse, fill: [])
        let scene = first.snapshot
        let original = try XCTUnwrap(scene.clips.values.first)
        let target = try XCTUnwrap(original.tracks.first?.target)
        let moved = try motionPanel(url, x: 12, key: pulse.map { ($0.0, -$0.1) }, fill: [])
        var other = try XCTUnwrap(moved.snapshot.clips.values.first?.tracks.first)
        other.target = target
        let spare = AnimationClip(name: original.name, endFrame: 48, tracks: [other])
        let copy = try DocumentReducer.apply(command: .createClip(clip: spare), to: scene, selection: .init()).get().snapshot
        let stored = try reopen(copy)
        XCTAssertEqual(stored.clips.count, 2)
        XCTAssertEqual(stored.renderSettings.activeClipID, original.id)
        try assertRefusedPlacement(moved, in: stored)

        // An unrelated clip with the same name is an independent scene edit.
        other.target = .objectTranslation(try XCTUnwrap(scene.objects.values.first { $0.name == "Anchor" }?.id))
        let local = AnimationClip(name: original.name, endFrame: 48, tracks: [other])
        let edited = try DocumentReducer.apply(command: .createClip(clip: local), to: scene, selection: .init()).get().snapshot
        let same = try motionPanel(url, key: pulse, fill: [])
        let kept = try reopen(SceneImportPlan.add([same], to: edited, replacing: [.init()]).snapshot)
        XCTAssertEqual(kept.clips, edited.clips)
        try checkLightFrames(kept, against: same.snapshot)
    }

    private func readPanel(_ url: URL, scaled: Bool, x: Int = 3, childScale: String? = nil,
                           camera: Bool = false, childMotion: Bool = false, parentMotion: Bool = false,
                           offset: Bool = false) throws -> ExchangeImportResult {
        let scale = scaled ? "(2, 0.5, -1.25)" : "(1, 1, 1)"
        let child = childScale ?? (scaled ? "(0.5, 2, 0.8)" : "")
        let lightOps: String
        if childMotion {
            lightOps = """
            double3 xformOp:scale.timeSamples = { 0: (1,1,1), 24: (2,1,1) }
            uniform token[] xformOpOrder = ["xformOp:scale"]
            """
        } else if offset {
            lightOps = """
            double3 xformOp:translate = (2,0,0)
            uniform token[] xformOpOrder = ["xformOp:translate"]
            """
        } else if !child.isEmpty {
            lightOps = """
            double3 xformOp:scale = \(child)
            uniform token[] xformOpOrder = ["xformOp:scale"]
            """
        } else { lightOps = "" }
        let text = """
        #usda 1.0
        (
            defaultPrim = "Scene"
            upAxis = "Y"
            metersPerUnit = 1
        )
        def Xform "Scene" {
            def Cube "Anchor" {}
            def Xform "Panel" {
                double3 xformOp:translate = (\(x),1,-2)
                double3 xformOp:scale = \(scale)
                \(parentMotion ? "double3 xformOp:translate.timeSamples = { 0: (3,1,-2), 24: (6,1,-2) }" : "")
                uniform token[] xformOpOrder = ["xformOp:translate", "xformOp:scale"]
                def RectLight "Light" {
                    float inputs:width = 2.5
                    float inputs:height = 1.5
                    float inputs:intensity = 17
                    \(lightOps)
                }
                \(camera ? """
                def Camera "Marker" {
                    double3 xformOp:translate = (1,2,4)
                    uniform token[] xformOpOrder = ["xformOp:translate"]
                }
                """ : "")
            }
        }
        """
        try Data(text.utf8).write(to: url)
        return try SceneImportSettings().read(url)
    }

    func testUSDReplacementOmitsNewOwnerAfterAllSiblingsFold() throws {
        let url = try sandbox().appendingPathComponent("Lights.usda")
        let key = #"def RectLight "Key" {}"#, fill = #"def RectLight "Fill" {}"#
        for (first, second) in [(key, fill), (fill, key)] {
            let start = try readAssembly(url, x: 3, parts: first, anchor: true)
            let only = try readAssembly(url, x: 8, parts: second, anchor: true)
            let pair = try SceneImportPlan.add([only], to: start.snapshot, replacing: [.init()])
            let saved = try reopen(pair.snapshot)
            let ids = saved.objectOrder.filter { saved.objects[$0]?.kind.lightData != nil }
            XCTAssertEqual(ids.count, 2)
            XCTAssertEqual(saved.objects.count, 3) // Two folded lights and the common shape.
            XCTAssertEqual(ids.map { saved.worldMatrix(objectID: $0)[3].x }, [3, 8])
            for add in [true, false] {
                var scene = saved
                for (x, parts) in [(12, first + "\n" + second), (15, second + "\n" + first)] {
                    let both = try readAssembly(url, x: x, parts: parts, anchor: true)
                    XCTAssertEqual(both.snapshot.objects.values.filter { $0.parentID != nil }.count, 2)
                    let plan = try SceneImportPlan.add([both], to: scene, replacing: [.init(addsNew: add)])
                    let report = try XCTUnwrap(plan.replacements.first)
                    XCTAssertTrue(report.added.isEmpty && report.missing.isEmpty)
                    XCTAssertEqual(Set(report.matched), Set(saved.objectOrder))
                    scene = try reopen(plan.snapshot)
                    XCTAssertEqual(scene.objectOrder, saved.objectOrder)
                    let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full)
                    XCTAssertEqual(Set(packet.lights.map(\.objectID)), Set(ids))
                    for id in ids {
                        XCTAssertNil(scene.objects[id]?.parentID)
                        XCTAssertEqual(scene.objects[id]?.importSource?.part, saved.objects[id]?.importSource?.part)
                        XCTAssertEqual(packet.worldMatrices[id]?[3].x, Double(x))
                    }
                }
            }
        }
    }

    func testUSDReplacementKeepsAnOwnerOnlyForTheRemainingHiddenMesh() throws {
        let url = try sandbox().appendingPathComponent("Hidden.usda")
        let mesh = """
        def Mesh "Badge" {
            point3f[] points = [(0,0,0), (1,0,0), (0,1,0)]
            int[] faceVertexCounts = [3]
            int[] faceVertexIndices = [0,1,2]
        }
        """
        let hidden = mesh.replacingOccurrences(of: "{", with: "{\n    token visibility = \"invisible\"")
        let single = try readAssembly(url, x: 3, parts: mesh)
        let id = try XCTUnwrap(single.snapshot.objectOrder.first)
        var scene = try reopen(single.snapshot)
        for (x, parts) in [(8, hidden), (12, mesh), (15, hidden)] {
            let file = try readAssembly(url, x: x, parts: parts)
            XCTAssertEqual(file.snapshot.objects.count, parts == hidden ? 2 : 1)
            let plan = try SceneImportPlan.add([file], to: scene, replacing: [.init()])
            XCTAssertTrue(try XCTUnwrap(plan.replacements.first).added.isEmpty)
            scene = try reopen(plan.snapshot)
            XCTAssertEqual(scene.objectOrder, [id])
            XCTAssertEqual(scene.worldMatrix(objectID: id)[3].x, Double(x))
        }

        let key = #"def RectLight "Key" {}"#
        let first = try readAssembly(url, x: 3, parts: key, anchor: true)
        let light = try XCTUnwrap(first.snapshot.objects.values.first { $0.kind.lightData != nil })
        scene = try reopen(first.snapshot)
        var parent: ObjectID?
        for (x, parts) in [(8, key + "\n" + hidden), (12, hidden + "\n" + key)] {
            let file = try readAssembly(url, x: x, parts: parts, anchor: true)
            let plan = try SceneImportPlan.add([file], to: scene, replacing: [.init()])
            XCTAssertEqual(plan.replacements.first?.added.count, parent == nil ? 2 : 0)
            scene = try reopen(plan.snapshot)
            let badge = try XCTUnwrap(scene.objects.values.first { $0.name == "Badge" })
            XCTAssertFalse(badge.renderVisible)
            if let parent { XCTAssertEqual(badge.parentID, parent) }
            parent = try XCTUnwrap(badge.parentID)
            XCTAssertNil(scene.objects[light.id]?.parentID)
            XCTAssertEqual([badge.id, light.id].map { scene.worldMatrix(objectID: $0)[3].x }, [Double(x), Double(x)])
        }
    }

    private func assertRefusedPlacement(_ file: ExchangeImportResult, in scene: DocumentSnapshot) throws {
        let before = scene.semanticHash(), incoming = file.snapshot.semanticHash()
        for add in [false, true] {
            for edited in [ImportReplacement.Edited.keep, .replace] {
                let choice = SceneImportReplace(edited: edited, addsNew: add)
                XCTAssertThrowsError(try file.replacement(in: scene, choice))
                XCTAssertThrowsError(try SceneImportPlan.add([file], to: scene, replacing: [choice]))
                XCTAssertEqual(scene.semanticHash(), before)
                XCTAssertEqual(file.snapshot.semanticHash(), incoming)
            }
        }
    }

    func testUSDReplacementRefusesFoldedLightBesideDrivenOwner() throws {
        let url = try sandbox().appendingPathComponent("Driven.usda")
        let single = try readPanel(url, scaled: false)
        let split = try readPanel(url, scaled: true, x: 0, camera: true)
        let expanded = try SceneImportPlan.add([split], to: single.snapshot, replacing: [.init()]).snapshot
        let moved = try readPanel(url, scaled: false, x: 12, camera: true)
        let folded = try readPanel(url, scaled: false, x: 15)
        for (channel, value) in [(AnimatedChannel.locationX, "0"), (.scaleZ, "-1.25")] {
            for original in [expanded, split.snapshot] {
                let owner = try XCTUnwrap(original.objects.values.first { $0.kind.cameraData != nil }?.parentID)
                let light = try XCTUnwrap(original.objects.values.first { $0.kind.lightData != nil })
                let driver = PropertyDriver(target: .init(owner.rawValue, channel), expression: value)
                let command = DocumentCommand.setPropertyAnimation(.init(drivers: [driver]))
                let saved = try reopen(DocumentReducer.apply(command: command, to: original, selection: .init()).get().snapshot)
                try assertRefusedPlacement(folded, in: saved)
                if light.parentID == nil {
                    try assertRefusedPlacement(moved, in: saved)
                } else {
                    let result = try SceneImportPlan.add([moved], to: saved, replacing: [.init()])
                    let after = try reopen(result.snapshot)
                    let packet = SceneEvaluator().evaluate(snapshot: after, frame: 0, quality: .full)
                    let lamp = try XCTUnwrap(packet.lights.first)
                    XCTAssertEqual(lamp.objectID, light.id)
                    XCTAssertEqual(lamp.worldPosition.x, channel == .locationX ? 0 : 12)
                    XCTAssertEqual(lamp.worldDirection.z, channel == .scaleZ ? 1 : -1)
                }
            }
        }
    }

    func testUSDReplacementProtectsLocalMeshAndAuthoredCameraFromParentMoves() throws {
        let url = try sandbox().appendingPathComponent("Protected.usda")
        let stationary = try readPanel(url, scaled: false, camera: true)
        let original = stationary.snapshot
        let camera = try XCTUnwrap(original.objects.values.first { $0.kind.cameraData != nil })
        let panel = try XCTUnwrap(camera.parentID.flatMap { original.objects[$0] })
        let cube = MeshHandle.cube()
        let local = SceneObject(name: "Local", collectionID: panel.collectionID, parentID: panel.id,
                                transform: Transform(translation: [2, 0, 0]), kind: .mesh(.init(meshID: cube.meshID)))
        let base = try DocumentReducer.apply(command: .addObject(object: local, mesh: cube),
                                             to: original, selection: .init()).get().snapshot
        XCTAssertNil(base.objects[local.id]?.importSource)
        XCTAssertNotNil(camera.importSource)
        let moving = try readPanel(url, scaled: false, x: 12, camera: true)
        let absent = try readPanel(url, scaled: false, x: 12)
        let free = try reopen(SceneImportPlan.add([moving], to: base, replacing: [.init()]).snapshot)
        for child in [local, camera] {
            let world = base.worldMatrix(objectID: child.id)
            XCTAssertEqual(free.worldMatrix(objectID: child.id)[3].x, world[3].x + 9)
            let driver = PropertyDriver(target: .init(child.id.rawValue, .locationX), expression: String(child.transform.translation.x))
            for command in [DocumentCommand.setLocked(objectIDs: [child.id], locked: true),
                            .setPropertyAnimation(.init(drivers: [driver]))] {
                let scene = try reopen(DocumentReducer.apply(command: command, to: base, selection: .init()).get().snapshot)
                let reason = scene.effectiveLocked(objectID: child.id) ? "locked" : "driven"
                let same = try XCTUnwrap(stationary.replacement(in: scene))
                XCTAssertFalse(same.changesAnything)
                XCTAssertEqual(same.snapshot.worldMatrix(objectID: child.id), world)
                XCTAssertThrowsError(try moving.replacement(in: scene)) { error in
                    for detail in [url.lastPathComponent, panel.name, child.name, reason, "new copy"] {
                        XCTAssertTrue(error.localizedDescription.contains(detail), "\(error)")
                    }
                }
                try assertRefusedPlacement(moving, in: scene)
                try assertRefusedPlacement(absent, in: scene)
            }
        }
    }

    func testUSDReplacementKeepsLockedCameraCopyUnderStationaryEditedParent() throws {
        let url = try sandbox().appendingPathComponent("Copies.usda")
        let start = try readPanel(url, scaled: false, camera: true).snapshot
        let camera = try XCTUnwrap(start.objects.values.first { $0.kind.cameraData != nil })
        let group = try XCTUnwrap(camera.parentID)
        let command = DocumentCommand.duplicateObjects(objectIDs: [camera.id], linked: false, offset: [0, 0, 4])
        let pair = try DocumentReducer.apply(command: command, to: start, selection: .init()).get().snapshot
        let copy = try XCTUnwrap(pair.objectOrder.last)
        XCTAssertNotEqual(copy, camera.id)
        XCTAssertEqual(pair.objects[copy]?.parentID, group)
        let lock = DocumentCommand.setLocked(objectIDs: [copy], locked: true)
        let locked = try reopen(DocumentReducer.apply(command: lock, to: pair, selection: .init()).get().snapshot)
        let moved = try readPanel(url, scaled: false, x: 12)
        try assertRefusedPlacement(moved, in: locked)
        let edit = DocumentCommand.setTransform(objectID: group, transform: Transform(translation: [34, 1, -2]))
        let held = try DocumentReducer.apply(command: edit, to: locked, selection: .init()).get().snapshot
        let plan = try SceneImportPlan.add([moved], to: held, replacing: [.init()])
        let after = try reopen(plan.snapshot)
        XCTAssertEqual(after.worldMatrix(objectID: copy), held.worldMatrix(objectID: copy))
        XCTAssertEqual(after.worldMatrix(objectID: camera.id)[3].x, 35)
        XCTAssertTrue(try XCTUnwrap(plan.replacements.first).missing.contains(copy))
        // Translation stays edited but scale would still follow the file.
        try assertRefusedPlacement(readPanel(url, scaled: true, x: 12, camera: true), in: after)
    }

    func testUSDReplacementIgnoresOnlyUnrelatedChannelModifiers() throws {
        let url = try sandbox().appendingPathComponent("Channels.usda")
        let original = try motionPanel(url, power: pulse, fill: []).snapshot
        let clip = try XCTUnwrap(original.clips.values.first)
        let power = try XCTUnwrap(clip.tracks.first)
        let anchor = try XCTUnwrap(original.objects.values.first { $0.name == "Anchor" })
        let track = AnimationTrack(target: .objectTranslation(anchor.id), keyframes: [
            Keyframe(tick: 0, value: .vec3(.zero)), Keyframe(tick: clip.endTick, value: .vec3([8, 0, 0]))
        ])
        let keys = DocumentCommand.setMotionKeys(clipID: clip.id, tracks: [track])
        let keyed = try DocumentReducer.apply(command: keys, to: original, selection: .init()).get().snapshot
        func modified(_ target: AnimationTrack) throws -> DocumentSnapshot {
            let channel = ActionChannel(trackID: target.id, modifiers: [.affine(scale: 2, offset: 4)])
            let command = DocumentCommand.setAction(clipID: clip.id, settings: .init(channels: [channel]))
            return try reopen(DocumentReducer.apply(command: command, to: keyed, selection: .init()).get().snapshot)
        }
        let saved = try modified(track)
        XCTAssertTrue(try XCTUnwrap(saved.clips[clip.id]).requiresActionBake)
        for x in [3, 12] {
            let file = try motionPanel(url, x: x, power: pulse, fill: [])
            let plan = try SceneImportPlan.add([file], to: saved, replacing: [.init()])
            let after = try reopen(plan.snapshot)
            XCTAssertEqual(after.clips, saved.clips)
            try checkLightFrames(after, against: file.snapshot)
            try assertRefusedPlacement(file, in: modified(power))
        }
    }

    func testUSDReplacementChecksOnlyParentsMovedByTheSelectedPolicy() throws {
        let url = try sandbox().appendingPathComponent("Box.usda")
        func assembly(_ kind: String, x: Int, anchor: Int) throws -> ExchangeImportResult {
            try readAssembly(url, x: 3, parts: """
            def Cube "Anchor" {
                double3 xformOp:translate = (\(anchor),0,0)
                uniform token[] xformOpOrder = ["xformOp:translate"]
            }
            def \(kind) "Box" {
                double size = \(x == 0 ? 2 : 4)
                double3 xformOp:translate = (\(x),0,0)
                uniform token[] xformOpOrder = ["xformOp:translate"]
            }
            """)
        }
        let start = try assembly("Cube", x: 0, anchor: 0).snapshot
        let box = try XCTUnwrap(start.objects.values.first { $0.name == "Box" })
        let anchor = try XCTUnwrap(start.objects.values.first { $0.name == "Anchor" })
        let local = SceneObject(name: "Local", collectionID: box.collectionID, parentID: box.id,
                                transform: Transform(translation: [2, 0, 0]), kind: .empty)
        let addChild = DocumentCommand.addObject(object: local, mesh: nil)
        let both = try DocumentReducer.apply(command: addChild, to: start, selection: .init()).get().snapshot
        let lock = DocumentCommand.setLocked(objectIDs: [local.id], locked: true)
        let scene = try reopen(DocumentReducer.apply(command: lock, to: both, selection: .init()).get().snapshot)
        let meshID = try XCTUnwrap(box.kind.meshData?.meshID)
        let mesh = try XCTUnwrap(scene.meshes[meshID])
        let wider = try mesh.applyTransform(Transform(scale: [1.5, 1.5, 1.5]).matrix).get().mesh
        let edit = DocumentCommand.replaceMesh(meshID: meshID, newMesh: wider, label: "Widen box")
        let edited = try reopen(DocumentReducer.apply(command: edit, to: scene, selection: .init()).get().snapshot)
        let changed = try assembly("Cube", x: 9, anchor: 6)
        let different = try assembly("RectLight", x: 9, anchor: 6)
        for add in [false, true] {
            let ask = try XCTUnwrap(changed.replacement(in: edited, .init(edited: .ask, addsNew: add)))
            XCTAssertEqual(ask.edited, [box.id])
            XCTAssertThrowsError(try ask.command()) { error in
                XCTAssertTrue(error.localizedDescription.contains("Choose whether"), "\(error)")
            }
            let take = SceneImportReplace(edited: .replace, addsNew: add)
            XCTAssertThrowsError(try changed.replacement(in: edited, take))
            XCTAssertThrowsError(try SceneImportPlan.add([changed], to: edited, replacing: [take]))
            let keep = SceneImportReplace(edited: .keep, addsNew: add)
            for (source, file, sameKind) in [(edited, changed, true), (scene, different, false)] {
                let plan = try SceneImportPlan.add([file], to: source, replacing: [keep])
                let report = try XCTUnwrap(plan.replacements.first)
                XCTAssertEqual(report.moved, [anchor.id])
                XCTAssertEqual(report.missing.contains(box.id), !sameKind)
                XCTAssertEqual(report.added.count, !sameKind && add ? 1 : 0)
                let stored = try reopen(plan.snapshot)
                XCTAssertEqual(stored.worldMatrix(objectID: local.id)[3].x, 5)
                XCTAssertEqual(stored.worldMatrix(objectID: anchor.id)[3].x, 9)
                XCTAssertTrue(stored.effectiveLocked(objectID: local.id))
                XCTAssertEqual(try widths([box.id], in: stored), [sameKind ? 3 : 2])
            }
        }
    }

    func testUSDReplacementLeavesHeldParentMotionWithOrWithoutAdditions() throws {
        let url = try sandbox().appendingPathComponent("Held.usda")
        let pair = "def Cube \"Front\" {}\ndef Cube \"Rear\" {}"
        let start = try readAssembly(url, x: 3, parts: pair).snapshot
        let front = try XCTUnwrap(start.objects.values.first { $0.name == "Front" })
        let parent = try XCTUnwrap(front.parentID)
        let tick = TimeClock.frameToTicks(frame: 12, fps: 24)
        let track = AnimationTrack(target: .objectTranslation(parent), keyframes: [
            Keyframe(tick: 0, value: .vec3([3, 0, 0])), Keyframe(tick: tick, value: .vec3([7, 0, 0]))
        ])
        let clip = AnimationClip(name: "Local", tracks: [track])
        let keyed = try DocumentReducer.apply(command: .createClip(clip: clip), to: start, selection: .init()).get().snapshot
        let lock = DocumentCommand.setLocked(objectIDs: [front.id], locked: true)
        let scene = try reopen(DocumentReducer.apply(command: lock, to: keyed, selection: .init()).get().snapshot)
        let incoming = try readAssembly(url, x: 12, parts: pair + "\ndef Cube \"Spare\" {}")
        for add in [false, true] {
            let plan = try SceneImportPlan.add([incoming], to: scene, replacing: [.init(addsNew: add)])
            let report = try XCTUnwrap(plan.replacements.first)
            XCTAssertFalse(report.moved.contains(parent))
            XCTAssertEqual(report.added.count, add ? 1 : 0)
            let stored = try reopen(plan.snapshot)
            XCTAssertEqual(stored.clips, scene.clips)
            XCTAssertEqual(stored.worldMatrix(objectID: front.id)[3].x, 3)
            let packet = SceneEvaluator().evaluate(snapshot: stored, clipID: clip.id, tick: tick, quality: .full)
            XCTAssertEqual(packet.worldMatrices[front.id]?[3].x, 7)
        }
        // The light would inherit the held keys only if actually added.
        let withLight = try readAssembly(url, x: 3, parts: pair + "\ndef RectLight \"Key\" {}")
        let skip = SceneImportReplace(edited: .keep, addsNew: false)
        let unchanged = try SceneImportPlan.add([withLight], to: scene, replacing: [skip])
        XCTAssertEqual(try reopen(unchanged.snapshot).semanticHash(), scene.semanticHash())
        XCTAssertThrowsError(try withLight.replacement(in: scene))
        XCTAssertThrowsError(try SceneImportPlan.add([withLight], to: scene, replacing: [.init()]))
    }

    func testUSDReplacementProtectsMotionFromAnotherFileThroughNestedParents() throws {
        let folder = try sandbox()
        let url = folder.appendingPathComponent("Panel.usda")
        let panel = try readPanel(url, scaled: false, camera: true)
        let parent = try XCTUnwrap(panel.snapshot.objects.values.first { $0.kind.cameraData != nil }?.parentID)
        let other = try motionPanel(folder.appendingPathComponent("Other.usda"), key: pulse, fill: [])
        let both = try SceneImportPlan.add([other], to: panel.snapshot).snapshot
        let child = try XCTUnwrap(both.objects.values.first {
            $0.importSource?.file == "Other.usda" && $0.importSource?.part.hasSuffix(#""Key""#) == true
        })
        let group = try XCTUnwrap(child.parentID)
        let attach = DocumentCommand.reparentObject(objectID: group, newParentID: parent, preserveWorld: false)
        let scene = try reopen(DocumentReducer.apply(command: attach, to: both, selection: .init()).get().snapshot)
        let clip = try XCTUnwrap(scene.clips.values.first { $0.tracks.contains { $0.target == .objectTranslation(child.id) } })
        let tick = TimeClock.frameToTicks(frame: 12, fps: 24)
        func x(_ document: DocumentSnapshot) throws -> Double {
            let packet = SceneEvaluator().evaluate(snapshot: document, clipID: clip.id, tick: tick, quality: .full)
            return try XCTUnwrap(packet.worldMatrices[child.id])[3].x
        }
        XCTAssertEqual(try x(scene), 10)
        let same = try reopen(SceneImportPlan.add([panel], to: scene, replacing: [.init()]).snapshot)
        XCTAssertEqual(try x(same), 10)
        XCTAssertEqual(same.clips, scene.clips)
        let moved = try readPanel(url, scaled: false, x: 12, camera: true)
        XCTAssertThrowsError(try moved.replacement(in: same)) { error in
            for detail in ["animated", child.name, "new copy"] {
                XCTAssertTrue(error.localizedDescription.contains(detail), "\(error)")
            }
        }
        try assertRefusedPlacement(moved, in: same)
        // Without the parent link the same replacement leaves the other file alone.
        let independent = try reopen(SceneImportPlan.add([moved], to: both, replacing: [.init()]).snapshot)
        XCTAssertEqual(try x(independent), try x(both))
        XCTAssertEqual(independent.worldMatrix(objectID: parent)[3].x, 12)
    }

    func testUSDReplacementProtectsLockedAndDrivenChildCopiesFromParentMoves() throws {
        let url = try sandbox().appendingPathComponent("Copies.usda")
        let original = try readPanel(url, scaled: false, camera: true).snapshot
        let light = try XCTUnwrap(original.objects.values.first { $0.kind.lightData != nil })
        let duplicate = DocumentCommand.duplicateObjects(objectIDs: [light.id], linked: false, offset: [0, 0, 4])
        let copies = try DocumentReducer.apply(command: duplicate, to: original, selection: .init()).get().snapshot
        let copy = try XCTUnwrap(copies.objectOrder.last)
        XCTAssertNotEqual(copy, light.id)
        XCTAssertNotNil(light.parentID)
        XCTAssertEqual(copies.objects[copy]?.parentID, light.parentID)
        let stationary = try readPanel(url, scaled: false)
        let driver = PropertyDriver(target: .init(copy.rawValue, .locationX), expression: "0")
        for command in [DocumentCommand.setLocked(objectIDs: [copy], locked: true),
                        .setPropertyAnimation(.init(drivers: [driver]))] {
            let saved = try reopen(DocumentReducer.apply(command: command, to: copies, selection: .init()).get().snapshot)
            for marker in [false, true] {
                try assertRefusedPlacement(readPanel(url, scaled: false, x: 12, camera: marker), in: saved)
            }
            if saved.effectiveLocked(objectID: copy) {
                let result = try SceneImportPlan.add([stationary], to: saved, replacing: [.init()])
                let after = try reopen(result.snapshot)
                XCTAssertEqual(after.worldMatrix(objectID: copy), saved.worldMatrix(objectID: copy))
                XCTAssertEqual(after.objects[copy]?.parentID, light.parentID)
            }
        }
    }

    func testUSDReplacementKeepsAreaLightIdentityAcrossChildScaleBothWays() throws {
        let url = try sandbox().appendingPathComponent("Area.usda")
        for start in [false, true] {
            let first = try readPanel(url, scaled: start)
            let light = try XCTUnwrap(first.snapshot.objects.values.first { $0.kind.lightData != nil })
            XCTAssertEqual(light.parentID != nil, start)
            let source = try XCTUnwrap(light.importSource?.part)
            XCTAssertEqual(source, start ? #""Scene":"Panel"/"Light""# : #""Scene":"Panel"."Light""#)
            for add in [false, true] {
                var scene = try reopen(first.snapshot)
                for (index, scaled) in [start, !start, !start, start, start].enumerated() {
                    let file = try readPanel(url, scaled: scaled)
                    let result = try SceneImportPlan.add([file], to: scene, replacing: [.init(edited: .replace, addsNew: add)])
                    let report = try XCTUnwrap(result.replacements.first)
                    XCTAssertEqual(Set(report.matched), Set(first.snapshot.objectOrder))
                    XCTAssertTrue(report.added.isEmpty && report.missing.isEmpty)
                    if index.isMultiple(of: 2) { XCTAssertFalse(report.changesAnything) }
                    scene = try reopen(result.snapshot)
                    XCTAssertEqual(scene.objectOrder, first.snapshot.objectOrder)
                    XCTAssertEqual(scene.objects[light.id]?.parentID, light.parentID)
                    XCTAssertEqual(scene.objects[light.id]?.importSource?.part, source)
                    let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full)
                    XCTAssertEqual(packet.lights.map(\.objectID), [light.id])
                    let lamp = try XCTUnwrap(packet.lights.first)
                    XCTAssertEqual(lamp.areaWidth, 2.5)
                    XCTAssertEqual(lamp.areaHeight, 1.5)
                    XCTAssertEqual(lamp.intensity, 17)
                    XCTAssertEqual(lamp.worldPosition, [3, 1, -2])
                    XCTAssertEqual(lamp.worldRight, [1, 0, 0])
                    XCTAssertEqual(lamp.worldUp, [0, 1, 0])
                    XCTAssertEqual(lamp.worldDirection, [0, 0, scaled ? 1 : -1])
                    let world = try XCTUnwrap(packet.worldMatrices[light.id])
                    XCTAssertEqual(world[0].x, 1)
                    XCTAssertEqual(world[1].y, 1)
                    XCTAssertEqual(world[2].z, scaled ? -1 : 1, accuracy: 1e-12)
                }
            }
        }
    }

    func testUSDReplacementPreservesCustomLightScaleAndCameraSibling() throws {
        let url = try sandbox().appendingPathComponent("Area.usda")
        let bare = try readPanel(url, scaled: true, childScale: "")
        let initial = try reopen(bare.snapshot)
        let light = try XCTUnwrap(initial.objects.values.first { $0.kind.lightData != nil })
        XCTAssertNil(light.parentID)
        let custom = try readPanel(url, scaled: true, x: 8, childScale: "(1.5,-2,0.4)", camera: true)
        let camera = try XCTUnwrap(custom.snapshot.objects.values.first { $0.kind.cameraData != nil })
        for add in [false, true] {
            var scene = initial
            var marker: ObjectID?
            for (index, file) in [bare, custom, custom, bare, custom].enumerated() {
                let result = try SceneImportPlan.add([file], to: scene, replacing: [.init(addsNew: add)])
                let report = try XCTUnwrap(result.replacements.first)
                XCTAssertTrue(report.matched.contains(light.id))
                XCTAssertEqual(report.added.count, add && index == 1 ? 2 : 0)
                if index == 0 { XCTAssertFalse(report.changesAnything) }
                scene = try reopen(result.snapshot)
                XCTAssertEqual(scene.objects.values.filter { $0.kind.lightData != nil }.count, 1)
                XCTAssertNil(scene.objects[light.id]?.parentID)
                let moved = index != 0 && index != 3
                let world = scene.worldMatrix(objectID: light.id)
                XCTAssertEqual(world[0].x, moved ? 3 : 2)
                XCTAssertEqual(world[1].y, moved ? -1 : 0.5)
                XCTAssertEqual(world[2].z, moved ? -0.5 : -1.25, accuracy: 1e-12)
                XCTAssertEqual(world[3].x, moved ? 8 : 3)
                if add && index > 0 {
                    let sibling = try XCTUnwrap(scene.objects.values.first { $0.kind.cameraData != nil })
                    if let marker { XCTAssertEqual(sibling.id, marker) }
                    marker = sibling.id
                    XCTAssertNotNil(sibling.parentID)
                    XCTAssertEqual(sibling.importSource?.part, camera.importSource?.part)
                    if moved {
                        XCTAssertEqual(scene.worldMatrix(objectID: sibling.id)[3], [10, 2, -7, 1])
                    }
                } else { XCTAssertFalse(scene.objects.values.contains { $0.kind.cameraData != nil }) }
            }
        }
    }

    func testUSDReplacementKeepsTheExistingLightParentAndItsOtherChild() throws {
        let url = try sandbox().appendingPathComponent("Area.usda")
        let split = try readPanel(url, scaled: true, x: 8, camera: true)
        let single = try readPanel(url, scaled: false)
        let light = try XCTUnwrap(split.snapshot.objects.values.first { $0.kind.lightData != nil })
        let camera = try XCTUnwrap(split.snapshot.objects.values.first { $0.kind.cameraData != nil })
        let owner = try XCTUnwrap(light.parentID)
        var moved = try XCTUnwrap(split.snapshot.objects[owner]?.transform)
        moved.translation.x = 34
        let start = try DocumentReducer.apply(command: .setTransform(objectID: owner, transform: moved),
                                              to: split.snapshot, selection: .init()).get().snapshot
        for add in [false, true] {
            var scene = try reopen(start)
            for (file, scaled) in [(single, false), (single, false), (split, true)] {
                let result = try SceneImportPlan.add([file], to: scene, replacing: [.init(addsNew: add)])
                let report = try XCTUnwrap(result.replacements.first)
                XCTAssertTrue(report.matched.contains(owner) && report.matched.contains(light.id))
                XCTAssertTrue(report.added.isEmpty)
                scene = try reopen(result.snapshot)
                XCTAssertEqual(scene.objectOrder, start.objectOrder)
                XCTAssertEqual(scene.objects[light.id]?.parentID, owner)
                XCTAssertEqual(scene.objects[camera.id]?.parentID, owner)
                let world = scene.worldMatrix(objectID: light.id)
                XCTAssertEqual(world[3].x, 34)
                XCTAssertEqual(world[2].z, scaled ? -1 : 1, accuracy: 1e-12)
                XCTAssertEqual(scene.worldMatrix(objectID: camera.id)[3].x, scaled ? 36 : 35)
            }
        }
    }

    func testUSDReplacementKeepsEditedAndLockedAreaLights() throws {
        let url = try sandbox().appendingPathComponent("Area.usda")
        let first = try readPanel(url, scaled: false)
        let light = try XCTUnwrap(first.snapshot.objects.values.first { $0.kind.lightData != nil })
        let changed = try readPanel(url, scaled: true, x: 12)
        for locked in [false, true] {
            let edit: DocumentCommand = locked ? .setLocked(objectIDs: [light.id], locked: true)
                : .setTransform(objectID: light.id, transform: Transform(translation: [34, 1, -2]))
            let edited = try DocumentReducer.apply(command: edit, to: first.snapshot, selection: .init()).get().snapshot
            for add in [false, true] {
                var scene = try reopen(edited)
                for (file, signed) in [(changed, true), (changed, true), (first, false)] {
                    let plan = try SceneImportPlan.add([file], to: scene, replacing: [.init(edited: .keep, addsNew: add)])
                    let report = try XCTUnwrap(plan.replacements.first)
                    XCTAssertTrue(report.matched.contains(light.id))
                    XCTAssertTrue(report.added.isEmpty && report.missing.isEmpty)
                    scene = try reopen(plan.snapshot)
                    let world = scene.worldMatrix(objectID: light.id)
                    XCTAssertEqual(world[3].x, locked ? 3 : 34)
                    XCTAssertEqual(world[2].z, locked || !signed ? 1 : -1, accuracy: 1e-12)
                }
            }
        }
    }

    func testUSDReplacementRefusesUnsafeAreaLightProjectionBeforeChanges() throws {
        let url = try sandbox().appendingPathComponent("Area.usda")
        let plain = try readPanel(url, scaled: false)
        let moving = try readPanel(url, scaled: false, childMotion: true)
        let parent = try readPanel(url, scaled: true, parentMotion: true)
        XCTAssertFalse(moving.snapshot.clips.isEmpty)
        XCTAssertFalse(parent.snapshot.clips.isEmpty)
        let offset = try readPanel(url, scaled: false, offset: true)
        let scaled = try readPanel(url, scaled: true)
        var detached = scaled.snapshot
        let light = try XCTUnwrap(detached.objects.values.first { $0.kind.lightData != nil })
        detached = try DocumentReducer.apply(command: .reparentObject(objectID: light.id, newParentID: nil),
                                             to: detached, selection: .init()).get().snapshot
        detached.objects[light.id]?.locked = true
        for (source, incoming) in [(plain.snapshot, moving), (plain.snapshot, parent), (moving.snapshot, plain),
                                   (parent.snapshot, plain), (plain.snapshot, offset), (detached, plain)] {
            let saved = try reopen(source)
            let before = saved.semanticHash(), fresh = incoming.snapshot.semanticHash()
            for add in [false, true] {
                XCTAssertThrowsError(try incoming.replacement(in: saved, .init(addsNew: add)))
                XCTAssertThrowsError(try SceneImportPlan.add([incoming], to: saved, replacing: [.init(addsNew: add)]))
                XCTAssertEqual(saved.semanticHash(), before)
                XCTAssertEqual(incoming.snapshot.semanticHash(), fresh)
            }
        }
    }

    private func readSkin(_ url: URL, moving: Bool, child: Bool, still: Bool, x: Int = 10, width: Int = 1,
                          withLight: Bool = false) throws -> ExchangeImportResult {
        let prop = withLight ? #"def RectLight "Key" {}"# : """
        def Cube "Prop" {
            double3 xformOp:translate = (3,0,0)
            uniform token[] xformOpOrder = ["xformOp:translate"]
        }
        """
        let placement = moving ? "double3 xformOp:translate.timeSamples = {0: (\(x),0,0), 24: (\(x+1),0,0)}" : "double3 xformOp:translate = (\(x),0,0)"
        let unit = "((1,0,0,0),(0,1,0,0),(0,0,1,0),(0,0,0,1))"
        let text = """
        #usda 1.0
        (
            metersPerUnit = 1
            upAxis = "Y"
        )
        def SkelRoot "Rig" {
            \(placement)
            uniform token[] xformOpOrder = ["xformOp:translate"]
            def Skeleton "Bones" {
                uniform token[] joints = ["root", "root/tip"]
                uniform matrix4d[] restTransforms = [\(unit), \(unit)]
            }
            def Mesh "Body" (prepend apiSchemas = ["SkelBindingAPI"]) {
                point3f[] points = [(0,0,0), (\(width),0,0), (0,1,0)]
                int[] faceVertexCounts = [3]
                int[] faceVertexIndices = [0,1,2]
                int[] primvars:skel:jointIndices = [0,0,1]
                float[] primvars:skel:jointWeights = [1,1,1]
                rel skel:skeleton = </Rig/Bones>
                \(child ? "def Xform \"Tag\" {}" : "")
            }
            \(prop)
        }
        \(withLight ? "def Cube \"Anchor\" {}" : "")
        """
        try Data(text.utf8).write(to: url)
        var settings = SceneImportSettings()
        settings.staticOnly = still
        return try settings.read(url)
    }

    func testUSDReplacementKeepsRigWhenItsLightFoldsAndItsSkinDetaches() throws {
        let url = try sandbox().appendingPathComponent("Rig.usda")
        let first = """
        #usda 1.0
        (metersPerUnit = 1)
        def Cube "Anchor" {}
        def SkelRoot "Rig" { def RectLight "Key" {} }
        """
        try Data(first.utf8).write(to: url)
        let start = try SceneImportSettings().read(url).snapshot
        let light = try XCTUnwrap(start.objects.values.first { $0.kind.lightData != nil })
        for detached in [true, false] {
            var scene = try reopen(start)
            for x in [12, 15] {
                let file = try readSkin(url, moving: detached, child: false, still: detached, x: x, withLight: true)
                let body = try XCTUnwrap(file.snapshot.objects.values.first { $0.name == "Body" })
                XCTAssertEqual(file.authoredParents[body.id] != nil, detached)
                let plan = try SceneImportPlan.add([file], to: scene, replacing: [.init()])
                XCTAssertEqual(plan.replacements.first?.added.count, x == 12 ? 2 : 0)
                scene = try reopen(plan.snapshot)
                let owner = try XCTUnwrap(scene.objects.values.first { $0.importSource?.part == #""Rig""# })
                let mesh = try XCTUnwrap(scene.objects.values.first { $0.name == "Body" })
                XCTAssertEqual(scene.objects.count, 4)
                XCTAssertEqual(mesh.parentID, detached ? nil : owner.id)
                XCTAssertNil(scene.objects[light.id]?.parentID)
                if !detached { XCTAssertEqual(scene.skeletons.values.first?.carrier?.objectID, mesh.id) }
                for id in [owner.id, mesh.id, light.id] {
                    XCTAssertEqual(scene.worldMatrix(objectID: id)[3].x, Double(x), accuracy: 1e-6)
                }
            }
        }
    }

    func testUSDReplacementKeepsTheAuthoredSkinParentAndRefusesSpaceChanges() throws {
        let url = try sandbox().appendingPathComponent("Body.usda")
        for still in [false, true] {
            for child in [false, true] {
                for moving in [false, true] {
                    let first = try readSkin(url, moving: moving, child: child, still: still)
                    let scene = try reopen(first.snapshot)
                    let rig = try XCTUnwrap(scene.objects.values.first { $0.name == "Rig" })
                    let body = try XCTUnwrap(scene.objects.values.first { $0.name.hasPrefix("Body") && $0.kind.meshData != nil })
                    XCTAssertEqual(body.kind.meshData?.skinBinding == nil, still)
                    XCTAssertEqual(body.parentID, moving ? nil : rig.id)
                    XCTAssertEqual(first.authoredParents[body.id] ?? body.parentID, rig.id)
                    XCTAssertEqual(scene.worldMatrix(objectID: body.id).columns.3.x, 10, accuracy: 1e-6)
                    if moving && child {
                        let holder = try XCTUnwrap(scene.objects.values.first { $0.name == "Body" })
                        XCTAssertEqual(holder.parentID, rig.id)
                        XCTAssertNotEqual(holder.importSource?.part, body.importSource?.part)
                        let tag = try XCTUnwrap(scene.objects.values.first { $0.name == "Tag" })
                        XCTAssertEqual(tag.parentID, holder.id)
                        XCTAssertEqual(first.authoredParents[tag.id], body.id)
                    }
                    let same = try readSkin(url, moving: moving, child: child, still: still)
                    let after = try SceneImportPlan.add([same], to: scene, replacing: [.init()])
                    XCTAssertTrue(try XCTUnwrap(after.replacements.first).matched.contains(body.id))
                    XCTAssertEqual(after.snapshot.worldMatrix(objectID: body.id), scene.worldMatrix(objectID: body.id))

                    let before = scene.semanticHash()
                    for x in moving ? [12, 0] : [0, 10] {
                        let other = try readSkin(url, moving: !moving, child: child, still: still, x: x, width: 2)
                        let incoming = try XCTUnwrap(other.snapshot.objects.values.first { $0.name.hasPrefix("Body") && $0.kind.meshData != nil })
                        XCTAssertEqual(incoming.importSource?.part, body.importSource?.part)
                        XCTAssertThrowsError(try SceneImportPlan.add([other], to: scene, replacing: [.init(edited: .replace)])) { error in
                            XCTAssertTrue(error.localizedDescription.contains("world space"), "\(error)")
                        }
                        XCTAssertEqual(scene.semanticHash(), before)
                    }
                }
            }
        }
    }

    func testUSDReplacementOfStaticSkinPreservesOneBodyWhenItsHolderChanges() throws {
        let url = try sandbox().appendingPathComponent("Body.usda")
        for moving in [false, true] {
            for child in [false, true] {
                var scene = try reopen(readSkin(url, moving: moving, child: child, still: true).snapshot)
                let body = try XCTUnwrap(scene.objects.values.first { $0.name.hasPrefix("Body") && $0.kind.meshData != nil }).id
                let prop = try XCTUnwrap(scene.objects.values.first { $0.name == "Prop" }).id
                for (step, x) in [0, 10, 12].enumerated() {
                    let update = try readSkin(url, moving: moving, child: step == 2 ? child : !child, still: true, x: x, width: step + 2)
                    let plan = try SceneImportPlan.add([update], to: scene, replacing: [.init()])
                    XCTAssertTrue(try XCTUnwrap(plan.replacements.first).replaced.contains(body))
                    scene = plan.snapshot
                    XCTAssertEqual(Set(scene.objectOrder.filter { scene.objects[$0]?.kind.meshData != nil }), [body, prop])
                    let mesh = try XCTUnwrap(scene.objects[body]?.kind.meshData.flatMap { scene.meshes[$0.meshID] })
                    let world = scene.worldMatrix(objectID: body)
                    let xs = mesh.vertices.map { world.transformPoint(SIMD3($0.position.x, $0.position.y, $0.position.z)).x }
                    XCTAssertEqual(try XCTUnwrap(xs.min()), Double(x), accuracy: 1e-6)
                    XCTAssertEqual(try XCTUnwrap(xs.max()), Double(x + step + 2), accuracy: 1e-6)
                    XCTAssertEqual(scene.worldMatrix(objectID: prop).columns.3.x, Double(x + 3), accuracy: 1e-6)
                }
            }
        }
    }

    func testUSDReplacementDeclinesNameAndMaterialMatchWithoutSourceNotes() throws {
        let url = try sandbox().appendingPathComponent("Wheel.usda")
        func write(_ prim: String, size: Int) throws {
            let text = """
            #usda 1.0
            def Material "Rubber" {}
            def Cube "\(prim)" (displayName = "Wheel") {
                double size = \(size)
                rel material:binding = </Rubber>
            }
            """
            try Data(text.utf8).write(to: url)
        }
        try write("front", size: 1)
        let old = try reopen(USDLayerExchange.read(from: url).snapshot)
        let wheel = try XCTUnwrap(old.objects.values.first)
        XCTAssertNil(wheel.importSource)
        let material = try XCTUnwrap(wheel.kind.meshData?.materialSlots.compactMap { $0 }.first)
        XCTAssertEqual(old.materials[material]?.name, "Rubber")
        try write("rear", size: 2)
        let incoming = try SceneImportSettings().read(url)
        XCTAssertNil(try incoming.replacement(in: old))
        XCTAssertThrowsError(try SceneImportPlan.add([incoming], to: old, replacing: [.init()]))
    }

    func testImportIsOneUndoStep() throws {
        let result = try ExchangeRegistry.read(.usdz, from: Self.fixtures.appendingPathComponent("layers.usdz"))
        let before = DocumentSnapshot.makeDefault()
        guard case .batch(let commands, let label) = try result.appendCommand(to: before) else { return XCTFail("Expected one batch") }
        XCTAssertEqual(commands.count, 1)
        XCTAssertEqual(label, "Import layers")
    }
}
