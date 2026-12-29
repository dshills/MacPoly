import Foundation
import PolyCore
import PolyGeometry
import simd

// Native slots describe what an object displays. Preserve Blender's separate
// mesh defaults and explicit links, including overrides with the same value.
struct BlendSlotLinks: Codable {
    static let key = "scene:blendSlotLinksV1"

    struct User: Codable {
        let id: ObjectID
        let flags: String
    }

    let mesh: MeshID
    let defaults: [MaterialID?]
    var users = [User]()

    static func encode(_ links:[Self]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(links)
    }

    static func read(_ fields:[String:Data]) -> [Self]? {
        if fields.isEmpty { return [] }
        // Only recognize the precise payload we write. Unknown nested fields
        // and future versions still require the unsupported-data refusal.
        guard fields.count == 1, let raw = fields[key], raw.count <= 48 * 1024 * 1024,
              let links = try? JSONDecoder().decode([Self].self,from:raw),
              (1...4096).contains(links.count) else { return nil }
        var meshes = Set<MeshID>(), owners = Set<ObjectID>()
        for entry in links {
            guard meshes.insert(entry.mesh).inserted, !entry.users.isEmpty,
                  (1...BlendSavePlan.maximumMaterialSlots).contains(entry.defaults.count) else { return nil }
            for user in entry.users {
                guard owners.insert(user.id).inserted, owners.count <= 4096,
                      user.flags.utf8.count == entry.defaults.count, user.flags.contains("1"),
                      user.flags.utf8.allSatisfy({ $0 == 48 || $0 == 49 }) else { return nil }
            }
        }
        guard (try? encode(links)) == raw else { return nil }
        return links
    }
}

