import Foundation
import simd

/// A material multiplies the colors that a mesh carries, as game engines do. So that a brush gives exactly the picked
/// color, the plain color of the material moves under the paint with the first stroke, and the material turns white.
/// The shape looks the same as before. A layer that people do not see keeps that color, so erasing brings it back.
enum PaintGround {
    static let prefix = "~paint:"
    static let layerName = prefix + "ground"
    static func isHidden(_ name: String) -> Bool { name.hasPrefix(prefix) }

    /// The plain color of a material, and the palette color it follows.
    struct Tint: Hashable { let color: SIMD3<Double>; let paletteSlot: Int? }
}

public extension MeshHandle {
    /// The color under the paint for every corner, linear. Nil when the material was white from the start.
    var groundColors: [SIMD4<Float>]? { groundLayerID.flatMap { cornerColors(layerID: $0) } }

    internal var groundLayerID: UInt32? { allColorLayers.first { $0.name == PaintGround.layerName }?.id }

    /// Takes colors of materials, by slot, into every color layer. Colors of a palette go on following it.
    internal func carrying(_ tints: [Int: PaintGround.Tint]) throws -> MeshHandle {
        guard !tints.isEmpty else { return self }
        var tint = [SIMD4<Float>](repeating: .one, count: cornerCount), tintKeys = [SIMD4<Float>](repeating: PaletteKeys.outside, count: cornerCount)
        for face in faces {
            guard let own = tints[Int(face.materialSlot)] else { continue }
            for i in Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount) {
                tint[i] = SIMD4(SIMD3<Float>(own.color), 1)
                if let slot = own.paletteSlot { tintKeys[i] = PaletteKeys.key(slot: slot) }
            }
        }
        func lay(_ id: UInt32, on mesh: MeshHandle) throws -> MeshHandle {
            let colors = cornerColors(layerID: id) ?? [], old = paletteKeys(layerID: id)
            // Bare corners take the color of the material with its place in the palette. A tinted mix has none.
            let keys = colors.indices.map { colors[$0] == .one ? tintKeys[$0] : tint[$0] == .one ? old?[$0] ?? PaletteKeys.outside : PaletteKeys.outside }
            let laid = zip(colors, tint).map { $0 * $1 }
            return try (try? mesh.settingColors(laid, keys: keys, layerID: id)) ?? mesh.settingColors(laid, keys: nil, layerID: id)
        }
        var next = self
        if colorLayers.isEmpty {
            next = try next.addingRawColorLayer(name: ColorStroke.layerName, colors: tint)
            if let id = next.colorLayers.first?.id { next = try next.settingColors(tint, keys: tintKeys, layerID: id) }
        } else {
            for layer in colorLayers { next = try lay(layer.id, on: next) }
        }
        if let old = groundLayerID { return try lay(old, on: next) }
        // With all eight layers in use there is no place left for it. Erasing then leaves white.
        guard let grounded = try? next.addingRawColorLayer(name: PaintGround.layerName, colors: tint), let id = grounded.groundLayerID else { return next }
        return (try? grounded.settingColors(tint, keys: tintKeys, layerID: id)) ?? grounded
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

    /// Turns the materials white whose color the shapes carry now. A material that other shapes use as well, or that follows the palette, stays as it is, and these shapes get a copy.
    static func whitening(_ shapes: [Shape], in scene: DocumentSnapshot) throws -> [DocumentCommand] {
        try recoloring(shapes.flatMap { shape in shape.slots.map { (shape.meshID, $0, SIMD3<Double>.one) } }, in: scene)
    }

