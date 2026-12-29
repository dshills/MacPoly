import Foundation
import PolyCore

public struct BlendInventory: Codable, Sendable {
    public struct Resource: Codable, Sendable {
        public let id: String
        public let type: String
        public let linked: Bool
        public let overrides: Bool
    }
    public struct Control: Codable, Sendable {
        public let path: String
        public let value: Double
        public let minimum: Double
        public let maximum: Double
    }
    public let format: String
    public let compression: String
    public let sourceSHA256: String
    public let schemaSHA256: String
    public let resources: [Resource]
    public let structures: [String:Int]
    public let controls: [Control]
    public fileprivate(set) var remappedPaths: [BlendPathEdit]?
    public let conversionLosses: [String]
}

public struct BlendChanges: Codable, Sendable {
    public let sourceSHA256: String
    public let values: [String:Double]
    public init(sourceSHA256: String, values: [String:Double]) {
        self.sourceSHA256 = sourceSHA256
        self.values = values
    }
}

/// One validated archive and a whitelist of typed, fixed-size control edits.
/// Inspection never opens a linked file or runs embedded content.
public struct BlendProject {
    private struct Binding {
        enum Kind { case short, int, float, scale, key }
        let kind: Kind
        let offset: Int
        let control: BlendInventory.Control
    }
    public let inventory: BlendInventory
    let archive: BlendArchive
    let source: URL
    // DATA addresses repeat across Blender objects. File offsets do not.
    let solidify: [Int:ModifierKind]
    private let bindings: [String:Binding]
    private let ramps: [BlendRampPositions]

    public init(from url: URL) throws {
        try self.init(source:url,data:ExchangeFiles.read(url,limit:BlendLimits.packed))
    }

