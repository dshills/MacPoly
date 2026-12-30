import Foundation
import PolyCore
import simd

extension BlendRecord {
    /// Rest bones, connections and collections. `world` places the armature
    /// object, because MacPoly skeletons live in world space.
    func rig(world placement: simd_double4x4 = matrix_identity_double4x4) throws -> SkeletonResource {
        try BlendLimits.check(layout.name == "bArmature")
        let title = String(try nested("id").string("name").dropFirst(2))
        var rig = SkeletonResource(name:title)
        let basis = placement*BlendAxes.basis
        var seen = Set<UInt64>(), members = [UInt64:JointID](), connected = [JointID]()
        func descend(_ root:BlendRecord, _ listName:String, _ parent:JointID?,
                     _ parentWorld:simd_double4x4, _ depth:Int) throws {
            try BlendLimits.check(depth <= 256)
            for (address,bone) in try root.list(listName,expected:"Bone") {
                try BlendLimits.check(seen.count < 4096 && seen.insert(address).inserted,"Invalid Blender bone hierarchy.")
                let start = try bone.field("arm_mat",size:64)
                var matrix = matrix_identity_double4x4
                for j in 0..<16 { matrix[j/4][j%4] = try archive.float(start+j*4) }
                let world = basis * matrix
                var local = try Transform.decompose(matrix:parentWorld.inverse * world)
                let length = try simd_distance(bone.vector("arm_head"),bone.vector("arm_tail"))
                let reach = rig.joints.last { $0.id == parent }?.boneLength ?? 0
                let joins = try parent != nil && bone.int("flag") & BlendArmature.connectedFlag != 0 &&
                    simd_distance(local.translation,[0,reach,0]) <= 1e-4*max(1,reach)
                // MacPoly pins a connected head exactly to its parent's tail.
                if joins { local.translation = [0,reach,0] }
                let joint = try JointNode(name:bone.string("name"),parentJointID:parent,
                                          restLocalTransform:local,boneLength:length)
                rig.joints.append(joint)
                members[address] = joint.id
                if joins { connected.append(joint.id) }
                try descend(bone,"childbase",joint.id,world,depth+1)
            }
        }
        try descend(self,"bonebase",nil,matrix_identity_double4x4,0)
        try BlendLimits.check(!rig.joints.isEmpty)
        rig.recomputeInverseBindMatrices()
        var groups = [BoneCollection](), shown = Set<JointID>()
        for (_,item) in try list("collections",expected:"BoneCollection") {
            var joints = [JointID](), known = Set<JointID>()
            for (_,entry) in try item.list("bones",expected:"BoneCollectionMember",limit:4096) {
                if let id = try members[entry.pointer("bone")], known.insert(id).inserted { joints.append(id) }
            }
            let name = try item.string("name")
            // Shown itself, and so is everything above it.
            let shows = try archive.value(item.field("flags",size:1),UInt8.self) & 9 == 9
            if shows { shown.formUnion(joints) }
            if !name.isEmpty { groups.append(.init(name:name,joints:joints,isHidden:!shows)) }
        }
        // Blender shows a bone when any of its collections is shown, here one hidden group is enough to hide it.
        // So a group stays hidden only when Blender hid all of its bones.
        for i in groups.indices where groups[i].isHidden { groups[i].isHidden = shown.isDisjoint(with:groups[i].joints) }
        if !groups.isEmpty || !connected.isEmpty {
            var authoring = RigAuthoring(collections:groups)
            authoring.connectedJoints = connected.isEmpty ? nil : connected
            rig.rigAuthoring = authoring
        }
        return rig
    }

