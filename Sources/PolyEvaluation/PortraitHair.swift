import PolyCore

/// The fitted portrait keeps separate shadow, midtone, highlight and optional
/// silver grooms. Edit their shared styling without baking or replacing guides.
public struct PortraitHair: Sendable, Equatable {
    public let hosts: [ObjectID]
    public var clump: Double
    public var frizz: Double
    public var luster: Double
    public var children: Int

    private static let layers = ["Hair • shadow", "Hair • body", "Hair • glints", "Hair • silver"]

    public init?(in scene: DocumentSnapshot, portrait: ObjectID) {
        guard PortraitProportions(in: scene, portrait: portrait) != nil,
              let head = scene.objects[portrait], let body = head.parentID,
              let rig = head.kind.meshData?.skinBinding?.skeletonID else { return nil }
        var layers = [String: ObjectID]()
        for id in scene.objectOrder {
            guard let host = scene.objects[id], host.parentID == body,
                  Self.layers.contains(host.name) else { continue }
            guard layers.updateValue(id, forKey: host.name) == nil else { return nil }
        }
        let ids = Self.layers.compactMap { layers[$0] }
        guard Self.layers.prefix(3).allSatisfy({ layers[$0] != nil }) else { return nil }
        var first: (GroomResource, Double)?
        for id in ids {
            guard let host = scene.objects[id], host.transform == head.transform,
                  let data = host.kind.meshData, data.skinBinding?.skeletonID == rig,
                  scene.meshes[data.meshID] != nil, data.modifiers.isEmpty,
                  let groom = scene.grooms[id], !groom.guides.isEmpty,
                  groom.children <= 4, groom.materialSlot == 0, data.materialSlots.count == 1,
                  let slot = data.materialSlots[0], let material = scene.materials[slot],
                  material.hairRoughness > 0, material.hairRoughness <= 1,
                  material.shaderGraph == nil, scene.objectsUsingMaterial(slot) == [id] else { return nil }
            if let (original, roughness) = first {
                // A single slider cannot safely replace an artist's mixed settings.
                guard groom.clump == original.clump, groom.shape.frizz == original.shape.frizz,
                      groom.children == original.children, material.hairRoughness == roughness else { return nil }
            } else {
                first = (groom, material.hairRoughness)
            }
        }
        guard let (groom, roughness) = first else { return nil }
        hosts = ids
        clump = Double(groom.clump)
        frizz = Double(groom.shape.frizz)
        luster = 1 - roughness
        children = groom.children
    }

    public func command(in scene: DocumentSnapshot, portrait: ObjectID) throws -> DocumentCommand {
        guard !scene.isReadOnly else { throw PolyCoreError.readOnlyDocument }
        guard (0...1).contains(clump), (0...1).contains(frizz), (0...1).contains(luster),
              (0...4).contains(children) else {
            throw PolyCoreError.invalidOperation("Set clump, frizz and luster between 0 and 1, and children from 0 to 4.")
        }
        guard let before = Self(in: scene, portrait: portrait), hosts == before.hosts,
              let body = scene.objects[portrait]?.parentID else {
            throw PolyCoreError.invalidOperation("Restore the fitted portrait's matching hair layers and independent fiber materials.")
        }
        for id in [body, portrait] + hosts where scene.effectiveLocked(objectID: id) {
            throw PolyCoreError.objectLocked(id)
        }
        var edits = [DocumentCommand]()
        for id in hosts {
            try Task.checkCancellation()
            guard let groom = scene.grooms[id], let data = scene.objects[id]?.kind.meshData,
                  let mesh = scene.meshes[data.meshID], let slot = data.materialSlots[0],
                  var material = scene.materials[slot] else { throw PolyCoreError.objectNotFound(id) }
            if children != groom.children || Float(clump) != groom.clump || Float(frizz) != groom.shape.frizz {
                var shape = groom.shape
                shape.frizz = Float(frizz)
                let styled = try groom.configured(children: children, clump: Float(clump),
                                                  materialSlot: groom.materialSlot, shape: shape)
                // A stale surface must fail before the first layer is committed.
                _ = try styled.deformed(on: mesh, includeChildren: false)
                edits.append(.setGroom(objectID: id, groom: styled))
            }
            if luster != before.luster {
                let path = AnimatedPath(slot.rawValue, .roughness)
                guard scene.propertyAnimation?.curves.contains(where: { $0.target == path }) != true,
                      scene.propertyAnimation?.drivers.contains(where: { $0.target == path }) != true else {
                    throw PolyCoreError.invalidOperation("Disconnect animated hair roughness before editing luster.")
                }
                // Zero switches off the fiber shader. Preserve it even at full
                // luster, and round away subtraction noise when restoring .438.
                material.hairRoughness = max(Double.ulpOfOne / 4, ((1 - luster) * 1e12).rounded() / 1e12)
                try material.validateSurface()
                edits.append(.updateMaterial(material: material))
            }
        }
        return .batch(commands: edits, label: "Style portrait hair")
    }
}
