import Foundation
import PolyCore
import PolyEvaluation
import PolyMetal
import XCTest

enum RayPortalFixture {
    static let plan = PathTraceTilePlan(width: 32, height: 32, tileSize: 32, transparentBackground: true)
    static let settings = PathTracerSettings(samplesPerPixel: 1, maxBounces: 1,
                                             enableDenoiser: false, enableAOVExport: true)
    struct Reference: Decodable {
        let cases: [Sample]
        let chainAtLimitOne: SIMD4<Float>
        let transparentMaxBounces: Int
    }
    struct Sample: Decodable {
        let name: String
        let offset, direction: SIMD3<Double>?
        let relative, chain: Bool
        let rgba: SIMD4<Float>
    }

    static func reference() throws -> Reference {
        let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let file = base.appendingPathComponent("Fixtures/Parity/RayPortal/reference.json")
        return try JSONDecoder().decode(Reference.self, from: Data(contentsOf: file))
    }

    static func scene(_ sample: Sample? = nil, count: Int = 0) throws -> DocumentSnapshot {
        let mesh = try MeshHandle.buildFromRaw(positions: [[-1,-1,0],[1,-1,0],[1,1,0],[-1,1,0]],
            faceCornerCounts: [4], faceVertexIndices: [0,1,2,3], cornerUVs: [[0,0],[1,0],[1,1],[0,1]]).get().mesh
        var doc = DocumentSnapshot.makeEmpty()
        let root = doc.rootCollectionID
        func panel(_ point: SIMD3<Double>, _ material: MaterialResource) {
            let item = SceneObject(name: material.name, collectionID: root, transform: .init(translation: point),
                                   kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
            doc.materials[material.id] = material
            doc.objects[item.id] = item
            doc.objectOrder.append(item.id)
        }
        doc.environment.ambientIntensity = 0
        let camera = SceneObject(name: "Camera", collectionID: root,
            transform: CameraMath.cameraWorldTransform(eye: [0,0,2],target: .zero),
            kind: .camera(CameraData(projection: .orthographic(width: 1.2))))
        doc.meshes[mesh.meshID] = mesh
        doc.objects = [camera.id:camera]
        doc.objectOrder = [camera.id]
        doc.renderSettings.activeCameraID = camera.id
        if let sample {
            let tint: SIMD3<Double> = [0.5,0.25,0.75]
            let scale: SIMD3<Double> = sample.relative || sample.offset == nil ? .one : .zero
            let graph = RayPortal.graph(tint: tint, scale: scale, offset: sample.offset ?? .zero,
                                        direction: sample.direction ?? .zero)
            panel(.zero, .init(name: "Portal", shaderGraph: graph))
            panel([0,0,-1], .init(name: "Near", emissiveFactor: [0.8,0.1,0.2]))
            panel([4,0,-1], .init(name: "Far", emissiveFactor: [0.2,0.4,0.6]))
            panel([4,0,1], .init(name: "Upper", emissiveFactor: [0.1,0.2,0.8]))
            if sample.chain {
                panel([4,0,0], .init(name: "Return", shaderGraph:
                    RayPortal.graph(tint: tint, scale: .zero, offset: [0,0,-0.2], direction: [0,0,-1])))
            }
        } else {
            for i in 0..<count {
                let graph = RayPortal.graph(scale: .zero, offset: [Double(i+1)*3,0,0.2])
                panel([Double(i)*3,0,0], .init(name: "Portal \(i)", shaderGraph: graph))
            }
            panel([Double(count)*3,0,-1], .init(name: "Exit", emissiveFactor: .one))
        }
        let objects = doc.objectOrder
        doc.collections[root]?.objectIDs = objects
        return doc
    }

    static func packet(_ doc: DocumentSnapshot) -> RenderPacket {
        SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full, aspectRatio: 1)
    }

    static func compare(trace: (DocumentSnapshot) throws -> PathTraceTile) throws {
        let reference = try reference()
        XCTAssertEqual(reference.transparentMaxBounces, RayPortal.maximumCrossings)
        XCTAssertEqual(reference.chainAtLimitOne, [0,0,0,1])
        XCTAssertEqual(reference.cases.count, 9)
        var error: Float = 0
        for sample in reference.cases {
            let tile = try trace(scene(sample))
            let center = 16*32+16
            let emission = try XCTUnwrap(tile.passes["Emission"])
            XCTAssertEqual(tile.beauty.count, 32*32)
            // Emission is an RGB pass. Only the combined pass carries alpha.
            for (value, channels) in [(tile.beauty[center],4),(emission[center],3)] {
                for c in 0..<channels {
                    XCTAssertEqual(value[c],sample.rgba[c],accuracy: 0.00001,sample.name)
                    error = max(error,abs(value[c]-sample.rgba[c]))
                }
            }
        }
        print("Ray Portal \(reference.cases.count) Cycles probes, maximum RGBA error \(error)")
        for count in [8,9] {
            let tile = try trace(scene(count: count))
            let expected: SIMD4<Float> = count == 8 ? .one : [0,0,0,1]
            XCTAssertTrue(tile.beauty.allSatisfy { $0 == expected })
        }
    }
}
