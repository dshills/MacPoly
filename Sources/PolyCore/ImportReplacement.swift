import Foundation

/// Puts a changed file in the place of its earlier import. Shapes and bones come from the file, and so do moves that nobody changed here. Names, materials, modifiers, collision,
/// motion and everything that was moved by hand stay as they are in the scene.
public struct ImportReplacement: Sendable {
    /// What happens to shapes that were also changed in the scene.
    public enum Edited: String, Sendable, CaseIterable {
        case ask, keep, replace
    }

    /// An object that cannot take a new shape, and why.
    public struct Left: Sendable, Hashable {
        public let id: ObjectID
        public let name: String
        public let reason: String
    }

    /// Objects with a new shape.
    public internal(set) var replaced = [ObjectID]()
    /// Objects that nobody moved here and that now stand where the file has them.
    public internal(set) var moved = [ObjectID]()
    /// Objects that the file changed and that were changed in the scene too.
    public internal(set) var edited = [ObjectID]()
    public internal(set) var left = [Left]()
    /// Objects that only the file has now.
    public internal(set) var added = [ObjectID]()
    /// Objects that the file no longer has. They stay in the scene.
    public internal(set) var missing = [ObjectID]()
    /// Every object of the earlier import that the file still has.
    public internal(set) var matched = [ObjectID]()
    /// Matched lights whose default intensity differs from the incoming one.
    /// Informational only. Replacement keeps the scene’s light data.
    public internal(set) var keptLightIntensities = [ObjectID]()
    /// Names of shape keys that only the file had.
    public internal(set) var newShapes = [String]()
    /// Figures with bones.
    public internal(set) var figures = [Figure]()
    /// Whether it is the very same file. Otherwise only its name is the same, or the names of its objects.
    public internal(set) var isSameFile = false
    /// The scene afterwards.
    public internal(set) var snapshot: DocumentSnapshot
    let before: DocumentSnapshot
    let label: String
    var isDecided = true

    public var changesAnything: Bool { !(replaced.isEmpty && moved.isEmpty && edited.isEmpty && added.isEmpty) || figures.contains(where: \.changesAnything) }

    /// One step to undo. Asks first when a shape was changed on both sides.
    public func command() throws -> DocumentCommand {
        guard isDecided else {
            let names = edited.compactMap { before.objects[$0]?.name }.quotedList
            throw PolyCoreError.invalidOperation("\(names) changed here since the import. Choose whether to keep your version or take the one from the file.")
        }
        try snapshot.validateLibraryClosure()
        return .batch(commands: [.applyLibrary(LibraryTransition(before: before, after: snapshot, label: label)), .selectObjects(ids: matched + added)], label: label)
    }
}