    /// The bones that each point of this mesh follows and their shares, strongest first. Nil without any weights.
    /// Without a rig, every vertex group counts as a bone.
    func boneShares(_ rig:SkeletonResource?,points:Int) throws -> [[(UInt16,Float)]]? {
        let source = try nested("vdata")
        guard try source.int("totlayer") > 0 else { return nil }
        let layers = try source.target("layers")
        try BlendLimits.check(layers.count <= 128)
        var vertices: BlendBlock?
        for i in 0..<layers.count {
            let layer = try archive.record(layers,i)
            if try layer.int("type") == 2 { vertices = try layer.target("data") }
        }
        guard let vertices else { return nil }
        try BlendLimits.check(vertices.count == points && archive.layouts[vertices.schema].name == "MDeformVert")
        var byName = [String:UInt16]()
        for (i,joint) in (rig?.joints ?? []).enumerated() { byName[joint.name] = UInt16(i) }
        let ids = try list("vertex_group_names",expected:"bDeformGroup").enumerated().map { (i,group) in
            rig == nil ? UInt16(clamping:i) : try byName[group.1.string("name")]
        }
        return try (0..<vertices.count).map { index in
            let vertex = try archive.record(vertices,index)
            let n = try vertex.int("totweight")
            if n == 0 { return [] }
            let influences = try vertex.target("dw")
            try BlendLimits.check(n == influences.count && (1...256).contains(n) &&
                                  archive.layouts[influences.schema].name == "MDeformWeight")
            var ranked = [(UInt16,Float)]()
            for i in 0..<n {
                let item = try archive.record(influences,i)
                let group = try item.int("def_nr"), amount = Float(try item.float("weight"))
                guard ids.indices.contains(group),let bone = ids[group],amount > 0 else { continue }
                try BlendLimits.check(amount <= 1)
                ranked.append((bone,amount))
            }
            return ranked.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
        }
    }

    func skin(mesh:MeshHandle,rig:SkeletonResource,dual:Bool) throws -> MeshSkinBinding? {
        guard let shares = try boneShares(rig,points:mesh.vertexCount) else { return nil }
        var weights = [UInt64:VertexSkinInfluence]()
        for (index,ranked) in shares.enumerated() where !ranked.isEmpty {
            if ranked.count > 4, let more = VertexSkinInfluence(shares:ranked.map { (bone:$0.0,share:$0.1) },limit:VertexSkinInfluence.most) {
                weights[mesh.vertices[index].id] = more
                continue
            }
            var joints = SIMD4<UInt16>(), values = SIMD4<Float>()
            for (i,influence) in ranked.prefix(4).enumerated() {
                joints[i] = influence.0
                values[i] = influence.1
            }
            let sum = values.sum()
            try BlendLimits.check(sum > 0)
            let vertexID = mesh.vertices[index].id
            weights[vertexID] = VertexSkinInfluence(jointIndices:joints,weights:values/sum)
        }
        guard !weights.isEmpty else { return nil }
        return MeshSkinBinding(skeletonID:rig.id,vertexWeights:weights,useDualQuaternion:dual)
    }
}

extension BlendArchive {
    /// One sentence for each object whose points follow more bones than MacPoly keeps. A mesh that cannot be read
    /// says nothing here, because the conversion refuses it.
    func boneLosses() throws -> Set<String> {
        var losses = Set<String>()
        for block in blocks where layouts[block.schema].name == "ArmatureModifierData" && blocks.indices.contains(block.scope) {
            let modifier = try record(block), owner = blocks[block.scope]
            guard owner.code == "OB", try modifier.short("deformflag") & 1 != 0, try modifier.nested("modifier").int("mode") & 3 != 0,
                  let host = try? target(modifier.pointer("object"),scope:-1) else { continue }
            let object = try record(owner)
            // The bones of a linked rig are in another file.
            let rig = host.code == "OB" ? try? record(target(record(host).pointer("data"),scope:-1)).rig() : nil
            guard rig != nil || host.code == "ID", let mesh = try? record(target(object.pointer("data"),scope:-1)),
                  let shares = try? mesh.boneShares(rig,points:mesh.int("totvert")) else { continue }
            let count = shares.count { $0.count > VertexSkinInfluence.most }
            if count > 0 {
                losses.insert("\(count) vertices of ‘\(try object.nested("id").string("name").dropFirst(2))’ \(rig == nil ? "may " : "")follow more than eight bones. The eight strongest are kept.")
            }
        }
        return losses
    }
}

