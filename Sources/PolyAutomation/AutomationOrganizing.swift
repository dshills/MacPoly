import Foundation
import PolyCore

/// Commands of `AutomationRegistry` that keep a project tidy: collections, locks, and materials that are no longer used.
enum AutomationOrganizing {
    typealias Action = AutomationRegistry.Action
    typealias Outcome = AutomationAuthoring.Outcome

    static let fields: [String: Set<String>] = [
        "collections.list": ["offset", "count"],
        "collection.add": ["collectionID", "name", "parentCollectionID"],
        "collection.set": ["collectionID", "name", "parentCollectionID", "visible", "renderVisible", "locked"],
        "object.collection": ["ids", "collectionID"], "object.lock": ["ids", "locked"],
        "material.copy": ["materialID", "newMaterialID", "name"], "material.remove": ["materialID"], "materials.removeUnused": []
    ]

    /// Nil when the command belongs to someone else.
    static func perform(_ a: Action, scene: DocumentSnapshot) throws -> Outcome? {
        func collection(_ id: CollectionID?, _ field: String) throws -> CollectionNode {
            guard let id, let node = scene.collections[id] else { throw AutomationError("\(a.op): '\(field)' must name an existing collection.") }
            return node
        }
        func material() throws -> MaterialResource {
            guard let id = a.materialID, let material = scene.materials[id] else {
                throw AutomationError("\(a.op): 'materialID' must name an existing material.")
            }
            return material
        }
        func objects() throws -> [ObjectID] {
            guard let ids = a.ids, (1...65536).contains(ids.count), Set(ids).count == ids.count, ids.allSatisfy({ scene.objects[$0] != nil }) else {
                throw AutomationError("\(a.op): 'ids' must name existing objects, each one once.")
            }
            return ids
        }

        switch a.op {
        case "collections.list":
            let all = scene.collections.values.sorted { $0.id < $1.id }, offset = a.offset ?? 0, count = a.count ?? 256
            guard (0...all.count).contains(offset), (1...4096).contains(count) else {
                throw AutomationError("\(a.op): 'offset' must be at most \(all.count) and 'count' 1 to 4096.")
            }
            return Outcome(output: ["total": all.count, "collections": all.dropFirst(offset).prefix(count).map { node in
                var item: [String: Any] = ["id": node.id.uuidString, "name": node.name, "objects": node.objectIDs.map(\.uuidString),
                                           "visible": node.viewportVisible, "renderVisible": node.renderVisible, "locked": node.locked]
                item["parentID"] = node.parentID?.uuidString
                return item
            }])

        case "collection.add":
            guard let id = a.collectionID, scene.collections[id] == nil else {
                throw AutomationError("\(a.op): 'collectionID' must be a new UUID.")
            }
            let parent = try a.parentCollectionID.map { try collection($0, "parentCollectionID").id }
            let name = freeName(try AutomationRegistry.name(a.name), among: scene.collections.values.lazy.map(\.name))
            return Outcome(output: ["collectionID": id.uuidString, "name": name], command: .createCollection(name: name, parentID: parent, id: id))

        case "collection.set":
            let node = try collection(a.collectionID, "collectionID")
            var edits: [DocumentCommand] = []
            if a.name != nil { edits.append(.renameCollection(collectionID: node.id, name: try AutomationRegistry.name(a.name))) }
            if let parent = a.parentCollectionID {
                edits.append(.reparentCollection(collectionID: node.id, parentID: try collection(parent, "parentCollectionID").id))
            }
            if a.visible != nil || a.renderVisible != nil || a.locked != nil {
                // Unlock before the other changes, and lock after them.
                edits.insert(.setCollectionFlags(collectionID: node.id, viewportVisible: a.visible, renderVisible: a.renderVisible, locked: a.locked),
                             at: a.locked == false ? 0 : edits.count)
            }
            guard !edits.isEmpty else { throw AutomationError("\(a.op): name at least one thing to change.") }
            return Outcome(command: .batch(commands: edits, label: "Change Collection"))

        case "object.collection":
            return Outcome(command: .moveObjectToCollection(objectIDs: try objects(), targetCollectionID: try collection(a.collectionID, "collectionID").id))

        case "object.lock":
            guard let locked = a.locked else { throw AutomationError("\(a.op): 'locked' must be true or false.") }
            return Outcome(command: .setLocked(objectIDs: try objects(), locked: locked))

        case "material.copy":
            let source = try material()
            guard let id = a.newMaterialID, scene.materials[id] == nil else { throw AutomationError("\(a.op): 'newMaterialID' must be a new UUID.") }
            let name = freeName(try a.name.map { try AutomationRegistry.name($0) } ?? "\(source.name) Copy", among: scene.materials.values.lazy.map(\.name))
            return Outcome(output: ["name": name, "materialID": id.uuidString], command: .duplicateMaterial(materialID: source.id, newID: id, newName: name))

        case "material.remove":
            let id = try material().id, users = scene.objectsUsingMaterial(id).count
            guard users == 0 else { throw AutomationError("\(a.op): \(users == 1 ? "1 object uses" : "\(users) objects use") this material. Give them another one first.") }
            return Outcome(command: .deleteMaterial(materialID: id))

        case "materials.removeUnused":
            let used = scene.referencedMaterials(), unused = scene.materials.keys.filter { !used.contains($0) }.sorted()
            return Outcome(output: ["materialIDs": unused.map(\.uuidString)],
                           command: unused.isEmpty ? nil : .batch(commands: unused.map { .deleteMaterial(materialID: $0) }, label: "Remove Unused Materials"))

        default: return nil
        }
    }
}
