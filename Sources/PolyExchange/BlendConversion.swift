import Foundation
import PolyCore
import simd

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
        var actionUsers = [UInt64:[ObjectID]]()
        let a = archive
        let scenes = try a.sceneList()
        let optics = try BlendOptics(scene:scenes?.active)
        var opticalAxes = Set<UInt64>()
        doc.textBlocks = try a.localTextBlocks()
        for b in a.blocks where ["OB","MA","SC"].contains(b.code) {
            let r = try a.record(b)
            let id = try r.nested("id")
            guard try id.pointer("lib") == 0 && id.pointer("override_library") == 0 else { continue }
            if b.code == "OB" {
                objects[b.address] = ObjectID()
                if [10,11].contains(try r.short("type")) { opticalAxes.insert(b.address) }
            }
            if b.code == "MA" {
                let color = try SIMD4(r.float("r"),r.float("g"),r.float("b"),r.float("a"))
                var mat = try MaterialResource(name:String(id.string("name").dropFirst(2)),
                    baseColorFactor:simd_clamp(color,.zero,.init(repeating:1)),
                    metallicFactor:min(1,max(0,r.float("metallic"))),
                    roughnessFactor:min(1,max(0,r.float("roughness"))))
                mat.shaderGraph = try r.surface()
                doc.materials[mat.id] = mat
                materials[b.address] = mat.id
            }
        }
        try BlendLimits.check((!objects.isEmpty || !doc.textBlocks.isEmpty) && objects.count <= 100_000,
                              "No editable local objects or texts, or too many objects.")
        var cornersLeft = 12_000_000
        for b in a.blocks where b.code == "OB" {
            guard let id = objects[b.address] else { continue }
            let r = try a.record(b), parent = try r.pointer("parent")
            let label = String(try r.nested("id").string("name").dropFirst(2))
            try BlendLimits.check(parent == 0 || objects[parent] != nil,"Missing or linked parent of \(label).")
            var kind = ObjectKind.empty
            let optical = opticalAxes.contains(b.address)
            if optical {
                kind = try optics.kind(object:r)
            } else if try r.short("type") == 1 {
                let ref = try r.pointer("data")
                if meshes[ref] == nil {
                    let block = try a.target(ref,scope:-1)
                    try BlendLimits.check(block.code == "ME","Missing mesh for \(label).")
                    let source = try a.record(block)
                    let (handle,slots) = try source.mesh(materials:materials,cornersLeft:&cornersLeft)
                    meshes[ref] = (handle.meshID,slots)
                    doc.meshes[handle.meshID] = handle
                    doc.meshNames[handle.meshID] = String(try source.nested("id").string("name").dropFirst(2))
                }
                guard let (meshID,slots) = meshes[ref] else { throw ExchangeError.invalidInput("Missing mesh.") }
                kind = .mesh(try .init(meshID:meshID,materialSlots:slots,modifiers:r.modifiers()))
            }
            let flags = try r.int("restrictflag")
            let object = try SceneObject(id:id,name:label,collectionID:doc.rootCollectionID,
                parentID:objects[parent],childOrder:doc.objectOrder.count,
                transform:r.transform(optical:optical,opticalParent:opticalAxes.contains(parent)),
                viewportVisible:flags & 1 == 0,renderVisible:flags & 4 == 0,kind:kind)
            doc.objectOrder.append(id)
            doc.objects[id] = object
            if try r.pointer("adt") != 0 {
                let animation = try a.record(r.target("adt"))
                if animation.layout.name == "AnimData", try animation.pointer("action") != 0 {
                    actionUsers[try animation.pointer("action"),default:[]].append(id)
                }
            }
        }
        try importRigs(objects:&objects,document:&doc,libraryRoot:libraryRoot)
        for id in doc.objectOrder {
            var visited = Set<ObjectID>(), current: ObjectID? = id
            while let next = current {
                try BlendLimits.check(visited.count < 256 && visited.insert(next).inserted,"Cyclic or deep Blender hierarchy.")
                current = doc.objects[next]?.parentID
            }
        }
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        if let scenes { try archive.configureScenes(scenes,objects:objects,document:&doc) }
        optics.apply(objects:objects,to:&doc)
        if !actionUsers.isEmpty, let scene = scenes?.active {
            try archive.convertMotion(scene:scene,users:actionUsers,document:&doc)
        }
        return doc
    }
}