struct BlendRigHost {
    let skeletonID: SkeletonID
    let object: ObjectID
    let record: BlendRecord
}

extension DocumentSnapshot {
    /// Placement without animation or constraints.
    func staticWorld(_ id: ObjectID?) -> simd_double4x4 {
        var matrix = matrix_identity_double4x4, next = id, depth = 0
        while let key = next, let object = objects[key], depth < 256 {
            matrix = object.transform.matrix*matrix
            next = object.parentID
            depth += 1
        }
        return matrix
    }

    mutating func removeImported(_ ids: Set<ObjectID>) {
        guard !ids.isEmpty else { return }
        objectOrder.removeAll { ids.contains($0) }
        for id in ids {
            if let owner = objects[id]?.collectionID { collections[owner]?.objectIDs.removeAll { ids.contains($0) } }
            objects[id] = nil
        }
    }

    /// Armature objects and bone targets that add nothing in MacPoly.
    mutating func foldBlenderHelpers(hosts: Set<ObjectID>) {
        var used = Set(objects.values.compactMap(\.parentID))
        for object in objects.values {
            for item in object.constraints { if let id = item.kind.targetObjectID { used.insert(id) } }
        }
        for rig in skeletons.values { used.formUnion(rig.ikConstraints.flatMap(\.objectIDs)) }
        for clip in clips.values { used.formUnion(clip.tracks.map(\.target.objectID)) }
        used.formUnion(propertyAnimation?.curves.map { ObjectID(rawValue:$0.target.owner) } ?? [])
        removeImported(Set(objects.values.filter { object in
            guard !used.contains(object.id), object.parentID == nil, object.constraints.isEmpty,
                  case .empty = object.kind else { return false }
            return hosts.contains(object.id) || object.name.hasSuffix(BlendProjection.helperSuffix)
        }.map(\.id)))
    }
}

extension ObjectConstraintKind {
    var targetObjectID: ObjectID? {
        switch self {
        case .childOf(let id,_): id
        case .trackTo(let id,_,_), .copyLocation(let id,_,_,_,_), .copyRotation(let id,_,_,_), .copyScale(let id,_,_,_),
             .orbitAround(let id,_,_,_,_): id
        case .followCurve(let id,_,_,_): id
        case .attachToBone(let attachment): attachment.bone.characterID
        case .limitLocation, .limitRotation, .followPath: nil
        case .rule(let rule): rule.target
        }
    }
}

extension BlendRecord {
    /// A rotation in Blender's axes for any rotation mode. Bone axes agree.
    static func rotation(mode: Int, quaternion q: SIMD4<Double>, euler e: SIMD3<Double>,
                         axis: SIMD3<Double>, angle: Double) -> Quatd? {
        if mode == 0 { return Quatd(x:q.y,y:q.z,z:q.w,w:q.x).normalized() }
        if mode == -1 {
            return simd_length(axis) > 1e-9 ? Quatd(axis:simd_normalize(axis),angleRadians:angle).normalized() : .identity
        }
        let orders = [[0,1,2],[0,2,1],[1,0,2],[1,2,0],[2,0,1],[2,1,0]]
        guard orders.indices.contains(mode-1) else { return nil }
        let units: [SIMD3<Double>] = [[1,0,0],[0,1,0],[0,0,1]]
        // The first named axis turns first.
        return orders[mode-1].reduce(Quatd.identity) { Quatd(axis:units[$1],angleRadians:e[$1])*$0 }.normalized()
    }