extension BlendProject {
    /// Conversion always creates a new document. A caller must review the
    /// losses on this inventory before accepting unsupported Blender data.
    public func convert(acceptLosses: Bool = false, libraryRoot: URL? = nil) throws -> DocumentSnapshot {
        if !acceptLosses && !inventory.conversionLosses.isEmpty {
            throw ExchangeError.unsupportedFeature(inventory.conversionLosses.joined(separator:" "))
        }
        var doc = DocumentSnapshot.makeEmpty(name:"Blender conversion")
        var objects = [UInt64:ObjectID](), materials = [UInt64:MaterialID]()
        var meshes = [UInt64:(MeshID,[MaterialID?])]()
        var slotLinks = [MeshID:BlendSlotLinks]()
        var actionUsers = [(ObjectID,BlendRecord)](), shapeUsers = [(ObjectID,BlendRecord)]()
        var opticalUsers = [BlendOpticalAction]()
        var images = BlendImages()
        let a = archive
        let scenes = try a.sceneList()
        let optics = try BlendOptics(scene:scenes?.active)
        var opticalAxes = Set<UInt64>()
        var offsetOwners = [ObjectID:ObjectID](), usedNames = Set<String>()
        doc.textBlocks = try a.localTextBlocks()
        for b in a.blocks where ["OB","MA","SC"].contains(b.code) {
            let r = try a.record(b)
            let id = try r.nested("id")
            guard try id.pointer("lib") == 0 && id.pointer("override_library") == 0 else { continue }
            if b.code == "OB" {
                objects[b.address] = ObjectID()
                usedNames.insert(String(try id.string("name").dropFirst(2)))
                if [10,11].contains(try r.short("type")) { opticalAxes.insert(b.address) }
            }
            if b.code == "MA" {
                let mat = try images.apply(BlendSurfaceRecord(r),archive:a,to:&doc)
                doc.materials[mat.id] = mat
                materials[b.address] = mat.id
            }
        }
        try BlendLimits.check((!objects.isEmpty || !doc.textBlocks.isEmpty) && objects.count <= 100_000,
                              "No editable local objects or texts, or too many objects.")
        // Reserve IDs only with a folder grant. Filter to retained bindings
        // before resolving them in the authorized libraries.
        var linked = [UInt64:MaterialID]()
        if libraryRoot != nil {
            for block in a.blocks where block.code == "ID" {
                let ref = try a.record(block)
                guard try ref.string("name").hasPrefix("MA"), try ref.pointer("override_library") == 0 else { continue }
                let id = MaterialID()
                linked[block.address] = id
                materials[block.address] = id
            }
        }
        var cornersLeft = 12_000_000
        var evaluatedLeft = BlendLimits.evaluatedCorners
        for b in a.blocks where b.code == "OB" {
            guard let id = objects[b.address] else { continue }
            let r = try a.record(b), parent = try r.pointer("parent")
            let label = String(try r.nested("id").string("name").dropFirst(2))
            if parent != 0, objects[parent] == nil {
                let reason = try a.linkedParentRefusal(owner:label,parent:parent)
                throw ExchangeError.invalidInput(reason ?? "Missing or linked parent of \(label).")
            }
            var kind = ObjectKind.empty
            let optical = opticalAxes.contains(b.address)
            if optical {
                kind = try optics.kind(object:r)
                if kind.lightData != nil || kind.cameraData != nil {
                    let data = try a.record(a.target(r.pointer("data"),scope:-1))
                    let power = kind.lightData != nil
                    let factor: Double?
                    if power {
                        factor = data.layout.fields["exposure"] == nil ? 1 : try exp2(data.float("exposure"))
                    } else if case .perspective(let mm) = kind.cameraData?.projection {
                        factor = try mm / data.float("lens")
                    } else { factor = nil }
                    if let factor, data.layout.fields["adt"] != nil, try data.pointer("adt") != 0 {
                        let animation = try a.record(data.target("adt"))
                        try BlendLimits.check(try animation.layout.name == "AnimData" &&
                            animation.nested("drivers").pointer("first") == 0 &&
                            animation.nested("nla_tracks").pointer("first") == 0,
                            "Bake camera and light drivers or data strips before conversion.")
                        if try animation.pointer("action") != 0 {
                            opticalUsers.append(.init(id:id, animation:animation, factor:factor, power:power))
                        }
                    }
                }
            } else if try r.short("type") == 1 {
                let ref = try r.pointer("data")
                if meshes[ref] == nil {
                    let block = try a.target(ref,scope:-1)
                    if block.code == "ID", let reason = try a.record(block).linkedMeshRefusal(owner:label) {
                        throw ExchangeError.invalidInput(reason)
                    }
                    try BlendLimits.check(block.code == "ME","Missing mesh for \(label).")
                    let source = try a.record(block)
                    let (handle,slots) = try source.mesh(materials:materials,cornersLeft:&cornersLeft)
                    meshes[ref] = (handle.meshID,slots)
                    doc.meshes[handle.meshID] = handle
                    doc.meshNames[handle.meshID] = String(try source.nested("id").string("name").dropFirst(2))
                }
                guard let (meshID,slots) = meshes[ref], let mesh = doc.meshes[meshID] else {
                    throw ExchangeError.invalidInput("Missing mesh.")
                }
                var assigned = slots
                let overrides = try r.materialOverrides(slotCount:slots.count)
                for (index,link) in overrides { assigned[index] = materials[link] }
                if !overrides.isEmpty, objects.count <= 4096, slots.count <= BlendSavePlan.maximumMaterialSlots {
                    let flags = slots.indices.map { overrides[$0] == nil ? "0" : "1" }.joined()
                    slotLinks[meshID,default:.init(mesh:meshID,defaults:slots)].users.append(.init(id:id,flags:flags))
                }
                let modifiers = try r.modifiers(solidify:solidify)
                guard let projected = BlendLimits.projectedCorners(mesh.cornerCount,modifiers:modifiers),
                      projected <= evaluatedLeft else {
                    throw ExchangeError.invalidInput("Reduce instancing or modifiers below 16 million evaluated corners.")
                }
                evaluatedLeft -= projected
                var data = MeshObjectData(meshID:meshID,materialSlots:assigned,modifiers:modifiers)
                let source = try a.record(a.target(ref,scope:-1))
                data.shapeKeys = try source.shapes(mesh:mesh)
                kind = .mesh(data)
                if !data.shapeKeys.isEmpty, let key = try source.shapeKeyBlock(), try key.pointer("adt") != 0 {
                    let animation = try a.record(key.target("adt"))
                    if try animation.pointer("action") != 0 { shapeUsers.append((id,key)) }
                }
            }
            var animated = false
            if try r.pointer("adt") != 0 {
                let animation = try a.record(r.target("adt"))
                try BlendLimits.check(try animation.layout.name == "AnimData" &&
                    animation.nested("drivers").pointer("first") == 0,
                    "Bake object drivers before conversion.")
                if try animation.pointer("action") != 0 || animation.nested("nla_tracks").pointer("first") != 0 {
                    try BlendLimits.check(!opticalAxes.contains(parent),"Bake animation below an optical parent first.")
                    animated = true
                    actionUsers.append((id,r))
                }
            }
            var parentID = objects[parent]
            if animated, parentID != nil {
                let offsets = try r.parentOffsets()
                for offset in offsets {
                    try BlendLimits.check(objects.count + offsetOwners.count < 100_000, "Too many parent offsets.")
                    let name = BlendAxes.unique("Parent offset · " + label, &usedNames, limit:255)
                    let helper = SceneObject(name:name,collectionID:doc.rootCollectionID,parentID:parentID,
                                             childOrder:doc.objectOrder.count,transform:offset,kind:.empty)
                    offsetOwners[helper.id] = id
                    doc.objectOrder.append(helper.id)
                    doc.objects[helper.id] = helper
                    parentID = helper.id
                }
            }
            let flags = try r.int("restrictflag")
            let object = try SceneObject(id:id,name:label,collectionID:doc.rootCollectionID,
                parentID:parentID,childOrder:doc.objectOrder.count,
                transform:r.transform(optical:optical,opticalParent:opticalAxes.contains(parent),includeInverse:!animated),
                viewportVisible:flags & 1 == 0,renderVisible:flags & 4 == 0,kind:kind)
            doc.objectOrder.append(id)
            doc.objects[id] = object
        }
        for b in a.blocks where b.code == "OB" {
            guard let id = objects[b.address] else { continue }
            let r = try a.record(b)
            for (_,item) in try r.list("constraints",expected:"bConstraint",limit:256) {
                if let constraint = try BlendConstraintRules.decode(item,optical:opticalAxes.contains(b.address),
                        targetOptical:{ opticalAxes.contains($0) },objects:objects) {
                    doc.objects[id]?.constraints.append(constraint)
                }
            }
        }
        images.resolveMaps(in:&doc)
        try BlendUDIM.restore(in:&doc)
        if !linked.isEmpty {
            var used = Set<MaterialID>()
            for object in doc.objects.values {
                guard let mesh = object.kind.meshData else { continue }
                for case let id? in mesh.materialSlots where doc.materials[id] == nil { used.insert(id) }
            }
            // An OBJECT override can hide a DATA binding on every user. It
            // becomes visible again when someone switches a slot back to DATA.
            for entry in slotLinks.values {
                for case let id? in entry.defaults where doc.materials[id] == nil { used.insert(id) }
            }
            linked = linked.filter { used.contains($0.value) }
        }
        let hosts = try importRigsAndLibraries(objects:&objects,document:&doc,libraryRoot:libraryRoot,linkedMaterials:linked)
        try BlendLimits.check(linked.values.allSatisfy { doc.materials[$0] != nil },
                              "An assigned material is missing from its Blender library.")
        for id in doc.objectOrder {
            var visited = Set<ObjectID>(), current: ObjectID? = id
            while let next = current {
                try BlendLimits.check(visited.count < 256 && visited.insert(next).inserted,"Cyclic or deep Blender hierarchy.")
                current = doc.objects[next]?.parentID
            }
        }
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        if let scenes { try archive.configureScenes(scenes,objects:objects,offsetOwners:offsetOwners,document:&doc) }
        optics.apply(objects:objects,to:&doc)
        if !actionUsers.isEmpty || !shapeUsers.isEmpty || !opticalUsers.isEmpty {
            guard let scene = scenes?.active else { throw ExchangeError.invalidInput("Missing animation scene.") }
            let rigs = Dictionary(uniqueKeysWithValues:hosts.map { ($0.object,$0.skeletonID) })
            try archive.convertMotion(scene:scene,users:actionUsers,hosts:rigs,shapes:shapeUsers,optics:opticalUsers,document:&doc)
        }
        doc.foldBlenderHelpers(hosts:Set(hosts.map(\.object)))
        for rig in doc.skeletons.values { try rig.validateRig() }
        if !slotLinks.isEmpty {
            let links = slotLinks.values.sorted { $0.mesh < $1.mesh }
            doc.unknownOptionalJSON[BlendSlotLinks.key] = try BlendSlotLinks.encode(links)
        }
        return doc
    }
}