    init(source: URL, data: Data) throws {
        self.source = source
        let a = try BlendArchive(data)
        archive = a
        var resources = [BlendInventory.Resource](), tables = [String:Int]()
        var paths = [String:Binding](), losses = Set<String>()
        var linkedObjectCounts = [String:Int]()
        var keyedDeltas = [Int:[Int:String]]()
        var assignedMotion = false
        var owners = [Int:String]()
        var meshUsers = [UInt64:[Int]]()
        var localMaterials = Set<UInt64>(), possibleSkin = Set<Int>()
        var excludedMaterials = [UInt64:String]()
        var totalPathBytes = 0
        var surfaces = [UInt64:BlendSurfaceRecord]()
        var proceduralNodes = [Int:Set<String>]()
        func add(_ path:String, _ offset:Int, _ kind:Binding.Kind = .float, min:Double = -1e7, max:Double = 1e7) throws {
            totalPathBytes += path.utf8.count
            try BlendLimits.check(paths.count < 250_000 && totalPathBytes <= 32 << 20,
                                  "Project exceeds the control inventory budget.")
            let value: Double
            switch kind {
            case .short: value = Double(try a.value(offset,Int16.self))
            case .int: value = Double(try a.value(offset,Int32.self))
            default: value = try a.float(offset)
            }
            let unique = paths[path] == nil ? path : path+"#"+String(paths.count)
            try BlendLimits.check(paths[unique] == nil)
            let control = BlendInventory.Control(path:unique,value:value,minimum:min,maximum:max)
            paths[unique] = Binding(kind:kind,offset:offset,control:control)
        }
        var solidify = [Int:ModifierKind](), users = [UInt64:Int]()
        if let index = a.typeIndex["SolidifyModifierData"], a.blocks.contains(where:{ $0.schema == index }) {
            for object in a.blocks where object.code == "OB" && a.layouts[object.schema].name == "Object" {
                let r = try a.record(object)
                if try r.short("type") == 1 { users[try r.pointer("data"),default:0] += 1 }
            }
        }
        for block in a.blocks where block.schema > 0 && block.count > 0 {
            let record = try a.record(block), type = record.layout.name
            tables[type,default:0] += block.count
            if block.code != "DATA" && (type == "ID" || record.layout.fields["id"]?.type == "ID") {
                let id = type == "ID" ? record : try record.nested("id")
                let name = try id.string("name")
                let linked = try id.pointer("lib") != 0 || type == "ID"
                let overrides = try id.pointer("override_library") != 0
                resources.append(.init(id:name,type:type,linked:linked,overrides:overrides))
                if !linked && !overrides { owners[block.scope] = name }
                // A linked material is usually an ID stub. Its name is in the
                // source file, so identifying the slot needs no library access.
                if (linked || overrides), (type == "ID" || type == "Material"), name.hasPrefix("MA") {
                    excludedMaterials[block.address] = String(name.dropFirst(2))
                }
                if linked || type == "Library" { losses.insert("Links remain external. Slot warnings assume no library access. An authorized root can copy direct armature rest data and static material values.") }
                if linked, !overrides, name.hasPrefix("OB"), type == "ID" || type == "Object" {
                    // An OB stub does not reveal whether the source is a mesh,
                    // an armature or another object. Never infer its contents.
                    linkedObjectCounts[id.linkedLabel(name),default:0] += 1
                }
                if overrides { losses.insert("Library overrides are excluded from conversion.") }
                switch type {
                case "bAction": losses.insert("Object transform actions share one timeline. Animated parent offsets become editable empties. Euler, fixed-axis angle and quaternion curves become sampled shortest-arc keys. A single full-strength Hold strip per object and seamless repeats including partial cycles become timed keys. One actor with Nothing strips keeps its compatible NLA layers. Bake unsupported strips, actions and drivers before conversion. Unassigned actions stay in Blender.")
                case "bArmature": losses.insert("Rig conversion retains joints, poses, collections and up to four weights per vertex. Custom bone shapes, bendy bones and motion of the armature object itself stay in the Blender copy.")
                case "bNodeTree": losses.insert("Reusable node groups convert only as direct scalar values on Principled inputs.")
                case "Text": losses.insert("Local text is imported as inert content only. External paths, linked text and module flags are omitted.")
                case "Material":
                    guard !linked && !overrides else { break }
                    if block.code == "MA" { localMaterials.insert(block.address) }
                    if let surface = try? BlendSurfaceRecord(record) {
                        surfaces[block.address] = surface
                        losses.formUnion(surface.losses)
                    } else { losses.insert("Material \(name.dropFirst(2)): its node tree could not be read.") }
                case "Camera":
                    losses.insert("Perspective lens keys and static cameras use the active scene's framing. Shared lenses become separate curves. Shift, depth of field and other camera data animation stay in Blender. Linked cameras stay empty.")
                case "Light","Lamp":
                    losses.insert("Lamp power and its keys transfer numerically with fixed exposure. Shared lights become independent. Shader nodes, falloff and other light animation stay in Blender. Linked lamps stay empty.")
                case "Collection": losses.insert("Collection membership is flattened.")
                default: break
                }
            }
            guard let owner = owners[block.scope] else { continue }
            switch type {
            case "Scene":
                let render = try record.nested("r")
                try add(owner+"/frameEnd",render.field("efra",size:4),.int,
                        min:Double(try render.int("sfra")),max:1_048_574)
            case "Object", "bPoseChannel":
                let prefix = type == "Object" ? owner : try owner+"/pose/"+record.string("name")
                for (index,axis) in ["X","Y","Z"].enumerated() {
                    try add(prefix+"/location."+axis,record.field("loc",size:12)+4*index)
                    try add(prefix+"/scale."+axis,record.field("size",size:12)+4*index,.scale)
                }
                if type == "Object" {
                    if block.code == "OB", let reason = try record.deltaTransformRefusal() {
                        losses.insert(reason)
                    }
                    if block.code == "OB", record.layout.fields["parent"] != nil,
                       let reason = try a.linkedParentRefusal(owner:String(owner.dropFirst(2)),parent:record.pointer("parent")) {
                        losses.insert(reason)
                    } else if record.layout.fields["partype"] != nil, try record.short("partype") & 15 != 0 {
                        losses.insert("Object \(owner.dropFirst(2)): its bone or vertex parent converts as a plain object parent.")
                    }
                    if block.code == "OB", record.layout.fields["transflag"] != nil,
                       record.layout.fields["dup_group"] != nil,
                       let loss = try a.linkedCollectionLoss(owner:String(owner.dropFirst(2)),
                            flags:record.short("transflag"), collection:record.pointer("dup_group")) {
                        losses.insert(loss)
                    }
                    if block.code == "OB", try record.short("type") == 1 {
                        meshUsers[try record.pointer("data"),default:[]].append(block.scope)
                    }
                    if ![0,1,10,11,25].contains(try record.short("type")) {
                        losses.insert("Unsupported object kinds become empty transforms.")
                    }
                }
                let bone = type == "bPoseChannel" ? try record.string("name") : nil
                for (_,item) in try record.list("constraints",expected:"bConstraint",limit:256) {
                    let title = String(owner.dropFirst(2))
                    if let loss = try BlendInventoryLosses.constraint(item,owner:title,bone:bone) { losses.insert(loss) } else if bone == nil,
                       try !BlendConstraintRules.isReadable(item,optical:[10,11].contains(record.short("type"))) {
                        losses.insert("Object \(title): constraint \(try item.string("name")) uses settings that stay in the Blender copy.")
                    }
                }
            case "KeyBlock":
                if let loss = try BlendInventoryLosses.shapeKey(record) { losses.insert(loss) }
            case "Key":
                if try record.byte("type") != 1 { losses.insert("Absolute shape keys stay in the Blender copy.") }
            case "SolidifyModifierData":
                if let kind = try record.solidify(block,users:users) {
                    solidify[record.offset] = kind
                    let name = try record.nested("modifier").string("name")
                    try add(owner+"/modifier/"+name+"/thickness",record.field("offset",size:4),
                            min:BlendSolidify.thickness.lowerBound,max:BlendSolidify.thickness.upperBound)
                } else {
                    losses.insert("SolidifyModifierData on \(owner.dropFirst(2)) stays in the Blender copy. Only a simple stationary rectangular sheet with default offset is editable.")
                }
            case "MirrorModifierData", "ArrayModifierData":
                if try record.editableModifiers().isEmpty {
                    losses.insert("\(type) with unsupported settings stays in the Blender copy.")
                } else if type == "MirrorModifierData" {
                    losses.insert("Multi-axis Mirror becomes one modifier per plane. Merge behavior and vertex ordering can differ.")
                }
            case "SubsurfModifierData":
                let name = try record.nested("modifier").string("name")
                try add(owner+"/modifier/"+name+"/levels",record.field("levels",size:2),.short,min:0,max:6)
                try add(owner+"/modifier/"+name+"/renderLevels",record.field("renderLevels",size:2),.short,min:0,max:6)
                if try record.short("subdivType") != 0 { losses.insert("Simple subdivision stays in the Blender copy.") }
            case "bNode":
                let node = try record.string("idname")
                if a.blocks[block.scope].code == "MA",
                   ["ShaderNodeTexNoise","ShaderNodeValToRGB","ShaderNodeMix"].contains(node) {
                    proceduralNodes[block.scope,default:[]].insert(node)
                }
                if node == "ShaderNodeValue" {
                    let list = try record.nested("outputs")
                    let socket = try a.record(list.target("first"))
                    try BlendLimits.check(socket.layout.name == "bNodeSocket")
                    let value = try a.record(socket.target("default_value"))
                    try BlendLimits.check(value.layout.name == "bNodeSocketValueFloat")
                    try add(owner+"/node/"+record.string("name")+"/value",value.field("value",size:4))
                }
            case "AnimData" where !assignedMotion && ["OB","KE","CA","LA"].contains(String(owner.prefix(2))):
                assignedMotion = try record.pointer("action") != 0 || record.nested("nla_tracks").pointer("first") != 0
            case "FCurve" where owner.hasPrefix("AC"):
                guard try record.pointer("bezt") != 0 else { break }
                let keys = try record.target("bezt"), label = try record.target("rna_path")
                try BlendLimits.check(keys.count == record.int("totvert") && a.layouts[keys.schema].name == "BezTriple")
                let channel = try a.string(label.start,label.length)
                if BlendRecord.deltaChannels[channel] != nil {
                    keyedDeltas[block.scope,default:[:]][record.offset] = channel
                }
                let axis = try record.int("array_index")
                if let (bone,property) = BlendAxes.element(channel,"pose.bones") {
                    let plain = ["location","rotation_quaternion","rotation_euler","rotation_axis_angle"].contains(property)
                    if !plain, try property != "scale" || !record.isLevel(keys) {
                        losses.insert("Bone \(bone): animated \(property) stays in the Blender copy.")
                    }
                }
                // The control list is for small edits. Dense clips skip it.
                if paths.count+keys.count > 200_000 || totalPathBytes > 24 << 20 {
                    losses.insert("Dense animation curves are not listed as editable controls.")
                    break
                }
                for index in 0..<keys.count {
                    let key = try a.record(keys,index)
                    let vec = try key.field("vec",size:36)
                    let frame = try a.float(vec+12)
                    try add("\(owner)/\(channel)[\(axis)]@\(frame)",vec+16,.key)
                }
            default:
                if type == "ArmatureModifierData" {
                    if try record.mayImportSkin() { possibleSkin.insert(block.scope) }
                    losses.insert("Only basic armature bindings with deform weights convert. Masks and envelope deformation stay in the Blender copy.")
                } else if type.hasSuffix("ModifierData") { losses.insert("\(type) stays in the Blender copy.") }
            }
        }
        // The material blocks and enabled rig modifiers may follow their users.
        for (ref,users) in meshUsers {
            guard let block = try? a.target(ref,scope:-1) else { continue }
            if block.code == "ID" {
                let stub = try a.record(block)
                for scope in users {
                    if let owner = owners[scope], let reason = try stub.linkedMeshRefusal(owner:String(owner.dropFirst(2))) {
                        losses.insert(reason)
                    }
                }
                continue
            }
            guard block.code == "ME" else { continue }
            let mesh = try a.record(block)
            guard mesh.layout.name == "Mesh" else { continue }
            let name = String(try mesh.nested("id").string("name").dropFirst(2))
            do {
                if try mesh.hasCustomSplitNormals() {
                    losses.insert("Mesh \(name) has custom split normals. Conversion recalculates normals from the mesh. Keep the Blender source for the original shading.")
                }
            } catch {
                losses.insert("Mesh \(name) has unreadable attributes. " + ExchangeError.plainText(error))
            }
            do {
                try mesh.inventoryMaterialLinks(users:users,materials:localMaterials,excluded:excludedMaterials,
                                                possibleSkin:possibleSkin,losses:&losses)
            } catch {
                // Keep the source inspectable. Conversion checks the arrays again.
                losses.insert("Mesh \(name) has unreadable material links. "
                              + ExchangeError.plainText(error))
            }
        }
        var ramps = [BlendRampPositions]()
        let candidates = proceduralNodes.filter { $0.value.count == 3 }.keys
        if !candidates.isEmpty && a.layoutDigest == BlendArchive.approvedLayout {
            let pairs = Result { try a.sharedMaterialPairs() }
            let names = Dictionary(grouping:resources,by:\.id)
            for scope in candidates.sorted() {
                guard let owner = owners[scope] else { continue }
                let block = a.blocks[scope]
                let loss = "Material \(owner.dropFirst(2)): Noise, Color Ramp and Mix stay in Blender."
                let plan: BlendSharedSurface
                do {
                    try BlendLimits.check(names[owner]?.count == 1 && block.count == 1 && owner.hasPrefix("MA"),
                                          "Ambiguous material identifier.")
                    try BlendLimits.check(try pairs.get().contains(block.address),
                                          "Expected two local mesh users with one shared data slot and UVMap.")
                    plan = try BlendSharedSurface(a.record(block),owner:owner,address:block.address)
                    try BlendLimits.check(plan.fields.allSatisfy { paths[$0.path] == nil },"Ambiguous control path.")
                } catch {
                    losses.insert(loss+" No procedural source-copy controls. "+ExchangeError.plainText(error))
                    continue
                }
                for field in plan.fields { try add(field.path,field.offset,min:0,max:field.maximum) }
                ramps.append(plan.positions)
                losses.insert(loss+" Shared controls edit both users in a source copy only.")
            }
        }
        // Canonically equivalent names and missing library descriptors can
        // produce identical labels for distinct records. Count before deduplication.
        for (label,count) in linkedObjectCounts {
            if count == 1 {
                losses.insert("Linked object \(label) stays in Blender, including any geometry and custom normals. If it is an armature, library access can copy its rest data.")
            } else {
                losses.insert("\(count) linked object records share the label \(label.precomposedStringWithCanonicalMapping). These objects stay in Blender, including any geometry and custom normals. For armatures, library access can copy rest data.")
            }
        }
        self.ramps = ramps
        losses.formUnion(try a.uvMapLosses(surfaces))
        losses.formUnion(try a.boneLosses())
        losses.formUnion(a.keyedDeltaLosses(keyedDeltas,owners:owners))
        if assignedMotion, let stretch = try? a.timeStretch() { losses.insert(stretch.warning) }
        if tables["Scene",default:0] > 1 { losses.insert("Scenes share native collections. Scene-specific frame ranges and view layer restrictions stay in the Blender copy.") }
        self.solidify = solidify
        self.bindings = paths
        inventory = .init(format:"Blender 5.3 64-bit LE 01",compression:a.compression,sourceSHA256:a.digest,
                          schemaSHA256:a.layoutDigest,resources:resources,structures:tables,
                          controls:paths.values.map(\.control).sorted { $0.path < $1.path },
                          conversionLosses:losses.sorted())
    }