    /// The pose channel of a bone: location, rotation and scale from rest.
    func poseBasis() throws -> Transform {
        let q = try field("quat",size:16), mode = try short("rotmode")
        let values = try SIMD4(archive.float(q),archive.float(q+4),archive.float(q+8),archive.float(q+12))
        guard let rotation = try Self.rotation(mode:mode,quaternion:values,euler:vector("eul"),axis:vector("rotAxis"),
                                               angle:float("rotAngle")) else {
            throw ExchangeError.invalidInput("Invalid pose rotation on bone \(try string("name")).")
        }
        return try .init(translation:vector("loc"),rotation:rotation,scale:vector("size"))
    }

    /// Static pose, bone constraints with a fixed target, and IK goals.
    fileprivate func poses(into rig: inout SkeletonResource, objects: [UInt64:ObjectID], document: DocumentSnapshot,
                           archive a: BlendArchive) throws {
        guard try pointer("pose") != 0 else { return }
        let pose = try archive.record(target("pose"))
        var byName = [String:Int]()
        for (i,joint) in rig.joints.enumerated() { byName[joint.name] = i }
        var constraints = [BoneConstraint]()
        var seeded = Set<JointID>()
        for (_,item) in try pose.list("chanbase",expected:"bPoseChannel",limit:4096) {
            guard let i = try byName[item.string("name")] else { continue }
            let joint = rig.joints[i]
            let basis = try item.poseBasis()
            if simd_length(basis.translation) > 1e-9 || basis.rotation.angularDistanceRadians(to:.identity) > 1e-7 ||
                simd_distance(basis.scale,SIMD3(repeating:1)) > 1e-7 {
                rig.poseOverrides[joint.id] = joint.posed(basis,connected:rig.rigAuthoring?.connectedJoints?.contains(joint.id) == true)
            }
            for (_,entry) in try item.list("constraints",expected:"bConstraint",limit:256) {
                guard let kind = try BlendConstraint.Kind(rawValue:entry.short("type")) else { continue }
                let data = try archive.record(entry.target("data")), muted = try entry.short("flag") & BlendConstraint.muted != 0
                if kind == .ik {
                    if var goal = try data.goal(name:entry.string("name"),joint:i,rig:rig,weight:muted ? 0 : entry.float("enforce"),
                                                objects:objects,document:document) {
                        if goal.name.hasSuffix(BlendProjection.bendSuffix), goal.weight == 1,
                           goal.chainLength == 2, let lower = joint.parentJointID {
                            seeded.insert(lower)
                            goal.name.removeLast(BlendProjection.bendSuffix.count)
                        }
                        rig.ikConstraints.append(goal)
                    }
                    continue
                }
                let channel: BoneConstraint.Channel
                switch kind {
                case .copyTransforms: channel = .transform
                case .copyLocation: channel = .location
                case .copyRotation: channel = .rotation
                case .copyScale: channel = .scale
                default: continue
                }
                let space = try entry.byte("ownspace")
                // Only a still target gives the constant that MacPoly stores.
                let tar = try objects[data.pointer("tar")]
                let whole = kind == .copyTransforms ? true : try data.int("flag") & 7 == 7
                guard !muted || document.isHelper(tar), space <= 1, try entry.byte("tarspace") == 0, whole,
                      let matrix = document.fixedTarget(tar), try data.string("subtarget").isEmpty,
                      let target = try? Transform.decompose(matrix:space == 0 ? BlendAxes.basis*matrix : matrix) else { continue }
                constraints.append(.init(jointID:joint.id,channel:channel,space:space == 0 ? .world : .local,target:target,
                                         influence:muted ? 0 : try entry.float("enforce")))
            }
        }
        // The analytic solver needs no starting bend. Undo only our explicitly
        // labelled, unchanged seed. Any rotation edited in Blender survives.
        for joint in rig.joints where seeded.contains(joint.id) {
            let rest = joint.restLocalTransform.rotation
            if let rotation = rig.poseOverrides[joint.id]?.rotation,
               rotation.angularDistanceRadians(to:rest*BlendProjection.bend) < 1e-6 {
                rig.poseOverrides[joint.id]?.rotation = rest
            }
        }
        if !constraints.isEmpty {
            var authoring = rig.rigAuthoring ?? RigAuthoring()
            authoring.constraints = constraints
            rig.rigAuthoring = authoring
        }
    }

