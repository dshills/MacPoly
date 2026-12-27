import Foundation

/// Writable key paths keep overrides strongly typed. Structural arrays and
/// graphs are indivisible so concurrent topology edits always need a decision.
private struct Field<Row> {
    let name: String
    let hash: (Row) throws -> String?
    let retain: (inout Row,Row) -> Void
    /// Left out of the baseline when a row has no value, so links from before the field existed still resync.
    var isOptional = false
    /// What earlier versions may have stored for the same row. Their baselines stand in projects and are still understood.
    var earlier: (Row) throws -> Set<String> = { _ in [] }

    init<Value: Encodable>(_ name: String, _ path: WritableKeyPath<Row,Value>) {
        self.name = name
        self.hash = { try LibraryCoding.digest(LibraryCoding.data($0[keyPath:path])) }
        self.retain = { $0[keyPath:path] = $1[keyPath:path] }
    }

    init<Value: Encodable>(optional name: String, _ path: WritableKeyPath<Row,Value?>) {
        self.name = name
        self.hash = { try $0[keyPath:path].map { LibraryCoding.digest(try LibraryCoding.data($0)) } }
        self.retain = { $0[keyPath:path] = $1[keyPath:path] }
        isOptional = true
    }

    init(optional name: String, hash: @escaping (Row) -> String?, retain: @escaping (inout Row,Row) -> Void) {
        self.name = name
        self.hash = hash
        self.retain = retain
        isOptional = true
    }

    init(_ name: String, hash: @escaping (Row) throws -> String?, retain: @escaping (inout Row,Row) -> Void = { $0 = $1 }) {
        self.name = name
        self.hash = hash
        self.retain = retain
    }
}

/// Layers and the maps they made change together.
private struct PaintedMaterial {
    var material: MaterialResource
    var paint: PaintStack?
}

private extension Field where Row == PaintedMaterial {
    static var paintLayers: Field {
        var field = Field("paint layers",hash:{ $0.paint?.contentHash },retain:{ $0.paint = $1.paint })
        field.isOptional = true
        return field
    }
}

private func stableDictionary<ID: EntityID, Value: Encodable>(_ values: [ID:Value]) throws -> String {
    let ordered = Dictionary(uniqueKeysWithValues:values.map { ($0.key.uuidString,$0.value) })
    return try LibraryCoding.digest(LibraryCoding.data(ordered))
}

private func stableLayers(_ scene: SceneDefinition) throws -> String {
    let digest = try scene.layers.map { layer -> [String] in
        var shell = layer
        shell.collections = [:]
        return try [LibraryCoding.digest(LibraryCoding.data(shell)),stableDictionary(layer.collections)]
    }
    return LibraryCoding.digest(try LibraryCoding.data(digest))
}

/// An object with the smoke that was baked for it.
private struct ObjectBundle {
    var object: SceneObject
    var bake: VolumeBake?
}

struct MeshBundle {
    let mesh: MeshHandle
    let sculpt: MultiresSculpt?
    let geometry: GeometrySource?
    var name: String?

    init(_ doc: DocumentSnapshot, _ id: MeshID, as local: MeshID? = nil, links: LibraryNamespace? = nil, followsPalette: Bool = true) throws {
        guard let original = doc.meshes[id] else { throw LibraryError("Missing library mesh.") }
        // Painted colors from another project cannot follow the palette of this one.
        let own = links == nil && followsPalette ? original : try original.withoutPaletteKeys()
        mesh = local.map { own.clone(withNewID:$0) } ?? own
        if let source = doc.sculpts[id], local != nil {
            sculpt = try MultiresSculpt(cage:mesh,record:source.record)
        } else { sculpt = doc.sculpts[id] }
        // The curve that a profile or text follows gets a new identity too.
        let source = doc.geometrySources[id]
        geometry = links.flatMap { ns in source?.curveLink.map { source?.pointingLink(to:ns.map($0)) } } ?? source
        name = doc.meshNames[id]
    }

    func hash() throws -> String {
        let values = try [mesh.contentHashHex,LibraryCoding.digest(LibraryCoding.data(sculpt?.record)),
                          LibraryCoding.digest(LibraryCoding.data(geometry))]
        return LibraryCoding.digest(try LibraryCoding.data(values))
    }
}

private struct LibraryMerge {
    let ns: LibraryNamespace
    let old: [LibraryRecord]
    let choices: [String:LibraryResolution]
    var conflicts = [LibraryConflict]()
    var added = 0, updated = 0, removed = 0, kept = 0, reused = 0
    var records = [LibraryRecord]()
    /// Images made from material nodes. They follow their material and never need a decision of their own.
    var nodeImages = Set<ImageID>()
    var followed = [ImageID:LibraryResolution]()

    /// Changes are computed from upstream-vs-baseline and local-vs-baseline
    /// independently. Decisions are bound to all three values, never just IDs.
    private mutating func resolve(_ kind: LibraryKind, _ key: UUID, _ label: String,
                                  _ field: String, _ reason: String, _ values: [String]) throws -> LibraryResolution {
        let input = [kind.rawValue,key.uuidString,field] + values
        let id = LibraryCoding.digest(try LibraryCoding.data(input))
        if let decision = choices[id] { return decision }
        conflicts.append(LibraryConflict(id:id,kind:kind,localID:key,label:label,field:field,reason:reason))
        return .local
    }

