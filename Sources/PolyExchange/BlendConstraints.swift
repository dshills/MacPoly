import Foundation
import PolyCore
import simd

/// One Blender constraint, ready to write. Type codes come from Blender 5.3,
/// and Scripts/Parity/blend_character.py checks that Blender reads each one as
/// the same constraint.
struct BlendConstraint {
    enum Kind: Int {
        case childOf = 1, trackTo = 2, ik = 3, limitRotation = 5, limitLocation = 6
        case copyRotation = 8, copyLocation = 9, copyScale = 10, copyTransforms = 23
    }
    enum Space: Int { case world = 0, local = 1 }
    static let muted = 512

    var name: String
    let kind: Kind
    var enabled = true
    var influence = 1.0
    var owner = Space.world
    let dna: String
    var values: [String:BlendSchema.Value]
}

/// Mapping rules between MacPoly's world-space object constraints and
/// Blender's. A nil encoding means the motion must be sampled instead.
enum BlendConstraintRules {
    /// Finite stand-in for a limit that Blender leaves switched off.
    static let open = 1e6

    /// Local axes that MacPoly aims and raises, as Blender axis codes. Blender
    /// can only raise a positive axis, so two directions have no counterpart.
    static func track(_ axis: TrackAimAxis, optical: Bool) -> (aim: Int, up: Int)? {
        return switch (axis,optical) {
        case (.posX,false): (0,2)
        case (.negX,false): (3,2)
        case (.negZ,false): (1,2)
        case (.posZ,false): (4,2)
        case (.negY,false): (5,1)
        case (.posY,false): nil
        case (.posX,true): (0,1)
        case (.negX,true): (3,1)
        case (.negZ,true): (5,1)
        case (.posZ,true): (2,1)
        case (.posY,true): (1,2)
        case (.negY,true): nil
        }
    }

    static func encode(_ c: ObjectConstraint, optical: Bool, targetOptical: (ObjectID) -> Bool,
                       address: (ObjectID) -> Int?) -> BlendConstraint? {
        typealias V = BlendSchema.Value
        // MacPoly's bones and Blender's have different axes, so the motion is written instead.
        guard c.targetBone == nil else { return nil }
        func make(_ kind: BlendConstraint.Kind, _ dna: String, _ values: [String:V]) -> BlendConstraint {
            .init(name:c.name,kind:kind,enabled:c.enabled,influence:c.influence,dna:dna,values:values)
        }
        func bits(_ x: Bool, _ y: Bool, _ z: Bool) -> Int { (x ? 1 : 0)|(y ? 2 : 0)|(z ? 4 : 0) }
        switch c.kind {
        case .childOf(let id,let inverse):
            guard let tar = address(id) else { return nil }
            let m = BlendAxes.basis.inverse*inverse.matrix*BlendAxes.basis
            let converted = targetOptical(id) ? inverse.matrix*BlendAxes.basis : m
            return make(.childOf,"bChildOfConstraint",["tar":.i(tar),"flag":.i(511),"invmat":.floats(BlendAxes.columns(converted))])
        case .trackTo(let id,let axis,let up):
            guard up == .y, let tar = id.flatMap(address), let (aim,raise) = track(axis,optical:optical) else { return nil }
            return make(.trackTo,"bTrackToConstraint",["tar":.i(tar),"reserved1":.i(aim),"reserved2":.i(raise)])
        case .copyLocation(let id,let x,let y,let z,let offset):
            guard offset == .zero, let tar = id.flatMap(address) else { return nil }
            return make(.copyLocation,"bLocateLikeConstraint",["tar":.i(tar),"flag":.i(bits(x,z,y))])
        case .copyRotation(let id,let x,let y,let z):
            guard let id, let tar = address(id), targetOptical(id) == optical, !optical || (x && y && z) else { return nil }
            // MacPoly's X, Y, Z Euler order is X, Z, Y on Blender's axes.
            return make(.copyRotation,"bRotateLikeConstraint",["tar":.i(tar),"flag":.i(bits(x,z,y)),"euler_order":.i(2)])
        case .copyScale(let id,let x,let y,let z):
            guard let id, let tar = address(id), targetOptical(id) == optical else { return nil }
            return make(.copyScale,"bSizeLikeConstraint",["tar":.i(tar),"power":.f(1),
                "flag":.i(optical ? bits(x,y,z) : bits(x,z,y))])
        case .limitLocation(let low,let high):
            let box = limits(low,high)
            return make(.limitLocation,"bLocLimitConstraint",box.values.merging(["flag":.i(box.flag)]) { $1 })
        case .limitRotation(let low,let high):
            guard !optical else { return nil }
            let box = limits(low.map { $0*(.pi/180) },high.map { $0*(.pi/180) })
            // Rotation limits are per axis, not per side.
            let axes = (0..<3).reduce(0) { $0 | (box.flag >> ($1*2) & 3 == 0 ? 0 : 1 << $1) }
            return make(.limitRotation,"bRotLimitConstraint",box.values.merging(["flag":.i(axes|8),"euler_order":.i(2)]) { $1 })
        case .orbitAround, .followCurve, .followPath, .attachToBone, .rule: return nil
        }
    }

    /// Blender's Y is MacPoly's negated Z, so its minimum is the old maximum.
    private static func limits(_ low: SIMD3<Double>?, _ high: SIMD3<Double>?) -> (values: [String:BlendSchema.Value], flag: Int) {
        let a = low ?? SIMD3(repeating:-open), b = high ?? SIMD3(repeating:open)
        let sides = [a.x,b.x,-b.z,-a.z,a.y,b.y]
        var values = [String:BlendSchema.Value](), flag = 0
        for (i,name) in ["xmin","xmax","ymin","ymax","zmin","zmax"].enumerated() {
            values[name] = .f(sides[i])
            if abs(sides[i]) < open { flag |= 1 << i }
        }
        return (values,flag)
    }

