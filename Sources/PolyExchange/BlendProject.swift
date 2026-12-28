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
        var owners = [Int:String]()
        var firstOverrides = [UInt64:[Int:UInt64]]()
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
                if linked || type == "Library" { losses.insert("Links remain external. An authorized root can copy direct armature rest data.") }
                if overrides { losses.insert("Library overrides are excluded from conversion.") }
                switch type {
                case "bAction": losses.insert("Object transform actions share one timeline. Animated parent offsets become editable empties. Euler, fixed-axis angle and quaternion curves become sampled shortest-arc keys. A single full-strength Hold strip per object and seamless repeats including partial cycles become timed keys. One actor with Nothing strips keeps its compatible NLA layers. Bake unsupported strips, actions and drivers before conversion. Unassigned actions stay in Blender.")
                case "bArmature": losses.insert("Rig conversion retains joints, poses, collections and up to four weights per vertex. Custom bone shapes, bendy bones and motion of the armature object itself stay in the Blender copy.")
                case "bNodeTree": losses.insert("Reusable node groups convert only as direct scalar values on Principled inputs.")
                case "Text": losses.insert("Local text is imported as inert content only. External paths, linked text and module flags are omitted.")
                case "Material":
                    guard !linked && !overrides else { break }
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
                    if record.layout.fields["partype"] != nil, try record.short("partype") & 15 != 0 {
                        losses.insert("Object \(owner.dropFirst(2)): its bone or vertex parent converts as a plain object parent.")
                    }
                    if block.code == "OB", try record.short("type") == 1 {
                        // Keep the original available for inspection and source-copy
                        // edits. Conversion still validates every slot after approval.
                        do {
                            try record.inventoryMaterialLinks(owner:String(owner.dropFirst(2)),
                                                              first:&firstOverrides,losses:&losses)
                        } catch {
                            losses.insert("Object \(owner.dropFirst(2)) has unreadable material links. "+ExchangeError.plainText(error))
                        }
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
            case "FCurve" where owner.hasPrefix("AC"):
                guard try record.pointer("bezt") != 0 else { break }
                let keys = try record.target("bezt"), label = try record.target("rna_path")
                try BlendLimits.check(keys.count == record.int("totvert") && a.layouts[keys.schema].name == "BezTriple")
                let channel = try a.string(label.start,label.length)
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
                    losses.insert("Only basic armature bindings with deform weights convert. Masks and envelope deformation stay in the Blender copy.")
                } else if type.hasSuffix("ModifierData") { losses.insert("\(type) stays in the Blender copy.") }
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
        self.ramps = ramps
        losses.formUnion(try a.uvMapLosses(surfaces))
        losses.formUnion(try a.boneLosses())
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
    // Conversion and BlendSavePlan both visit local objects in file order.
    // Saving makes the first user's effective bindings the mesh defaults.
    func inventoryMaterialLinks(owner:String, first:inout [UInt64:[Int:UInt64]], losses:inout Set<String>) throws {
        let ref = try pointer("data")
        guard let block = try? archive.target(ref,scope:-1), block.code == "ME" else { return }
        let mesh = try archive.record(block)
        guard mesh.layout.name == "Mesh" else { return }
        let count = try mesh.short("totcol")
        guard count <= BlendSavePlan.maximumMaterialSlots else {
            losses.insert("Object \(owner) exceeds the Blender export limit of \(BlendSavePlan.maximumMaterialSlots) material slots.")
            return
        }
        let overrides = try materialOverrides(slotCount:count)
        if first[ref] == nil { first[ref] = overrides }
        guard let defaults = first[ref], !defaults.isEmpty || !overrides.isEmpty else { return }
        let slots = try mesh.target("mat")
        try BlendLimits.check(slots.length == count*8)
        // Unchanged DATA links never need inspection. Include the first user's
        // overrides because a later DATA link can become an OBJECT override.
        var toData = [Int](), toObject = [Int]()
        for index in Set(defaults.keys).union(overrides.keys) {
            let material = try archive.value(slots.start+index*8,UInt64.self)
            let saved = defaults[index] ?? material
            if let value = overrides[index] {
                if value == saved { toData.append(index+1) }
            } else if saved != material {
                toObject.append(index+1)
            }
        }
        guard !toData.isEmpty || !toObject.isEmpty else { return }
        let name = try mesh.nested("id").string("name").dropFirst(2)
        for (indices,change) in [(toData,"OBJECT to DATA"),(toObject,"DATA to OBJECT")] where !indices.isEmpty {
            let numbers = indices.sorted().prefix(8).map(String.init).joined(separator:", ")
            let more = indices.count > 8 ? " and \(indices.count-8) more" : ""
            let label = indices.count == 1 ? "slot" : "slots"
            losses.insert("Object \(owner), mesh \(name), material \(label) \(numbers)\(more) — Blender export changes the link from \(change). "
                + "Material assignments survive but mesh edits can affect different objects.")
        }
    }
}
