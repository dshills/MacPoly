import Foundation
import PolyCore
import PolyEvaluation
import XCTest
import simd
@testable import PolyExchange

final class ShapeKeyExchangeTests: XCTestCase {
    private func scene(_ edit: (inout MeshObjectData, MeshHandle) -> Void) -> (doc: DocumentSnapshot, id: ObjectID) {
        var doc = DocumentSnapshot.makeEmpty(name: "Face")
        let mesh = MeshHandle.cube(size: [2, 2, 2])
        doc.meshes[mesh.meshID] = mesh
        doc.meshNames[mesh.meshID] = "Head"
        var data = MeshObjectData(meshID: mesh.meshID, materialSlots: [nil])
        edit(&data, mesh)
        let object = SceneObject(name: "Head", collectionID: doc.rootCollectionID, kind: .mesh(data))
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        return (doc, object.id)
    }
    private func keys(_ doc: DocumentSnapshot) -> [ShapeKey] { doc.objects.values.compactMap(\.kind.meshData).first { !$0.shapeKeys.isEmpty }?.shapeKeys ?? [] }

    private func through(_ format: String, _ doc: DocumentSnapshot) throws -> DocumentSnapshot {
        switch format {
        case "glb": return try GLBImporter.importGLB(data: GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: Set(ExchangeLossCode.allCases))).data, name: "Back").snapshot
        case "fbx": return try FBXImporter.importFBX(data: FBXExporter(doc, options: .init()).scene.encoded(), name: "Back").snapshot
        default:
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appendingPathComponent("Face.blend")
            _ = try BlendSave.write(snapshot: doc, to: url, acceptLosses: true)
            return try BlendProject(from: url).convert(acceptLosses: true)
        }
    }

    func testNamesOrderAndRangesSurvive() throws {
        let doc = scene { data, mesh in
            let p = mesh.vertices[0].id
            data.shapeKeys = [ShapeKey(name: "Smile Right", weight: 1.5, vertexDeltas: [p: [0, 1, 0]], range: -1...2),
                              ShapeKey(name: "Blink", weight: -0.5, vertexDeltas: [p: [1, 0, 0]], range: -1...1),
                              ShapeKey(name: "Angry", weight: 0.25, vertexDeltas: [p: [0, 0, 1]])]
        }.doc
        for format in ["glb", "fbx", "blend"] {
            let back = keys(try through(format, doc))
            XCTAssertEqual(back.map(\.name), ["Smile Right", "Blink", "Angry"], format)
            for (a, b) in zip(back.map(\.weight), [1.5, -0.5, 0.25]) { XCTAssertEqual(a, b, accuracy: 1e-6, format) }
            XCTAssertEqual(back.last?.range, 0...1, format)
            if format == "blend" { XCTAssertEqual(back.map(\.range), [-1...2, -1...1, 0...1]) }
        }
    }

    func testMutedAndSoloKeysArriveAsTheyLook() throws {
        for solo in [false, true] {
            let doc = scene { data, mesh in
                let p = mesh.vertices[0].id
                data.shapeKeys = [ShapeKey(name: "A", weight: 0.5, vertexDeltas: [p: [0, 1, 0]], isMuted: true),
                                  ShapeKey(name: "B", weight: 0.25, vertexDeltas: [p: [1, 0, 0]], isSolo: solo)]
            }.doc
            for format in ["glb", "fbx", "blend"] {
                let back = keys(try through(format, doc))
                XCTAssertEqual(back.map(\.name), ["A", "B"], format)
                for (a, b) in zip(back.map(\.weight), [0, solo ? 1 : 0.25]) { XCTAssertEqual(a, b, accuracy: 1e-6, format) }
            }
        }
    }

    func testFaceSliderMotionBecomesKeyMotion() throws {
        var (doc, id) = scene { data, mesh in
            let key = ShapeKey(name: "Jaw", weight: 0, vertexDeltas: [mesh.vertices[0].id: [0, -1, 0]])
            data.shapeKeys = [key]
            data.faceControls = [FaceControl(name: "Jaw", position: .zero, links: [.init(key.id, .up)])]
        }
        // A slider that only stands somewhere is part of the weight.
        var still = doc
        var data = try XCTUnwrap(still.objects[id]?.kind.meshData)
        data.faceControls[0].value = [0, 0.4]
        still.objects[id]?.kind = .mesh(data)
        for format in ["glb", "fbx", "blend"] { XCTAssertEqual(try XCTUnwrap(keys(through(format, still)).first?.weight), 0.4, accuracy: 1e-6, format) }

        let clip = AnimationClip(name: "Talk", fps: 24, startFrame: 0, endFrame: 24), control = data.faceControls[0].id
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id
        for (frame, value) in [(0, 0.0), (12, 1.0), (24, 0.0)] {
            let command = try doc.movingFaceControl(control, of: id, to: [0, value], key: (clip.id, clip.tick(atFrame: frame)))
            doc = try DocumentReducer.apply(command: command, to: doc, selection: .init()).get().snapshot
        }
        XCTAssertTrue(ExchangeRegistry.authoringResources(doc).contains { $0.hasPrefix("Face sliders") })
        for format in ["glb", "fbx", "blend"] {
            let back = try through(format, doc), key = try XCTUnwrap(keys(back).first), made = try XCTUnwrap(back.clips.values.first, format)
            for (frame, value) in [(0, 0.0), (6, 0.5), (12, 1), (18, 0.5)] {
                let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: back, clipID: made.id, tick: made.tick(atFrame: frame)).pose
                XCTAssertEqual(pose.shapeKeyWeights[key.id] ?? key.weight, value, accuracy: 1e-3, "\(format) \(frame)")
            }
        }
    }
}
