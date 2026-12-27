import Foundation
import PolyCore
import simd

/// Weights and shape keys that Blender stores on a mesh datablock.
struct BlendMeshCharacter {
    let skin: MeshSkinBinding?
    let armature: BlendArmature?
    let shapes: [ShapeKey]
    let animated: Bool
}

extension BlendWriter {
    /// Linked list of equal blocks at `first`, `first+stride`, and so on.
    func links(_ i: Int, _ count: Int, first: Int, stride: Int) -> [String:Value] {
        ["next":.i(i+1 < count ? first+(i+1)*stride : 0),"prev":.i(i > 0 ? first+(i-1)*stride : 0)]
    }

    /// Constraints use 16 addresses each: the header and its settings.
    func constraints(_ items: [BlendConstraint], first: Int) throws {
        for (i,item) in items.enumerated() {
            let at = first+i*16
            try block("DATA","bConstraint",at,links(i,items.count,first:first,stride:16).merging([
                "data":.i(at+8),"type":.i(item.kind.rawValue),"flag":.i(2048 | (item.enabled ? 0 : BlendConstraint.muted)),
                "ownspace":.i(item.owner.rawValue),"tarspace":.i(0),"ui_expand_flag":.i(1),"name":.str(item.name),
                "enforce":.f(item.influence)]) { $1 })
            try block("DATA",item.dna,at+8,item.values)
        }
    }

    func armature(_ rig: BlendArmature, object: Int, data: Int) throws {
        var children = [Int:[Int]](), roots = [Int]()
        for i in rig.bones.indices {
            if let parent = rig.bones[i].parent { children[parent,default:[]].append(i) } else { roots.append(i) }
        }
        // Blender's live IK indexes pose channels in depth-first armature order.
        // Walk the same sibling lists we write below, keeping native joint indices
        // for skin weights, constraints and animation.
        var channelOrder = [Int](), pending = Array(roots.reversed())
        while let i = pending.popLast() {
            channelOrder.append(i)
            if let family = children[i] { pending.append(contentsOf:family.reversed()) }
        }
        try armatureObject(rig,object:object,data:data,channelOrder:channelOrder)
        try armatureData(rig,address:data,roots:roots,children:children)
    }