    /// Keep the sibling rule unless the user explicitly authorizes a project
    /// directory for both files and all remapped targets. Never replace a file.
    @discardableResult
    public func writeCopy(_ changes: BlendChanges, to url: URL, relativeRemapRoot: URL? = nil) throws -> BlendInventory {
        try BlendLimits.check(changes.sourceSHA256 == archive.digest && (!changes.values.isEmpty || relativeRemapRoot != nil),
                              "Supply edits against this exact source SHA-256.")
        try BlendLimits.check(url.pathExtension.lowercased() == "blend" && url.isFileURL, "Choose a local .blend file.")
        try BlendLimits.check(archive.data.count <= BlendLimits.packed, "Uncompressed copy exceeds the reread budget.")
        let remap: BlendRelativeRemap?
        if let root = relativeRemapRoot {
            remap = try BlendRelativeRemap(archive:archive,source:source,destination:url,authorizedRoot:root)
        } else {
            try BlendLimits.check(source.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path ==
                url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path,
                "Choose a new sibling .blend file or explicitly authorize relative path remapping.")
            remap = nil
        }
        for ramp in ramps { try ramp.validate(changes.values) }
        var updated = archive.data
        var touched = Set<Int>()
        func write<T:FixedWidthInteger>(_ value:T, at offset:Int) throws {
            let end = offset+MemoryLayout<T>.size
            try BlendLimits.check(offset >= 0 && end <= updated.count)
            for byte in offset..<end { try BlendLimits.check(touched.insert(byte).inserted,"Overlapping control edits.") }
            withUnsafeBytes(of:value.littleEndian) { updated.replaceSubrange(offset..<end,with:$0) }
        }
        for (path,value) in changes.values {
            guard let edit = bindings[path], value.isFinite && value >= edit.control.minimum && value <= edit.control.maximum else {
                throw ExchangeError.invalidInput("Unknown or out-of-range Blender control \(path).")
            }
            switch edit.kind {
            case .short:
                guard let n = Int16(exactly:value) else { throw ExchangeError.invalidInput("Expected an integer level.") }
                try write(n,at:edit.offset)
            case .int:
                guard let n = Int32(exactly:value) else { throw ExchangeError.invalidInput("Expected an integer frame.") }
                try write(n,at:edit.offset)
            case .key,.float,.scale:
                try BlendLimits.check(edit.kind != .scale || abs(value) >= 1e-6,"Degenerate object scale.")
                try write(Float(value).bitPattern,at:edit.offset)
                if edit.kind == .key {
                    for offset in [edit.offset-12,edit.offset+12] {
                        let handle = Float(try archive.float(offset) + value - edit.control.value)
                        try BlendLimits.check(handle.isFinite)
                        try write(handle.bitPattern,at:offset)
                    }
                }
            }
        }
        try remap?.apply(to:&updated,excluding:touched)
        let copy = try BlendProject(source:url,data:updated)
        try BlendLimits.check(copy.archive.blocks.count == archive.blocks.count && copy.bindings.count == bindings.count &&
                              copy.inventory.resources.map(\.id) == inventory.resources.map(\.id))
        for (path,binding) in bindings {
            let expected = changes.values[path].map { Double(Float($0)) } ?? binding.control.value
            try BlendLimits.check(copy.bindings[path]?.control.value == expected,"Blender copy verification failed for \(path).")
        }
        try BlendLimits.check(BlendLimits.hash(ExchangeFiles.read(source,limit:BlendLimits.packed)) == archive.digest,
                              "The source changed since inspection. Reopen before editing.")
        try remap?.verify(copy.archive)
        try ExchangeFiles(url).publish(updated,overwrite:false)
        var result = copy.inventory
        result.remappedPaths = remap?.edits.map(\.path)
        return result
    }
}