    mutating func merge<K: EntityID,Value>(_ kind: LibraryKind, remote: [K:Value], local: inout [K:Value],
                                           fields: [Field<Value>], name: (Value)->String,
                                           together: (Value,Value) -> Set<String> = { _,_ in [] },
                                           mapped: (Value,K) throws -> Value) throws {
        let prior = Dictionary(uniqueKeysWithValues:old.filter { $0.kind == kind }.map { (K($0.remoteID),$0) })
        for sourceID in Set(prior.keys).union(remote.keys).sorted() {
            try Task.checkCancellation()
            let key = ns.map(sourceID)
            var base = prior[sourceID]?.fields
            // Releases that first added animal rigs stored a digest of JSON null on
            // ordinary rigs. Treat it like the missing field in earlier libraries.
            if kind == .rig, base?["animal"] == LibraryCoding.digest(Data("null".utf8)) {
                base?["animal"] = nil
            }
            let here = local[key]
            let next = try remote[sourceID].map { try mapped($0,key) }
            guard let item = next ?? here else { continue }
            let label = name(item)
            func digest(_ value: Value) throws -> [String:String] {
                try Dictionary(uniqueKeysWithValues:fields.compactMap { field in try field.hash(value).map { (field.name,$0) } })
            }
            let incoming = try next.map(digest)
            let current = try here.map(digest)
            if let incoming {
                records.append(.init(remoteID:sourceID.rawValue,kind:kind,localID:key.rawValue,fields:incoming))
            }
            for field in fields {
                guard let stored = base?[field.name] else { continue }
                for (row,digests) in [(here,current),(next,incoming)] {
                    guard let row, let now = digests?[field.name], now != stored, try field.earlier(row).contains(stored) else { continue }
                    base?[field.name] = now
                    break
                }
            }
            guard let base else {
                if ns.reuseSource != nil, [.mesh,.material,.image].contains(kind), let current {
                    guard incoming == current else {
                        throw LibraryError("The local and source copies of \(label) differ. Use Append for independent resources.",isReuseConflict:true)
                    }
                    reused += 1
                    continue
                }
                guard here == nil else { throw LibraryError("A local resource already owns the ID for \(label). Make a separate append.") }
                local[key] = next
                added += 1
                continue
            }
            guard var value = next, let incoming else {
                guard let current else { continue }
                if let image = key as? ImageID, nodeImages.contains(image) { continue }
                let decision = try resolve(kind,key.rawValue,label,"item","Removed upstream",
                    [LibraryCoding.digest(LibraryCoding.data(base)),LibraryCoding.digest(LibraryCoding.data(current)),"absent"])
                if decision == .upstream { local[key] = nil; removed += 1 }
                else { kept += 1 }
                continue
            }
            guard let here, let current else {
                if let image = key as? ImageID, nodeImages.contains(image) {
                    if followed[image] == .upstream { local[key] = value; updated += 1 } else { kept += 1 }
                    continue
                }
                if incoming == base { kept += 1; continue }
                let decision = try resolve(kind,key.rawValue,label,"item","Deleted locally and edited upstream",
                    [LibraryCoding.digest(LibraryCoding.data(base)),"absent",LibraryCoding.digest(LibraryCoding.data(incoming))])
                if decision == .upstream { local[key] = value; updated += 1 }
                else { kept += 1 }
                continue
            }
            var changed = false
            let tied = together(here,value)
            for field in fields where field.name == "shaderGraph" || !tied.contains(field.name) {
                let member = field.name
                let none = field.isOptional ? "absent" : nil
                guard var previous = base[member] ?? none, var a = current[member] ?? none, var b = incoming[member] ?? none else {
                    throw LibraryError("Unsupported baseline for \(kind.rawValue) \(member).")
                }
                let group = member == "shaderGraph" ? fields.filter { tied.contains($0.name) } : []
                if !group.isEmpty {
                    func joined(_ values: [String:String], _ first: String) throws -> String {
                        try LibraryCoding.digest(LibraryCoding.data([first] + group.map { values[$0.name] ?? "" }))
                    }
                    (previous,a,b) = try (joined(base,previous),joined(current,a),joined(incoming,b))
                }
                if a == b { continue }
                if let image = key as? ImageID, let choice = followed[image] {
                    if choice == .local { field.retain(&value,here); kept += 1 } else { changed = true }
                    continue
                }
                let removedNodes = a == previous && (member == "data" || member == "shaderGraph")
                    && !graphNodes(here).isSubset(of:graphNodes(value))
                if a == previous && !removedNodes { changed = true; continue }
                let reason = removedNodes ? "Graph nodes removed upstream" : "Edited locally and upstream"
                let policy = b == previous ? LibraryResolution.local :
                    try resolve(kind,key.rawValue,label,member,reason,[previous,a,b])
                if policy == .local {
                    for item in [field] + group { item.retain(&value,here) }
                    kept += 1
                } else { changed = true }
            }
            if changed { local[key] = value; updated += 1 }
        }
    }
}