public extension DocumentSnapshot {
    /// Nil when nothing in the scene came from this file. `file` needs `rememberingImport(of:)` first.
    func replacingImport(with file: DocumentSnapshot, edited choice: ImportReplacement.Edited = .ask,
                         addsNew: Bool = true, requiresUniquePaths: Bool = false) throws -> ImportReplacement? {
        let known = try importMatches(in: file, requiresUniquePaths: requiresUniquePaths)
        guard !known.pairs.isEmpty, let name = file.objects.values.lazy.compactMap(\.importSource?.file).first else { return nil }
        var result = ImportReplacement(snapshot: self, before: self, label: "Replace " + name)
        result.isSameFile = known.isSameFile
        result.missing = known.missing
        result.matched = objectOrder.filter { known.pairs[$0] != nil }

        // Which material of the scene stands for which one of the file.
        var stand = [MaterialID: MaterialID](), slots = [ObjectID: [MaterialID?]]()
        var needed = Set<MaterialID>()
        for id in result.matched {
            guard let data = objects[id]?.kind.meshData, let next = known.pairs[id].flatMap({ file.objects[$0]?.kind.meshData }) else { continue }
            let old = objects[id]?.importSource?.materials ?? data.materialSlots.map { $0.flatMap { materials[$0]?.name } ?? "" }
            let new = next.materialSlots.map { $0.flatMap { file.materials[$0]?.name } ?? "" }
            if Self.ambiguousMaterialPrefixes(old: old, new: new) {
                let part = objects[id]?.name ?? "object"
                throw PolyCoreError.invalidOperation("Cannot safely match the long material names on “\(part)” in “\(name)”. Keep the original object and its edits. Give the materials short, distinct names, save the file under a different filename and import it as a new copy.")
            }
            let sources = Self.materialSlotSources(old: old, new: new)
            slots[id] = new.indices.map { i in
                guard let from = sources[i], data.materialSlots.indices.contains(from) else { return next.materialSlots[i] }
                if let mine = data.materialSlots[from], let theirs = next.materialSlots[i], objects[id]?.surfaceWear == nil, stand[theirs] == nil { stand[theirs] = mine }
                return data.materialSlots[from]
            }
        }
        func settled(_ list: [MaterialID?]) -> [MaterialID?] { list.map { slot in slot.map { materials[$0] == nil ? stand[$0] ?? $0 : $0 } } }

        // Shapes, one group for every pair of an old and a new mesh, so that copies which share one still share it.
        struct Pair: Hashable { let old, new: MeshID }
        var groups = [Pair: [ObjectID]](), order = [Pair](), hashes = [ObjectIdentifier: String]()
        func hash(_ mesh: MeshHandle) -> String {
            if let known = hashes[ObjectIdentifier(mesh)] { return known }
            let value = mesh.importHash
            hashes[ObjectIdentifier(mesh)] = value
            return value
        }
        var rigs = try importedRigs(known.pairs, in: file, choice, hash: hash) { id in
            guard let object = objects[id], let data = object.kind.meshData, let part = known.pairs[id].flatMap({ file.objects[$0] }), let next = part.kind.meshData else { return nil }
            return whyShapeStays(object, data, file, part, next, slots[id] ?? [])
        }
        // A figure changes as a whole or not at all, because half of each would tear.
        var bending = Set<ObjectID>(), still = Set<ObjectID>()
        for rig in rigs {
            switch rig.verdict {
            case .take: bending.formUnion(rig.members)
            case .held(let id, let reason):
                still.formUnion(rig.members)
                result.left.append(.init(id: id, name: objects[id]?.name ?? "", reason: reason))
            case .same, .keep: still.formUnion(rig.members)
            }
            if rig.isEdited {
                result.edited += rig.members
                if choice == .ask { result.isDecided = false }
            }
        }
        var reshaped = Set<ObjectID>()
        for id in result.matched where !still.contains(id) {
            guard let object = objects[id], let data = object.kind.meshData, let part = known.pairs[id].flatMap({ file.objects[$0] }), let next = part.kind.meshData,
                  let now = meshes[data.meshID], let new = file.meshes[next.meshID] else { continue }
            let latest = hash(new), bends = bending.contains(id), shapes = shapeChanges(data.shapeKeys, next.shapeKeys, object.importSource?.shapes)
            guard latest != hash(now) && (bends || latest != object.importSource?.mesh) || shapes.file || bends && !next.shapeKeys.isEmpty else { continue }
            if shapes.scene { reshaped.insert(id) }
            if !bending.contains(id), let reason = whyShapeStays(object, data, file, part, next, slots[id] ?? []) {
                result.left.append(.init(id: id, name: object.name, reason: reason))
                continue
            }
            let pair = Pair(old: data.meshID, new: next.meshID)
            if groups[pair] == nil { order.append(pair) }
            groups[pair, default: []].append(id)
        }
        var after = self, changed = Set<ObjectID>()
        for pair in order {
            try Task.checkCancellation()
            guard let members = groups[pair], let now = meshes[pair.old], let new = file.meshes[pair.new] else { continue }
            let isSame = hash(now) == hash(new), touched = members.filter { !isSame && objects[$0]?.importSource?.mesh != hash(now) || reshaped.contains($0) }
            if !bending.isSuperset(of: members), !touched.isEmpty || sculpts[pair.old] != nil {
                result.edited += members
                if choice == .ask { result.isDecided = false }
                if choice != .replace { continue }
            }
            let isWhole = Set(objectsUsingMesh(pair.old)) == Set(members), id = isWhole ? pair.old : MeshID(), mesh = new.clone(withNewID: id)
            for owner in members {
                guard var data = after.objects[owner]?.kind.meshData else { continue }
                try data.carryVertexGroups(from: now, to: mesh)
                if let next = known.pairs[owner].flatMap({ file.objects[$0]?.kind.meshData }) {
                    for name in try data.takeShapes(of: next, note: objects[owner]?.importSource?.shapes, from: now, to: mesh) where !result.newShapes.contains(name) { result.newShapes.append(name) }
                }
                data.meshID = id
                data.materialSlots = settled(slots[owner] ?? data.materialSlots)
                needed.formUnion(data.materialSlots.compactMap { $0 }.filter { materials[$0] == nil })
                after.objects[owner]?.kind = .mesh(data)
                changed.insert(owner)
            }
            after.meshes[id] = mesh
            after.sculpts[id] = nil
            if !isWhole { after.meshNames[id] = file.meshNames[pair.new] ?? meshNames[pair.old] }
        }
        rigs = try after.takingHeelsOff(rigs, before: self, for: file, pairs: known.pairs)
        for rig in rigs {
            if case .held = rig.verdict, !rig.fits { continue }
            for id in rig.members where bending.contains(id) { changed.insert(id) }
            result.figures.append(try after.replaceRig(rig, from: file, before: self, pairs: known.pairs, addsMoves: addsNew))
        }
        result.replaced = result.matched.filter(changed.contains)

        // Places. Each part of a place that was changed here stays.
        let animated = Set(clips.values.flatMap { $0.tracks.map(\.target.objectID) })
        let undecided = Set(result.edited).subtracting(changed), stuck = Set(result.left.map(\.id)).union(undecided)
            .union(rigs.filter { if case .held = $0.verdict { true } else { false } }.flatMap(\.members))
        for id in result.matched where !stuck.contains(id) {
            guard var object = after.objects[id], let part = known.pairs[id].flatMap({ file.objects[$0] }), let source = part.importSource else { continue }
            if let mine = object.kind.lightData, let incoming = part.kind.lightData, mine.intensity != incoming.intensity {
                result.keptLightIntensities.append(id)
            }
            // In the file this piece now hangs below the body. Its place there says nothing about one that hangs elsewhere here.
            let isElsewhere = part.parentID.map { up in file.skeletons.values.contains { $0.carrier?.objectID == up } && object.parentID.flatMap { known.pairs[$0] } != up } ?? false
            if let old = object.importSource, old.matchingPath == source.matchingPath, !effectiveLocked(objectID: id), !animated.contains(id), !isElsewhere {
                let next = object.transform.following(from: old.transform, to: source.transform)
                if next != object.transform {
                    object.transform = next
                    result.moved.append(id)
                }
                // The skeleton is measured from the place that the body has in the new file.
                for rig in rigs where rig.verdict == .take || rig.verdict == .same {
                    guard after.skeletons[rig.mine.id]?.carrier?.objectID == id, let theirs = file.skeletons[rig.theirs.id]?.carrier, theirs.objectID == part.id else { continue }
                    after.skeletons[rig.mine.id]?.carrier?.inverse = theirs.inverse
                }
            }
            // A figure knows its moves already, without those that were not wanted.
            let moves = object.kind.meshData?.skinBinding == nil ? nil : object.importSource?.figure?.moves
            object.importSource = source
            if let moves { object.importSource?.figure?.moves = moves }
            after.objects[id] = object
        }

        let fresh = addsNew ? known.new : []
        if !fresh.isEmpty || !needed.isEmpty {
            result.added = try after.append(fresh, needing: needed, from: file, standIns: stand, matches: known.pairs, home: result.matched.first.flatMap { objects[$0]?.collectionID } ?? homeForNewObjects, rigs: rigs)
        }
        for rig in rigs where rig.verdict == .take {
            guard let i = result.figures.firstIndex(where: { $0.id == rig.members[0] }) else { continue }
            try after.refitWorn(rig, before: self, &result.figures[i])
        }
        result.snapshot = after
        return result
    }

