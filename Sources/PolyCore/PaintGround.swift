import Foundation
import simd

/// A material multiplies the colors that a mesh carries, as game engines do. So that a brush gives exactly the picked
/// color, the plain color of the material moves under the paint with the first stroke, and the material turns white.
/// The shape looks the same as before. A layer that people do not see keeps that color, so erasing brings it back.
enum PaintGround {
    static let prefix = "~paint:"
    static let layerName = prefix + "ground"
    static func isHidden(_ name: String) -> Bool { name.hasPrefix(prefix) }
}

public extension MeshHandle {
    /// The color under the paint for every corner, linear. Nil when the material was white from the start.
    var groundColors: [SIMD4<Float>]? { groundLayerID.flatMap { cornerColors(layerID: $0) } }

    internal var groundLayerID: UInt32? { allColorLayers.first { $0.name == PaintGround.layerName }?.id }

    /// Takes colors of materials, by slot, into every color layer.
    internal func carrying(_ tints: [Int: SIMD3<Double>]) throws -> MeshHandle {
        guard !tints.isEmpty else { return self }
        var tint = [SIMD4<Float>](repeating: .one, count: cornerCount)
        for face in faces {
            guard let color = tints[Int(face.materialSlot)] else { continue }
            for i in Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount) { tint[i] = SIMD4(SIMD3<Float>(color), 1) }
        }
        func under(_ colors: [SIMD4<Float>]?) -> [SIMD4<Float>] { colors.map { zip($0, tint).map { $0 * $1 } } ?? tint }
        var next = self
        for layer in colorLayers { next = try next.replacingColorLayer(layer.id, colors: under(cornerColors(layerID: layer.id))) }
        if colorLayers.isEmpty { next = try next.addingColorLayer(name: ColorStroke.layerName, colors: tint) }
        if let old = groundLayerID { return try next.replacingColorLayer(old, colors: under(groundColors)) }
        // With all eight layers in use there is no place left for it. Erasing then leaves white.
        return (try? next.addingColorLayer(name: PaintGround.layerName, colors: tint)) ?? next
    }
}

public extension ColorPainting {
    /// A shape that is ready to take colors as they are picked. Nothing has changed in the document yet.
    struct Shape: Sendable {
        public let object: ObjectID
        public let meshID: MeshID
        /// Looks the same as before once the materials are white, see `whitening`.
        public let mesh: MeshHandle
        /// Slots whose material gives its color to the mesh.
        public let slots: Set<Int>
    }

    static func shapes(_ ids: [ObjectID], in scene: DocumentSnapshot) throws -> [Shape] {
        try targets(ids, in: scene).compactMap { target in
            guard let id = scene.objects[target.object]?.kind.meshData?.meshID else { return nil }
            let tints = ownColors(id, target.mesh, in: scene)
            return Shape(object: target.object, meshID: id, mesh: try target.mesh.carrying(tints), slots: Set(tints.keys))
        }
    }

    /// What is worth knowing before painting: a picture or pattern goes on tinting the paint.
    static func note(_ ids: [ObjectID], in scene: DocumentSnapshot) -> String? {
        for id in ids {
            guard let object = scene.objects[id], let data = object.kind.meshData, let mesh = scene.meshes[data.meshID] else { continue }
            let used = Set(mesh.faces.map { Int($0.materialSlot) })
            for slot in used.sorted() where data.materialSlots.indices.contains(slot) {
                if let material = data.materialSlots[slot].flatMap({ scene.materials[$0] }), !material.hasPlainColor {
                    return "‘\(material.name)’ on ‘\(object.name)’ gets its color from \(material.shaderGraph != nil ? "material nodes" : material.surfacePattern != .none ? "a pattern" : "a picture"), which goes on tinting the paint."
                }
            }
        }
        return nil
    }

    /// Turns the materials white whose color the shapes carry now. A material that other shapes use as well stays as it is, and these shapes get a copy.
    static func whitening(_ shapes: [Shape], in scene: DocumentSnapshot) throws -> [DocumentCommand] {
        try recoloring(shapes.flatMap { shape in shape.slots.map { (shape.meshID, $0, SIMD3<Double>.one) } }, in: scene)
    }

