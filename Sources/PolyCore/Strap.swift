import Foundation
import simd

/// A strap, belt or lacing from a few settings. It is laid on whoever wears it, so one recipe fits every body, and everything on it is made again when it changes.
public struct Strap: Sendable, Hashable, Codable {
    public enum Form: String, Sendable, CaseIterable, Codable, Identifiable {
        /// A band of leather.
        case strap
        /// Two rows of eyelets with a cord that goes back and forth between them.
        case lacing
        /// A bodice with boning around the trunk. Its width is how tall it is.
        case corset
        /// A thick sole with a heel around the foot of a boot. Its width is how high it is.
        case sole
        public var id: String { rawValue }
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }

    /// What a strap can go around.
    public enum Part: String, Sendable, CaseIterable, Codable, Identifiable {
        case neck, chest, waist, hips
        /// Around the corset that the figure wears, from its lower edge to its upper edge.
        case corset
        case leftUpperArm = "left_upper_arm", rightUpperArm = "right_upper_arm", leftForearm = "left_forearm", rightForearm = "right_forearm"
        /// Over the shoulder, from the front to the back.
        case leftShoulder = "left_shoulder", rightShoulder = "right_shoulder"
        case leftFoot = "left_foot", rightFoot = "right_foot"
        case leftThigh = "left_thigh", rightThigh = "right_thigh", leftShin = "left_shin", rightShin = "right_shin"
        public var id: String { rawValue }
        public var title: String { rawValue.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ") }
        /// The same part on the other side of the body.
        public var twin: Part? {
            rawValue.hasPrefix("left_") ? Part(rawValue: "right_" + rawValue.dropFirst(5)) : rawValue.hasPrefix("right_") ? Part(rawValue: "left_" + rawValue.dropFirst(6)) : nil
        }
    }

    /// Where the strap lies: around a part of the body, or along points on its surface.
    public struct Route: Sendable, Hashable, Codable {
        public var part: Part?
        /// How far up the part: 0 at its lower end, 1 at its upper end.
        public var height: Double
        /// 0 goes around the part. More goes up along it instead, over this share of the part, on the side that `turn` says.
        public var span: Double
        /// How far it goes around: 360 closes, less leaves both ends open. The middle is where `turn` says.
        public var sweep: Double
        /// Degrees that the strap leans to the side, and to the front.
        public var tilt: Double, lean: Double
        /// Where the strap closes: degrees from the front of the body toward its left.
        public var turn: Double
        /// Places on the surface in the space of the wearer. They are used without a part.
        public var points: [SIMD3<Double>]
        public var isClosed: Bool

        public init(around part: Part, height: Double = 0.5, tilt: Double = 0, lean: Double = 0, turn: Double = 0, sweep: Double = 360) {
            (self.part, self.height, span, self.sweep, self.tilt, self.lean, self.turn, points, isClosed) = (part, height, 0, sweep, tilt, lean, turn, [], sweep >= 360)
        }

        public init(up part: Part, from height: Double, span: Double, turn: Double = 0) {
            (self.part, self.height, self.span, sweep, tilt, lean, self.turn, points, isClosed) = (part, height, span, 360, 0, 0, turn, [], false)
        }

        public init(along points: [SIMD3<Double>], isClosed: Bool = false) {
            (part, height, span, sweep, tilt, lean, turn, self.points, self.isClosed) = (nil, 0.5, 0, 360, 0, 0, 0, points, isClosed)
        }
    }

    /// Something that sits on the strap or hangs from it.
    public struct Fitting: Sendable, Hashable, Codable {
        public enum Kind: String, Sendable, CaseIterable, Codable, Identifiable {
            case buckle, loop, rivet, ring, pouch, vial, key, watch
            /// A long strap with holes that ends in a ring, and a short one below it.
            case tail
            public var id: String { rawValue }
            public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
            /// Hangs below the strap instead of lying on it.
            public var hangs: Bool { [.ring, .pouch, .vial, .key, .watch, .tail].contains(self) }
        }

        public var kind: Kind
        /// Its place along the strap: 0 at the start, 1 at the end.
        public var place: Double
        /// 1 is usual for the piece on a strap of this width.
        public var size: Double
        /// How many, and the share of the strap from one to the next.
        public var count: Int, spacing: Double

        public init(_ kind: Kind, at place: Double = 0, size: Double = 1, count: Int = 1, spacing: Double = 0.05) {
            (self.kind, self.place, self.size, self.count, self.spacing) = (kind, place, size, count, spacing)
        }
    }

    public var form: Form
    public var route: Route
    /// In meters.
    public var width: Double, thickness: Double
    /// How round the edges are: 0 is square, 1 is soft.
    public var edge: Double
    /// How far the end goes on beyond the buckle, in meters, and how many holes it has.
    public var overlap: Double, holes: Int
    /// A line of stitches along both edges.
    public var isStitched: Bool
    /// Pairs of eyelets of a lacing, and whether it ends in a bow.
    public var eyelets: Int, hasBow: Bool
    /// Panels of a corset, with boning between them, and how far its lower edge comes to a point in front, in meters.
    public var panels: Int, dip: Double
    public var fittings: [Fitting]
    /// Linear colors.
    public var leather: SIMD3<Double>, metal: SIMD3<Double>, thread: SIMD3<Double>
    /// 0.5 is light for games far away, 1 is usual, 2 is for close-ups.
    public var detail: Double