    /// ImportSource keeps only the first maximumText Characters of a material name.
    /// The saved label does not say whether it lost a suffix. A positional rename
    /// cannot resolve competing prefixes, or a longer name moving between slots.
    private static func ambiguousMaterialPrefixes(old: [String], new: [String]) -> Bool {
        guard old.count > 1 || new.count > 1 else { return false }
        let limit = ImportSource.maximumText
        var saved = [Data: Int]()
        for (slot, label) in old.enumerated() where label.utf8.count >= limit && label.count == limit {
            if saved.updateValue(slot, forKey: Data(label.utf8)) != nil { return true }
        }
        var incoming = Set<Data>(), matchedLiteral = false
        for (slot, name) in new.enumerated() where name.utf8.count >= limit {
            guard let end = name.index(name.startIndex, offsetBy: limit, limitedBy: name.endIndex) else { continue }
            let prefix = Data(name[..<end].utf8)
            if !incoming.insert(prefix).inserted { return true }
            if let previous = saved.removeValue(forKey: prefix) {
                if end == name.endIndex { matchedLiteral = true }
                else if previous != slot { return true }
            }
        }
        guard matchedLiteral || !saved.isEmpty else { return false }

        // A literal at the cap might be a new material taking a clipped name.
        // Only a permutation of the saved labels can confirm the slot mapping.
        if matchedLiteral && (old.count != new.count || !saved.isEmpty) { return true }

        // Count each surviving label once. A deletion alone needs no positional
        // guess. Allow one vanished prefix to become a new short name in place
        // only when every other slot is accounted for.
        var counts = [Data: Int]()
        for label in old { counts[Data(label.utf8), default: 0] += 1 }
        for (slot, name) in new.enumerated() {
            let label = name.prefix(limit), key = Data(label.utf8)
            if let count = counts[key] {
                guard count > 0 else { return true }
                counts[key] = count - 1
            } else {
                guard old.count == new.count, saved.count == 1, saved.values.first == slot,
                      label.count < limit else { return true }
            }
        }
        return false
    }