public enum LibraryService {
    /// `asset` brings in one asset of the project instead of all of it. A linked asset remembers which one it is.
    /// `isFile` leaves figures without a carrier as they are, for scenes that were just read from a file.
    public static func prepare(_ mode: LibraryImport, source project: DocumentSnapshot, asset wanted: AssetTarget? = nil, path: String,
                               destination: DocumentSnapshot,
                               resolutions: [String:LibraryResolution] = [:], isFile: Bool = false) throws -> LibraryPlan {
        var asset = wanted, known = Set<SkeletonID>()
        if case .resync(let id) = mode, let link = destination.libraryLinks.first(where:{ $0.id == id }) {
            asset = link.asset
            known = try link.figuresWithoutCarrier()
        }
        let extract = try asset.map { try AssetExtract($0,from:project,leaving:known) }
        var source = try extract?.snapshot ?? RealMaterialLibrary.finish(isFile ? project : project.carryingFigures(except:known))
        // Marks describe what the library offers. They stay there, with their pictures.
        source.replaceAssets(with:[])
        source.nodeGroups = []
        guard project.documentID != destination.documentID, !project.isReadOnly, project.repairIssues.isEmpty,
              !destination.isReadOnly else { throw LibraryError("Choose a different, complete and readable source package.") }
        try source.validateLibraryClosure()
        try destination.validateLibraryClosure()
        guard project.unknownOptionalJSON.keys.allSatisfy({ $0 == "manifest:sourceInventory" }) else {
            throw LibraryError("This source has unknown fields. Upgrade the reader before importing it.")
        }
        guard asset != nil || source.libraryLinks.isEmpty else { throw LibraryError("Make nested links local before using this source as a library.") }
        let hash = project.semanticHash()
        var link: LibraryLink
        let label: String
        let append: Bool
        var reuse = false
        switch mode {
        case .resync(let id):
            guard let existing = destination.libraryLinks.first(where:{ $0.id == id }), existing.sourceID == source.documentID else {
                throw LibraryError("The source identity changed. Reconnect the matching library document.")
            }
            guard !existing.pinned || (existing.sourceHash == hash && existing.generation == source.generation) else {
                throw LibraryError("Unpin this version before loading upstream changes.")
            }
            guard existing.generation <= source.generation else { throw LibraryError("The selected library generation is older than this shot.") }
            link = existing
            label = "Resync Library"
            append = false
        case .appendReuse:
            reuse = true
            fallthrough
        case .append, .link:
            if case .link = mode { append = false } else { append = true }
            if !append && destination.libraryLinks.contains(where:{ $0.sourceID == source.documentID && $0.asset == asset }) {
                throw LibraryError("Already linked. Resync the existing link or append an independent copy.")
            }
            link = LibraryLink(id:UUID(),sourceID:source.documentID,asset:asset,name:extract?.name ?? source.name,path:path,
                               generation:source.generation,sourceHash:hash,pinned:false,packed:false,records:[])
            label = reuse ? "Append and Reuse" : (append ? "Append Library" : "Link Library")
        }
        var ns = LibraryNamespace(link.id, reuseSource: reuse ? source.documentID : nil)
        if case .resync = mode, destination.hasBones(of:source,through:ns) { ns = LibraryNamespace(link.id,keepsBones:true) }
        if reuse {
            func animated(_ snapshot: DocumentSnapshot, owners: Set<UUID>) -> Bool {
                guard let tracks = snapshot.propertyAnimation else { return false }
                return tracks.curves.contains { owners.contains($0.target.owner) }
                    || tracks.drivers.contains { owners.contains($0.target.owner) }
            }
            let remoteMaterials = Set(source.materials.keys.map { $0.rawValue })
            let localMaterials = Set(source.materials.keys.map { ns.map($0).rawValue })
            guard !animated(source, owners: remoteMaterials), !animated(destination, owners: localMaterials) else {
                throw LibraryError("Use Append for animated materials. Reuse would share their driven values between objects.")
            }
        }
        var merge = LibraryMerge(ns:ns,old:try link.recordsKnowingCarriers(of:source,in:destination,through:ns),choices:resolutions)
        var target = destination
        // One asset goes where new objects go. A whole project gets a collection of its own.
        let root = asset == nil ? destination.rootCollectionID : destination.homeForNewObjects
        try merge.merge(.collection,remote:asset == nil ? source.collections : source.collections.filter { $0.key != source.rootCollectionID },local:&target.collections,fields:[
            .init("name",\.name),.init("parent",\.parentID),.init("viewport",\.viewportVisible),
            .init("render",\.renderVisible),.init("locked",\.locked)
        ],name:{ $0.name }) { node,key in
            var value = try ns.remap(node)
            if node.id == source.rootCollectionID { value.parentID = root; value.name = source.name }
            else if asset != nil, node.parentID == source.rootCollectionID { value.parentID = destination.collections[key]?.parentID ?? root }
            return value
        }
        var objects = destination.objects.mapValues { ObjectBundle(object:$0,bake:destination.volumeBakes[$0.id]) }
        try merge.merge(.object,remote:source.recoloringGraphs { $0.following(nil) }.mapValues { ObjectBundle(object:$0,bake:source.volumeBakes[$0.id]) },local:&objects,fields:[
            .init("name",\.object.name),.init("translation",\.object.transform.translation),.init("rotation",\.object.transform.rotation),
            .init("scale",\.object.transform.scale),.init("parent",\.object.parentID),.init("collection",\.object.collectionID),
            .init("order",\.object.childOrder),.init("viewport",\.object.viewportVisible),.init("render",\.object.renderVisible),
            .init("locked",\.object.locked),.init("constraints",\.object.constraints),.init("game asset",\.object.gameAsset),.init(optional:"physics",\.object.physics),
            .init(optional:"hairstyle",\.object.hair),.init(optional:"clothes",\.object.garment),.init(optional:"strap",\.object.strap),.init(optional:"ruffle",\.object.ruffle),.init(optional:"face settings",\.object.figure),.init(optional:"game set",\.object.gameSet),.init(optional:"imported file",\.object.importSource),.init(optional:"particles",\.object.particles),.init(optional:"force",\.object.forceField),
            .init(optional:"smoke, fire or fog",\.object.volume),.init(optional:"baked smoke",hash:{ ($0.bake?.digest).map { LibraryCoding.digest(Data($0.utf8)) } },retain:{ $0.bake = $1.bake }),
            objectData
        ],name:{ $0.object.name }) { value,key in
            var object = try ns.remap(value.object)
            if asset != nil, value.object.collectionID == source.rootCollectionID { object.collectionID = destination.objects[key]?.collectionID ?? root }
            return ObjectBundle(object:object,bake:value.bake)
        }
        target.objects = objects.mapValues(\.object)
        target.volumeBakes = objects.compactMapValues(\.bake)
        try merge.merge(.rig,remote:source.skeletons,local:&target.skeletons,fields:[
            .init("name",\.name),.init("joints",\.joints),.init("pose",hash:{ try stableDictionary($0.poseOverrides) },retain:{ $0.poseOverrides = $1.poseOverrides }),
            .init("IK",\.ikConstraints),.init("controls",\.rigAuthoring),.init("carrier",\.carrier),.init(optional:"animal",\.animal)
        ],name:{ $0.name }) { value,_ in try ns.remap(value) }
        try merge.merge(.action,remote:source.clips,local:&target.clips,fields:[
            .init("name",\.name),.init("FPS",\.fps),.init("start",\.startFrame),.init("end",\.endFrame),
            .init("terminal",\.terminalKeyFrame),
            // What block heels added belongs to the keys it is in, so one side is taken for both.
            .init("tracks",hash:{ LibraryCoding.digest(try LibraryCoding.data($0.tracks) + ($0.blockHeels.map(LibraryCoding.data) ?? Data())) },retain:{
                $0.tracks = $1.tracks
                $0.setBlockHeels($1.blockHeels ?? [])
            }),
            .init("action",\.action)
        ],name:{ $0.name }) { value,_ in
            var clip = try ns.remap(value)
            clip.setBlockHeels(clip.blockHeels ?? [])
            return clip
        }
        try merge.merge(.groom,remote:source.grooms,local:&target.grooms,fields:[
            .init("guides",hash:{ LibraryCoding.digest($0.encoded()) })
        ],name:{ _ in "Groom guides" }) { value,_ in value }

        let remote = try Dictionary(uniqueKeysWithValues:source.meshes.keys.map { id in
            (id,try MeshBundle(source,id,as:ns.map(id),links:ns))
        })
        var local = try Dictionary(uniqueKeysWithValues:destination.meshes.keys.map { id in
            (id,try MeshBundle(destination,id))
        })
        try merge.merge(.mesh,remote:remote,local:&local,fields:[
            .init("geometry",hash:{ try $0.hash() },retain:{ row,local in
                let name = row.name; row = local; row.name = name
            }),.init("name",\.name)
        ],name:{ $0.name ?? "Mesh" }) { value,_ in value }
        target.meshes = local.mapValues(\.mesh)
        target.meshNames = local.compactMapValues(\.name)
        target.sculpts = local.compactMapValues(\.sculpt)
        target.geometrySources = local.compactMapValues(\.geometry)
        merge.nodeImages = Set((destination.materials.values.flatMap { $0.shaderGraph?.maps?.images ?? [] })
            + source.materials.values.flatMap { $0.shaderGraph?.maps?.images.map(ns.map) ?? [] })
        let paintedSource = source.materials.mapValues { PaintedMaterial(material:$0,paint:source.paintStacks[$0.id]) }
        var painted = destination.materials.mapValues { PaintedMaterial(material:$0,paint:destination.paintStacks[$0.id]) }
        try merge.merge(.material,remote:paintedSource,local:&painted,fields:materialFields,
                        name:{ $0.material.name },together:nodeResults) { value,key in
            var value = PaintedMaterial(material:try ns.remap(value.material),paint:try value.paint?.remapped(by:ns))
            // A reused material keeps following the object it already follows. The new copy has the same shape.
            if reuse, let here = destination.materials[key]?.shaderGraph?.maps?.surface, let next = value.material.shaderGraph?.maps?.surface,
               here.source == next.source, here.uvLayerID == next.uvLayerID {
                value.material.shaderGraph?.maps?.surface = here
            }
            return value
        }
        target.materials = painted.mapValues(\.material)
        target.paintStacks = painted.compactMapValues(\.paint)
        // Materials come first, because images made from nodes follow the version that was chosen.
        merge.followed = try nodeImageChoices(destination:destination,source:source,merged:target,ns:ns)
        try merge.merge(.image,remote:source.images,local:&target.images,fields:[
            .init("content",hash:{ LibraryCoding.digest(Data($0.sha256.utf8)) },retain:{ image,local in
                let name = image.name; image = local; image.name = name
            }),.init("name",\.name)
        ],name:{ $0.name }) { image,id in
            ImageResource(id:id,name:image.name,sha256:image.sha256,format:image.format,width:image.width,
                          height:image.height,encodedBytes:image.encodedBytes)
        }
        target.removeUnusedNodeImages(merge.nodeImages, before: destination, removed: &merge.removed)
        var fresh = append
        if case .link = mode { fresh = true }
        var notes = fresh ? extract?.notes ?? [] : []
        notes += try merge.properties(source:source,destination:&target,link:link,fresh:fresh)
        try merge.scenes(source:source,destination:&target)
        target.rebuildLibraryOrder(source:source,namespace:ns)
        notes += target.pruneLibraryPhysics()
        target.pruneEffects()
        notes += target.pruneLibraryVolumes(source:source,before:destination,namespace:ns)
        for (id, cache) in source.meshCaches where target.objects[ns.map(id)] != nil { target.meshCaches[ns.map(id)] = cache }
        target.meshCaches = target.meshCaches.filter { target.objects[$0.key]?.kind.meshData != nil }
        if !append { notes += target.groupsParting(since:destination) }
        if !append {
            link.generation = source.generation
            link.path = path
            link.packed = false
            link.sourceHash = hash
            link.name = extract?.name ?? source.name
            link.records = merge.records
            target.libraryLinks.removeAll { $0.id == link.id }
            target.libraryLinks.append(link)
            target.libraryLinks.sort { $0.id.uuidString < $1.id.uuidString }
            try target.validateLibraryLinks()
        }
        if merge.conflicts.isEmpty {
            try validateSkinOrders(local:destination,source:source,merged:target,ns:ns)
            try target.validateLibraryClosure()
        }
        let changes = LibraryChange(added:merge.added,updated:merge.updated,removed:merge.removed,retainedOverrides:merge.kept,reused:merge.reused)
        return LibraryPlan(conflicts:merge.conflicts,changes:changes,notes:notes,sourceID:source.documentID,
                           sourceGeneration:source.generation,sourceHash:hash,linkID:append ? nil : link.id,
                           namespace:ns,transition:.init(before:destination,after:target,label:label))
    }