extension BlendArchive {
    // A library grant can supply armature rest data but never creates the
    // linked object needed by the local child's transform hierarchy.
    func linkedParentRefusal(owner:String, parent:UInt64) throws -> String? {
        guard parent != 0, let block = try? target(parent,scope:-1) else { return nil }
        let id: BlendRecord
        switch block.code {
        case "ID": id = try record(block)
        case "OB":
            id = try record(block).nested("id")
            guard try id.pointer("lib") != 0 else { return nil }
        default: return nil
        }
        guard id.layout.name == "ID" else { return nil }
        let name = try id.string("name")
        guard name.hasPrefix("OB") else { return nil }
        return "Object “\(owner)” has linked parent \(id.linkedLabel(name)). Conversion cannot import linked parents, even with library access. Make the parent local in Blender first."
    }

    // Blender 5.3 instance_type COLLECTION sets bit 8 of Object.transflag.
    // The saved object may retain dup_group even when instancing is off.
    func linkedCollectionLoss(owner:String, flags:Int, collection:UInt64) throws -> String? {
        guard flags & 256 != 0, collection != 0,
              let block = try? target(collection,scope:-1), block.code == "ID" else { return nil }
        let stub = try record(block)
        guard stub.layout.name == "ID" else { return nil }
        let name = try stub.string("name")
        guard name.hasPrefix("GR") else { return nil }
        return "Object “\(owner)” uses linked collection \(stub.linkedLabel(name)). Instanced geometry and any custom normals stay in Blender."
    }
}