    /// Match source names by their authored bytes, independently of any material edits in the scene.
    private static func materialSlotSources(old: [String], new: [String]) -> [Int?] {
        if old.elementsEqual(new, by: { $0.utf8.elementsEqual($1.utf8) }) {
            return old.indices.map { $0 }
        }

        let before = old.map { Data($0.utf8) }, after = new.map { Data($0.utf8) }
        var sources = [Int?](repeating: nil, count: after.count)
        var remaining = [Data: [Int]]()
        // Reserve unchanged slots first. Pop other occurrences in their original order, once each.
        for i in before.indices.reversed() {
            if after.indices.contains(i), before[i] == after[i] { sources[i] = i }
            else { remaining[before[i], default: []].append(i) }
        }
        let oldNames = Set(before), newNames = Set(after)
        for i in after.indices where sources[i] == nil {
            if let from = remaining[after[i]]?.popLast() {
                sources[i] = from
            } else if before.indices.contains(i), !oldNames.contains(after[i]), !newNames.contains(before[i]) {
                // A new name in the same slot as a vanished name is a rename.
                sources[i] = i
            }
        }
        return sources
    }

    /// Why an object keeps its shape, in a sentence that follows its name. Nil when it can take the new one.
    private func whyShapeStays(_ object: SceneObject, _ data: MeshObjectData, _ file: DocumentSnapshot, _ part: SceneObject, _ next: MeshObjectData, _ slots: [MaterialID?]) -> String? {
        let users = objectsUsingMesh(data.meshID)
        if users.contains(where: effectiveLocked) { return "is locked." }
        if data.skinBinding != nil, next.skinBinding == nil { return "bends with bones, and in the file it has none now." }
        if data.skinBinding == nil, next.skinBinding != nil { return "has bones in the file now, and here it has none. Import the file as another copy to use them." }
        if geometrySources[data.meshID] != nil || file.geometrySources[next.meshID] != nil { return "is an editable curve or text." }
        if meshCaches[object.id] != nil || meshMotions[object.id] != nil || file.meshCaches[part.id] != nil { return "has recorded motion for its points." }
        if grooms[object.id] != nil || object.hair != nil { return "carries hair that was made for this shape." }
        if object.surfaceWear != nil, slots != data.materialSlots { return "has wear on it, and its materials changed in the file. Take the wear off first." }
        guard let mesh = file.meshes[next.meshID] else { return nil }
        for case let material? in slots.map({ $0.flatMap { materials[$0] } }) where (try? mesh.requireLayerReferences(material)) == nil {
            return "uses a UV map that the file does not have."
        }
        return nil
    }