    /// Live nodes and what they produced change together. Mixing two versions would show neither.
    private static func nodeResults(_ first: PaintedMaterial, _ second: PaintedMaterial) -> Set<String> {
        guard first.material.shaderGraph?.maps != nil || second.material.shaderGraph?.maps != nil else { return [] }
        return ["baseColorFactor","metallicFactor","roughnessFactor","normalScale","emissiveFactor","alphaMode",
                "baseColorTexture","metallicRoughnessTexture","normalTexture","emissiveTexture"]
    }

    /// Which version of its images each live material shows after the merge. Images are left out when both versions
    /// have the same nodes, or when two materials chose differently. Those are compared like any other image.
    private static func nodeImageChoices(destination: DocumentSnapshot, source: DocumentSnapshot, merged: DocumentSnapshot,
                                         ns: LibraryNamespace) throws -> [ImageID:LibraryResolution] {
        var choices = [ImageID:LibraryResolution](), mixed = Set<ImageID>()
        let upstream = Dictionary(uniqueKeysWithValues:source.materials.map { (ns.map($0.key),$0.value) })
        for (id,material) in merged.materials {
            guard let images = material.shaderGraph?.maps?.images, !images.isEmpty else { continue }
            var choice = LibraryResolution.local
            if let next = try upstream[id].map({ try ns.remap($0) }) {
                // Without a version here, the material was new or brought back from the library.
                choice = .upstream
                if let here = destination.materials[id] {
                    let names = nodeResults(.init(material:here),.init(material:next)).union(["shaderGraph"])
                    func look(_ value: MaterialResource) throws -> [String?] {
                        try materialFields.filter { names.contains($0.name) }.map { try $0.hash(.init(material:value)) }
                    }
                    let ours = try look(here)
                    if try ours == look(next) { continue }
                    if try look(material) == ours { choice = .local }
                }
            }
            for image in images {
                if let other = choices[image], other != choice { mixed.insert(image) }
                choices[image] = choice
            }
        }
        for image in mixed { choices[image] = nil }
        return choices
    }