    /// Removes a color layer. With the last one, the materials get back the color that lay under the paint.
    static func removeLayer(_ layer: UInt32, of id: ObjectID, in scene: DocumentSnapshot) throws -> DocumentCommand {
        let target = try targets([id], in: scene)[0], mesh = target.mesh
        guard let meshID = scene.objects[id]?.kind.meshData?.meshID else { throw PolyCoreError.invalidOperation("Colors can only be painted on meshes.") }
        var commands = [DocumentCommand]()
        if mesh.colorLayers.count == 1, let ground = mesh.groundColors {
            var colors = [Int: SIMD4<Float>](), mixed = Set<Int>(), linked = [DocumentCommand]()
            for face in mesh.faces { for i in Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount) {
                let slot = Int(face.materialSlot)
                if let known = colors[slot], known != ground[i] { mixed.insert(slot) }
                colors[slot] = ground[i]
            } }
            // A color of the palette comes back as the material that follows it.
            if let palette = scene.palette, let keys = mesh.groundLayerID.flatMap({ mesh.paletteKeys(layerID: $0) }) {
                for (slot, _) in colors.sorted(by: { $0.key < $1.key }) {
                    let own = Set(mesh.faces.filter { Int($0.materialSlot) == slot }.flatMap { keys[Int($0.cornerStart)..<Int($0.cornerStart) + Int($0.cornerCount)] })
                    guard own.count == 1, let swatch = palette.colors.first(where: { PaletteKeys.key(slot: $0.slot) == own.first }),
                          let link = palette.links.first(where: { $0.slot == swatch.slot && scene.materials[$0.material] != nil }) else { continue }
                    mixed.insert(slot)
                    for user in scene.objects.values.sorted(by: { $0.id < $1.id }) {
                        guard let data = user.kind.meshData, data.meshID == meshID, data.materialSlots.indices.contains(slot),
                              let now = data.materialSlots[slot].flatMap({ scene.materials[$0] }), now.hasPlainColor, now.baseColorFactor.x == 1, now.baseColorFactor.y == 1, now.baseColorFactor.z == 1 else { continue }
                        linked.append(.assignMaterial(objectID: user.id, slotIndex: slot, materialID: link.material))
                    }
                }
            }
            // The shortest number that names the stored one, so 0.05 comes back as 0.05.
            func exact(_ value: Float) -> Double { Double("\(value)") ?? Double(value) }
            let back = colors.filter { !mixed.contains($0.key) && $0.value != .one }.map { (meshID, $0.key, SIMD3(exact($0.value.x), exact($0.value.y), exact($0.value.z))) }
            commands = try linked + recoloring(back.sorted { $0.1 < $1.1 }, in: scene, only: .one)
        }
        commands.append(.replaceMesh(meshID: meshID, newMesh: try mesh.removingLayer(layer, color: true), label: "Delete Color Layer"))
        return .batch(commands: commands, label: "Delete Color Layer")
    }

    /// Plain colors of the materials on a mesh, where all objects that share the mesh agree.
    private static func ownColors(_ id: MeshID, _ mesh: MeshHandle, in scene: DocumentSnapshot) -> [Int: PaintGround.Tint] {
        let users = scene.objects.values.filter { $0.kind.meshData?.meshID == id }
        guard users.allSatisfy({ !scene.effectiveLocked(objectID: $0.id) }) else { return [:] }
        var found = [Int: PaintGround.Tint]()
        for slot in Set(mesh.faces.map { Int($0.materialSlot) }) {
            let colors = users.map { user -> PaintGround.Tint? in
                guard let slots = user.kind.meshData?.materialSlots, slots.indices.contains(slot), let material = slots[slot].flatMap({ scene.materials[$0] }), material.hasPlainColor,
                      user.surfaceWear == nil else { return nil }
                let c = material.baseColorFactor
                return .init(color: SIMD3(c.x, c.y, c.z), paletteSlot: scene.palette?.slot(of: material.id))
            }
            guard let first = colors.first, let color = first, colors.allSatisfy({ $0 == color }), color.color != .one || color.paletteSlot != nil, color.color.min() >= 0, color.color.max() <= 1 else { continue }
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
            // A white of the palette can have another color in another look.
            if now != item.color || only == nil && scene.palette?.slot(of: material.id) != nil, only == nil || now == only { uses[material.id, default: []].append(Use(object: id, slot: item.slot, color: item.color)) }
        } }
        let library = Set(scene.assets.filter { $0.target.kind == .material }.map { MaterialID($0.target.id) })
        var commands = [DocumentCommand](), names = Set(scene.materials.values.map(\.name))
        for (id, list) in uses.sorted(by: { $0.key < $1.key }) {
            guard var material = scene.materials[id] else { continue }
            let elsewhere = library.contains(id) || scene.palette?.slot(of: id) != nil || scene.objects.values.contains { object in
                if object.surfaceWear?.slots.contains(where: { $0.original == id }) == true { return true }
                return object.kind.meshData?.materialSlots.enumerated().contains { slot in slot.element == id && !list.contains { $0.object == object.id && $0.slot == slot.offset } } == true
            }
            func paint(_ color: SIMD3<Double>) { material.baseColorFactor = SIMD4(color, material.baseColorFactor.w) }
            // Shapes that are painted one after the other share a material, and without their paint they get the first one back.
            let plainName = material.name.replacingOccurrences(of: " Painted( [0-9]+)?$", with: "", options: .regularExpression)
            func known(_ color: SIMD3<Double>) -> MaterialID? {
                var wanted = material
                wanted.baseColorFactor = SIMD4(color, material.baseColorFactor.w)
                return scene.materials.values.filter { other in
                    guard other.id != id, only != nil || scene.palette?.slot(of: other.id) == nil else { return false }
                    let isNamed = only != nil ? other.name == plainName : other.name.range(of: "^\(NSRegularExpression.escapedPattern(for: "\(material.name.prefix(80)) Painted"))( [0-9]+)?$", options: .regularExpression) != nil
                    return isNamed && other.copy(id: id, name: material.name) == wanted
                }.min { $0.id < $1.id }?.id
            }
            if only != nil, plainName != material.name, let color = list.first?.color, list.allSatisfy({ $0.color == color }), let first = known(color) {
                commands += list.map { .assignMaterial(objectID: $0.object, slotIndex: $0.slot, materialID: first) }
                continue
            }
            if !elsewhere, list.allSatisfy({ $0.color == list[0].color }) {
                paint(list[0].color)
                commands.append(.updateMaterial(material: material))
                continue
            }
            var copies = [SIMD3<Double>: MaterialID]()
            for use in list {
                if copies[use.color] == nil { copies[use.color] = known(use.color) }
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