extension BlendRecord {
    func transform(optical: Bool = false, opticalParent: Bool = false) throws -> Transform {
        let loc = try vector("loc"), sizes = try vector("size")
        let rotation: Quatd
        switch try short("rotmode") {
        case 0:
            let base = try field("quat",size:16)
            rotation = try Quatd(x:archive.float(base+4),y:archive.float(base+8),
                                  z:archive.float(base+12),w:archive.float(base))
        case 1: rotation = try .fromEulerXYZRadians(vector("rot"))
        default: throw ExchangeError.unsupportedFeature("Use XYZ Euler or quaternion object rotation.")
        }
        try BlendLimits.check(try vector("dloc") == .zero && vector("drot") == .zero &&
                              vector("dscale") == SIMD3<Double>(repeating:1),"Delta transforms require an explicit bake.")
        let local = try Transform(translation:loc,rotation:rotation,scale:sizes).normalized()
        var matrix = local.matrix
        if try pointer("parent") != 0 {
            let start = try field("parentinv",size:64)
            var parent = matrix_identity_double4x4
            for i in 0..<16 { parent[i/4][i%4] = try archive.float(start+4*i) }
            matrix = parent * matrix
        }
        // X,Y,Z in Blender become X,Z,-Y in MacPoly.
        let basis = simd_double4x4(columns:(SIMD4(1,0,0,0),SIMD4(0,0,-1,0),SIMD4(0,1,0,0),SIMD4(0,0,0,1)))
        // Convert each side independently. A camera or lamp keeps its local
        // -Z axis. This also preserves children parented to an optical object.
        if !opticalParent { matrix = basis*matrix }
        if !optical { matrix = matrix*basis.transpose }
        return try Transform.decompose(matrix:matrix)
    }