extension BlendRecord {
    private static var basis: simd_double4x4 {
        .init(columns:(SIMD4(1,0,0,0),SIMD4(0,0,-1,0),SIMD4(0,1,0,0),SIMD4(0,0,0,1)))
    }

    private func parentMatrix() throws -> simd_double4x4 {
        let start = try field("parentinv",size:64)
        var matrix = matrix_identity_double4x4
        for i in 0..<16 { matrix[i/4][i%4] = try archive.float(start+4*i) }
        return matrix
    }

    // Keep the offset outside the keyed local transform. Blender composes
    // parent world × inverse at binding × local animation on every frame.
    fileprivate func parentOffsets() throws -> [Transform] {
        let matrix = try parentMatrix()
        if matrix == matrix_identity_double4x4 { return [] }
        try BlendLimits.check(try layout.fields["partype"] == nil || short("partype") & 15 == 0,
                              "Bake animation under bone or vertex parents first.")
        return try Self.splitParentOffset(Self.basis * matrix * Self.basis.transpose)
    }

    static func splitParentOffset(_ matrix:simd_double4x4) throws -> [Transform] {
        if let direct = try? Transform.decompose(matrix:matrix) { return [direct] }
        // Inverting a rotated nonuniform TRS puts scale before rotation.
        // Preserve that order with two empties. Reject arbitrary shear.
        let forward = try Transform.decompose(matrix:matrix.inverse)
        let t = matrix.columns.3
        let scale = try Transform(translation:[t.x,t.y,t.z],scale:SIMD3<Double>.one / forward.scale).normalized()
        return [scale, Transform(rotation:forward.rotation.inverse)]
    }

    // Blender retains inactive rotation channels when the mode changes.
    // Only the selected representation contributes to the object matrix.
    func deltaTransformRefusal() throws -> String? {
        var channels = [String]()
        if try vector("dloc") != .zero { channels.append("location") }
        switch try short("rotmode") {
        case 0:
            let base = try field("dquat",size:16)
            // Blender normalizes the quaternion. Either scalar sign can
            // represent identity, but any nonzero vector part can turn it.
            _ = try archive.float(base)
            let xyz = try SIMD3(archive.float(base+4),archive.float(base+8),archive.float(base+12))
            if xyz != .zero { channels.append("quaternion rotation") }
        case -1:
            if layout.fields["drotAngle"] != nil, try float("drotAngle") != 0 { channels.append("axis-angle rotation") }
        default:
            if try vector("drot") != .zero { channels.append("Euler rotation") }
        }
        if try vector("dscale") != .one { channels.append("scale") }
        guard !channels.isEmpty else { return nil }
        let name = try nested("id").string("name").dropFirst(2)
        return "Object “\(name)” uses delta \(channels.joined(separator:", ")). Bake delta transforms in Blender before conversion."
    }