    public init(_ form: Form = .strap, route: Route, width: Double = 0.04, thickness: Double = 0.004, edge: Double = 0.5, overlap: Double = 0.10, holes: Int = 4, isStitched: Bool = true,
                eyelets: Int = 7, hasBow: Bool = true, panels: Int = 12, dip: Double = 0.03, fittings: [Fitting]? = nil, leather: SIMD3<Double> = [0.042, 0.020, 0.013], metal: SIMD3<Double> = [0.60, 0.34, 0.095],
                thread: SIMD3<Double> = [0.42, 0.27, 0.13], detail: Double = 1) {
        (self.form, self.route, self.width, self.thickness, self.edge, self.overlap, self.holes, self.isStitched) = (form, route, width, thickness, edge, overlap, holes, isStitched)
        (self.eyelets, self.hasBow, self.leather, self.metal, self.thread, self.detail) = (eyelets, hasBow, leather, metal, thread, detail)
        (self.panels, self.dip) = (panels, dip)
        self.fittings = fittings ?? (form == .strap && route.isClosed ? [Fitting(.buckle), Fitting(.loop, at: 0.06)] : [])
    }

    /// What has to change before the strap can be made, in words.
    public var problem: String? {
        guard (0.002...1).contains(width) else { return "The width goes from 0.002 to 1 meter." }
        guard (0.0002...0.1).contains(thickness) else { return "The thickness goes from 0.0002 to 0.1 meters." }
        guard (0...1).contains(edge) else { return "The edge goes from 0 for square to 1 for soft." }
        guard (0...2).contains(overlap) else { return "The overlap goes from 0 to 2 meters." }
        guard (0...24).contains(holes) else { return "A strap has 0 to 24 holes." }
        guard (2...40).contains(eyelets) else { return "A lacing has 2 to 40 pairs of eyelets." }
        guard (4...32).contains(panels) else { return "A corset has 4 to 32 panels." }
        guard (0...0.3).contains(dip) else { return "The dip goes from 0 to 0.3 meters." }
        guard (0.25...4).contains(detail) else { return "The detail goes from 0.25 to 4, where 1 is usual." }
        let isShin = route.part == .leftShin || route.part == .rightShin
        guard (isShin && route.span > 0 ? -0.4...1 : 0...1).contains(route.height) else { return "The height goes from 0 at the lower end of the part to 1 at its upper end. A way up a shin may begin on the foot, from -0.4." }
        guard abs(route.tilt) <= 60, abs(route.lean) <= 60 else { return "Tilt and lean go from -60 to 60 degrees." }
        guard route.turn.isFinite, abs(route.turn) <= 360 else { return "The turn goes from -360 to 360 degrees." }
        if route.part == nil {
            guard form == .strap || form == .lacing else { return "A \(form.rawValue) needs a part of the body." }
            guard route.points.count >= (route.isClosed ? 3 : 2) else { return "Choose at least \(route.isClosed ? "three" : "two") points on the surface for the strap, or a part of the body to go around." }
            guard route.points.count <= 200, route.points.allSatisfy(\.isFinite) else { return "A strap goes along up to 200 points." }
        } else {
            guard (0...1).contains(route.span) else { return "The span goes from 0 for a strap around the part to 1 for one along all of it." }
            guard (10...360).contains(route.sweep) else { return "The sweep goes from 10 to 360 degrees, where 360 closes." }
            guard route.isClosed == (route.span == 0 && route.sweep == 360) else { return "A strap closes when it goes all the way around, with span 0 and sweep 360." }
            let onFoot = route.part == .leftFoot || route.part == .rightFoot, onShoulder = route.part == .leftShoulder || route.part == .rightShoulder
            guard onFoot == (form == .sole) else { return onFoot ? "Only a sole goes on a foot." : "A sole goes on left_foot or right_foot." }
            guard !onShoulder || form == .strap && route.span > 0 else { return "Over a shoulder goes a strap with a span, such as 0.6 for how far down it reaches." }
            if form == .corset { guard [.waist, .chest, .hips].contains(route.part), route.isClosed else { return "A corset goes all the way around the waist, the chest or the hips." } }
            guard route.part != .corset || form == .strap && route.span == 0 else { return "Around a corset goes a strap, without a span." }
            guard form != .lacing || route.span > 0 else { return "A lacing goes up a part and not around it. Give it a span, such as 0.7." }
        }
        guard fittings.count <= 40 else { return "A strap holds up to 40 kinds of pieces." }
        for piece in fittings {
            guard (0...1).contains(piece.place) else { return "The place of a \(piece.kind.rawValue) goes from 0 at the start of the strap to 1 at its end." }
            guard (0.2...5).contains(piece.size) else { return "The size of a \(piece.kind.rawValue) goes from 0.2 to 5, where 1 is usual." }
            guard (1...200).contains(piece.count), (0...1).contains(piece.spacing) else { return "Use 1 to 200 pieces of a kind, with a spacing from 0 to 1." }
        }
        guard [leather, metal, thread].allSatisfy({ $0.isFinite && $0.min() >= 0 && $0.max() <= 1 }) else { return "Color values go from 0 to 1." }
        return nil
    }
}
