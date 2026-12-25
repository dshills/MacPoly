import Foundation
@testable import PolyCore
@testable import PolyEvaluation
@testable import PolyExchange
import XCTest
import simd

final class ParticleExchangeTests: XCTestCase {
    private func run(_ doc: inout DocumentSnapshot, _ command: DocumentCommand) throws {
        doc = try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    /// A stretched, turned emitter whose particles fall for ten frames and fade.
    private func scene(rate: Double = 240, shows: Bool = true, fades: Bool = true) throws -> (DocumentSnapshot, ObjectID) {
        var doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube(), red = MaterialResource(name: "Red", baseColorFactor: [1, 0, 0, 1])
        doc.materials[red.id] = red
        let object = SceneObject(name: "Tap", collectionID: doc.rootCollectionID, transform: Transform(translation: [3, 4, 5], rotation: Quatd(axis: simd_normalize([1, 2, 3]), angleRadians: 1), scale: [3, 1, 0.5]),
                                 kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [red.id])))
        try run(&doc, .addObject(object: object, mesh: mesh))
        try run(&doc, .setParticles(settings: [object.id: ParticleEmitter(showsEmitter: shows, endFrame: 9, rate: rate, life: .init(1, variation: 0.3),
            colorOverLife: fades ? [.init(position: 0, color: .one), .init(position: 1, color: [1, 1, 1, 0])] : [])]))
        let clip = AnimationClip(name: "Fall", fps: 24, startFrame: 0, endFrame: 10)
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id
        return (doc, object.id)
    }

    private func places(_ doc: DocumentSnapshot, _ id: ObjectID, _ frame: Int) throws -> [SIMD3<Double>] {
        let shown = try ParticleStore.shared.frame(doc, clipID: doc.renderSettings.activeClipID, emitter: id, tick: TimeClock.frameToTicks(frame: frame, fps: 24), waits: true)
        return shown.groups.flatMap(\.placements).map { shown.anchor + SIMD3(Double($0.localMatrix[3].x), Double($0.localMatrix[3].y), Double($0.localMatrix[3].z)) }
    }

    private func values(_ text: String, _ attribute: String, _ frame: Int) throws -> [String] {
        let start = try XCTUnwrap(text.range(of: attribute + ".timeSamples = {")?.upperBound), line = try XCTUnwrap(text.range(of: "\n                \(frame): [", range: start..<text.endIndex) ?? text.range(of: " \(frame): [", range: start..<text.endIndex))
        let end = try XCTUnwrap(text.range(of: "]", range: line.upperBound..<text.endIndex)?.lowerBound)
        return text[line.upperBound..<end].components(separatedBy: attribute.contains("[]") && attribute.contains("3") || attribute.contains("quat") ? "), " : ", ").filter { !$0.isEmpty }
    }

    func testUSDCarriesTheMotionAsAPointInstancer() throws {
        let (doc, id) = try scene()
        let (text, _, report) = try USDExporter.exportUSDA(snapshot: doc, options: .init(includeAnimation: true, approvedLosses: Set(ExchangeLossCode.allCases)))
        XCTAssertTrue(text.contains("def PointInstancer \"Tap_Particles\""))
        XCTAssertTrue(report.informationalNotes.contains { $0.contains("point instancers") && $0.contains("Tap") })
        XCTAssertFalse(report.losses.contains { $0.message.contains("particles") })
        for frame in [0, 4, 10] {
            let world = try places(doc, id, frame), points = try values(text, "point3f[] positions", frame), ids = try values(text, "int64[] ids", frame)
            XCTAssertEqual(points.count, world.count)
            XCTAssertEqual(ids.count, world.count)
            XCTAssertEqual(try values(text, "int[] protoIndices", frame).count, world.count)
            XCTAssertEqual(try values(text, "quath[] orientations", frame).count, world.count)
            let first = points[0].trimmingCharacters(in: CharacterSet(charactersIn: "() ")).components(separatedBy: ", ").compactMap(Double.init)
            let anchor = SIMD3<Double>(3, 4, 5)
            XCTAssertEqual(simd_distance(anchor + SIMD3(first[0], first[1], first[2]), world[0]), 0, accuracy: 1e-4)
        }
        // Apple's own reader and checker accept it.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Particles-\(UUID()).usda")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(text.utf8).write(to: file)
        let reader = Process(), output = Pipe()
        reader.executableURL = URL(fileURLWithPath: "/usr/bin/usdcat")
        reader.arguments = ["--flatten", file.path]
        reader.standardOutput = output
        reader.standardError = output
        try reader.run()
        let read = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        reader.waitUntilExit()
        XCTAssertEqual(reader.terminationStatus, 0, String(read.prefix(400)))
        XCTAssertTrue(read.contains("PointInstancer"))
        XCTAssertFalse(read.contains("Warning"), String(read.prefix(400)))
    }

    func testTooManyForUSDKeepTheFirstFrameAndSaySo() throws {
        let (doc, _) = try scene(rate: 40_000, fades: false)
        let (text, _, report) = try USDExporter.exportUSDA(snapshot: doc, options: .init(includeAnimation: true, approvedLosses: Set(ExchangeLossCode.allCases)))
        XCTAssertFalse(text.contains("PointInstancer"))
        let loss = try XCTUnwrap(report.losses.first { $0.message.contains("10,000") })
        XCTAssertEqual(loss.affectedEntities, ["Tap"])
        XCTAssertEqual(loss.code, .animation)
        XCTAssertTrue(text.contains("Placement_0"))
    }

    func testGLBCarriesTheChosenFrameInTheRightPlace() throws {
        for shows in [true, false] {
            let (doc, id) = try scene(shows: shows), world = try places(doc, id, 5).sorted { $0.y < $1.y }
            let report = GLBExporter.preflightGLBExport(snapshot: doc, options: .init(currentPoseFrame: 5))
            XCTAssertEqual(report.errors.map(\.message), [])
            XCTAssertTrue(report.losses.contains { $0.code == .animation && $0.message.contains("frame 5") && $0.affectedEntities == ["Tap"] })
            let (data, _) = try GLBExporter.exportGLB(snapshot: doc, options: .init(currentPoseFrame: 5, approvedLosses: Set(ExchangeLossCode.allCases)))
            let length = Int(data[12..<16].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data[20..<20 + length]) as? [String: Any]), nodes = try XCTUnwrap(json["nodes"] as? [[String: Any]])
            let parent = try XCTUnwrap(nodes.first { $0["name"] as? String == "Tap" })
            let object = doc.objects[id]!.transform.matrix
            var found = [SIMD3<Double>]()
            for index in parent["children"] as? [Int] ?? [] {
                guard let m = (nodes[index]["matrix"] as? [NSNumber])?.map(\.doubleValue) else { continue }
                found.append((object * SIMD4(m[12], m[13], m[14], 1)).xyz3)
                // Round balls, also on a stretched emitter.
                let linear = object.upperLeft3x3 * simd_double3x3([m[0], m[1], m[2]], [m[4], m[5], m[6]], [m[8], m[9], m[10]])
                XCTAssertEqual(simd_length(linear.columns.0), simd_length(linear.columns.2), accuracy: 1e-5)
                XCTAssertEqual(simd_dot(linear.columns.0, linear.columns.1), 0, accuracy: 1e-6)
            }
            found.sort { $0.y < $1.y }
            XCTAssertEqual(found.count, world.count)
            for (a, b) in zip(found, world) { XCTAssertEqual(simd_distance(a, b), 0, accuracy: 1e-3) }
        }
    }

    func testFadingMaterialsNeverReachAFile() throws {
        var (doc, id) = try scene()
        doc.objects[id]?.transform = Transform(translation: [3, 4, 5])
        let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: doc.renderSettings.activeClipID, frame: 8, quality: .full)
        XCTAssertTrue(packet.instanceBatches.contains { $0.prototype.materialSlots.contains { slot in slot.map { doc.materials[$0] == nil } ?? false } })
        let moved = packet.hangingParticlesOnEmitters(in: doc)
        for batch in moved.instanceBatches { XCTAssertTrue(batch.prototype.materialSlots.allSatisfy { slot in slot.map { doc.materials[$0] != nil } ?? true }) }
        XCTAssertEqual(moved.instanceBatches.map(\.placements.count), packet.instanceBatches.map(\.placements.count))
    }

    /// Forces and bonds alone, without any particles.
    func testEveryFormatNamesForcesAndBonds() throws {
        for isShattered in [false, true] {
            var doc = DocumentSnapshot.makeEmpty()
            let mesh = MeshHandle.cube(), box = SceneObject(name: "Box", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
            try run(&doc, .addObject(object: box, mesh: mesh))
            if isShattered {
                try run(&doc, .shatter(Shatter.result(doc, object: box.id, settings: .init(pieces: 4))))
                XCTAssertEqual(doc.shatterGroups.count, 1)
            } else {
                var wind = SceneObject(name: "Wind", collectionID: doc.rootCollectionID, kind: .empty)
                wind.forceField = ForceField(kind: .wind)
                try run(&doc, .addObject(object: wind))
            }
            let formats = ExchangeFormat.allCases.filter { ExchangeRegistry.profile($0, direction: .write).capabilities.values.contains { $0 != .unsupported } }
            XCTAssertGreaterThanOrEqual(formats.count, 8)
            for format in formats {
                let report = ExchangeRegistry.preflight(format, snapshot: doc, frame: 0)
                XCTAssertTrue(report.losses.contains { $0.affectedEntities.contains { $0.contains("force fields and the bonds") } }, "\(format) \(isShattered) \(report)")
            }
            XCTAssertTrue(BlendSave.preflight(snapshot: doc).losses.contains { $0.contains("force fields and the bonds") }, "Blender \(isShattered)")
        }
    }

    func testFormatsWithoutMotionNameWhatIsLost() throws {
        for shows in [true, false] {
            let (doc, _) = try scene(shows: shows)
            // Without a chosen frame there is no frame to show.
            let whole = GLBExporter.preflightGLBExport(snapshot: doc, options: .init())
            XCTAssertEqual(whole.errors.map(\.message), [])
            XCTAssertTrue(whole.losses.contains { $0.message.contains("left out") && $0.affectedEntities == ["Tap"] })
            for format in [ExchangeFormat.glb, .fbx, .obj, .usda, .ply] {
                let report = ExchangeRegistry.preflight(format, snapshot: doc, frame: 5)
                XCTAssertEqual(report.errors.map(\.message), [], "\(format) \(shows)")
                XCTAssertTrue(report.losses.contains { $0.code == .animation && $0.affectedEntities.contains("Tap") || format == .usda }, "\(format)")
                XCTAssertTrue(report.losses.contains { $0.affectedEntities.contains { $0.contains("Particle settings") } }, "\(format)")
            }
            // Before the first particle there is only the emitter, or nothing.
            XCTAssertEqual(ExchangeRegistry.preflight(.glb, snapshot: doc, frame: -5).errors.map(\.message), [], "\(shows)")
            XCTAssertEqual(ExchangeRegistry.preflight(.obj, snapshot: doc, frame: -5).errors.map(\.message), [], "\(shows)")
        }
    }
}

private extension SIMD4<Double> { var xyz3: SIMD3<Double> { SIMD3(x, y, z) } }