    private func goal(name: String, joint: Int, rig: SkeletonResource, weight: Double, objects: [UInt64:ObjectID],
                      document: DocumentSnapshot) throws -> IKConstraint? {
        guard let target = objects[try pointer("tar")], let place = document.objects[target],
              try string("subtarget").isEmpty, try string("polesubtarget").isEmpty else { return nil }
        var tip = joint
        if try int16Flag("flag",1) {
            // Blender reaches with the tail. MacPoly reaches with a joint head.
            let bone = rig.joints[joint]
            guard let child = rig.joints.firstIndex(where: {
                $0.parentJointID == bone.id && simd_distance($0.restLocalTransform.translation,[0,bone.boneLength,0]) <= 1e-3*bone.boneLength
            }) else { return nil }
            tip = child
        }
        var depth = 0, cursor = rig.joints[tip].parentJointID
        while let id = cursor { depth += 1; cursor = rig.joints.first { $0.id == id }?.parentJointID }
        let requested = try short("rootbone")
        guard depth > 0 else { return nil }
        let pole = try objects[pointer("poletar")]
        let poleLink = document.isHelper(pole) ? nil : pole
        let world = document.staticWorld(target).columns.3
        return .init(name:name,endEffectorJointID:rig.joints[tip].id,chainLength:requested == 0 ? min(32,depth) : min(32,min(depth,requested)),
                     targetObjectID:document.isHelper(place.id) ? nil : target,targetWorldPosition:[world.x,world.y,world.z],
                     poleTargetPosition:pole.map { let p = document.staticWorld($0).columns.3; return [p.x,p.y,p.z] },
                     weight:max(0,min(1,weight)),poleObjectID:poleLink)
    }

    private func int16Flag(_ key: String, _ bit: Int) throws -> Bool { try short(key) & bit != 0 }
}

private extension DocumentSnapshot {
    func isHelper(_ id: ObjectID?) -> Bool { id.flatMap { objects[$0]?.name.hasSuffix(BlendProjection.helperSuffix) } ?? false }

    /// The raw Blender matrix of a target without parents.
    func fixedTarget(_ id: ObjectID?) -> simd_double4x4? {
        guard let id, let object = objects[id], object.parentID == nil, !object.isOptical else { return nil }
        return BlendAxes.basis.inverse*object.transform.matrix*BlendAxes.basis
    }
}

extension JointNode {
    /// Apply a Blender pose channel to this joint's rest transform.
    func posed(_ basis: Transform, connected: Bool) -> Transform {
        let rest = restLocalTransform
        return .init(translation:connected ? rest.translation : rest.translation+rest.rotation.rotate(rest.scale*basis.translation),
                     rotation:rest.rotation*basis.rotation,scale:rest.scale*basis.scale)
    }
}