extension BlendRecord {
    // Use the library ID stored in this archive, never the external path or
    // file. A missing library descriptor should not prevent source review.
    fileprivate func linkedLabel(_ id:String) -> String {
        let label = "“\(id.dropFirst(2))”"
        guard let block = try? archive.target(pointer("lib"),scope:-1), block.code == "LI",
              let name = try? archive.record(block).nested("id").string("name"),
              name.hasPrefix("LI"), name.count > 2 else { return label }
        return label + " from “\(name.dropFirst(2))”"
    }

    func linkedMeshRefusal(owner:String) throws -> String? {
        guard layout.name == "ID" else { return nil }
        let name = try string("name")
        guard name.hasPrefix("ME") else { return nil }
        return "Object “\(owner)” uses linked mesh \(linkedLabel(name)). Conversion cannot import linked meshes, even with library access. Make the mesh local in Blender first."
    }
}

private extension BlendRecord {
    /// True when every key of an F-curve has the same value.
    func isLevel(_ keys: BlendBlock) throws -> Bool {
        var first: Double?
        for i in 0..<keys.count {
            let key = try archive.record(keys,i), vec = try key.field("vec",size:36)
            let value = try archive.float(vec+16), level = first ?? value
            // Eased keys of one height still move when a handle leaves it.
            let handles = try key.byte("ipo") == 2 ? [archive.float(vec+4),archive.float(vec+28)] : []
            if ([value]+handles).contains(where: { abs($0-level) > 1e-6 }) { return false }
            first = level
        }
        return true
    }
}

