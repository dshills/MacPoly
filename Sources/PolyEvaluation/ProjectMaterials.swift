import PolyCore

/// Particles that fade are drawn with a copy of their material that only the packet has. These find the way between both.
public extension RenderPacket {
    /// Everything in this packet that shows one of the project's materials.
    func materials(showing chosen: Set<MaterialID>) -> Set<MaterialID> {
        chosen.union(chosen.map { ParticleInstancing.fading($0) }.filter { materials[$0] != nil })
    }

    /// The material in the project that a material of this packet shows. Nil when the project has none for it.
    func projectMaterial(of id: MaterialID, in scene: DocumentSnapshot) -> MaterialID? {
        if scene.materials[id] != nil { return id }
        // Asking twice leads back to the start.
        let original = ParticleInstancing.fading(id)
        return scene.materials[original] == nil ? nil : original
    }
}