    private func armatureObject(_ rig: BlendArmature, object: Int, data: Int, channelOrder: [Int]) throws {
        let id = rig.skeleton.id, count = rig.bones.count
        let identity = BlendAxes.columns(matrix_identity_double4x4)
        let stack = plan.projection?.stack
        let layered = stack?.owner == .rig(id)
        let animated = layered || plan.motion?.channels[.rig(id)] != nil
        try block("OB","Object",object,objectDefaults().merging([
            "id":try self.id("OB"+rig.objectName),"type":.i(25),"data":.i(data),"pose":.i(160),"adt":.i(animated ? 112 : 0),
            "size":.floats([1,1,1]),"dscale":.floats([1,1,1]),"quat":.floats([1,0,0,0]),"dquat":.floats([1,0,0,0]),
            "parentinv":.floats(identity),"constinv":.floats(identity),"flag":.i(2048),"dt":.i(5),
            "duplicator_visibility_flag":.i(3),"base_flag":.i(214),"base_local_view_bits":.i(-1),
            "col":.floats([1,1,1,1]),"empty_drawsize":.f(1),"empty_drawtype":.i(2)]) { $1 })
        if let stack, layered { try stack.write(to:self,slot:rig.objectName) }
        else if animated {
            try block("DATA","AnimData",112,["action":.i(object+32),"slot_handle":.i(1),
                "slot_name":.str("OB"+rig.objectName),"act_influence":.f(1)])
        }
        // Owned by this OB block. The bones below belong to the AR block.
        let first = 20_000
        try block("DATA","bPose",160,["chanbase":try list(first,first+(count-1)*16),"flag":.i(32)])
        let skeleton = plan.doc.skeletons[id] ?? rig.skeleton
        let solved = plan.projection?.solved.contains(id) == true
        var items = [Int:[BlendConstraint]]()
        for pin in plan.projection?.pins[id] ?? [] {
            var values: [String:Value] = ["tar":.i(plan.addresses[pin.target] ?? 0)]
            let dna: String
            switch pin.kind {
            case .copyLocation: dna = "bLocateLikeConstraint"; values["flag"] = .i(7)
            case .copyRotation: dna = "bRotateLikeConstraint"; values["flag"] = .i(7)
            case .copyScale: dna = "bSizeLikeConstraint"; values["flag"] = .i(7); values["power"] = .f(1)
            default: dna = "bTransLikeConstraint"
            }
            items[pin.joint,default:[]].append(.init(name:pin.name,kind:pin.kind,enabled:!solved,influence:pin.influence,
                                                     owner:pin.space,dna:dna,values:values))
        }
        var bends = [Int:Quatd]()
        for reach in plan.projection?.reaches[id] ?? [] {
            var name = reach.name, poleAngle = reach.poleAngle
            if !solved, reach.constraint.weight > 0, let lower = rig.bones[reach.joint].parent,
               let upper = rig.bones[lower].parent {
                // A perfectly straight two-link chain is singular in Blender's
                // iterative solver. Start it with a small bend toward local X.
                let parent = rig.bones[upper].rest, child = rig.bones[lower].rest
                if simd_distance(parent[1],child[1]) < 1e-6,
                   rig.channel(lower,rig.rest(lower,skeleton)).rotation.angularDistanceRadians(to:.identity) < 1e-7 {
                    bends[lower] = BlendProjection.bend
                    name += BlendProjection.bendSuffix
                    poleAngle = 0
                }
            }
            // Keep solved channels free of a second solve. Editable IK drives
            // the head of the tip joint directly from the unsolved channels.
            items[reach.joint,default:[]].append(.init(name:name,kind:.ik,enabled:!solved && reach.constraint.weight > 0,influence:reach.constraint.weight,
                dna:"bKinematicConstraint",values:["tar":.i(plan.addresses[reach.target] ?? 0),
                    "poletar":.i(reach.pole.flatMap { plan.addresses[$0] } ?? 0),"poleangle":.f(poleAngle),
                    "iterations":.i(500),"flag":.i(48),"rootbone":.i(reach.constraint.chainLength),
                    "weight":.f(1),"orientweight":.f(1)]))
        }
        var spare = first+count*16
        var channelAddresses = [Int](repeating:0,count:count)
        for (slot,i) in channelOrder.enumerated() {
            let bone = rig.bones[i]
            channelAddresses[i] = first+slot*16
            let pose = rig.channel(i,rig.rest(i,skeleton)), q = bends[i] ?? pose.rotation
            let own = items[i] ?? []
            let place = bone.connected ? [0,0,0] : [pose.translation.x,pose.translation.y,pose.translation.z]
            try block("DATA","bPoseChannel",channelAddresses[i],links(slot,count,first:first,stride:16).merging([
                "name":.str(bone.name),"parent":.i(bone.parent.map { channelAddresses[$0] } ?? 0),
                "constraints":try list(own.isEmpty ? 0 : spare,own.isEmpty ? 0 : spare+(own.count-1)*16),
                "protectflag":.i(1024),"custom_scale_xyz":.floats([1,1,1]),"custom_shape_wire_width":.f(1),
                "loc":.floats(place),"size":.floats([pose.scale.x,pose.scale.y,pose.scale.z]),"quat":.floats([q.w,q.x,q.y,q.z]),
                "rotAxis":.floats([0,1,0]),"chan_mat":.floats(identity),"pose_mat":.floats(BlendAxes.columns(bone.rest)),
                "constinv":.floats(identity),"limitmin":.floats([-.pi,-.pi,-.pi]),"limitmax":.floats([.pi,.pi,.pi]),
                "scale_in":.floats([1,1,1]),"scale_out":.floats([1,1,1])]) { $1 })
            try constraints(own,first:spare)
            spare += own.count*16
        }
    }

