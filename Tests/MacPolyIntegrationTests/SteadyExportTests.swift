import XCTest
import simd
import PolyCore
import PolyExchange
import PolyStorage

/// Swift orders sets and dictionaries anew in every process. A file must not show it.
final class SteadyExportTests: XCTestCase {
    /// Eight blocks that disappear together while the wall is near, a rigged arm with a shape key, pictures on materials,
    /// lights, a camera with guides, and copies that share a mesh.
    private func scene() throws -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty(name: "Order")
        let root = doc.rootCollectionID
        func tick(_ frame: Int) -> Int64 { TimeClock.frameToTicks(frame: frame, fps: 24) }
        func run(_ command: DocumentCommand) throws { doc = try DocumentReducer.apply(command: command, to: doc, selection: .init()).get().snapshot }

        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="))
        var paints = [MaterialID]()
        for i in 0..<5 {
            let image = ImageResource(name: "Picture \(i)", format: .png, width: 1, height: 1, encodedBytes: png)
            doc.images[image.id] = image
            var paint = MaterialResource(name: "Paint \(i)", metallicFactor: 0.1 * Double(i), roughnessFactor: 0.5)
            paint.baseColorTexture = TextureBinding(imageID: image.id)
            doc.materials[paint.id] = paint
            paints.append(paint.id)
        }