    func transform(optical: Bool = false, opticalParent: Bool = false, includeInverse: Bool = true) throws -> Transform {
        let loc = try vector("loc"), sizes = try vector("size")
        let rotation: Quatd
        let order = try short("rotmode")
        switch order {
        case 0:
            let base = try field("quat",size:16)
            rotation = try Quatd(x:archive.float(base+4),y:archive.float(base+8),
                                  z:archive.float(base+12),w:archive.float(base))
        case -1, 1...6:
            let values = try rotationValues(order)
            rotation = try Self.angularRotation(order:order, values:values)
        default: throw ExchangeError.unsupportedFeature("Unsupported object rotation mode.")
        }
        if let reason = try deltaTransformRefusal() { throw ExchangeError.invalidInput(reason) }
        let local = try Transform(translation:loc,rotation:rotation,scale:sizes).normalized()
        var matrix = local.matrix
        if includeInverse, try pointer("parent") != 0 { matrix = try parentMatrix() * matrix }
        let basis = Self.basis
        // Convert each side independently. A camera or lamp keeps its local
        // -Z axis. This also preserves children parented to an optical object.
        if !opticalParent { matrix = basis*matrix }
        if !optical { matrix = matrix*basis.transpose }
        return try Transform.decompose(matrix:matrix)
    }

    // Absence means DATA. An explicit zero address means OBJECT with no material.
    func materialOverrides(slotCount:Int) throws -> [Int:UInt64] {
        guard try pointer("matbits") != 0 else { return [:] }
        let count = try int("totcol")
        let flags = try target("matbits")
        try BlendLimits.check(count == slotCount && count >= 0 && count <= flags.length && flags.schema == 0,
                              "Inconsistent object material slot flags.")
        var result = [Int:UInt64]()
        for i in 0..<count {
            guard try archive.value(flags.start+i,UInt8.self) != 0 else { continue }
            let pointers = try target("mat")
            try BlendLimits.check(pointers.schema == 0 && count*8 <= pointers.length)
            result[i] = try archive.value(pointers.start+i*8,UInt64.self)
        }
        return result
    }

    func modifiers(solidify: [Int:ModifierKind]) throws -> [ModifierSpec] {
        var next = try nested("modifiers").pointer("first"), seen = Set<UInt64>()
        var output = [ModifierSpec](), names = Set<String>()
        while next != 0 {
            try BlendLimits.check(seen.count < 256 && seen.insert(next).inserted,"Invalid modifier list.")
            let block = try archive.target(next,scope:scope)
            let item = try archive.record(block)
            let base = item.layout.name == "ModifierData" ? item : try item.nested("modifier")
            try BlendLimits.check(base.layout.name == "ModifierData")
            next = try base.pointer("next")
            let parts: [ModifierKind]
            if let kind = solidify[item.offset] { parts = [kind] }
            else { parts = try item.editableModifiers() }
            try BlendLimits.check(output.count + parts.count <= 256, "Reduce the expanded modifier stack to 256 entries.")
            for kind in parts {
                var name = try base.string("name")
                if parts.count > 1, case .mirror(let axis,_,_,_) = kind {
                    name = axis.rawValue.uppercased() + " · " + name
                }
                output.append(try .init(name:BlendAxes.unique(name,&names),enabled:base.int("mode") & 3 != 0,kind:kind))
            }
        }
        return output
    }

    func editableModifiers() throws -> [ModifierKind] {
        guard ["SubsurfModifierData","MirrorModifierData","ArrayModifierData"].contains(layout.name) else { return [] }
        let mode = try nested("modifier").int("mode") & 3
        func zeroUV(_ fieldName: String) throws -> Bool {
            let p = try field(fieldName,size:8)
            return try archive.float(p) == 0 && archive.float(p+4) == 0
        }
        switch layout.name {
        case "SubsurfModifierData":
            guard try short("subdivType") == 0 else { return [] }
            let viewport = try short("levels"), render = try short("renderLevels")
            try BlendLimits.check((0...6).contains(viewport) && (0...6).contains(render),"Unsafe subdivision count.")
            return try [.subdivide(levels:mode == 1 ? 0 : render,viewportLevels:mode == 2 ? 0 : viewport,
                preserveBoundaries:true,pinBoundaryCorners:short("boundary_smooth") != 0)]
        case "MirrorModifierData":
            let flags = try short("flag"), tolerance = try float("tolerance")
            guard mode == 0 || mode == 3, (0...1).contains(tolerance), flags & ~(8|16|32|64|128) == 0,
                  try pointer("mirror_ob") == 0, try zeroUV("uv_offset"), try zeroUV("uv_offset_copy") else { return [] }
            // Blender visits X, Y, Z in order. Y-up swaps the last two local planes.
            let axes: [(Int, Axis3D)] = [(8, .x), (16, .z), (32, .y)]
            return axes.compactMap { bit, axis in
                guard flags & bit != 0 else { return nil }
                return .mirror(axis:axis,weldCenter:flags & 128 == 0,weldTolerance:tolerance,bisect:false)
            }
        case "ArrayModifierData":
            let count = try int("count")
            guard mode == 0 || mode == 3, (1...1000).contains(count), try int("fit_type") == 0,
                  try (1...3).contains(int("offset_type")), try int("flags") == 0, try zeroUV("uv_offset"),
                  try pointer("start_cap") == 0, try pointer("end_cap") == 0, try pointer("curve_ob") == 0,
                  try pointer("offset_ob") == 0 else { return [] }
            let flags = try int("offset_type")
            func step(_ key: String) throws -> SIMD3<Double> {
                let v = try vector(key)
                return [v.x,v.z,-v.y]
            }
            let offset = flags & 1 != 0 ? try step("offset") : .zero
            let relative = flags & 2 != 0 ? try step("scale") : nil
            guard (0..<3).allSatisfy({ abs(offset[$0]) <= 1e7 && abs(relative?[$0] ?? 0) <= 1e7 }) else { return [] }
            return [.array(count:count,offset:offset,rotationDegrees:.zero,scale:SIMD3(repeating:1),relativeOffset:relative)]
        default: return []
        }
    }

