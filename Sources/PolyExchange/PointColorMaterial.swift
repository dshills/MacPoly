import PolyCore

extension DocumentSnapshot {
    /// Files such as 3D scans hold colors on points and no material. They get a white one here, because MacPoly's plain
    /// gray would darken every color.
    mutating func addMaterialUnderPointColors() {
        let white = MaterialResource(name: "Point Colors", baseColorFactor: .one, metallicFactor: 0, roughnessFactor: 0.8)
        for id in objectOrder {
            guard case .mesh(var data)? = objects[id]?.kind, data.materialSlots.isEmpty || data.materialSlots.contains(nil),
                  meshes[data.meshID]?.cornerColors() != nil else { continue }
            data.materialSlots = data.materialSlots.isEmpty ? [white.id] : data.materialSlots.map { $0 ?? white.id }
            objects[id]?.kind = .mesh(data)
            materials[white.id] = white
        }
    }
}