private extension BlendRecord {
    // Match the rig importer’s modifier gates without opening an external library or
    // evaluating the weights a second time during inspection.
    func mayImportSkin() throws -> Bool {
        guard try short("deformflag") & 1 != 0, try nested("modifier").int("mode") & 3 != 0,
              let target = try? archive.target(pointer("object"),scope:-1) else { return false }
        if target.code == "ID" { return true }
        guard target.code == "OB", let host = try? archive.record(target),
              try host.short("type") == 25 else { return false }
        let id = try host.nested("id")
        return try id.pointer("lib") == 0 && id.pointer("override_library") == 0
    }

    // Blender 5.3 stores custom split normals as INT16_2D on the corner
    // domain. A UV map can have the same name. Inspect only the descriptor.
    func hasCustomSplitNormals() throws -> Bool {
        let attributes = try meshAttributes()
        for index in 0..<attributes.count {
            let item = try archive.record(attributes,index)
            guard try item.short("data_type") == 2, try item.byte("domain") == 3 else { continue }
            let name = try item.target("name")
            if try archive.string(name.start,name.length) == "custom_normal" { return true }
        }
        return false
    }

    // Splitting a mesh changes which users share subsequent DATA edits,
    // even when every material and OBJECT link survives.
    func inventoryMaterialLinks(users:[Int], materials:Set<UInt64>, excluded:[UInt64:String],
                                possibleSkin:Set<Int>, losses:inout Set<String>) throws {
        let count = try short("totcol")
        try BlendLimits.check(count >= 0,"Invalid mesh material slot count.")
        let name = String(try nested("id").string("name").dropFirst(2))
        guard count <= BlendSavePlan.maximumMaterialSlots else {
            losses.insert("Mesh \(name) exceeds the Blender export limit of \(BlendSavePlan.maximumMaterialSlots) material slots.")
            return
        }
        var slots = [UInt64]()
        if count > 0 {
            let array = try target("mat")
            try BlendLimits.check(array.length == count*8)
            slots = try (0..<count).map { try archive.value(array.start+$0*8,UInt64.self) }
        }
        // Only relative non-basis keys become editable shapes. An active rig
        // can split this mesh if weights match bones, including linked bones
        // that inspection cannot resolve without opening another file.
        var split = false, maySplit = false
        if users.count > 1 && count > 0 {
            if let key = try shapeKeyBlock(), try key.byte("type") == 1 {
                let basis = try key.pointer("refkey")
                split = try key.list("block",expected:"KeyBlock").contains { $0.0 != basis }
            }
            if !split, users.contains(where:possibleSkin.contains), layout.fields["vdata"] != nil,
               try nested("vdata").int("totlayer") > 0, try nested("vertex_group_names").pointer("first") != 0 {
                maySplit = true
            }
        }
        if split {
            losses.insert("Mesh \(name) has shape keys. Blender export gives each user a separate mesh copy.")
        } else if maySplit {
            losses.insert("Mesh \(name) may need separate mesh copies on Blender export depending on imported skin weights.")
        }
        // Report a missing default once per mesh only if no DATA user
        // already exposes that slot in its assignment warning.
        var hidden = slots.indices.filter { slots[$0] != 0 && !materials.contains(slots[$0]) }
        func binding(_ index:Int, _ link:String, _ address:UInt64) -> String {
            let label = excluded[address].map { "“\($0)”" } ?? "unknown material"
            return "slot \(index+1) (\(link)) \(label)"
        }
        for scope in users {
            let object = try archive.record(archive.blocks[scope])
            let owner = String(try object.nested("id").string("name").dropFirst(2))
            let overrides: [Int:UInt64]
            do { overrides = try object.materialOverrides(slotCount:count) }
            catch {
                losses.insert("Object \(owner) has unreadable material links. "+ExchangeError.plainText(error))
                return
            }
            hidden.removeAll { overrides[$0] == nil }
            var effective = slots
            for (index,value) in overrides { effective[index] = value }
            // Without library access only local materials transfer. All other
            // references collapse to the same assignment as an empty slot.
            var missing = [String](), omitted = 0
            for index in effective.indices where effective[index] != 0 && !materials.contains(effective[index]) {
                if missing.count < 8 {
                    let link = overrides[index] == nil ? "DATA" : "OBJECT"
                    missing.append(binding(index,link,effective[index]))
                } else { omitted += 1 }
            }
            if !missing.isEmpty {
                let more = omitted > 0 ? " and \(omitted) more" : ""
                losses.insert("Object \(owner), mesh \(name) — unavailable materials become empty slots. Affected assignments include "
                    + missing.joined(separator:", ") + more + ".")
            }
        }
        if !hidden.isEmpty {
            let missing = hidden.prefix(8).map { binding($0,"DATA",slots[$0]) }
            let more = hidden.count > missing.count ? " and \(hidden.count-missing.count) more" : ""
            losses.insert("Mesh \(name) — unavailable defaults hidden by object overrides become empty. Affected slots include "
                + missing.joined(separator:", ") + more + ".")
        }
    }
}