    private func armatureData(_ rig: BlendArmature, address: Int, roots: [Int], children: [Int:[Int]]) throws {
        let first = 20_000, groups = rig.skeleton.rigAuthoring?.collections ?? []
        func at(_ i: Int) -> Int { first+i*16 }
        var siblings = [Int:(Int,Int)]()
        for family in [roots]+Array(children.values) {
            for (k,i) in family.enumerated() {
                siblings[i] = (k > 0 ? at(family[k-1]) : 0,k+1 < family.count ? at(family[k+1]) : 0)
            }
        }
        func ends(_ family: [Int]) throws -> Value { try list(family.first.map(at) ?? 0,family.last.map(at) ?? 0) }
        let shelf = at(rig.bones.count)
        try block("AR","bArmature",address,["id":try id("AR"+rig.dataName),"bonebase":try ends(roots),"flag":.i(2048),
            "deformflag":.i(3),"layer":.i(1),"collection_array_num":.i(groups.count),"collection_root_count":.i(groups.count),
            "collections":try list(groups.isEmpty ? 0 : shelf,groups.isEmpty ? 0 : shelf+(groups.count-1)*16)])
        for (i,bone) in rig.bones.enumerated() {
            let m = bone.rest
            func column(_ k: Int) -> SIMD3<Double> { [m[k].x,m[k].y,m[k].z] }
            let axes = simd_double3x3(columns:(column(0),column(1),column(2)))
            let head = column(3), tail = head+axes[1]*bone.length
            // Head, tail and matrix are relative to the parent's tail.
            var local = axes, start = head, end = tail
            if let p = bone.parent {
                let q = rig.bones[p].rest
                let outer = simd_double3x3(columns:(SIMD3(q[0].x,q[0].y,q[0].z),SIMD3(q[1].x,q[1].y,q[1].z),SIMD3(q[2].x,q[2].y,q[2].z)))
                let origin = SIMD3(q[3].x,q[3].y,q[3].z)+outer[1]*rig.bones[p].length
                local = outer.transpose*axes
                start = outer.transpose*(head-origin)
                end = outer.transpose*(tail-origin)
            }
            func values(_ v: SIMD3<Double>) -> Value { .floats([v.x,v.y,v.z]) }
            try block("DATA","Bone",at(i),["name":.str(bone.name),"parent":.i(bone.parent.map(at) ?? 0),
                "prev":.i(siblings[i]?.0 ?? 0),"next":.i(siblings[i]?.1 ?? 0),"childbase":try ends(children[i] ?? []),
                "roll":.f(BlendArmature.roll(local)),"head":values(start),"tail":values(end),
                "bone_mat":.floats((0..<9).map { local[$0/3][$0%3] }),"flag":.i(bone.connected ? BlendArmature.connectedFlag : 0),"drawtype":.i(-1),
                "arm_head":values(head),"arm_tail":values(tail),"arm_mat":.floats(BlendAxes.columns(m)),
                "arm_roll":.f(BlendArmature.roll(axes)),"dist":.f(bone.length*0.25),"weight":.f(1),
                "xwidth":.f(bone.length*0.1),"zwidth":.f(bone.length*0.1),"length":.f(bone.length),
                "rad_head":.f(bone.length*0.1),"rad_tail":.f(bone.length*0.05),"ease1":.f(1),"ease2":.f(1),
                "scale_in":.floats([1,1,1]),"scale_out":.floats([1,1,1]),"size":.floats([1,1,1]),"segments":.i(1)])
        }
        var used = Set<String>(), member = shelf+groups.count*16
        for (i,group) in groups.enumerated() {
            let bones = group.joints.compactMap(rig.index)
            try block("DATA","BoneCollection",shelf+i*16,links(i,groups.count,first:shelf,stride:16).merging([
                "name":.str(BlendAxes.unique(group.name,&used)),// Visible, selectable and nothing hidden above it.
                "flags":.i(group.isHidden ? 10 : 11),
                "bones":try list(bones.isEmpty ? 0 : member,bones.isEmpty ? 0 : member+(bones.count-1)*16)]) { $1 })
            for (k,bone) in bones.enumerated() {
                try block("DATA","BoneCollectionMember",member+k*16,
                          links(k,bones.count,first:member,stride:16).merging(["bone":.i(at(bone))]) { $1 })
            }
            member += bones.count*16
        }
    }