    private struct ImportMatches {
        /// Objects of the scene and what stands for them in the file.
        var pairs = [ObjectID: ObjectID]()
        var new = [ObjectID]()
        var missing = [ObjectID]()
        var isSameFile = false
    }

    private func importMatches(in file: DocumentSnapshot, requiresUniquePaths: Bool = false) throws -> ImportMatches {
        func fits(_ a: SceneObject, _ b: SceneObject) -> Bool {
            switch (a.kind, b.kind) {
            case (.mesh, .mesh), (.empty, .empty), (.camera, .camera), (.light, .light): true
            default: false
            }
        }
        var result = ImportMatches()
        let parts = file.objectOrder.compactMap { file.objects[$0] }
        guard let origin = parts.lazy.compactMap(\.importSource).first else { return result }
        let named = objectOrder.compactMap { objects[$0] }.filter { $0.importSource?.file.caseInsensitiveCompare(origin.file) == .orderedSame }
        let same = named.filter { $0.importSource?.place == origin.place }
        // An earlier step in the same import may have added another file
        // since preview. Copies from one location still share a replacement.
        if same.isEmpty, let place = named.first?.importSource?.place,
           named.contains(where: { $0.importSource?.place != place }) {
            throw PolyCoreError.invalidOperation("“\(origin.file)” was imported from more than one location. Choose one of the original files to replace its objects, or add this file as a new copy.")
        }
        let earlier = same.isEmpty ? named : same
        if !earlier.isEmpty {
            typealias Path = [ImportSource.Component]
            func path(_ source: ImportSource) throws -> Path {
                guard let path = source.matchingPath, !path.isEmpty else {
                    throw PolyCoreError.invalidOperation("The saved part “\(source.part)” in “\(source.file)” is ambiguous. Import the file as a new copy instead.")
                }
                if requiresUniquePaths, path.contains(where: { $0.occurrence > 1 }) {
                    throw PolyCoreError.invalidOperation("Several siblings in “\(source.file)” have the same name. Give them distinct names and import the file as a new copy.")
                }
                return path
            }
            var byPart = [Path: SceneObject](), byLeaf = [Data: [SceneObject]]()
            for part in parts {
                guard let source = part.importSource else { continue }
                let key = try path(source)
                guard byPart.updateValue(part, forKey: key) == nil else {
                    throw PolyCoreError.invalidOperation("More than one part in “\(source.file)” matches “\(source.part)”. Give the parts distinct names and import again.")
                }
                byLeaf[key.last!.name, default: []].append(part)
            }
            // Scene copies share one source. Distinct source paths must never
            // consume the same file object, even through the moved-part fallback.
            let old = try earlier.compactMap { object -> (SceneObject, Path)? in
                guard let source = object.importSource else { return nil }
                return (object, try path(source))
            }
            let present = Set(old.map(\.1))
            let rivals = Dictionary(grouping: present, by: { $0.last!.name })
            for (object, key) in old {
                if let part = byPart[key], fits(object, part) { result.pairs[object.id] = part.id; continue }
                let name = key.last!.name
                // Deletions can leave a single leaf on each side from different
                // numbered siblings. Only an exact path can match a later occurrence.
                if let leaf = byLeaf[name], leaf.count == 1, rivals[name]?.count == 1,
                   let incoming = leaf[0].importSource?.matchingPath, !present.contains(incoming),
                   key.allSatisfy({ $0.occurrence == 1 }), incoming.allSatisfy({ $0.occurrence == 1 }), fits(object, leaf[0]) {
                    result.pairs[object.id] = leaf[0].id
                } else { result.missing.append(object.id) }
            }
            result.isSameFile = !same.isEmpty
        } else {
            // Imported before objects remembered their file. Only a name that exists once on both sides, with the same materials, is clear enough.
            let old = Dictionary(grouping: objects.values.filter { $0.importSource == nil }, by: \.name), new = Dictionary(grouping: parts, by: \.name)
            func looks(_ scene: DocumentSnapshot, _ data: MeshObjectData) -> [String] { data.materialSlots.map { $0.flatMap { scene.materials[$0]?.name } ?? "" } }
            for (name, list) in new {
                guard list.count == 1, let mine = old[name], mine.count == 1, let a = mine[0].kind.meshData, let b = list[0].kind.meshData else { continue }
                let materials = looks(self, a)
                if materials.contains(where: { !$0.isEmpty }), materials == looks(file, b) { result.pairs[mine[0].id] = list[0].id }
            }
            if !result.pairs.isEmpty {
                // An old scene without notes has no parent identity. Allocated
                // names can look unique even when the authored names were not.
                if origin.usesAllocatedNames {
                    let candidates = Set(result.pairs.keys.compactMap { objects[$0]?.name })
                    let ambiguous = old.keys.contains { name in
                        guard let base = ImportSource.Component.allocatedBase(name) else { return false }
                        return candidates.contains(name) || candidates.contains(base)
                    }
                    if ambiguous || parts.contains(where: { part in
                        guard let leaf = part.importSource?.matchingPath?.last else { return true }
                        return leaf.name != Data(part.name.utf8)
                    }) {
                        throw PolyCoreError.invalidOperation("The original part names in “\(origin.file)” are ambiguous. Import the file as a new copy instead.")
                    }
                }
                // Cameras, lights and groups of the same name belong to them.
                for (name, list) in new where list.count == 1 && list[0].kind.meshData == nil {
                    if let mine = old[name], mine.count == 1, fits(mine[0], list[0]) { result.pairs[mine[0].id] = list[0].id }
                }
            }
        }
        // Without a single shape in common it is a different file.
        guard result.pairs.keys.contains(where: { objects[$0]?.kind.meshData != nil }) else { return ImportMatches() }
        // FBX and glTF can detach a skin from a moving parent while retaining
        // its authored path. Replacement keeps the scene hierarchy, so only
        // take a skin's transform and motion in the same coordinate space.
        for id in objectOrder {
            guard let incoming = result.pairs[id], let object = objects[id], let part = file.objects[incoming],
                  let old = object.kind.meshData, let new = part.kind.meshData else { continue }
            switch (object.parentID, part.parentID) {
            case (nil, nil): continue
            case let (here?, there?) where result.pairs[here] == there: continue
            default:
                // Static-only reads strip the binding after detachment. An
                // unchanged authored parent still identifies the space switch.
                // A genuine reparent matches by leaf and keeps its scene transform.
                if old.skinBinding == nil && new.skinBinding == nil {
                    guard let path = object.importSource?.matchingPath, path.count > 1,
                          path == part.importSource?.matchingPath else { continue }
                }
                let reason = object.parentID == nil || part.parentID == nil
                    ? "One version places the mesh in world space and the other relative to its parent."
                    : "The mesh is positioned relative to different parents."
                throw PolyCoreError.invalidOperation("Cannot replace the mesh “\(object.name)” from “\(origin.file)”. \(reason) Import the file as a new copy instead.")
            }
        }
        let found = Set(result.pairs.values)
        // Collision and detail levels of a known object are its own matter, and that object keeps those it has.
        let helpers = Set(found.flatMap { file.objects[$0]?.gameAsset?.sourceObjectIDs ?? [] })
        result.new = file.objectOrder.filter { !found.contains($0) && !helpers.contains($0) }
        return result
    }