    func modifiers() throws -> [ModifierSpec] {
        var next = try nested("modifiers").pointer("first"), seen = Set<UInt64>()
        var output = [ModifierSpec]()
        while next != 0 {
            try BlendLimits.check(seen.count < 256 && seen.insert(next).inserted,"Invalid modifier list.")
            let block = try archive.target(next,scope:scope)
            let item = try archive.record(block)
            let base = item.layout.name == "ModifierData" ? item : try item.nested("modifier")
            try BlendLimits.check(base.layout.name == "ModifierData")
            next = try base.pointer("next")
            guard item.layout.name == "SubsurfModifierData", try item.short("subdivType") == 0 else { continue }
            let viewport = try item.short("levels"), render = try item.short("renderLevels")
            try BlendLimits.check((0...6).contains(viewport) && (0...6).contains(render),"Unsafe subdivision count.")
            let mode = try base.int("mode")
            let kind = try ModifierKind.subdivide(levels:mode & 2 != 0 ? render : 0,
                viewportLevels:mode & 1 != 0 ? viewport : 0,preserveBoundaries:true,
                pinBoundaryCorners:item.short("boundary_smooth") != 0)
            output.append(try .init(name:base.string("name"),enabled:mode & 3 != 0,kind:kind))
        }
        return output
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
        let storage = try nested("attribute_storage")
        let attributes = try storage.target("dna_attributes")
        try BlendLimits.check(attributes.count == storage.int("dna_attributes_num") &&
                              attributes.count <= 512 && a.layouts[attributes.schema].name == "Attribute")
        var positions = [SIMD3<Double>](), indices = [UInt32](), slots: [UInt32]?
        var uvs = [(String,[SIMD2<Float>])]()
        let edges = try int("totedge")
        try BlendLimits.check((0...12_000_000).contains(edges),"Unsupported edge count.")
        var flat: [UInt8]?, sharp: [UInt8]?, edgeByCorner: BlendBlock?
        for index in 0..<attributes.count {
            let item = try a.record(attributes,index)
            let nameBlock = try item.target("name"), label = try a.string(nameBlock.start,nameBlock.length)
            let kind = try item.short("data_type")
            let domain = try a.value(item.field("domain",size:1),UInt8.self)
            let uv = kind == 6 && domain == 3
            guard uv || ["position",".corner_vert","material_index","sharp_face","sharp_edge",".corner_edge"].contains(label) else { continue }
            let array = try a.record(item.target("data"))
            if label == "sharp_face" || label == "sharp_edge" {
                let isFace = label == "sharp_face"
                let n = isFace ? faces : edges
                let single = array.layout.name == "AttributeSingle"
                try BlendLimits.check(kind == 0 && domain == (isFace ? 2 : 1) &&
                    (single || array.layout.name == "AttributeArray") && (isFace ? flat == nil : sharp == nil),
                    "Unexpected or duplicate shading attribute.")
                let data = try array.target("data")
                let count = single ? 1 : n
                // Raw Blender blocks can include padding to a four-byte boundary.
                try BlendLimits.check(data.length >= count && data.length <= (count+3)/4*4)
                var bits = [UInt8]()
                bits.reserveCapacity(n)
                for i in 0..<count {
                    let value = try a.value(data.start+i,UInt8.self)
                    try BlendLimits.check(value <= 1,"Invalid shading flag.")
                    bits.append(value)
                }
                if single { bits = Array(repeating:bits[0],count:n) }
                if isFace { flat = bits } else { sharp = bits }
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
        if let sharp, sharp.contains(1) {
            guard let mapping = edgeByCorner else { throw ExchangeError.invalidInput("Missing corner edge mapping.") }
            var marked = Set<UInt64>()
            var ids = [UInt64](repeating:0,count:edges)
            for (i,corner) in mesh.corners.enumerated() {
                let index = Int(try a.value(mapping.start+i*4,UInt32.self))
                try BlendLimits.check(index < edges && (ids[index] == 0 || ids[index] == corner.edgeID),
                                      "Inconsistent corner edge reference.")
                ids[index] = corner.edgeID
                if sharp[index] != 0 { marked.insert(corner.edgeID) }
            }
            try BlendLimits.check(marked.count == sharp.filter { $0 == 1 }.count,
                                  "A sharp edge did not resolve to the polygon cage.")
            mesh = try mesh.setEdgeFlags(edgeIDs:marked.sorted(),setFlags:1).get().mesh
        }
        if let first = uvs.first, mesh.uvLayers.first?.name != first.0 {
            mesh = try mesh.renamingLayer(0,color:false,name:first.0)
        }
        for (label,values) in uvs.dropFirst() { mesh = try mesh.addingUVLayer(name:label,coordinates:values) }
        return (mesh,assignments)
    }
}

private extension BlendArchive {
    func convertMotion(scene: BlendRecord, users: [UInt64:[ObjectID]], document: inout DocumentSnapshot) throws {
        let render = try scene.nested("r"), fps = try render.short("frs_sec")
        guard (1...120).contains(fps), try render.float("frs_sec_base") == 1 else { return }
        var animation = PropertyAnimation()
        var grouped = [Int:[BlendBlock]]()
        for block in blocks where layouts[block.schema].name == "FCurve" {
            grouped[block.scope,default:[]].append(block)
        }
        for block in blocks where block.code == "AC" {
            guard let objectIDs = users[block.address], let channels = grouped[block.scope] else { continue }
            let action = try record(block)
            guard try action.int("slot_array_num") == 1, try action.int("layer_array_num") == 1 else { continue }
            let name = String(try action.nested("id").string("name").dropFirst(2))
            let clip = try AnimationClip(name:name, fps:fps, startFrame:render.int("sfra"), endFrame:render.int("efra"))
            var curves = [PropertyCurve](), paths = Set<AnimatedPath>()
            for channel in channels {
                let curve = try record(channel)
                guard try curve.pointer("bezt") != 0 else { continue }
                let address = try curve.target("rna_path")
                let label = try string(address.start,address.length), axis = try curve.int("array_index")
                guard ["location","scale"].contains(label), (0...2).contains(axis) else { continue }
                let names: [AnimatedChannel] = label == "location"
                    ? [.locationX,.locationZ,.locationY] : [.scaleX,.scaleZ,.scaleY]
                let sign = label == "location" && axis == 1 ? -1.0 : 1.0
                let source = try curve.target("bezt")
                guard (1...100_000).contains(source.count) else { continue }
                var keys = [Keyframe](), handles = [ActionHandle]()
                let starts = try (0..<source.count).map { try record(source,$0).field("vec",size:36) }
                let frames = try starts.map { try float($0+12) }
                for i in starts.indices {
                    let offset = starts[i]
                    let code = try value(record(source,i).field("ipo",size:1),UInt8.self)
                    guard code <= 2, abs(frames[i]) <= 1_048_574 else { break }
                    let mode: InterpolationMode = [.step,.linear,.cubicHermite][Int(code)]
                    let v = try float(offset+16)*sign
                    let before = try frames[i]-float(offset), after = try float(offset+24)-frames[i]
                    let left = before > 1e-9 ? try (v-float(offset+4)*sign)*Double(fps)/before : 0
                    let right = after > 1e-9 ? try (float(offset+28)*sign-v)*Double(fps)/after : 0
                    let key = Keyframe(tick:TimeClock.secondsToTicks(frames[i]/Double(fps)), value:.scalar(v),
                                       interpolation:mode,inTangent:[left],outTangent:[right])
                    let incoming = i > 0 ? before/(frames[i]-frames[i-1]) : 0
                    let outgoing = i+1 < starts.count ? after/(frames[i+1]-frames[i]) : 0
                    keys.append(key)
                    handles.append(.init(keyID:key.id,incoming:max(0,min(1,incoming)),outgoing:max(0,min(1,outgoing))))
                }
                guard keys.count == source.count else { continue }
                for id in objectIDs {
                    guard document.objects[id]?.parentID == nil else { continue }
                    let kind = document.objects[id]?.kind
                    let optical = kind?.cameraData != nil || kind?.lightData != nil
                    let channels: [AnimatedChannel] = label == "scale" && optical ? [.scaleX,.scaleY,.scaleZ] : names
                    let target = AnimatedPath(id.rawValue,channels[axis])
                    if !paths.insert(target).inserted { continue }
                    let track = TrackID()
                    curves.append(.init(id:track,clipID:clip.id,target:target,keys:keys,
                                        channel:.init(trackID:track,group:name,handles:handles)))
                    try BlendLimits.check(curves.count+animation.curves.count <= 4096)
                }
            }
            if !curves.isEmpty {
                document.clips[clip.id] = clip
                if document.renderSettings.activeClipID == nil { document.renderSettings.activeClipID = clip.id }
                animation.curves.append(contentsOf:curves)
            }
        }
        if !animation.isEmpty {
            try animation.validate(in:document)
            document.propertyAnimation = animation
        }
    }
}