    /// Vertex groups follow the joint order, so a weight's group number is the
    /// joint index that MacPoly stores.
    func weights(_ skin: MeshSkinBinding, _ rig: BlendArmature, vertices: [UInt64]) throws {
        let groups = 20_000, locked = Set(rig.skeleton.rigAuthoring?.lockedJoints ?? [])
        for (i,bone) in rig.bones.enumerated() {
            try block("DATA","bDeformGroup",groups+i*8,links(i,rig.bones.count,first:groups,stride:8).merging([
                "name":.str(bone.name),"flag":.i(locked.contains(bone.id) ? 1 : 0)]) { $1 })
        }
        try block("DATA","CustomDataLayer",152,["type":.i(2),"data":.i(168),"uid":.i(1)])
        var records = Data(), influences = Data(), next = groups+rig.bones.count*8
        for id in vertices {
            var entry = Data(), count = 0
            if let item = skin.vertexWeights[id] {
                var sums = [Int:Double]()
                for (bone,share) in item.shares where Int(bone) < rig.bones.count {
                    sums[Int(bone),default:0] += Double(share)
                }
                for (joint,value) in sums.sorted(by: { $0.key < $1.key }) {
                    entry.append(try schema.record("MDeformWeight",["def_nr":.i(joint),"weight":.f(min(1,value))]))
                    count += 1
                }
            }
            records.append(try schema.record("MDeformVert",["dw":.i(count == 0 ? 0 : next),"totweight":.i(count)]))
            if count > 0 {
                influences.append(try schema.block("DATA","MDeformWeight",next,entry,count:count))
                next += 8
            }
        }
        bytes.append(try schema.block("DATA","MDeformVert",168,records,count:vertices.count))
        bytes.append(influences)
    }

    /// A Basis from the mesh positions, then one relative key per shape.
    func shapeKeys(_ shapes: [ShapeKey], mesh: MeshHandle, name: String, owner: Int, address: Int, animated: Bool) throws {
        let vertices = mesh.vertices
        defer { withExtendedLifetime(mesh) {} }
        // Room for 65,536 keys per mesh, distinct across the whole file.
        let first = address << 20, count = shapes.count+1
        try block("KE","Key",address,["id":try id("KE"+name),"adt":.i(animated ? 112 : 0),"refkey":.i(first),
            "elemstr":.raw(Data([3,4])+Data(count:30)),"elemsize":.i(12),"block":try list(first,first+(count-1)*16),
            "from":.i(owner),"totkey":.i(count),"type":.i(1),"uidgen":.i(count+1)])
        if animated {
            try block("DATA","AnimData",112,["action":.i(address+32),"slot_handle":.i(1),"slot_name":.str("KE"+name),"act_influence":.f(1)])
        }
        for i in 0..<count {
            try Task.checkCancellation()
            let shape = i == 0 ? nil : shapes[i-1]
            var data = Data(capacity:vertices.count*12)
            for vertex in vertices {
                let delta = shape?.vertexDeltas[vertex.id] ?? .zero, v = vertex.position
                for value in BlendAxes.point([v.x+delta.x,v.y+delta.y,v.z+delta.z]) { try data.blendFloat(value) }
            }
            try block("DATA","KeyBlock",first+i*16,links(i,count,first:first,stride:16).merging([
                "pos":.f(Double(i)*0.1),"curval":.f(shape?.weight ?? 0),"totelem":.i(vertices.count),"uid":.i(i+1),
                "data":.i(first+i*16+8),"name":.str(shape?.name ?? "Basis"),"slidermin":.f(shape?.range.lowerBound ?? 0),"slidermax":.f(shape?.range.upperBound ?? 1)]) { $1 })
            try raw(data,first+i*16+8)
        }
    }

    /// Actions of the clips that are not active. A fake user keeps them.
    func spareActions() throws {
        var next = 10_000_000
        var used = Set<String>()
        for motion in plan.projection?.motions.dropFirst() ?? [] where plan.projection?.stack?.addresses[motion.clip.id] == nil {
            for (owner,curves) in motion.channels.sorted(by: { plan.title($0.key) < plan.title($1.key) }) {
                let name = BlendAxes.unique(motion.clip.name+" "+plan.title(owner),&used,limit:240)
                try action(name:name,address:next,curves:curves,slot:plan.title(owner),shapes:owner.isShapes,camera:owner.isLens,lamp:owner.isLamp,spare:true)
                next += 64
            }
        }
    }
}

extension BlendMotionOwner {
    var isLamp: Bool { if case .lamp = self { true } else { false } }
    var isLens: Bool { if case .lens = self { true } else { false } }
    var isShapes: Bool { if case .shapes = self { true } else { false } }
}
