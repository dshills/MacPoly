import Foundation
import PolyCore

public enum SplatImport {
    public static func source(_ url: URL) throws -> SPZSource {
        try SPZSource(packed: ExchangeFiles.read(url, limit: SPZSource.maxBytes))
    }

    static func read(_ url: URL) throws -> ExchangeImportResult {
        let splats = try source(url)
        let id = MeshID()
        let proxy = try splats.proxy(id: id)
        let name = String(url.deletingPathExtension().lastPathComponent.prefix(128))
        var snapshot = DocumentSnapshot.makeEmpty(name: name)
        var slots = [MaterialID?]()
        for (index, color) in proxy.colors.enumerated() {
            func linear(_ x: Double) -> Double { x < 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
            let rgb = SIMD3(linear(color.x), linear(color.y), linear(color.z))
            let material = MaterialResource(name: "Splat Proxy \(index+1)", baseColorFactor: SIMD4(rgb, 1),
                                            roughnessFactor: 1, emissiveFactor: rgb * 0.25)
            snapshot.materials[material.id] = material
            slots.append(material.id)
        }
        let object = SceneObject(name: name, collectionID: snapshot.rootCollectionID,
                                 kind: .mesh(.init(meshID: id, materialSlots: slots)))
        let authored = GeometrySource.splats(splats)
        snapshot.geometrySources[id] = authored
        snapshot.objects[object.id] = object
        snapshot.objectOrder = [object.id]
        snapshot.collections[snapshot.rootCollectionID]?.objectIDs = [object.id]
        snapshot.meshes[id] = proxy.mesh
        snapshot.meshNames[id] = name + " Proxy"
        let info = splats.info
        let notes = ["SPZ v\(info.version), \(info.count) Gaussians, SH degree \(info.degree), \(proxy.mesh.faceCount/8) proxy markers. Original data preserved."]
        return .init(snapshot: snapshot, bounds: info.centers, report: .init(informationalNotes: notes, warnings: authored.diagnostics))
    }
}