    /// Links from earlier versions do not know a field that is added later, so a new one has to be `optional:`.
    private static var materialFields: [Field<PaintedMaterial>] { [
        .init("name",\.material.name),
        .init("baseColorFactor",\.material.baseColorFactor),
        .init("metallicFactor",\.material.metallicFactor),
        .init("roughnessFactor",\.material.roughnessFactor),
        .init("normalScale",\.material.normalScale),
        .init("occlusionStrength",\.material.occlusionStrength),
        .init("emissiveFactor",\.material.emissiveFactor),
        .init("doubleSided",\.material.doubleSided),
        .init("alphaMode",\.material.alphaMode),
        .init("baseColorTexture",\.material.baseColorTexture),
        .init("metallicRoughnessTexture",\.material.metallicRoughnessTexture),
        .init("normalTexture",\.material.normalTexture),
        .init("occlusionTexture",\.material.occlusionTexture),
        .init("emissiveTexture",\.material.emissiveTexture),
        .init(optional:"bakedLight",\.material.bakedLight),
        .init(optional:"detailBake",\.material.detailBake),
        .init("clearcoatFactor",\.material.clearcoatFactor),
        .init("clearcoatRoughness",\.material.clearcoatRoughness),
        .init("sheenColor",\.material.sheenColor),
        .init("sheenRoughness",\.material.sheenRoughness),
        .init("transmissionFactor",\.material.transmissionFactor),
        .init("ior",\.material.ior),
        // Zero counts as no value, as in links from before it existed.
        .init(optional:"tintDepth",hash:{ $0.material.tintDepth == 0 ? nil : LibraryCoding.digest(Data(String($0.material.tintDepth).utf8)) },retain:{ $0.material.tintDepth = $1.material.tintDepth }),
        .init(optional:"softEdges",hash:{ $0.material.softEdges == 0 ? nil : LibraryCoding.digest(Data(String($0.material.softEdges).utf8)) },retain:{ $0.material.softEdges = $1.material.softEdges }),
        .init("dispersion",\.material.dispersion),
        .init("iridescenceFactor",\.material.iridescenceFactor),
        .init("iridescenceThicknessNM",\.material.iridescenceThicknessNM),
        .init("surfacePattern",\.material.surfacePattern),
        .init("patternScale",\.material.patternScale),
        .init(optional:"skinProfile",\.material.skinProfile),
        .init("subsurfaceFactor",\.material.subsurfaceFactor),
        .init("subsurfaceColor",\.material.subsurfaceColor),
        .init("anisotropy",\.material.anisotropy),
        .init("volumeDensity",\.material.volumeDensity),
        .init("hairRoughness",\.material.hairRoughness),
        .init(optional:"realSize",\.material.realSize),
        .init(optional:"anime",\.material.anime),
        .init(optional:"copyVariety",\.material.copyVariety),
        .init(optional:"colorLink",\.material.colorLink),
        .init("shaderGraph",\.material.shaderGraph),
        .paintLayers,
    ] }
}