    func meshAttributes() throws -> BlendBlock {
        let storage = try nested("attribute_storage")
        let attributes = try storage.target("dna_attributes")
        try BlendLimits.check(attributes.count == storage.int("dna_attributes_num") &&
                              attributes.count <= 512 && archive.layouts[attributes.schema].name == "Attribute")
        return attributes
    }

    func mesh(materials:[UInt64:MaterialID],cornersLeft:inout Int) throws -> (MeshHandle,[MaterialID?]) {
        let a = archive
        let vertices = try int("totvert"), faces = try int("totpoly"), loops = try int("totloop")
        try BlendLimits.check((3...4_000_000).contains(vertices) && (1...2_000_000).contains(faces) &&
                              loops >= 3*faces && loops <= cornersLeft,"Unsupported or excessive Blender topology.")
        cornersLeft -= loops
        let offsets = try target("poly_offset_indices")
        try BlendLimits.check(offsets.length == (faces+1)*4 && a.value(offsets.start,UInt32.self) == 0)
        var counts = [UInt32](), previous: UInt32 = 0
        for index in 1...faces {
            let current = try a.value(offsets.start+index*4,UInt32.self)
            try BlendLimits.check(current >= previous && current <= loops && (3...4096).contains(current-previous))
            counts.append(current-previous)
            previous = current
        }
        try BlendLimits.check(previous == loops)
        let attributes = try meshAttributes()
        var positions = [SIMD3<Double>](), indices = [UInt32](), slots: [UInt32]?
        var uvs = [(String,[SIMD2<Float>])]()
        let edges = try int("totedge")
        try BlendLimits.check((0...12_000_000).contains(edges),"Unsupported edge count.")
        var flat: [UInt8]?, edgeByCorner: BlendBlock?
        var edgeFlags = [UInt32:[UInt8]]()
        var edgeWeights = [String:[Float]]()
        let bevelMark = UInt32(8) // not a mesh flag
        var pins = [String:[UInt8]]()
        let flags = ["sharp_edge": UInt32(PG_EDGE_SHARP.rawValue), "uv_seam": UInt32(PG_EDGE_SEAM.rawValue),
                     "crease_edge": UInt32(PG_EDGE_CREASE.rawValue), "bevel_weight_edge": bevelMark]
        for index in 0..<attributes.count {
            let item = try a.record(attributes,index)
            let nameBlock = try item.target("name"), label = try a.string(nameBlock.start,nameBlock.length)
            let kind = try item.short("data_type")
            let domain = try a.value(item.field("domain",size:1),UInt8.self)
            let uv = kind == 6 && domain == 3
            let pin = label.hasPrefix(".pn.")
            guard uv || pin || flags[label] != nil ||
                ["position",".corner_vert","material_index","sharp_face",".corner_edge"].contains(label) else { continue }
            let array = try a.record(item.target("data"))
            if pin || label == "sharp_face" || flags[label] != nil {
                let isFace = label == "sharp_face"
                let weighted = label == "crease_edge" || label == "bevel_weight_edge"
                let n = pin ? loops : (isFace ? faces : edges)
                let single = array.layout.name == "AttributeSingle"
                try BlendLimits.check(kind == (weighted ? 5 : 0) && domain == (pin ? 3 : (isFace ? 2 : 1)) &&
                    (single || array.layout.name == "AttributeArray") && (!pin || pins.count < 8),
                    "Unexpected Blender mesh attribute \(label).")
                let data = try array.target("data")
                let count = single ? 1 : n
                // Raw Blender blocks can include padding to a four-byte boundary.
                let bytes = weighted ? 4*count : count
                try BlendLimits.check(data.length >= bytes && data.length <= (bytes+3)/4*4)
                var bits = [UInt8]()
                bits.reserveCapacity(n)
                for i in 0..<count {
                    if weighted {
                        let value = try a.float(data.start+4*i)
                        try BlendLimits.check((0...1).contains(value), "Expected an edge \(label == "crease_edge" ? "crease" : "bevel") weight from 0 to 1.")
                        edgeWeights[label, default: []].append(Float(value))
                        bits.append(value > 0 ? 1 : 0)
                    } else {
                        let value = try a.value(data.start+i,UInt8.self)
                        try BlendLimits.check(value <= 1,"Invalid mesh flag.")
                        bits.append(value)
                    }
                }
                if single { bits = Array(repeating:bits[0],count:n) }
                if let flag = flags[label] {
                    try BlendLimits.check(edgeFlags[flag] == nil,"Duplicate Blender edge attribute.")
                    edgeFlags[flag] = bits
                } else if pin {
                    let name = String(label.dropFirst(4))
                    try BlendLimits.check(pins[name] == nil,"Duplicate Blender pin set.")
                    pins[name] = bits
                } else {
                    try BlendLimits.check(flat == nil,"Duplicate Blender face attribute.")
                    flat = bits
                }
                continue
            }
            if label == "material_index" && array.layout.name == "AttributeSingle" {
                let data = try array.target("data")
                try BlendLimits.check(data.length == 4)
                slots = Array(repeating:try a.value(data.start,UInt32.self), count:faces)
                continue
            }
            try BlendLimits.check(array.layout.name == "AttributeArray","Expected direct Blender attribute storage.")
            let data = try array.target("data")
            try BlendLimits.check(data.schema == 0)
            switch label {
            case "position":
                try BlendLimits.check(kind == 7 && domain == 0 && data.length == vertices * 12 && positions.isEmpty)
                positions.reserveCapacity(vertices)
                for i in 0..<vertices {
                    let p = data.start+i*12
                    positions.append(try SIMD3(a.float(p),a.float(p+8),-a.float(p+4)))
                }
            case ".corner_edge":
                try BlendLimits.check(kind == 3 && domain == 3 && data.length == loops*4 && edgeByCorner == nil)
                edgeByCorner = data
            case ".corner_vert":
                try BlendLimits.check(kind == 3 && domain == 3 && data.length == loops*4 && indices.isEmpty)
                indices.reserveCapacity(loops)
                for i in 0..<loops {
                    let v = try a.value(data.start+i*4,UInt32.self)
                    try BlendLimits.check(v < vertices)
                    indices.append(v)
                }
            case "material_index":
                try BlendLimits.check(kind == 3 && domain == 2 && data.length == faces*4)
                slots = try (0..<faces).map { try a.value(data.start+$0*4,UInt32.self) }
            default:
                try BlendLimits.check(uv && uvs.count < 8 && data.length == loops*8)
                let coords = try (0..<loops).map { index -> SIMD2<Float> in
                    let p = data.start+index*8
                    return try SIMD2(Float(a.float(p)),1-Float(a.float(p+4)))
                }
                uvs.append((label,coords))
            }
        }
        try BlendLimits.check(positions.count == vertices && indices.count == loops)
        let materialCount = try short("totcol")
        try BlendLimits.check(materialCount >= 0,"Invalid mesh material slot count.")
        var assignments = [MaterialID?]()
        if materialCount > 0 {
            let mat = try target("mat")
            try BlendLimits.check(mat.length == materialCount*8)
            for i in 0..<materialCount { assignments.append(materials[try a.value(mat.start+i*8,UInt64.self)]) }
        }
        try BlendLimits.check(slots?.allSatisfy { $0 < max(1,materialCount) } ?? true)
        var mesh = try MeshHandle.buildFromRaw(positions:positions,faceCornerCounts:counts,faceVertexIndices:indices,
            cornerUVs:uvs.first?.1,faceMaterialSlots:slots).get().mesh
        // Blender stores the inverse of the smooth flag. Absent sharp_face
        // means every face is smooth. The raw builder starts with flat faces.
        let smooth = mesh.faces.enumerated().compactMap { i,face in
            (flat?[i] ?? 0) == 0 ? face.id : nil
        }
        if !smooth.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs:smooth,smooth:true).get().mesh
        }
        if edgeFlags.values.contains(where: { $0.contains(1) }) {
            guard let mapping = edgeByCorner else { throw ExchangeError.invalidInput("Missing corner edge mapping.") }
            var ids = [UInt64](repeating:0,count:edges)
            for (i,corner) in mesh.corners.enumerated() {
                let index = Int(try a.value(mapping.start+i*4,UInt32.self))
                try BlendLimits.check(index < edges && (ids[index] == 0 || ids[index] == corner.edgeID),
                                      "Inconsistent corner edge reference.")
                ids[index] = corner.edgeID
            }
            for (flag,bits) in edgeFlags.sorted(by: { $0.key < $1.key }) {
                var marked = Set<UInt64>()
                for i in bits.indices where bits[i] == 1 {
                    try BlendLimits.check(ids[i] != 0 && marked.insert(ids[i]).inserted,
                                          "An edge mark did not resolve uniquely to the polygon cage.")
                }
                if !marked.isEmpty {
                    if flag == UInt32(PG_EDGE_CREASE.rawValue) || flag == bevelMark {
                        let selected = bits.indices.filter { bits[$0] != 0 }, stored = edgeWeights[flag == bevelMark ? "bevel_weight_edge" : "crease_edge"] ?? []
                        let weights = selected.map { stored.count == 1 ? stored[0] : stored[$0] }, edges = selected.map { ids[$0] }
                        mesh = try flag == bevelMark ? mesh.settingBevelWeights(edgeIDs:edges,weights:weights) : mesh.settingCreases(edgeIDs:edges,weights:weights)
                    } else {
                        mesh = try mesh.setEdgeFlags(edgeIDs:marked.sorted(),setFlags:flag).get().mesh
                    }
                }
            }
        }
        if let first = uvs.first, mesh.uvLayers.first?.name != first.0 {
            mesh = try mesh.renamingLayer(0,color:false,name:first.0)
        }
        for (label,values) in uvs.dropFirst() { mesh = try mesh.addingUVLayer(name:label,coordinates:values) }
        let layers = mesh.uvLayers
        func layerID(_ field: String) throws -> UInt32 {
            guard try pointer(field) != 0 else { return layers.first?.id ?? 0 }
            let ref = try target(field)
            let name = try a.string(ref.start,ref.length)
            guard let layer = layers.first(where: { $0.name == name }) else {
                throw ExchangeError.invalidInput("Missing referenced UV map \(name).")
            }
            return layer.id
        }
        for (name,bits) in pins.sorted(by: { $0.key < $1.key }) where bits.contains(1) {
            guard let layer = layers.first(where: { $0.name == name }) else {
                throw ExchangeError.invalidInput("Missing UV map for Blender pins.")
            }
            mesh = try mesh.activatingUVLayer(layer.id)
            let ids = mesh.corners.enumerated().compactMap { bits[$0.offset] == 1 ? $0.element.id : nil }
            mesh = try mesh.uvSetPins(cornerIDs:ids,pinned:true).get().mesh
        }
        if !uvs.isEmpty {
            mesh = try mesh.activatingUVLayer(layerID("active_uv_map_attribute"))
                .settingRenderUVLayer(layerID("default_uv_map_attribute"))
        }
        return (mesh,assignments)
    }
}

