import CryptoKit
import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyGeometry

/// Headless diagnostic for the same invalidated stack as presentation.swift.
/// The clock ends after evaluation and display triangulation, before GPU work.
/// Verify the actual display payload outside the measured window.
@main
struct TwistProbe {
    static func main() throws {
        let width = UInt32(250), depth = UInt32(100)
        let mesh = MeshHandle.sinusoidGrid(quadsX:width,quadsZ:depth,sizeX:20,sizeZ:10,amplitude:0.15,seed:421)
        let scene = BenchmarkFixtures.buildGridSnapshot(meshes:[(mesh,.identity,nil)],materials:[:],images:[:])
        let host = scene.objectOrder[0]
        let camera = CameraOverride.lookAt(eye:[0,14,20],target:.zero)
        let evaluator = SceneEvaluator()
        let count = Int(CommandLine.arguments.dropFirst().first ?? "60")!
        precondition((1...200).contains(count))
        let center = (mesh.bounds.min + mesh.bounds.max) * 0.5
        var times = [Double]()
        var digest = SHA256()
        var meshHashes = Set<String>()
        var idChanges = 0
        for step in -3..<count {
            let angle = Double(step+4)*0.5
            let start = DispatchTime.now().uptimeNanoseconds
            var input = scene
            var data = input.objects[host]!.kind.meshData!
            data.modifiers = [ModifierSpec(kind:.simpleDeform(mode:.twist,axis:.x,angleDegrees:angle,factor:0.1))]
            input.objects[host]?.kind = .mesh(data)
            input.revision += UInt64(step+4)
            let packet = evaluator.evaluate(snapshot:input,frame:0,quality:.full,selection:.init(),
                                            cameraOverride:camera,aspectRatio:16.0/9)
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) * 1e-6
            guard !packet.hasBlockingErrors, packet.stats.visibleTriangleCount == 50_000,
                  let entry = packet.meshes.values.first, entry.displayMesh.indexCount == 150_000,
                  meshHashes.insert(entry.evaluatedMeshHash).inserted else { fatalError("Stale or invalid display") }
            let result = entry.meshHandle
            precondition(result.vertexCount == mesh.vertexCount && result.cornerCount == mesh.cornerCount)
            if result.faces.first!.id != mesh.faces.first!.id { idChanges += 1 }
            let src = mesh.vertices, dst = result.vertices
            for i in src.indices {
                let p = SIMD3<Double>(pgVec3d:src[i].position) - center
                let a = p.x/20 * angle * .pi / 180
                let expected = SIMD3(p.x,p.y*cos(a)-p.z*sin(a),p.y*sin(a)+p.z*cos(a)) + center
                precondition(simd_distance(expected,SIMD3<Double>(pgVec3d:dst[i].position)) < 1e-10)
            }
            let display = entry.displayMesh
            // Stable topology IDs can differ between a fresh raw rebuild
            // and a topology-preserving deformation. Compare all visual fields.
            var payload = [Float]()
            payload.reserveCapacity(display.indexCount * 14)
            let vertices = display.vertices
            for idx in display.indices {
                let v = vertices[Int(idx)]
                payload.append(v.position.x); payload.append(v.position.y); payload.append(v.position.z)
                payload.append(v.normal.x); payload.append(v.normal.y); payload.append(v.normal.z)
                payload.append(v.tangent.x); payload.append(v.tangent.y); payload.append(v.tangent.z); payload.append(v.tangent.w)
                payload.append(v.uv.x); payload.append(v.uv.y); payload.append(v.mask)
                payload.append(Float(bitPattern:v.materialSlot))
            }
            payload.withUnsafeBytes { digest.update(bufferPointer:$0) }
            if step >= 0 { times.append(elapsed) }
        }
        let p95 = times.sorted()[Int(ceil(0.95*Double(count)))-1]
        let hex = digest.finalize().map { String(format:"%02x",$0) }.joined()
        let report: [String:Any] = ["boundary":"input-to-full-display-packet","samplesMS":times,
                                    "p95MS":p95,"displayDigest":hex,"reassignedFirstFace":idChanges]
        let output = try JSONSerialization.data(withJSONObject:report,options:.sortedKeys)
        print(String(decoding:output,as:UTF8.self))
    }
}
