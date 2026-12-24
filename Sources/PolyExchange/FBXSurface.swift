import PolyCore
import simd

extension SurfaceSource {
    /// Reads an untrimmed NURBS patch. Positions stay in the space of the file.
    init(_ patch: FBXDocument.Object) throws {
        func pair(_ key: String) -> [FBXValue] { patch.node[key]?.properties ?? [] }
        func numbers(_ key: String) -> [Double] { patch.node[key]?.properties.first?.doubles ?? [] }
        let sizes = pair("Dimensions").compactMap(\.number), orders = pair("NurbsSurfaceOrder").compactMap(\.number), forms = pair("Form").map { $0.string ?? "Open" }
        let steps = pair("Step").compactMap(\.number), raw = numbers("Points")
        guard sizes.count == 2, orders.count == 2, (sizes + orders).allSatisfy({ (2...Double(SurfaceSource.maxPoints)).contains($0) }),
              raw.count == 4 * Int(sizes[0]) * Int(sizes[1]) else { throw ExchangeError.invalidInput("Its sizes do not match its points.") }
        func axis(_ k: Int, _ key: String) throws -> Axis {
            let degree = Int(orders[k]) - 1, form = forms.count == 2 ? forms[k] : "Open"
            let result = Axis(count: Int(sizes[k]), degree: degree, knots: numbers(key), wrap: form == "Periodic" ? degree : form == "Closed" ? 1 : 0)
            try result.validate()
            return result
        }
        self.init(u: try axis(0, "KnotVectorU"), v: try axis(1, "KnotVectorV"),
                  points: stride(from: 0, to: raw.count, by: 4).map { SurfacePoint([raw[$0], raw[$0 + 1], raw[$0 + 2]], weight: raw[$0 + 3]) },
                  detail: min(16, max(4, Int(steps.max().flatMap { $0.isFinite ? min($0, 64) : nil } ?? 4))),
                  flipped: patch.node["FlipNormals"]?.properties.first?.number.map { $0 != 0 } ?? false)
        // Large patches would exceed the mesh limit at the usual detail.
        while detail > 1, (try? validate()) == nil { detail -= 1 }
        try validate()
    }
}

extension FBXImporter {
    /// Puts an editable surface on `object`. A patch that cannot be read becomes a note.
    mutating func fill(_ object: inout SceneObject, _ patch: FBXDocument.Object, node: Int) throws {
        let model = nodes[node].model
        do {
            let surface = try SurfaceSource(patch).transformed(by: toLocal * nodes[node].rest.geometric)
            let id = MeshID(), mesh = try surface.generateMesh(id: id)
            snapshot.meshes[id] = mesh
            snapshot.meshNames[id] = patch.name.isEmpty ? model.name : patch.name
            snapshot.geometrySources[id] = .surface(surface)
            var data = MeshObjectData(meshID: id)
            let sources = file.linked(to: model.id, kind: "Material")
            if let first = sources.first { data.materialSlots = [try material(first, mesh: mesh)] }
            object.kind = .mesh(data)
        } catch let error as CancellationError { throw error } catch {
            note("The surface of ‘\(model.name)’ could not be read and became an empty object. \(error.localizedDescription)")
        }
    }
}
