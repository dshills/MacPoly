import Metal
import PolyCore
import PolyEvaluation
import PolyJobs
import XCTest
import simd

/// Finished pictures show what the rules do. Each one is compared with a scene where the driven parts were put there by hand.
final class ObjectRuleRenderTests: XCTestCase {
    private struct Machine {
        var doc = DocumentSnapshot.makeDefault()
        var driven = [ObjectID]()

        init() throws {
            let cube = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
            doc.objects[cube] = nil
            doc.objectOrder.removeAll { $0 == cube }
            for id in doc.collections.keys { doc.collections[id]?.objectIDs.removeAll { $0 == cube } }
            func rule(_ rule: ObjectRule) -> [ObjectConstraint] { [ObjectConstraint(kind: .rule(rule))] }
            let small = SIMD3(repeating: 0.4)
            let slope = add("Slope", [4, 0.1, 2], Transform(rotation: Quatd(axis: [0, 0, 1], angleDegrees: 15)))
            let mover = add("Mover", small, Transform(translation: [-1.5, 2, 0.6]))
            let pin = add("Pin", small, Transform(translation: [0.5, 1, -0.6]))
            driven.append(add("Piston", small, Transform(translation: [0.5, 2, -0.6]), rule(.distance(.init(length: 1.2, slide: .y), to: pin))))
            driven.append(add("Latch", small, Transform(translation: [1.4, 1.4, 0]),
                              rule(.move(.init(source: .init(.move, .x, from: -1.5, to: 1.5), result: .init(.turn, .z, from: 0, to: 80)), with: mover))))
            // The foot walks with keys. The ground decides its height and its slant.
            let foot = add("Foot", [0.4, 0.1, 0.4], Transform(translation: [-1.5, 0, 0.6]), rule(.surface(.init(gap: 0.05, leans: true), on: slope)))
            driven.append(foot)
            var clip = AnimationClip(name: "Run", fps: 24, startFrame: 0, endFrame: 24)
            func moves(_ id: ObjectID, _ from: SIMD3<Double>, _ to: SIMD3<Double>) -> AnimationTrack {
                AnimationTrack(target: .objectTranslation(id), keyframes: [Keyframe(tick: 0, value: .vec3(from), interpolation: .linear),
                                                                           Keyframe(tick: clip.tick(atFrame: 24), value: .vec3(to), interpolation: .linear)])
            }
            clip.tracks = [moves(mover, [-1.5, 2, 0.6], [1.5, 2, 0.6]), moves(pin, [0.2, 0.8, -0.6], [0.9, 1.3, -0.6]), moves(foot, [-1.5, 0, 0.6], [1.5, 0, 0.6])]
            doc.clips = [clip.id: clip]
            doc.renderSettings.activeClipID = clip.id
        }

        private mutating func add(_ name: String, _ size: SIMD3<Double>, _ place: Transform, _ rules: [ObjectConstraint] = []) -> ObjectID {
            let mesh = MeshHandle.cube(size: size)
            doc.meshes[mesh.meshID] = mesh
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, transform: place, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [nil])), constraints: rules)
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
            return object.id
        }

        func packet(_ doc: DocumentSnapshot, _ frame: Int) -> RenderPacket {
            SceneEvaluator().evaluate(snapshot: doc, clipID: doc.renderSettings.activeClipID, frame: frame)
        }

        /// Without rules, and the driven parts either where the rules put them at this frame or where they are without any.
        func byHand(_ frame: Int, moved: Bool) throws -> DocumentSnapshot {
            var still = doc
            let worlds = packet(doc, frame).worldMatrices
            for id in still.clips.keys { still.clips[id]?.tracks.removeAll { driven.contains($0.target.objectID) } }
            for id in driven {
                still.objects[id]?.constraints = []
                if moved { still.objects[id]?.transform = try Transform.reparent(worldMatrix: XCTUnwrap(worlds[id]), newParentWorld: matrix_identity_double4x4) }
            }
            return still
        }
    }

    private func difference(_ a: Data, _ b: Data) -> Double {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        return zip(a, b).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(a.count)
    }

    private func check(_ backend: any FrameRenderBackend, samples: Int) throws {
        let machine = try Machine()
        for frame in [6, 20] {
            func picture(_ doc: DocumentSnapshot) throws -> Data {
                let packet = machine.packet(doc, frame)
                XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics.map(\.message))")
                return try backend.renderFrame(packet: packet, width: 160, height: 90, samplesPerPixel: samples, transparentBackground: false)
            }
            let shown = try picture(machine.doc)
            XCTAssertLessThan(difference(shown, try picture(machine.byHand(frame, moved: true))), 0.05, "frame \(frame)")
            XCTAssertGreaterThan(difference(shown, try picture(machine.byHand(frame, moved: false))), 0.3, "Without the rules the picture is another one, frame \(frame).")
        }
    }

    func testFinishedPicturesShowTheRules() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No graphics chip") }
        try check(MetalFrameRenderBackend(), samples: 1)
    }

    func testTracedPicturesShowTheRules() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No graphics chip") }
        var settings = PathTracerSettings()
        (settings.samplesPerPixel, settings.maxBounces, settings.enableDenoiser) = (4, 2, false)
        try check(PathTracedFrameRenderBackend(settings: settings), samples: 4)
    }
}