private extension LibraryMerge {
    /// Returns notes about physics that stays behind. `fresh` marks a first link or append.
    mutating func properties(source: DocumentSnapshot, destination: inout DocumentSnapshot, link: LibraryLink, fresh: Bool) throws -> [String] {
        var owners = Set<UUID>()
        for item in old where [.object,.rig,.material].contains(item.kind) { owners.insert(item.localID) }
        let all = destination.propertyAnimation ?? PropertyAnimation(), joints = destination.physics?.joints ?? []
        let physics = try LibraryPhysics(source:source,ns:ns,clips:Set(old.filter { $0.kind == .action }.map(\.localID)),
                                         destination:destination)
        let incoming = LibraryProperties(animation:ns.remap(source.propertyAnimation ?? .init()),
                                         joints:physics.joints.isEmpty ? nil : physics.joints,result:physics.result,
                                         shattered:try ns.shattered(source.shatterGroups))
        let joined = joints.filter { owners.contains($0.first.rawValue) }
        let ours = LibraryProperties(animation:PropertyAnimation(
            curves:all.curves.filter { owners.contains($0.target.owner) },
            drivers:all.drivers.filter { owners.contains($0.target.owner) },
            custom:all.custom.filter { owners.contains($0.path.owner) }),joints:joined.isEmpty ? nil : joined,result:physics.local,
            shattered:destination.shatterGroups.owned(by:owners))
        let root = DocumentID(link.id)
        var local = ours.isEmpty ? [:] : [root:ours]
        try merge(.properties,remote:incoming.isEmpty ? [:] : [root:incoming],local:&local,fields:[
            .init("curves",\.animation.curves),.init("drivers",\.animation.drivers),.init("custom",\.animation.custom),
            .init(optional:"joints",\.joints),.init(optional:"solved physics",\.result),
            .init(optional:"shattered pieces",\.shattered)
        ],name:{ $0.animation.isEmpty ? "Physics" : "Property animation" }) { value,_ in value }
        // Preserve the original slots among other libraries and local properties.
        // Moving a linked block to the end changes even a no-op resync's hash.
        func replace<Row>(_ values: [Row], with updated: [Row], owner: (Row) -> UUID) -> [Row] {
            var next = updated.makeIterator()
            var result = values.compactMap { owners.contains(owner($0)) ? next.next() : $0 }
            result.append(contentsOf:next)
            return result
        }
        let item = local[root] ?? LibraryProperties()
        let result = PropertyAnimation(
            curves:replace(all.curves,with:item.animation.curves) { $0.target.owner },
            drivers:replace(all.drivers,with:item.animation.drivers) { $0.target.owner },
            custom:replace(all.custom,with:item.animation.custom) { $0.path.owner }
        )
        destination.propertyAnimation = result.isEmpty ? nil : result
        destination.shatterGroups = replace(destination.shatterGroups,with:item.shattered ?? []) { $0.bonds.first?.a.rawValue ?? $0.id }
        return try physics.place(joints:replace(joints,with:item.joints ?? []) { $0.first.rawValue },result:item.result,
                                 fresh:fresh,in:&destination)
    }