    /// Adds some objects of a file, and materials that known objects need from it. Returns the new objects.
    private mutating func append(_ wanted: [ObjectID], needing materialIDs: Set<MaterialID>, from file: DocumentSnapshot, standIns: [MaterialID: MaterialID],
                                 matches: [ObjectID: ObjectID], home: CollectionID, rigs: [ImportedRig]) throws -> [ObjectID] {
        var part = file
        let chosen = Set(wanted), dropped = Set(file.objects.keys).subtracting(chosen)
        var parents = [ObjectID: ObjectID]()
        let known = Dictionary(objectOrder.compactMap { id in matches[id].map { ($0, id) } }) { a, _ in a }
        part.objects = file.objects.filter { chosen.contains($0.key) }
        for id in wanted {
            guard var object = part.objects[id] else { continue }
            if let parent = object.parentID, !chosen.contains(parent) {
                parents[id] = known[parent]
                object.parentID = nil
            }
            object.gameAsset = object.gameAsset?.removingSources(dropped)
            object.constraints = []
            part.objects[id] = object
        }
        part.objectOrder = wanted
        for id in part.collections.keys { part.collections[id]?.objectIDs.removeAll { !chosen.contains($0) } }
        let data = part.objects.values.compactMap(\.kind.meshData), meshIDs = Set(data.map(\.meshID))
        let bones = Set(data.compactMap(\.skinBinding?.skeletonID))
        part.skeletons = part.skeletons.filter { bones.contains($0.key) }
        for id in part.skeletons.keys { if let owner = part.skeletons[id]?.carrier?.objectID, !chosen.contains(owner) { part.skeletons[id]?.carrier = nil } }
        part.meshes = part.meshes.filter { meshIDs.contains($0.key) }
        part.meshNames = part.meshNames.filter { meshIDs.contains($0.key) }
        part.sculpts = part.sculpts.filter { meshIDs.contains($0.key) }
        part.geometrySources = part.geometrySources.filter { meshIDs.contains($0.key) }
        part.meshCaches = part.meshCaches.filter { chosen.contains($0.key) }
        part.grooms = part.grooms.filter { chosen.contains($0.key) }
        let used = materialIDs.union(data.flatMap { $0.materialSlots.compactMap { $0 } }.filter { standIns[$0] == nil })
        // Stand-ins stay in the part, because its objects still name them, and go again below.
        let present = used.union(data.flatMap { $0.materialSlots.compactMap { $0 } })
        part.materials = part.materials.filter { present.contains($0.key) }
        part.paintStacks = part.paintStacks.filter { present.contains($0.key) }
        let pictures = Set(part.materials.values.flatMap(\.referencedImageIDs))
        part.images = part.images.filter { pictures.contains($0.key) }
        part.clips = [:]
        part.propertyAnimation = nil
        part.sceneLayout = nil
        part.renderSettings.activeClipID = nil
        if let camera = part.renderSettings.activeCameraID, !chosen.contains(camera) { part.renderSettings.activeCameraID = nil }
        part.environment.hdriImageID = nil

        // Slots that wait for a material of the file stay empty until it is here.
        let before = self, collectionsBefore = Set(collections.keys)
        var waiting = [ObjectID: [MaterialID?]]()
        for id in matches.keys {
            guard var data = objects[id]?.kind.meshData, data.materialSlots.contains(where: { $0.map { materials[$0] == nil } ?? false }) else { continue }
            waiting[id] = data.materialSlots
            data.materialSlots = data.materialSlots.map { slot in slot.flatMap { before.materials[$0] == nil ? nil : $0 } }
            objects[id]?.kind = .mesh(data)
        }
        let plan = try LibraryService.prepare(.append, source: part, path: file.name, destination: self, isFile: true), ns = plan.namespace
        self = plan.transition.after
        environment = before.environment
        renderSettings = before.renderSettings
        // Materials that the scene already has are used again.
        let arrived = Dictionary(uniqueKeysWithValues: present.map { (ns.map($0), standIns[$0] ?? ns.map($0)) })
        for id in wanted.map({ ns.map($0) }) {
            guard var data = objects[id]?.kind.meshData else { continue }
            data.materialSlots = data.materialSlots.map { slot in slot.map { arrived[$0] ?? $0 } }
            objects[id]?.kind = .mesh(data)
        }
        for (id, slots) in waiting {
            guard var data = objects[id]?.kind.meshData else { continue }
            data.materialSlots = slots.map { slot in slot.map { before.materials[$0] == nil ? ns.map($0) : $0 } }
            objects[id]?.kind = .mesh(data)
        }
        var gone = Set<ImageID>()
        for id in present.subtracting(used) {
            gone.formUnion(materials[ns.map(id)]?.referencedImageIDs ?? [])
            materials[ns.map(id)] = nil
            paintStacks[ns.map(id)] = nil
        }
        let shown = Set(materials.values.flatMap(\.referencedImageIDs))
        for id in gone where before.images[id] == nil && !shown.contains(id) { images[id] = nil }

        // New objects join the others instead of a collection of their own.
        let added = wanted.map { ns.map($0) }.filter { objects[$0] != nil }
        for id in wanted {
            let new = ns.map(id)
            guard objects[new] != nil else { continue }
            let parentHome = parents[id].flatMap { objects[$0]?.collectionID }
            if let parent = parents[id] { objects[new]?.parentID = parent }
            objects[new]?.collectionID = parentHome ?? home
        }
        for id in Set(collections.keys).subtracting(collectionsBefore) { collections[id] = nil }
        for (id, node) in collections {
            var node = node
            node.childCollectionIDs = node.childCollectionIDs.filter { collections[$0] != nil }
            node.objectIDs = node.objectIDs.filter { objects[$0]?.collectionID == id }
            collections[id] = node
        }
        // A new part of a known figure follows the bones that are here already, as long as they rest as in the file.
        for rig in rigs where rig.verdict == .take || rig.verdict == .same {
            let copy = ns.map(rig.theirs.id)
            guard skeletons[copy] != nil else { continue }
            for id in wanted {
                guard var data = objects[ns.map(id)]?.kind.meshData, data.skinBinding?.skeletonID == copy, let skin = file.objects[id]?.kind.meshData?.skinBinding else { continue }
                data.skinBinding = rig.binding(skin, like: nil)
                objects[ns.map(id)]?.kind = .mesh(data)
            }
            skeletons[copy] = nil
        }
        for id in added { if let home = objects[id]?.collectionID { collections[home]?.objectIDs.append(id) } }
        return added
    }
}

private extension Transform {
    /// Takes the parts of a place from the file that are still as they came in.
    func following(from old: Transform, to new: Transform) -> Transform {
        func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Bool { (0..<3).allSatisfy { abs(a[$0] - b[$0]) <= 1e-9 * max(1, abs(b[$0])) } }
        func near(_ a: Quatd, _ b: Quatd) -> Bool { abs(a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w) >= 1 - 1e-12 }
        var result = self
        if near(translation, old.translation), !near(translation, new.translation) { result.translation = new.translation }
        if near(rotation, old.rotation), !near(rotation, new.rotation) { result.rotation = new.rotation }
        if near(scale, old.scale), !near(scale, new.scale) { result.scale = new.scale }
        return result
    }
}
