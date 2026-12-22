import Foundation
import PolyCore
import simd

extension BlendRecord {
    /// Relative shape keys as vertex deltas. Every object gets its own key IDs,
    /// because MacPoly keeps weights per object and Blender per mesh.
    func shapes(mesh: MeshHandle) throws -> [ShapeKey] {
        // Blender stores 1 for relative keys and 0 for absolute ones, which
        // the inventory reports as a loss.
        guard let key = try shapeKeyBlock(), try key.byte("type") == 1 else { return [] }
        let vertices = mesh.vertices
        defer { withExtendedLifetime(mesh) {} }
        let blocks = try key.list("block",expected:"KeyBlock",limit:4096)
        let reference = try key.pointer("refkey")
        func points(_ item: BlendRecord) throws -> Int {
            let data = try item.target("data")
            try BlendLimits.check(try item.int("totelem") == vertices.count && data.length >= vertices.count*12,
                                  "Shape key \(try item.string("name")) does not match its mesh.")
            return data.start
        }
        var result = [ShapeKey]()
        for (address,item) in blocks where address != reference {
            try Task.checkCancellation()
            let base = try item.short("relative")
            try BlendLimits.check(blocks.indices.contains(base),"Invalid relative shape key.")
            let a = try points(blocks[base].1), b = try points(item)
            var deltas = [UInt64:SIMD3<Double>]()
            for i in vertices.indices {
                func offset(_ k: Int) throws -> Double { try archive.float(b+i*12+k*4)-archive.float(a+i*12+k*4) }
                let d = try SIMD3(offset(0),offset(2),-offset(1))
                if d != .zero { deltas[vertices[i].id] = d }
            }
            let muted = try item.short("flag") & 1 != 0
            result.append(try .init(name:item.string("name"),weight:muted ? 0 : item.float("curval"),vertexDeltas:deltas))
        }
        return result
    }

    func shapeKeyBlock() throws -> BlendRecord? {
        guard layout.fields["key"] != nil, try pointer("key") != 0 else { return nil }
        let block = try archive.target(pointer("key"),scope:-1)
        try BlendLimits.check(block.code == "KE" && archive.layouts[block.schema].name == "Key","Invalid shape key reference.")
        return try archive.record(block)
    }
}

extension BlendInventoryLosses {
    /// Shape key settings that MacPoly has no field for.
    static func shapeKey(_ item: BlendRecord) throws -> String? {
        let name = try item.string("name"), value = try item.float("curval")
        if try !item.string("vgroup").isEmpty { return "Shape key \(name): its vertex group mask stays in the Blender copy." }
        if !(0...1).contains(value) { return "Shape key \(name): its value is limited to 0–1." }
        if try item.short("flag") & 1 != 0 { return "Shape key \(name) is muted. It converts with weight 0." }
        return nil
    }
}

/// Named losses that the inventory reports before conversion.
enum BlendInventoryLosses {
    static func constraint(_ item: BlendRecord, owner: String, bone: String?) throws -> String? {
        let name = try item.string("name"), type = try item.short("type"), kind = BlendConstraint.Kind(rawValue:type)
        let label = bone.map { "Bone \($0)" } ?? "Object \(owner)"
        let muted = try item.short("flag") & BlendConstraint.muted != 0
        guard let kind else { return "\(label): constraint \(name) stays in the Blender copy." }
        if bone == nil {
            return [.ik,.copyTransforms].contains(kind) ? "\(label): constraint \(name) stays in the Blender copy." : nil
        }
        switch kind {
        case .ik:
            return muted ? "\(label): IK \(name) is switched off in Blender. It converts with weight 0."
                         : "\(label): IK \(name) converts without its pole angle and stretch. MacPoly's solver can bend differently."
        case .copyTransforms, .copyLocation, .copyRotation, .copyScale:
            return muted ? "\(label): constraint \(name) is switched off in Blender. It converts with influence 0 when its target is a saved MacPoly target."
                         : "\(label): constraint \(name) converts when its target object stands still. A moving target stays in the Blender copy."
        default: return "\(label): constraint \(name) stays in the Blender copy."
        }
    }
}
