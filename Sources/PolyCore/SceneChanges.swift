import Foundation

/// What is different between two moments of a project, in words a person or an agent can act on.
public struct SceneChanges: Sendable {
    /// Things one edit can take away from another. Adding an object is never in the way of adding another.
    public let touched: Set<String>
    /// One short sentence each, such as "Moved Roof". The most telling come first.
    public let lines: [String]

    public var isEmpty: Bool { touched.isEmpty && lines.isEmpty }
    /// One line for all of it.
    public var headline: String? {
        guard let first = lines.first else { return nil }
        return lines.count == 1 ? first : "\(first) and \(lines.count - 1) more"
    }

    public init(from old: DocumentSnapshot, to new: DocumentSnapshot) {
        let changes = DocumentChangeSet(from: old, to: new, bytes: 0)
        touched = Set(changes.properties.compactMap { item in
            switch item.kind {
            case .document, .collection:
                item.property == .hierarchy ? nil : "\(item.kind.rawValue):\(item.entityID):\(item.property.rawValue)"
            default: "\(item.kind.rawValue):\(item.entityID)"
            }
        })
        lines = Self.describe(changes, from: old, to: new)
    }

    private static func describe(_ changes: DocumentChangeSet, from old: DocumentSnapshot, to new: DocumentSnapshot) -> [String] {
        var lines: [String] = []
        func say(_ verb: String, _ names: [String], _ things: String) {
            guard !names.isEmpty else { return }
            let sorted = names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            lines.append(sorted.count <= 3 ? "\(verb) \(sorted.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))))"
                                           : "\(verb) \(sorted.count) \(things)")
        }
        let before = Set(old.objects.keys), after = Set(new.objects.keys)
        say("Added", after.subtracting(before).compactMap { new.objects[$0]?.name }, "objects")
        say("Removed", before.subtracting(after).compactMap { old.objects[$0]?.name }, "objects")

        var placed: [String: [String]] = [:], reshaped: [String] = [], changed: [String] = [], hidden: [String] = [], shown: [String] = [], arranged: [String] = []
        for id in before.intersection(after) {
            guard let a = old.objects[id], let b = new.objects[id] else { continue }
            if a.name != b.name { lines.append("Renamed \(a.name) to \(b.name)") }
            if a.transform != b.transform {
                let parts = [(a.transform.translation != b.transform.translation, "moved"), (a.transform.rotation != b.transform.rotation, "turned"),
                             (a.transform.scale != b.transform.scale, "resized")].filter(\.0).map(\.1)
                let words = parts.isEmpty ? "moved" : parts.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
                placed[words.prefix(1).uppercased() + words.dropFirst(), default: []].append(b.name)
            }
            if a.viewportVisible != b.viewportVisible || a.renderVisible != b.renderVisible {
                if b.viewportVisible && b.renderVisible { shown.append(b.name) } else { hidden.append(b.name) }
            }
            if a.parentID != b.parentID || a.collectionID != b.collectionID { arranged.append(b.name) }
            let mesh = b.kind.meshData?.meshID
            if let mesh, changes.meshes[mesh] != nil || a.kind.meshData?.meshID != mesh { reshaped.append(b.name) }
            else if a.kind != b.kind || a.constraints != b.constraints || a.physics != b.physics || a.volume != b.volume
                        || a.particles != b.particles || a.forceField != b.forceField || a.hair != b.hair || a.garment != b.garment || a.strap != b.strap || a.figure != b.figure || a.ruffle != b.ruffle || a.surfaceWear != b.surfaceWear
                        || old.grooms[id] != new.grooms[id] || a.locked != b.locked { changed.append(b.name) }
        }
        let bakes = Set(old.volumeBakes.keys).union(new.volumeBakes.keys).filter { new.objects[$0] != nil && old.volumeBakes[$0] != new.volumeBakes[$0] }
        say("Baked", bakes.filter { new.volumeBakes[$0] != nil }.compactMap { new.objects[$0]?.name }, "objects")
        say("Cleared the bake of", bakes.filter { new.volumeBakes[$0] == nil }.compactMap { new.objects[$0]?.name }, "objects")
        let broken = new.shatterGroups.filter { group in !old.shatterGroups.contains { $0.id == group.id } }
        say("Shattered", broken.compactMap { $0.original.flatMap { new.objects[$0]?.name } }, "objects")
        // The strength of the bonds is held apart from the pieces.
        let firmer = new.shatterGroups.filter { group in old.shatterGroups.contains { $0.id == group.id && $0.strength != group.strength } }
        say("Changed how firmly the pieces hold of", firmer.compactMap { $0.original.flatMap { new.objects[$0]?.name } }, "objects")
        for (verb, names) in placed.sorted(by: { $0.key < $1.key }) { say(verb, names, "objects") }
        say("Reshaped", reshaped, "objects")
        say("Changed", changed, "objects")
        say("Hid", hidden, "objects")
        say("Showed", shown, "objects")
        say("Rearranged", arranged, "objects")

        let materials = Set(old.materials.keys).union(new.materials.keys).filter { old.materials[$0] != new.materials[$0] }
        say("Made the material", materials.filter { old.materials[$0] == nil }.compactMap { new.materials[$0]?.name }, "materials")
        say("Removed the material", materials.filter { new.materials[$0] == nil }.compactMap { old.materials[$0]?.name }, "materials")
        say("Changed the material", materials.filter { old.materials[$0] != nil && new.materials[$0] != nil }.compactMap { new.materials[$0]?.name }, "materials")
        if old.environment != new.environment { lines.append("Changed the light and sky") }
        if Set(old.clips.keys).union(new.clips.keys).contains(where: { old.clips[$0] != new.clips[$0] }) || old.propertyAnimation != new.propertyAnimation {
            lines.append("Changed the animation")
        }
        if old.renderSettings != new.renderSettings { lines.append("Changed the picture settings") }
        if old.compositeGraph != new.compositeGraph { lines.append(new.compositeGraph == nil ? "Removed the compositing" : "Changed the compositing") }
        if lines.isEmpty, !changes.properties.isEmpty { lines.append("Changed the project") }
        return lines
    }
}