/// The two evaluators agree on one rectangle or two sharing a full edge.
/// Restrict both the cage and the Float32 image of the displaced shell.
enum BlendSolidify {
    static let thickness = Double(Float(0.0001))...Double(Float(0.1))

    static let minimumEdge = 0.001
    enum CageIssue { case unsupported, shortEdge }

    static func accepts(_ mesh: MeshHandle, thickness value: Double) -> Bool {
        cageIssue(mesh,thickness:value) == nil
    }

    static func cageIssue(_ mesh: MeshHandle, thickness value: Double) -> CageIssue? {
        defer { withExtendedLifetime(mesh) {} }
        guard thickness.contains(value), (1...2).contains(mesh.faceCount),
              mesh.vertexCount == 2 + 2*mesh.faceCount, mesh.edgeCount == 1 + 3*mesh.faceCount,
              mesh.cornerCount == 4*mesh.faceCount, mesh.uvLayers.count == 1,
              mesh.colorLayers.isEmpty, !mesh.hasFaceSets,
              mesh.edges.allSatisfy({ $0.flags == 0 }),
              mesh.faces.allSatisfy({ $0.cornerCount == 4 && $0.flags == 0 && $0.materialSlot == 0 }),
              mesh.validate().isValid else { return .unsupported }
        var points = [UInt64:SIMD3<Double>]()
        for vertex in mesh.vertices {
            let p = SIMD3(vertex.position.x,vertex.position.y,vertex.position.z)
            guard vertex.mask == 0, abs(p).max() <= 8 else { return .unsupported }
            points[vertex.id] = p
        }
        let normal = mesh.faceNormal(faceID:mesh.faces[0].id)
        guard let axis = (0..<3).first(where:{ abs(normal[$0]) == 1 }),
              let height = points.values.first?[axis], points.values.allSatisfy({ $0[axis] == height }) else { return .unsupported }
        let back = Float(height) - Float(normal[axis])*Float(value)
        guard back != Float(height), abs(Double(back) - (height - normal[axis]*value)) <= 1e-6 else { return .unsupported }
        var coordinates = [UInt64:SIMD2<Float>]()
        var starts = [UInt64:UInt64]()
        for face in mesh.faces {
            guard mesh.faceNormal(faceID:face.id) == normal else { return .unsupported }
            for i in 0..<4 {
                let start = Int(face.cornerStart)
                let corner = mesh.corners[start+i], next = mesh.corners[start+(i+1)%4]
                guard let p = points[corner.vertexID], let q = points[next.vertexID] else { return .unsupported }
                // Adjacent faces must traverse their common edge in opposite directions.
                if let previous = starts[corner.edgeID], previous != next.vertexID { return .unsupported }
                starts[corner.edgeID] = corner.vertexID
                let axes = (0..<3).filter { p[$0] != q[$0] }
                guard axes.count == 1, let along = axes.first else { return .unsupported }
                // The writer rounds each endpoint to Float32. The reader widens both before subtracting.
                let a = p[along], b = q[along]
                guard abs(a-b) >= minimumEdge,
                      abs(Double(Float(a)) - Double(Float(b))) >= minimumEdge else { return .shortEdge }
                let uv = SIMD2(corner.uv.x,corner.uv.y)
                guard corner.flags == 0, (0...1).contains(uv.x), (0...1).contains(uv.y),
                      coordinates[corner.vertexID] == nil || coordinates[corner.vertexID] == uv else { return .unsupported }
                coordinates[corner.vertexID] = uv
            }
        }
        guard coordinates.count == mesh.vertexCount, starts.count == mesh.edgeCount else { return .unsupported }
        return nil
    }
}

