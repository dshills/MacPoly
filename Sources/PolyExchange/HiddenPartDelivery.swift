import PolyCore

extension MeshObjectData {
    /// The bone weights and shape keys for what a Hide Part modifier leaves of `base`.
    /// References to points that `base` does not have either stay, so checks still find them.
    func leavingOutHiddenPoints(of base: MeshHandle?, shown: MeshHandle) -> MeshObjectData {
        guard let base, skinBinding != nil || !shapeKeys.isEmpty, modifiers.contains(where: { modifier in
            if modifier.enabled, case .hide? = modifier.kind.shaping { return true }
            return false
        }) else { return self }
        let hidden = Set(base.vertices.map(\.id)).subtracting(shown.vertices.map(\.id))
        guard !hidden.isEmpty else { return self }
        var data = self
        if var binding = data.skinBinding {
            binding.vertexWeights = binding.vertexWeights.filter { !hidden.contains($0.key) }
            data.skinBinding = binding
        }
        for i in data.shapeKeys.indices { data.shapeKeys[i].vertexDeltas = data.shapeKeys[i].vertexDeltas.filter { !hidden.contains($0.key) } }
        return data
    }
}