        let brick = MeshHandle.cube(size: .one)
        let wall = SceneObject(name: "Wall", collectionID: root, transform: Transform(translation: [0, 200, 0]), kind: .mesh(.init(meshID: brick.meshID)))
        try run(.addObject(object: wall, mesh: brick))
        for i in 0..<8 {
            let mesh = MeshHandle.cube(size: SIMD3(1, 1 + Double(i) * 0.1, 1))
            let block = SceneObject(name: "Block \(i)", collectionID: root, transform: Transform(translation: [Double(i) * 2 - 8, 0, 0]),
                                    kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [paints[i % 5]])))
            try run(.addObject(object: block, mesh: mesh))
            let near = GeometryFieldProgram(nodes: [
                .init("p", .position), .init("d", .nearestDistance, inputs: ["vector": "p"], key: wall.id.uuidString),
                .init("limit", .constant, value: .float(60)), .init("near", .lessThan, inputs: ["a": "d", "b": "limit"])], outputs: ["selection": "near"])
            let start = GeometryNode(name: "In", kind: .groupInput), end = GeometryNode(name: "Out", kind: .groupOutput)
            let cut = GeometryNode(name: "Cut", kind: .deleteGeometry, parameters: ["domain": .string("vertex")], fields: near)
            try run(.setGeometryGraph(objectID: block.id, graph: GeometryNodeGraph(nodes: [start, cut, end], links: [
                NodeLink(fromNodeID: start.id, fromSocket: "Geometry", toNodeID: cut.id, toSocket: "Geometry"),
                NodeLink(fromNodeID: cut.id, fromSocket: "Geometry", toNodeID: end.id, toSocket: "Geometry")], formatVersion: 2)))
        }
        let shared = MeshHandle.uvSphere(radius: 0.4, segments: 12, rings: 6)
        for i in 0..<4 {
            try run(.addObject(object: SceneObject(name: "Ball \(i)", collectionID: root, transform: Transform(translation: [Double(i), 3, 0]),
                                                   kind: .mesh(.init(meshID: shared.meshID, materialSlots: [paints[i]]))), mesh: i == 0 ? shared : nil))
        }

        let rig = SkeletonResource.makeTwoBoneRig(name: "Arm Rig"), arm = MeshHandle.cylinder(radius: 0.2, height: 2, segments: 12)
        doc.skeletons[rig.id] = rig
        var deltas = [UInt64: SIMD3<Double>]()
        for vertex in arm.vertices where vertex.position.y > 0.5 { deltas[vertex.id] = [0, 0, 0.5] }
        let flex = ShapeKey(name: "Flex", weight: 0, vertexDeltas: deltas)
        let limb = SceneObject(name: "Arm", collectionID: root, kind: .mesh(.init(meshID: arm.meshID, materialSlots: [paints[0]],
            skinBinding: .computeAutomaticWeights(mesh: arm, meshWorldMatrix: matrix_identity_double4x4, skeleton: rig), shapeKeys: [flex])))
        try run(.addObject(object: limb, mesh: arm))

        var camera = CameraData()
        camera.viewfinder = CameraViewfinder(guides: Set(CameraGuide.allCases))
        let view = SceneObject(name: "Camera", collectionID: root, transform: Transform(translation: [0, 1, 12]), kind: .camera(camera))
        try run(.addObject(object: view))
        for i in 0..<3 {
            try run(.addObject(object: SceneObject(name: "Lamp \(i)", collectionID: root, transform: Transform(translation: [Double(i) * 3, 5, 0]),
                                                   kind: .light(LightData(kind: .point, intensity: 10 + Double(i))))))
        }
        doc.renderSettings.activeCameraID = view.id
        func slide(_ id: ObjectID, _ from: SIMD3<Double>, _ to: SIMD3<Double>) -> AnimationTrack {
            AnimationTrack(target: .objectTranslation(id), keyframes: [Keyframe(tick: 0, value: .vec3(from), interpolation: .linear),
                                                                       Keyframe(tick: tick(8), value: .vec3(to), interpolation: .linear)])
        }
        let clip = AnimationClip(name: "Pass", fps: 24, startFrame: 0, endFrame: 8, tracks: [
            slide(wall.id, [0, 200, 0], [0, 2, 0]), slide(view.id, [0, 1, 12], [2, 1, 12]),
            AnimationTrack(target: .jointRotation(rig.id, rig.joints[1].id), keyframes: [
                Keyframe(tick: 0, value: .quat(.identity), interpolation: .linear),
                Keyframe(tick: tick(8), value: .quat(Quatd(axis: [0, 0, 1], angleRadians: 1)), interpolation: .linear)]),
            AnimationTrack(target: .shapeKeyWeight(limb.id, flex.id), keyframes: [
                Keyframe(tick: 0, value: .scalar(0), interpolation: .linear), Keyframe(tick: tick(8), value: .scalar(1), interpolation: .linear)])])
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id
        return doc
    }

    /// Two characters as the app makes them: with sliders for the face, hair of cards and of locks, and one palette that both follow in its second look.
    /// Their faces move in their walks.
    private func characters() throws -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty(name: "Characters")
        func run(_ command: DocumentCommand) throws { doc = try DocumentReducer.apply(command: command, to: doc, selection: .init()).get().snapshot }
        func add(_ name: String, _ build: CharacterBody.Build, _ style: HairStyle, at place: SIMD3<Double>, moves: [HumanMove]) throws -> (id: ObjectID, walk: ClipID) {
            let id = ObjectID(), made = try doc.characterCommand(CharacterBody(build), name: name, objectID: id, at: place, moves: .init(moves: moves))
            try run(made.command)
            try run(doc.hairCommand(style, on: id).command)
            return (id, try XCTUnwrap(made.moves.first { $0.name.hasSuffix("Walk") }).clipID)
        }
        let hero = try add("Hero", .hero, HairStyle(.braid, finish: .cards, length: 1.4, curl: 0.3), at: .zero, moves: HumanMove.basic)
        try run(doc.collectingPalette().command)
        // She finds a palette in the project and takes its colors.
        let mira = try add("Mira", .small, HairStyle(.curly), at: [1.5, 0, 0], moves: [.idle, .walk])
        if let more = try? doc.collectingPalette() { try run(more.command) }

        var palette = try XCTUnwrap(doc.palette)
        XCTAssertGreaterThan(palette.links.count, palette.colors.count, "Both characters follow the palette.")
        let evening = try palette.addLook("Evening")
        for swatch in palette.colors {
            guard var paint = palette.paint(slot: swatch.slot) else { continue }
            paint.color *= [0.6, 0.5, 0.9]
            palette.set(slot: swatch.slot, paint, look: evening)
        }
        palette.choose(look: evening)
        try run(doc.paletteCommand(palette, label: "Use Evening Look"))

        for (id, walk) in [hero, mira] {
            var render = doc.renderSettings
            render.activeClipID = walk
            try run(.updateRenderSettings(render))
            let sliders = try XCTUnwrap(doc.objects[id]?.kind.meshData?.faceControls)
            XCTAssertEqual(sliders.map(\.name), ["Brows", "Blink", "Smile", "Open Mouth"])
            for (i, slider) in sliders.enumerated() {
                for (frame, value) in [(0, SIMD2<Double>.zero), (6 + i, [0.5, slider.name == "Open Mouth" ? -0.8 : 0.7]), (18, .zero)] {
                    try run(doc.movingFaceControl(slider.id, of: id, to: value, key: (walk, TimeClock.frameToTicks(frame: frame, fps: 30))))
                }
            }
        }
        XCTAssertEqual(doc.skeletons.count, 2)
        XCTAssertEqual(doc.objects.values.filter { $0.hair != nil }.count, 2)
        return doc
    }

    /// The same without the nodes, which most formats can only show in one pose.
    private func movable(_ doc: DocumentSnapshot) -> DocumentSnapshot {
        var doc = doc
        for (id, object) in doc.objects {
            guard case .mesh(var data) = object.kind, data.geometryGraph != nil else { continue }
            data.geometryGraph = nil
            doc.objects[id]?.kind = .mesh(data)
        }
        return doc
    }

    /// The same with nothing that holds the feet, set the way the inspector does it. A moving USD file cannot hold them.
    private func loose(_ doc: DocumentSnapshot) throws -> DocumentSnapshot {
        var doc = doc
        for rig in doc.skeletons.values {
            for var hold in rig.ikConstraints {
                hold.weight = 0
                doc = try DocumentReducer.apply(command: .setIKConstraint(skeletonID: rig.id, constraint: hold), to: doc, selection: .init()).get().snapshot
            }
        }
        return doc
    }

    private func command() throws -> URL {
        let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let places = ["macpoly", "MacPoly.app/Contents/Helpers/macpoly"].map { products.appendingPathComponent($0) }
        guard let found = places.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            throw XCTSkip("The macpoly command was not built next to the tests.")
        }
        return found
    }

    private func run(_ arguments: [String]) throws -> (code: Int32, text: String) {
        let process = Process(), pipe = Pipe()
        process.executableURL = try command()
        process.arguments = arguments
        // With this setting Swift would use one order everywhere, and the test would prove nothing.
        process.environment = ProcessInfo.processInfo.environment.filter { $0.key != "SWIFT_DETERMINISTIC_HASHING" }
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, text)
    }

    private func files(_ folder: URL) throws -> [String: Data] {
        var found = [String: Data]()
        let folder = folder.resolvingSymlinksInPath()
        for name in try FileManager.default.subpathsOfDirectory(atPath: folder.path) {
            let url = folder.appendingPathComponent(name)
            if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true { found[name] = try Data(contentsOf: url) }
        }
        // glTF, OBJ and USD put their extra files into a folder with a random name, on purpose: a new export never touches the files of an earlier one.
        // The name is no difference, neither on the disk nor where the file refers to it.
        let folders = Set(found.keys.compactMap { $0.split(separator: "/").first.map(String.init) }.filter { $0.wholeMatch(of: /Assets-[0-9A-F-]{36}/) != nil })
        XCTAssertLessThanOrEqual(folders.count, 1)
        guard let random = folders.first else { return found }
        let steady = "Assets-00000000-0000-0000-0000-000000000000"
        return Dictionary(uniqueKeysWithValues: found.map { name, data in
            var data = data, from = data.startIndex
            while let place = data.range(of: Data(random.utf8), in: from..<data.endIndex) {
                data.replaceSubrange(place, with: Data(steady.utf8))
                from = place.upperBound
            }
            return (name.replacingOccurrences(of: random, with: steady), data)
        })
    }

    func testTwoProcessesWriteTheSameBytes() throws {
        let rich = try scene()
        try compare(rich, movable(rich), motionOf: "Arm")
    }

    func testTwoProcessesWriteTheSameCharacters() throws {
        let doc = try characters(), made = try compare(doc, doc, motionOf: "Hero")
        // The files hold what the test is about.
        let text = try XCTUnwrap(made["gltf, moving"]?.first { $0.key.hasSuffix(".gltf") }.map { String(decoding: $0.value, as: UTF8.self) })
        for word in ["jawOpen", "browInnerUp", "Hero Hair", "Mira Hair", "Hero Walk", "Mira Walk"] { XCTAssertTrue(text.contains(word), word) }
    }

    /// Exports both projects in every format in two processes each time, and returns the files of the first round.
    @discardableResult
    private func compare(_ rich: DocumentSnapshot, _ moving: DocumentSnapshot, motionOf mover: String) throws -> [String: [String: Data]] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MacPolySteady-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let posed = folder.appendingPathComponent("Posed.macpoly"), animated = folder.appendingPathComponent("Animated.macpoly")
        _ = try PackageWriter().write(snapshot: rich, to: posed)
        _ = try PackageWriter().write(snapshot: moving, to: animated)
        // Binary USD is compressed, so the random name of its folder cannot be told apart there. Without pictures it has no folder.
        // USDZ holds the same with its pictures, and has no folder either.
        func unpainted(_ doc: DocumentSnapshot) -> DocumentSnapshot {
            var doc = doc
            for id in doc.materials.keys { doc.materials[id]?.baseColorTexture = nil }
            doc.images = [:]
            return doc
        }
        let bare = folder.appendingPathComponent("PosedBare.macpoly"), bareMoving = folder.appendingPathComponent("AnimatedBare.macpoly")
        _ = try PackageWriter().write(snapshot: unpainted(rich), to: bare)
        let holds = moving.skeletons.values.contains { $0.ikConstraints.contains { $0.weight > 0 } }
        let free = holds ? try loose(moving) : moving, freed = holds ? folder.appendingPathComponent("AnimatedFree.macpoly") : animated
        if holds { _ = try PackageWriter().write(snapshot: free, to: freed) }
        _ = try PackageWriter().write(snapshot: unpainted(free), to: bareMoving)

        var jobs = [(name: String, arguments: (URL) -> [String])]()
        var left = [ExchangeFormat]()
        for format in ExchangeFormat.allCases {
            guard ExchangeRegistry.profile(format, direction: .write).available else { left.append(format); continue }
            func add(_ name: String, _ source: URL, _ doc: DocumentSnapshot, frame: Int?, _ extra: [String] = []) {
                let report = ExchangeRegistry.preflight(format, snapshot: doc, frame: frame, sidecars: extra.contains("--sidecars"))
                XCTAssertFalse(report.isBlocked, "\(name): \(report.errors.map(\.message))")
                let losses = report.requiredLossCodes.map(\.rawValue).sorted().joined(separator: ",")
                jobs.append((name, { out in
                    ["exchange", "export", source.path, "--format", format.rawValue, "--output", out.appendingPathComponent("Scene." + format.rawValue).path]
                        + (frame.map { ["--frame", String($0)] } ?? []) + (losses.isEmpty ? [] : ["--allow-loss", losses]) + extra
                }))
            }
            let isUSD = [.usd, .usda, .usdc, .usdz].contains(format)
            if isUSD, holds {
                let errors = ExchangeRegistry.preflight(format, snapshot: moving, frame: nil, sidecars: false).errors
                XCTAssertTrue(errors.contains { $0.message.contains("IK deformation") && $0.suggestedAction != nil }, "\(format.rawValue) says why it cannot hold the feet: \(errors)")
            }
            switch format {
            case .abc: if rich != moving { add("abc, blocks that disappear", posed, rich, frame: nil) }
            // This one takes only density grids.
            case .vdb: left.append(format)
            case .usdc:
                add("usdc, one pose", bare, unpainted(rich), frame: 1)
                add("usdc, moving", bareMoving, unpainted(free), frame: nil)
            default: add("\(format.rawValue), one pose", posed, rich, frame: 1)
            }
            if [.glb, .gltf, .usd, .usda, .usdz, .fbx, .abc].contains(format) { add("\(format.rawValue), moving", isUSD ? freed : animated, isUSD ? free : moving, frame: nil) }
            if format == .obj { add("obj with materials", posed, rich, frame: 1, ["--sidecars"]) }
        }
        jobs.append(("blend", { ["blend", "save", animated.path, $0.appendingPathComponent("Scene.blend").path, "--accept-losses"] }))
        for cache in ["pc2", "mdd"] {
            jobs.append((cache, { ["exchange", "motion-save", animated.path, "--object", mover, "--output", $0.appendingPathComponent("Motion." + cache).path] }))
        }
        // SPZ is only read, and binary USD needs a tool of the system.
        XCTAssertTrue(Set(left).isSubset(of: [.spz, .vdb, .usdc]), "\(left)")

        var rounds = [[String: [String: Data]]]()
        for round in 0..<2 {
            // Dates in archives count in steps of two seconds.
            if round > 0 { Thread.sleep(forTimeInterval: 2.5) }
            var made = [String: [String: Data]]()
            for (index, job) in jobs.enumerated() {
                let out = folder.appendingPathComponent("\(round)-\(index)")
                try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                let result = try run(job.arguments(out))
                XCTAssertEqual(result.code, 0, "\(job.name): \(result.text.suffix(600))")
                made[job.name] = try files(out)
                XCTAssertFalse(made[job.name]?.isEmpty ?? true, job.name)
            }
            rounds.append(made)
        }
        for job in jobs {
            let first = rounds[0][job.name] ?? [:], second = rounds[1][job.name] ?? [:]
            XCTAssertEqual(first.keys.sorted(), second.keys.sorted(), job.name)
            for (name, data) in first.sorted(by: { $0.key < $1.key }) {
                guard let other = second[name], other != data else { continue }
                let at = zip(data, other).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(data.count, other.count)
                let near = String(decoding: data[max(0, at - 60)..<min(data.count, at + 60)], as: UTF8.self).filter { $0.isASCII && !$0.isNewline }
                XCTFail("\(job.name): \(name) differs from byte \(at) of \(data.count) and \(other.count). \(near)")
            }
        }
        return rounds[0]
    }
}