    /// Removes a color layer. With the last one, the materials get back the color that lay under the paint.
    static func removeLayer(_ layer: UInt32, of id: ObjectID, in scene: DocumentSnapshot) throws -> DocumentCommand {
        let target = try targets([id], in: scene)[0], mesh = target.mesh
        guard let meshID = scene.objects[id]?.kind.meshData?.meshID else { throw PolyCoreError.invalidOperation("Colors can only be painted on meshes.") }
        var commands = [DocumentCommand]()
        if mesh.colorLayers.count == 1, let ground = mesh.groundColors {
            var colors = [Int: SIMD4<Float>](), mixed = Set<Int>()
            for face in mesh.faces { for i in Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount) {
                let slot = Int(face.materialSlot)
                if let known = colors[slot], known != ground[i] { mixed.insert(slot) }
                colors[slot] = ground[i]
            } }
            // The shortest number that names the stored one, so 0.05 comes back as 0.05.
            func exact(_ value: Float) -> Double { Double("\(value)") ?? Double(value) }
            let back = colors.filter { !mixed.contains($0.key) && $0.value != .one }.map { (meshID, $0.key, SIMD3(exact($0.value.x), exact($0.value.y), exact($0.value.z))) }
            commands = try recoloring(back.sorted { $0.1 < $1.1 }, in: scene, only: .one)
        }
        commands.append(.replaceMesh(meshID: meshID, newMesh: try mesh.removingLayer(layer, color: true), label: "Delete Color Layer"))
        return .batch(commands: commands, label: "Delete Color Layer")
    }

    /// Plain colors of the materials on a mesh, where all objects that share the mesh agree.
    private static func ownColors(_ id: MeshID, _ mesh: MeshHandle, in scene: DocumentSnapshot) -> [Int: SIMD3<Double>] {
        let users = scene.objects.values.filter { $0.kind.meshData?.meshID == id }
        guard users.allSatisfy({ !scene.effectiveLocked(objectID: $0.id) }) else { return [:] }
        var found = [Int: SIMD3<Double>]()
        for slot in Set(mesh.faces.map { Int($0.materialSlot) }) {
            let colors = users.map { user -> SIMD3<Double>? in
                guard let slots = user.kind.meshData?.materialSlots, slots.indices.contains(slot), let material = slots[slot].flatMap({ scene.materials[$0] }), material.hasPlainColor,
                      user.surfaceWear == nil else { return nil }
                let c = material.baseColorFactor
                return SIMD3(c.x, c.y, c.z)
            }
            guard let first = colors.first, let color = first, colors.allSatisfy({ $0 == color }), color != .one, color.min() >= 0, color.max() <= 1 else { continue }
            found[slot] = color
        }
        return found
    }

    /// Gives slots of meshes, on all objects that use them, a material color. `only` leaves materials alone that have another color now.
    private static func recoloring(_ wanted: [(mesh: MeshID, slot: Int, color: SIMD3<Double>)], in scene: DocumentSnapshot, only: SIMD3<Double>? = nil) throws -> [DocumentCommand] {
        struct Use { let object: ObjectID; let slot: Int; let color: SIMD3<Double> }
        guard !wanted.isEmpty else { return [] }
        let ids = Array(scene.objects.keys).sorted()
        var uses = [MaterialID: [Use]]()
        for item in wanted { for id in ids {
            guard let data = scene.objects[id]?.kind.meshData, data.meshID == item.mesh, data.materialSlots.indices.contains(item.slot),
                  let material = data.materialSlots[item.slot].flatMap({ scene.materials[$0] }), material.hasPlainColor else { continue }
            let c = material.baseColorFactor, now = SIMD3(c.x, c.y, c.z)
            if now != item.color, only == nil || now == only { uses[material.id, default: []].append(Use(object: id, slot: item.slot, color: item.color)) }
        } }
        let library = Set(scene.assets.filter { $0.target.kind == .material }.map { MaterialID($0.target.id) })
        var commands = [DocumentCommand](), names = Set(scene.materials.values.map(\.name))
        for (id, list) in uses.sorted(by: { $0.key < $1.key }) {
            guard var material = scene.materials[id] else { continue }
            let elsewhere = library.contains(id) || scene.objects.values.contains { object in
                if object.surfaceWear?.slots.contains(where: { $0.original == id }) == true { return true }
                return object.kind.meshData?.materialSlots.enumerated().contains { slot in slot.element == id && !list.contains { $0.object == object.id && $0.slot == slot.offset } } == true
            }
            func paint(_ color: SIMD3<Double>) { material.baseColorFactor = SIMD4(color, material.baseColorFactor.w) }
            if !elsewhere, list.allSatisfy({ $0.color == list[0].color }) {
                paint(list[0].color)
                commands.append(.updateMaterial(material: material))
                continue
            }
            var copies = [SIMD3<Double>: MaterialID]()
            for use in list {
                if copies[use.color] == nil {
                    let base = "\(material.name.prefix(80)) Painted", new = MaterialID()
                    let name = names.contains(base) ? (2...).lazy.map { "\(base) \($0)" }.first { !names.contains($0) }! : base
                    names.insert(name)
                    copies[use.color] = new
                    paint(use.color)
                    commands.append(.createMaterial(material: material.copy(id: new, name: name)))
                }
                commands.append(.assignMaterial(objectID: use.object, slotIndex: use.slot, materialID: copies[use.color]!))
            }
        }
        return commands
    }
}

extension MaterialResource {
    /// Its color is one plain color, without a picture, a pattern or nodes.
    var hasPlainColor: Bool { baseColorTexture == nil && surfacePattern == .none && shaderGraph == nil }
}
