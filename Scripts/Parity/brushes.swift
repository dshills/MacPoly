// Q17/Q18 CPU replay. Measures native operations independently from display and tablet input.
import Foundation
import CryptoKit
import simd
import PolyCore
import PolyStorage

@main struct BrushProbe {
    var samples: [String: [Double]] = [:]
    var bytes: [String: UInt64] = [:]
    mutating func measure<T>(_ label: String, _ operation: () throws -> T) rethrows -> T {
        let start = DispatchTime.now().uptimeNanoseconds
        let result = try operation()
        let dt = Double(DispatchTime.now().uptimeNanoseconds-start)/1e6
        samples[label, default: []].append(dt)
        return result
    }

    mutating func run(_ url: URL) throws {
        let doc = try PackageReader().read(at:url).snapshot
        guard let (id, sculpt) = doc.sculpts.first, let cage = doc.meshes[id],
              let (host, coat) = doc.grooms.first, let owner = doc.objects[host]?.kind.meshData,
              let mesh = doc.meshes[owner.meshID] else {
            throw PolyCoreError.invalidOperation("Expected a sculpt and a bound groom.")
        }
        bytes["start"] = BenchmarkFixtures.currentPeakFootprintBytes()
        let options = CommandLine.arguments.dropFirst(2)
        let mode = options.dropFirst().first ?? "off"
        guard let runs = Int(options.first ?? "1"), (1...100).contains(runs), ["off", "mirror"].contains(mode) else {
            throw PolyCoreError.invalidOperation("Use 1...100 repetitions and off or mirror.")
        }
        let mirror = mode == "mirror"
        var signature: [String:String] = [:]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        func digest(_ data: Data) -> String { Data(SHA256.hash(data:data)).base64EncodedString() }
        for run in 0..<runs {
            let session = try measure("quadBegin") { try MultiresSession(sculpt:sculpt,cage:cage) }
            let brush = MultiresBrush(kind:.draw,radius:0.19,strength:0.1,symmetryX:mirror)
            for k in 0..<100 {
                let angle = Double(k) * Double.pi / 50
                let sample = SculptSample(position:SIMD3(0.08*sin(angle),0.04*cos(angle),1.053),
                                          normal:SIMD3(0,0,1),pressure:0.52+0.42*sin(3*angle),
                                          tilt:SIMD2(0.3,-0.21))
                try measure("quadDab") { try session.dab(brush:brush,sample:sample) }
                if k%4 == 0 { _ = try measure("quadPreview") { try session.snapshot() } }
            }
            let result = try measure("quadFinish") { try session.finish() }
            guard result != sculpt else { throw PolyCoreError.invalidOperation("Stroke missed the face.") }
            let history = TransactionHistory(initialSnapshot:doc)
            let commit = measure("quadCommit") { history.commit(command:.setMultires(meshID:id,sculpt:result)) }
            guard commit.isCommitted, history.undoCount == 1 else {
                throw PolyCoreError.invalidOperation("Expected one reversible stroke.")
            }
            let current = [
                "meshSHA256":try digest(result.activeMesh.encodeMPMesh().get()),
                "recordSHA256":try digest(encoder.encode(result.record)),
                "historyBytes":String(history.totalHistoryBytes),
                "revision":String(history.currentSnapshot.revision)
            ]
            if run == 0 {
                signature = current
                _ = try measure("quadUndo") { try history.undo().get() }
                let original = history.currentSnapshot.sculpts[id]
                guard original == sculpt, original?.activeMesh.contentHashHex == sculpt.activeMesh.contentHashHex else {
                    throw PolyCoreError.invalidOperation("Undo changed the original sculpt.")
                }
                _ = try measure("quadRedo") { try history.redo().get() }
                let restored = history.currentSnapshot.sculpts[id]
                guard restored == result, restored?.activeMesh.contentHashHex == result.activeMesh.contentHashHex else {
                    throw PolyCoreError.invalidOperation("Redo changed the edited sculpt.")
                }
            } else if signature != current {
                throw PolyCoreError.invalidOperation("Sculpt replay changed the mesh, patches or history.")
            }
        }
        bytes["afterSculpt"] = BenchmarkFixtures.currentPeakFootprintBytes()
        let comb = GroomBrush(kind:.comb,radius:0.63,strength:0.5)
        var guides = coat
        for k in 0..<30 {
            let sample = SculptSample(position:SIMD3(0.43*sin(Double(k)/6),1.26,0),normal:SIMD3(0,1,0),
                                      pressure:0.46,delta:SIMD3(0,0,-0.015))
            guides = try measure("comb10k") { try guides.applying(comb,samples:[sample],on:mesh) }
            let strands = try measure("groom10k") { try guides.deformed(on:mesh) }
            guard strands.count == 10000 else { throw PolyCoreError.invalidOperation("Unexpected guide count.") }
        }
        bytes["afterGroom"] = BenchmarkFixtures.currentPeakFootprintBytes()
        let base = MeshHandle.plane(width:4,depth:4,segX:5,segZ:5)
        var surface = base
        for i in 0..<100 {
            let p = SIMD3(Double(i%10)*0.21-0.945,0,Double(i/10)*0.21-0.945)
            let sample = SculptSample(position:p,normal:SIMD3(0,1,0),
                pressure:0.1+Double(i%17)*0.05,tilt:SIMD2(0.2,-0.1))
            surface = try measure("adaptiveStroke") {
                let session = try DynamicTopologySession(mesh:surface,detailSize:0.19)
                try session.dab(brush:.init(kind:.draw,radius:0.32,strength:0.23),sample:sample)
                return try session.finish()
            }
        }
        guard surface.faceCount > base.faceCount*2 else { throw PolyCoreError.invalidOperation("No refinement.") }
        bytes["afterDynamic"] = BenchmarkFixtures.currentPeakFootprintBytes()
        let summaries = samples.mapValues { timings in
            let sorted = timings.sorted()
            return ["p50": sorted[(sorted.count-1)/2], "p95": sorted[Int(ceil(Double(sorted.count)*0.95))-1]]
        }
        let report: [String:Any] = ["samplesMs":samples,"summaryMs":summaries,"peakBytes":bytes,
                                     "adaptiveFaces":surface.faceCount,"quadVertices":sculpt.activeMesh.vertexCount,
                                     "quadReplays":runs,"symmetryX":mirror,"quadResult":signature]
        print(String(decoding:try JSONSerialization.data(withJSONObject:report,options:.sortedKeys),as:UTF8.self))
    }

    static func main() throws {
        var probe = BrushProbe()
        try probe.run(URL(fileURLWithPath:CommandLine.arguments[1]))
    }
}
