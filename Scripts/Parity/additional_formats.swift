import Foundation
import PolyCore
import PolyExchange
import simd

/// Q30. Run with additional_formats.py after building the native libraries.
@main enum AdditionalFormatsProof {
    private static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw ExchangeError.invalidInput(message) }
    }

    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1],isDirectory: true)
        var report = [String: [String: Double]]()
        for f in [ExchangeFormat.stl,.ply,.fbx,.abc,.svg,.vdb] {
            var snapshot = DocumentSnapshot.makeDefault()
            guard let id = snapshot.defaultInitialSelection.activeObjectID,
                  let meshID = snapshot.objects[id]?.kind.meshData?.meshID else {
                throw ExchangeError.invalidInput("Missing starter cube.")
            }
            if f == .vdb {
                let n = 8
                let density = Data((0..<(n*n*n)).map { UInt8(($0 * 13 + 1) % 256) })
                let volume = VolumeSource(dimensions: .init(repeating:n), origin:.init(1.5,2.5,3.5),
                                          spacing:.init(repeating:0.125),density:density)
                snapshot.geometrySources[meshID] = .volume(volume)
                snapshot.meshes[meshID] = try volume.generateMesh(id: meshID)
            } else {
                var parent = SceneObject(id:ObjectID(),name:"Reflected parent",collectionID:snapshot.rootCollectionID,kind:.empty)
                parent.transform.translation = SIMD3(2,4,-3)
                parent.transform.scale = SIMD3(-0.5,1,1.5)
                snapshot.objects[parent.id] = parent
                snapshot.collections[snapshot.rootCollectionID]?.objectIDs.append(parent.id)
                snapshot.objectOrder.append(parent.id)
                snapshot.objects[id]?.parentID = parent.id
            }
            let dest = root.appendingPathComponent("native."+f.rawValue)
            let plan = AdditionalExchange.preflight(f,snapshot:snapshot,selection:nil,frame:1)
            try require(!plan.isBlocked, "\(f) blocked: \(plan.errors)")
            try require(plan.requiredLossCodes.isSuperset(of: f == .fbx ? [.materials,.optics,.lighting] : [.hierarchy,.materials,.optics,.lighting]),
                        "\(f) lacks explicit preflight losses")
            let published = try AdditionalExchange.write(f,snapshot:snapshot,to:dest,selection:nil,frame:1,
                                                        approved:plan.requiredLossCodes)
            try require(published.warnings.isEmpty && published.errors.isEmpty, "\(f) unexpected write diagnostics")
            for origin in ["native","foreign"] {
                let path = root.appendingPathComponent(origin+"."+f.rawValue)
                let imported = try AdditionalExchange.read(f,from:path,authorizedRoot:nil)
                try require(imported.report.warnings.isEmpty && imported.report.errors.isEmpty,
                            "\(f) unexpected read diagnostics")
                guard let mesh = imported.snapshot.meshes.values.first else {
                    throw ExchangeError.invalidInput("No imported mesh from \(path).")
                }
                let key = origin+"."+f.rawValue
                if f == .vdb {
                    guard case .volume(let volume) = imported.snapshot.geometrySources.values.first else {
                        throw ExchangeError.invalidInput("VDB missing field.")
                    }
                    let expected = Data((0..<512).map { UInt8(($0 * (origin == "native" ? 13 : 11) + 1) % 256) })
                    try require(volume.origin == SIMD3(1.5,2.5,3.5) && volume.spacing == SIMD3(repeating:0.125) &&
                                volume.density == expected,"\(origin) OpenVDB density, spacing or origin")
                    report[key] = ["samples":Double(expected.count),"maxDensityByteError":0]
                } else {
                    let lo = SIMD3(1.5,3,f == .svg ? 0 : -4.5)
                    let hi = SIMD3(2.5,5,f == .svg ? 0 : -1.5)
                    let error = max(simd_length(imported.bounds.min-lo),simd_length(imported.bounds.max-hi))
                    try require(error <= 1e-5,"\(key) \(imported.bounds) bounds discrepancy \(error)")
                    var item = ["maxCornerErrorMeters":error,"faces":Double(mesh.faceCount)]
                    if f != .svg {
                        try require(abs(mesh.signedVolume-6) < 0.0001,"\(key) volume \(mesh.signedVolume)")
                        try require(try mesh.inspect().get().isWatertight,"\(key) is open")
                        item["signedVolume"] = mesh.signedVolume
                    }
                    report[key] = item
                }
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys,.prettyPrinted]
        try encoder.encode(report).write(to:root.appendingPathComponent("native.json"))
    }
}
