import Foundation
import simd

extension ShapeKey {
    /// Keys of a file and the ones here that stand for them: the same name first, then the same shape under another name.
    static func pairs(_ mine: [ShapeKey], _ theirs: [ShapeKey]) -> [ShapeKeyID: ShapeKeyID] {
        let names = theirs.importNames, byName = Dictionary(mine.importNames.map { ($0.value, $0.key) }) { a, _ in a }
        var result = [ShapeKeyID: ShapeKeyID](), taken = Set<ShapeKeyID>()
        for key in theirs { if let same = names[key.id].flatMap({ byName[$0] }) { result[key.id] = same; taken.insert(same) } }
        let open = theirs.filter { result[$0.id] == nil }, free = mine.filter { !taken.contains($0.id) }
        guard !open.isEmpty, !free.isEmpty else { return result }
        let byShape = Dictionary(grouping: free, by: \.importHash)
        for key in open { if let same = byShape[key.importHash], same.count == 1, taken.insert(same[0].id).inserted { result[key.id] = same[0].id } }
        return result
    }

    /// The offsets on a mesh with other points. Each new point moves like the old surface below it.
    static func carry(_ keys: [ShapeKey], from old: MeshHandle, to new: MeshHandle) throws -> [ShapeKey] {
        guard keys.contains(where: { !$0.vertexDeltas.isEmpty }) else { return keys }
        // Weights know the way to another mesh already. They have no sign and end at 1, so each direction travels on its own.
        let sizes = keys.map { key in max(key.vertexDeltas.values.reduce(0) { max($0, simd_reduce_max(simd_abs($1))) }, 1e-12) }
        var lists = [VertexWeights]()
        for (key, size) in zip(keys, sizes) {
            for axis in 0..<3 { for sign in [1.0, -1] { lists.append(VertexWeights(key.vertexDeltas.mapValues { Float(max(0, $0[axis] * sign / size)) })) } }
        }
        let moved = try VertexWeights.carry(lists, from: old, to: new)
        return keys.indices.map { i in
            var key = keys[i], ways = [UInt64: SIMD3<Double>]()
            for axis in 0..<3 {
                for (k, sign) in [1.0, -1].enumerated() {
                    for (id, value) in moved[i * 6 + axis * 2 + k].dictionary { ways[id, default: .zero][axis] += Double(value) * sign * sizes[i] }
                }
            }
            key.vertexDeltas = ways
            return key
        }
    }
}

extension MeshObjectData {
    /// Takes the shapes of the file. Sliders, keyframes, face controls and blinking refer to the keys that are here, so those stay the same keys.
    /// Keys that only the scene has are fitted to the new mesh. Returns the names of new ones.
    mutating func takeShapes(of next: MeshObjectData, note: [String: String]?, from old: MeshHandle, to new: MeshHandle) throws -> [String] {
        let pairs = ShapeKey.pairs(shapeKeys, next.shapeKeys), names = next.shapeKeys.importNames, back = Dictionary(pairs.map { ($0.value, $0.key) }) { a, _ in a }
        let fresh = Dictionary(next.shapeKeys.map { ($0.id, $0) }) { a, _ in a }
        let own = shapeKeys.filter { back[$0.id] == nil }, carried = try Dictionary(ShapeKey.carry(own, from: old, to: new).map { ($0.id, $0) }) { a, _ in a }
        shapeKeys = shapeKeys.map { key in
            guard let shape = back[key.id].flatMap({ fresh[$0] }) else { return carried[key.id] ?? key }
            var key = key
            key.vertexDeltas = shape.vertexDeltas
            // The file holds the whole shape, not the difference from another key.
            key.basis = nil
            return key
        }
        var added = [String]()
        for shape in next.shapeKeys where pairs[shape.id] == nil && note?[names[shape.id] ?? shape.name] == nil {
            shapeKeys.append(ShapeKey(name: shape.name, weight: shape.weight, vertexDeltas: shape.vertexDeltas, range: shape.range))
            added.append(shape.name)
        }
        return added
    }
}