    /// A nil result means that this constraint has no MacPoly counterpart.
    static func decode(_ item: BlendRecord, optical: Bool, targetOptical: (UInt64) -> Bool,
                       objects: [UInt64:ObjectID]) throws -> ObjectConstraint? {
        let data = try item.archive.record(item.target("data")), flags = try item.short("flag")
        guard let kind = try BlendConstraint.Kind(rawValue:item.short("type")),
              try item.byte("ownspace") == 0, try item.byte("tarspace") == 0 else { return nil }
        let hasTarget = data.layout.fields["tar"] != nil
        let link = hasTarget ? try data.pointer("tar") : 0
        let id = objects[link]
        if hasTarget { guard id != nil, try data.string("subtarget").isEmpty else { return nil } }
        let result: ObjectConstraintKind
        switch kind {
        case .childOf:
            guard let id, try data.int("flag") & 511 == 511 else { return nil }
            var m = matrix_identity_double4x4
            let start = try data.field("invmat",size:64)
            for i in 0..<16 { m[i/4][i%4] = try item.archive.float(start+4*i) }
            m = targetOptical(link) ? m*BlendAxes.basis.inverse : BlendAxes.basis*m*BlendAxes.basis.inverse
            var values = BlendAxes.columns(m)
            // Columns first: 3, 7 and 11 are the bottom row, 12–14 the translation.
            for i in [3,7,11] { values[i] = 0 }
            values[15] = 1
            guard let inverse = try? ChildOfInverse(values:values) else { return nil }
            result = .childOf(targetObjectID:id,inverse:inverse)
        case .trackTo:
            let aim = try data.int("reserved1"), up = try data.int("reserved2")
            guard try data.int("flags") & 1 == 0, let axis = TrackAimAxis.allCases.first(where: {
                track($0,optical:optical).map { $0.aim == aim && $0.up == up } ?? false
            }) else { return nil }
            result = .trackTo(targetObjectID:id,trackAxis:axis,upAxis:.y)
        case .copyLocation:
            let flag = try data.int("flag")
            // Bits 8 and above invert axes, follow a tip or add an offset.
            guard flag & ~7 == 0 else { return nil }
            result = .copyLocation(targetObjectID:id,useX:flag & 1 != 0,useY:flag & 4 != 0,useZ:flag & 2 != 0,offset:.zero)
        case .copyRotation:
            let flag = try data.int("flag"), all = flag & 7 == 7
            guard flag & ~7 == 0, try data.byte("mix_mode") == 0, targetOptical(link) == optical,
                  try all || (!optical && data.byte("euler_order") == 2) else { return nil }
            result = .copyRotation(targetObjectID:id,useX:flag & 1 != 0,useY:flag & 4 != 0,useZ:flag & 2 != 0)
        case .copyScale:
            let flag = try data.int("flag")
            // Bit 16 is set by default. It only matters with offset (bit 8),
            // which is refused here.
            guard flag & ~23 == 0, try data.float("power") == 1, targetOptical(link) == optical else { return nil }
            result = .copyScale(targetObjectID:id,useX:flag & 1 != 0,useY:flag & (optical ? 2 : 4) != 0,
                                useZ:flag & (optical ? 4 : 2) != 0)
        case .limitLocation:
            guard let (low,high) = try sides(data,flag:data.short("flag"),scale:1) else { return nil }
            result = .limitLocation(min:low,max:high)
        case .limitRotation:
            let flag = try data.short("flag"), axes = flag & 7
            let order = try data.byte("euler_order")
            guard !optical, flag & 8 != 0, order == 2 || axes.nonzeroBitCount <= 1 && axes == 0 else { return nil }
            guard let (low,high) = try sides(data,flag:(0..<3).reduce(0) { $0 | (axes >> $1 & 1) * 3 << ($1*2) },scale:180/Double.pi) else { return nil }
            result = .limitRotation(minDegrees:low,maxDegrees:high)
        case .ik, .copyTransforms: return nil
        }
        return try .init(name:item.string("name"),enabled:flags & BlendConstraint.muted == 0,
                         influence:item.float("enforce"),kind:result)
    }

    /// Whether conversion keeps this object constraint. The inventory names
    /// every constraint that fails this test.
    static func isReadable(_ item: BlendRecord, optical: Bool) throws -> Bool {
        let archive = item.archive, data = try archive.record(item.target("data"))
        var objects = [UInt64:ObjectID](), lens = false
        if data.layout.fields["tar"] != nil {
            let link = try data.pointer("tar")
            guard let i = archive.addresses[.init(scope:-1,address:link)], archive.blocks[i].code == "OB" else { return false }
            objects[link] = ObjectID()
            lens = try [10,11].contains(archive.record(archive.blocks[i]).short("type"))
        }
        return try decode(item,optical:optical,targetOptical:{ _ in lens },objects:objects) != nil
    }

    private static func sides(_ data: BlendRecord, flag: Int, scale: Double) throws -> (SIMD3<Double>?,SIMD3<Double>?)? {
        var v = [Double]()
        for (i,name) in ["xmin","xmax","ymin","ymax","zmin","zmax"].enumerated() {
            v.append(flag >> i & 1 == 0 ? (i % 2 == 0 ? -open : open) : try data.float(name)*scale)
        }
        let low = SIMD3(v[0],v[4],-v[3]), high = SIMD3(v[1],v[5],-v[2])
        guard abs(low).max() <= open, abs(high).max() <= open else { return nil }
        return (low == SIMD3(repeating:-open) ? nil : low,high == SIMD3(repeating:open) ? nil : high)
    }
}