extension BlendRecord {
    /// Only a single, local, stationary mesh owner may expose this control.
    /// In Blender DNA "offset" is thickness, "offset_fac" is the side.
    func solidify(_ block: BlendBlock, users: [UInt64:Int]) throws -> ModifierKind? {
        let a = archive, base = try nested("modifier")
        try BlendLimits.check(block.code == "DATA" && block.address != 0 && block.count == 1 && base.int("type") == 33, "Malformed Solidify modifier.")
        let thickness = try float("offset"), flag = try int("flag")
        guard [4,7].contains(try base.int("mode")), !(try base.string("name")).isEmpty,
              try byte("mode") == 0, try byte("nonmanifold_offset_mode") == 2,
              try byte("nonmanifold_boundary_mode") == 0, flag == 0 || flag == 1,
              try float("offset_fac") == -1, try float("merge_tolerance") == Double(Float(0.0001)),
              try short("mat_ofs") == 0, try short("mat_ofs_rim") == 0,
              try ["defgrp_name","shell_defgrp_name","rim_defgrp_name"].allSatisfy({ try string($0).isEmpty }),
              try ["offset_fac_vg","offset_clamp","crease_inner","crease_outer","crease_rim","bevel_convex"]
                .allSatisfy({ try float($0) == 0 }), BlendSolidify.thickness.contains(thickness) else { return nil }

        let owner = try a.record(a.blocks[scope])
        guard owner.layout.name == "Object", try owner.short("type") == 1,
              try owner.nested("modifiers").pointer("first") == block.address,
              try owner.nested("modifiers").pointer("last") == block.address else { return nil }
        try BlendLimits.check(base.pointer("next") == 0 && base.pointer("prev") == 0, "Invalid Solidify links.")
        let ref = try owner.pointer("data")
        guard users[ref] == 1, try owner.pointer("parent") == 0, try owner.pointer("adt") == 0,
              try owner.nested("constraints").pointer("first") == 0,
              try abs(owner.vector("loc")).max() <= 8, try owner.vector("size") == SIMD3(repeating:1),
              try owner.deltaTransformRefusal() == nil else { return nil }
        let data = try a.target(ref,scope:-1)
        guard data.code == "ME", data.count == 1 else { return nil }
        let source = try a.record(data)
        guard source.layout.name == "Mesh", try source.nested("id").pointer("lib") == 0,
              try source.nested("id").pointer("override_library") == 0, try source.pointer("key") == 0,
              try source.nested("vertex_group_names").pointer("first") == 0,
              try (0...1).contains(source.short("totcol")), try (1...2).contains(source.int("totpoly")),
              try (4...6).contains(source.int("totvert")), try (4...7).contains(source.int("totedge")),
              try source.int("totloop") == 4*source.int("totpoly") else { return nil }
        if owner.layout.fields["rigidbody_object"] != nil, try owner.pointer("rigidbody_object") != 0 { return nil }
        if source.layout.fields["adt"] != nil, try source.pointer("adt") != 0 { return nil }
        let attributes = try source.nested("attribute_storage").target("dna_attributes")
        guard attributes.count <= 16 else { return nil }
        var maps = 0, topology = [String:BlendBlock]()
        for i in 0..<attributes.count {
            let item = try a.record(attributes,i), name = try item.target("name")
            let label = try a.string(name.start,name.length)
            if [".edge_verts",".corner_vert",".corner_edge"].contains(label) {
                let edges = label == ".edge_verts"
                let array = try a.record(item.target("data")), payload = try array.target("data")
                let bytes = try edges ? source.int("totedge")*8 : source.int("totloop")*4
                try BlendLimits.check(topology[label] == nil && array.layout.name == "AttributeArray" &&
                    item.short("data_type") == (edges ? 4 : 3) && item.byte("domain") == (edges ? 1 : 3) &&
                    payload.schema == 0 && payload.length == bytes, "Invalid Solidify topology.")
                topology[label] = payload
            } else if try item.short("data_type") == 6 && item.byte("domain") == 3 { maps += 1 }
            else if !["position","sharp_face","material_index",
                      ".select_vert",".select_edge",".select_poly"].contains(label) { return nil }
        }
        guard maps == 1, let edges = topology[".edge_verts"], let loops = topology[".corner_edge"],
              let vertices = topology[".corner_vert"] else { return nil }
        var remaining = 8
        let (mesh,_) = try source.mesh(materials:[:],cornersLeft:&remaining)
        guard try mesh.edgeCount == source.int("totedge"), BlendSolidify.accepts(mesh,thickness:thickness) else { return nil }
        // The native builder reconstructs edges from polygons. Verify the actual
        // Blender edge table too, since it drives rim creation in Blender.
        var used = Set<Int>()
        for i in 0..<mesh.cornerCount {
            let edge = Int(try a.value(loops.start+4*i,UInt32.self))
            try BlendLimits.check(edge < mesh.edgeCount, "Invalid Solidify edge index.")
            used.insert(edge)
            let u = try a.value(edges.start+8*edge,UInt32.self), v = try a.value(edges.start+8*edge+4,UInt32.self)
            let j = i%4 == 3 ? i-3 : i+1
            let x = try a.value(vertices.start+4*i,UInt32.self), y = try a.value(vertices.start+4*j,UInt32.self)
            try BlendLimits.check((x == u && y == v) || (x == v && y == u), "Inconsistent Solidify edge.")
        }
        try BlendLimits.check(used.count == mesh.edgeCount, "Missing Solidify edge.")
        return .solidify(thickness:thickness,offset:-1,createRim:flag == 1)
    }
}
