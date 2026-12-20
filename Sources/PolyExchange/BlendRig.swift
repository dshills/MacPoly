import Foundation
import PolyCore
import simd

extension BlendRecord {
    func rig() throws -> SkeletonResource {
        try BlendLimits.check(layout.name == "bArmature")
        let title = String(try nested("id").string("name").dropFirst(2))
        var rig = SkeletonResource(name:title)
        let basis = simd_double4x4(columns:(SIMD4(1,0,0,0),SIMD4(0,0,-1,0),SIMD4(0,1,0,0),SIMD4(0,0,0,1)))
        var seen = Set<UInt64>()
        func descend(_ root:BlendRecord, _ listName:String, _ parent:JointID?,
                     _ parentWorld:simd_double4x4, _ depth:Int) throws {
            try BlendLimits.check(depth <= 256)
            for (address,bone) in try root.list(listName,expected:"Bone") {
                try BlendLimits.check(seen.count < 4096 && seen.insert(address).inserted,"Invalid Blender bone hierarchy.")
                let start = try bone.field("arm_mat",size:64)
                var matrix = matrix_identity_double4x4
                for j in 0..<16 { matrix[j/4][j%4] = try archive.float(start+j*4) }
                let world = basis * matrix
                let local = try Transform.decompose(matrix:parentWorld.inverse * world)
                let length = try simd_distance(bone.vector("arm_head"),bone.vector("arm_tail"))
                let joint = try JointNode(name:bone.string("name"),parentJointID:parent,
                                          restLocalTransform:local,boneLength:length)
                rig.joints.append(joint)
                try descend(bone,"childbase",joint.id,world,depth+1)
            }
        }
        try descend(self,"bonebase",nil,matrix_identity_double4x4,0)
        try BlendLimits.check(!rig.joints.isEmpty)
        rig.recomputeInverseBindMatrices()
        return rig
    }

    func skin(mesh:MeshHandle,rig:SkeletonResource,dual:Bool) throws -> MeshSkinBinding? {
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
        try BlendLimits.check(vertices.count == mesh.vertexCount && archive.layouts[vertices.schema].name == "MDeformVert")
        var byName = [String:UInt16]()
        for (i,joint) in rig.joints.enumerated() { byName[joint.name] = UInt16(i) }
        let ids = try list("vertex_group_names",expected:"bDeformGroup").map { try byName[$0.1.string("name")] }
        var weights = [UInt64:VertexSkinInfluence]()
        for index in 0..<vertices.count {
            let vertex = try archive.record(vertices,index)
            let n = try vertex.int("totweight")
            if n == 0 { continue }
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
            if ranked.isEmpty { continue }
            ranked.sort { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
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

extension BlendProject {
    func importRigs(objects:inout [UInt64:ObjectID],document:inout DocumentSnapshot,libraryRoot:URL?) throws {
        var owners = [UInt64:SkeletonID]()
        let a = archive
        func attach(_ object:BlendRecord,address:UInt64) throws {
            let id = try object.pointer("data")
            guard let index = object.archive.addresses[.init(scope:-1,address:id)],
                  object.archive.blocks[index].code == "AR" else { return }
            let rig = try object.archive.record(object.archive.blocks[index]).rig()
            document.skeletons[rig.id] = rig
            owners[address] = rig.id
        }
        for block in a.blocks where block.code == "OB" && objects[block.address] != nil {
            let object = try a.record(block)
            if try object.short("type") == 25 { try attach(object,address:block.address) }
        }
        if let libraryRoot {
            // A caller-selected root unlocks direct linked armatures only.
            // Nested references remain inert and absolute/network paths fail.
            let root = try ExchangeRoot(libraryRoot)
            let libraries = a.blocks.filter { $0.code == "LI" }
            try BlendLimits.check(libraries.count <= 8)
            for library in libraries {
                let name = try a.record(library).string("name")
                try BlendLimits.check(name.hasPrefix("//") && name.lowercased().hasSuffix(".blend") &&
                                      !name.hasPrefix("///"),"Require a relative Blender library reference.")
                let bytes = try root.read(BlendRelativeRemap.referenceToken(name),relativeTo:source,maximumBytes:64 << 20)
                let linked = try BlendArchive(bytes)
                var available = [String:BlendRecord]()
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
                    guard let object = available[key] else { continue }
                    try attach(object,address:b.address)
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
    }
}