    mutating func scenes(source: DocumentSnapshot,destination: inout DocumentSnapshot) throws {
        let values = source.sceneLayout?.scenes ?? []
        guard !values.isEmpty || old.contains(where: { $0.kind == .scene }) else { return }
        let mapper = ns
        let before = destination.editableSceneLayout()
        var local = Dictionary(uniqueKeysWithValues:before.scenes.map { ($0.id,$0) })
        try merge(.scene,remote:Dictionary(uniqueKeysWithValues:values.map { ($0.id,$0) }),local:&local,fields:[
            .init("name",\.name),
            .init("placements",hash:{ try stableDictionary($0.placements) },retain:{ $0.placements = $1.placements }),
            .init("layers",hash:stableLayers,retain:{ $0.layers = $1.layers }),.init("active layer",\.activeLayerID)
        ],name:{ $0.name }) { scene,id in
            let layers = scene.layers.map { layer in
                SceneViewLayer(id:mapper.map(layer.id),name:layer.name,
                    collections:Dictionary(uniqueKeysWithValues:layer.collections.map { (mapper.map($0.key),$0.value) }),
                    isolatedCollectionID:layer.isolatedCollectionID.map(mapper.map))
            }
            let placements = Dictionary(uniqueKeysWithValues:scene.placements.map { (mapper.map($0.key),$0.value) })
            var item = SceneDefinition(id:id,name:scene.name,placements:placements)
            item.layers = layers
            item.activeLayerID = mapper.map(scene.activeLayerID)
            return item
        }
        var after = before
        let initial = Set(before.scenes.map(\.id))
        let order = before.scenes.map(\.id) + values.map { ns.map($0.id) }.filter { !initial.contains($0) }
        after.scenes = order.compactMap { local[$0] }
        destination.sceneLayout = after
    }
}

private extension DocumentSnapshot {
    /// Whether an earlier version brought in the armatures or shapes of this link, with the IDs they have in the library.
    /// Animation made here refers to those, so they stay.
    func hasBones(of source: DocumentSnapshot,through ns: LibraryNamespace) -> Bool {
        source.skeletons.contains { id,rig in
            guard let here = skeletons[ns.map(id)] else { return false }
            return !Set(here.joints.map(\.id)).isDisjoint(with:rig.joints.map(\.id))
        } || source.objects.contains { id,object in
            guard let shapes = object.kind.meshData?.shapeKeys, !shapes.isEmpty, let here = objects[ns.map(id)]?.kind.meshData else { return false }
            return !Set(here.shapeKeys.map(\.id)).isDisjoint(with:shapes.map(\.id))
        }
    }

    /// Removes images of node versions that the merge replaced or did not choose.
    mutating func removeUnusedNodeImages(_ ids: Set<ImageID>, before: DocumentSnapshot, removed: inout Int) {
        guard !ids.isEmpty else { return }
        let listed = Set(materials.values.flatMap { $0.shaderGraph?.maps?.images ?? [] })
        let used = usedImageIDs.union(listed)
        let links = unknownOptionalJSON["manifest:sourceInventory"].map { String(decoding: $0, as: UTF8.self).uppercased() } ?? ""
        for id in ids where !used.contains(id) && images[id] != nil && !links.contains(id.uuidString.uppercased()) {
            images[id] = nil
            if before.images[id] != nil { removed += 1 }
        }
    }

    mutating func rebuildLibraryOrder(source: DocumentSnapshot,namespace: LibraryNamespace) {
        let present = Set(objectOrder)
        objectOrder = objectOrder.filter { objects[$0] != nil }
        objectOrder += source.objectOrder.map(namespace.map).filter { !present.contains($0) && objects[$0] != nil }
        let membership = Dictionary(grouping:objectOrder,by:{ objects[$0]!.collectionID })
        let descendants = Dictionary(grouping:collections.values.filter { $0.parentID != nil },by:{ $0.parentID! })
        for (id, var node) in collections {
            let children = descendants[id]?.map(\.id) ?? []
            let old = Set(node.childCollectionIDs)
            node.childCollectionIDs = node.childCollectionIDs.filter { collections[$0]?.parentID == id }
            node.childCollectionIDs += children.filter { !old.contains($0) }.sorted()
            let previous = Set(node.objectIDs)
            node.objectIDs = node.objectIDs.filter { objects[$0]?.collectionID == id }
            node.objectIDs += (membership[id] ?? []).filter { !previous.contains($0) }
            collections[id] = node
        }
    }
}

private var objectData: Field<ObjectBundle> {
    var field = Field<ObjectBundle>("data",hash:{ try meshObjectDigest($0.object) },
                                    retain:{ $0.object.kind = $1.object.kind; $0.object.surfaceWear = $1.object.surfaceWear })
    field.earlier = { try cameraDigestsInAnyOrder($0.object.kind) }
    return field
}