extension BlendProject {
    /// Returns the local armatures, which later receive pose keys.
    func importRigsAndLibraries(objects:inout [UInt64:ObjectID],document:inout DocumentSnapshot,
                                libraryRoot:URL?,linkedMaterials:[UInt64:MaterialID]) throws -> [BlendRigHost] {
        var hosts = [BlendRigHost]()
        var owners = [UInt64:SkeletonID]()
        let a = archive
        func attach(_ object:BlendRecord,address:UInt64,world:simd_double4x4 = matrix_identity_double4x4) throws {
            let id = try object.pointer("data")
            guard let index = object.archive.addresses[.init(scope:-1,address:id)],
                  object.archive.blocks[index].code == "AR" else { return }
            var rig = try object.archive.record(object.archive.blocks[index]).rig(world:world)
            // Two objects can share armature data. Their skeletons are separate.
            var taken = Set(document.skeletons.values.map(\.name))
            rig.name = BlendAxes.unique(rig.name,&taken,limit:255)
            if let host = objects[address] {
                hosts.append(.init(skeletonID:rig.id,object:host,record:object))
                try object.poses(into:&rig,objects:objects,document:document,archive:a)
            }
            document.skeletons[rig.id] = rig
            owners[address] = rig.id
        }
        for block in a.blocks where block.code == "OB" && objects[block.address] != nil {
            let object = try a.record(block)
            if try object.short("type") == 25 {
                try attach(object,address:block.address,world:document.staticWorld(objects[block.address]))
            }
        }
        if let libraryRoot {
            // Read each direct library once for both armatures and materials.
            // Nested references remain inert and absolute/network paths fail.
            let root = try ExchangeRoot(libraryRoot)
            let libraries = a.blocks.filter { $0.code == "LI" }
            try BlendLimits.check(libraries.count <= 8)
            var materialNames = Set(document.materials.values.map(\.name))
            for library in libraries {
                let name = try a.record(library).string("name")
                try BlendLimits.check(name.hasPrefix("//") && name.lowercased().hasSuffix(".blend") &&
                                      !name.hasPrefix("///"),"Require a relative Blender library reference.")
                let bytes = try root.read(BlendRelativeRemap.referenceToken(name),relativeTo:source,maximumBytes:64 << 20)
                let linked = try BlendArchive(bytes)
                var available = [String:BlendRecord]()
                var palette = [String:BlendRecord]()
                if !linkedMaterials.isEmpty {
                    for b in linked.blocks where b.code == "MA" {
                        let record = try linked.record(b), id = try record.nested("id")
                        guard try id.pointer("lib") == 0, try id.pointer("override_library") == 0 else { continue }
                        let key = try id.string("name")
                        try BlendLimits.check(palette[key] == nil,"Ambiguous Blender library material.")
                        palette[key] = record
                    }
                }
                for b in linked.blocks where b.code == "OB" {
                    let obj = try linked.record(b)
                    if try obj.short("type") == 25 {
                        let key = try obj.nested("id").string("name")
                        try BlendLimits.check(available[key] == nil)
                        available[key] = obj
                    }
                }
                for b in a.blocks where b.code == "ID" {
                    let ref = try a.record(b)
                    guard try ref.pointer("lib") == library.address else { continue }
                    let key = try ref.string("name")
                    if let id = linkedMaterials[b.address] {
                        guard let record = palette[key] else {
                            throw ExchangeError.invalidInput("Missing local material \(key.dropFirst(2)) in \(name).")
                        }
                        let material = try record.linkedMaterial()
                        let label = BlendAxes.unique(material.name,&materialNames,limit:255)
                        document.materials[id] = material.copy(id:id,name:label)
                        continue
                    }
                    guard let object = available[key] else { continue }
                    try attach(object,address:b.address,world:object.transform().matrix)
                    let host = try SceneObject(id:ObjectID(),name:String(key.dropFirst(2)),
                        collectionID:document.rootCollectionID,childOrder:document.objectOrder.count,
                        transform:object.transform(),kind:.empty)
                    document.objects[host.id] = host
                    document.objectOrder.append(host.id)
                    objects[b.address] = host.id
                }
            }
        }
        for b in a.blocks where a.layouts[b.schema].name == "ArmatureModifierData" {
            let modifier = try a.record(b)
            let obj = a.blocks[b.scope]
            guard let id = objects[obj.address],var object = document.objects[id],var data = object.kind.meshData,
                  let rigID = owners[try modifier.pointer("object")],let rig = document.skeletons[rigID],
                  let mesh = document.meshes[data.meshID] else { continue }
            let meshRef = try a.record(obj).pointer("data")
            let source = try a.record(a.target(meshRef,scope:-1))
            let flags = try modifier.short("deformflag")
            guard flags & 1 != 0, try modifier.nested("modifier").int("mode") & 3 != 0 else { continue }
            let binding = try source.skin(mesh:mesh,rig:rig,dual:flags & 4 != 0)
            data.skinBinding = binding
            object.kind = .mesh(data)
            document.objects[id] = object
        }
        return hosts
    }
}