/// Earlier versions wrote the guides of a camera in the order of their set, which changed with every run.
private func cameraDigestsInAnyOrder(_ kind: ObjectKind) throws -> Set<String> {
    guard case .camera(let camera) = kind, camera.viewfinder.guides.count > 1 else { return [] }
    func list(_ guides: [CameraGuide]) -> String { "\"guides\":[" + guides.map { "\"\($0.rawValue)\"" }.joined(separator:",") + "]" }
    let guides = CameraGuide.allCases.filter(camera.viewfinder.guides.contains)
    let text = String(decoding:try LibraryCoding.data(kind),as:UTF8.self)
    // Quotation marks inside a name are escaped, so this text can only be the list itself.
    guard let place = text.range(of:list(guides)) else { return [] }
    var orders = [[CameraGuide]()]
    for guide in guides {
        orders = orders.flatMap { order in (0...order.count).map { at in var next = order; next.insert(guide,at:at); return next } }
    }
    return Set(orders.map { LibraryCoding.digest(Data(text.replacingCharacters(in:place,with:list($0)).utf8)) })
}

private func meshObjectDigest(_ object: SceneObject) throws -> String {
    guard case .mesh(var mesh) = object.kind else { return LibraryCoding.digest(try LibraryCoding.data(object.kind)) }
    var parts = [String]()
    if let skin = mesh.skinBinding {
        let stable = Dictionary(uniqueKeysWithValues:skin.vertexWeights.map { (String($0.key),$0.value) })
        parts.append(try LibraryCoding.digest(LibraryCoding.data(stable)))
        mesh.skinBinding?.vertexWeights = [:]
    }
    if !mesh.shapeKeys.isEmpty {
        var shapes = mesh.shapeKeys
        for index in shapes.indices {
            let stable = Dictionary(uniqueKeysWithValues:shapes[index].vertexDeltas.map { (String($0.key),$0.value) })
            parts.append(try LibraryCoding.digest(LibraryCoding.data(stable)))
            shapes[index].vertexDeltas = [:]
        }
        mesh.shapeKeys = shapes
    }
    parts.append(try LibraryCoding.digest(LibraryCoding.data(mesh)))
    // Slots and wear describe each other, so they change together.
    if let wear = object.surfaceWear { parts.append(try LibraryCoding.digest(LibraryCoding.data(wear))) }
    return LibraryCoding.digest(try LibraryCoding.data(parts))
}


// Skin influences contain array indices. A merged binding must refer to the
// same joint IDs in at least one of its originating rigs, even when the new
// rig contains the same number of joints.
private func validateSkinOrders(local: DocumentSnapshot, source: DocumentSnapshot,
                                merged: DocumentSnapshot, ns: LibraryNamespace) throws {
    let lookup = Dictionary(uniqueKeysWithValues:source.objects.keys.map { (ns.map($0),$0) })
    for (id,object) in merged.objects {
        guard let skin = object.kind.meshData?.skinBinding,
              let rig = merged.skeletons[skin.skeletonID] else { continue }
        let joints = rig.joints.map(\.id)
        let here = local.objects[id]?.kind.meshData?.skinBinding
        let oldOrder = local.skeletons[skin.skeletonID]?.joints.map(\.id)
        if skin == here, oldOrder == joints { continue }
        if let remoteID = lookup[id], let incoming = source.objects[remoteID]?.kind.meshData?.skinBinding,
           ns.map(incoming.skeletonID) == skin.skeletonID, incoming.vertexWeights == skin.vertexWeights,
           source.skeletons[incoming.skeletonID]?.joints.map({ ns.map($0.id) }) == joints {
            // An identical array of weights cannot reliably describe a
            // reordered rig. Require a rebind before accepting that update.
            if let oldOrder, here == skin, oldOrder != joints {
                for influence in skin.vertexWeights.values {
                    for index in influence.slots where influence.share(index) > 0 {
                        let joint = Int(influence.joint(index))
                        guard oldOrder.indices.contains(joint), joints.indices.contains(joint),
                              oldOrder[joint] == joints[joint] else {
                            throw LibraryError("Joint order changed under existing weights for \(object.name). Rebind the upstream rig.")
                        }
                    }
                }
            }
            continue
        }
        throw LibraryError("Mixed rig and weight revisions for \(object.name). Resolve the rig and mesh together.")
    }
}


private func graphNodes<Value>(_ resource: Value) -> Set<[String]> {
    var ids = Set<[String]>()
    if let graph = (resource as? ObjectBundle)?.object.kind.meshData?.geometryGraph {
        for group in graph.groups { for node in group.nodes { ids.insert(["group", group.id.uuidString, node.id.uuidString]) } }
        for node in graph.nodes {
            let key = node.id.uuidString
            ids.insert([key])
            if let fields = node.fields {
                for field in fields.nodes { ids.insert([key,field.id]) }
                for group in fields.groups {
                    for field in group.nodes { ids.insert([key,group.id,field.id]) }
                }
            }
        }
    }
    if let graph = (resource as? PaintedMaterial)?.material.shaderGraph {
        for node in graph.nodes { ids.insert(["shader",node.id.uuidString]) }
        if let program = graph.program {
            for node in program.nodes { ids.insert(["program",node.id]) }
            for group in program.groups {
                for node in group.nodes { ids.insert(["program",group.id,node.id]) }
            }
        }
    }
    return ids
}
