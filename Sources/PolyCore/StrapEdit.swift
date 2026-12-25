import Foundation
import simd

/// Settings for a strap as a script or an agent gives them. What is left out stays as it is.
public struct StrapEdit: Decodable, Sendable {
    public struct Piece: Decodable, Sendable {
        public let kind: String
        public let place, size, spacing: Double?
        public let count: Int?
        enum CodingKeys: String, CodingKey, CaseIterable { case kind, place, size, count, spacing }

        public init(from decoder: Decoder) throws {
            let c = try StrapEdit.strict(decoder, CodingKeys.self)
            kind = try c.decode(String.self, forKey: .kind)
            (place, size, spacing) = (try c.decodeIfPresent(Double.self, forKey: .place), try c.decodeIfPresent(Double.self, forKey: .size), try c.decodeIfPresent(Double.self, forKey: .spacing))
            count = try c.decodeIfPresent(Int.self, forKey: .count)
        }
    }

    public let form, part, leather, metal, thread, name: String?
    public let height, span, sweep, tilt, lean, turn, width, thickness, edge, overlap, dip, detail: Double?
    public let holes, eyelets, panels: Int?
    public let closed, stitched, bow: Bool?
    public let points: [[Double]]?
    public let fittings: [Piece]?

    public enum CodingKeys: String, CodingKey, CaseIterable {
        case name, form, part, height, span, sweep, tilt, lean, turn, points, closed, width, thickness, edge, overlap, holes, stitched, eyelets, bow, panels, dip, fittings, leather, metal, thread, detail
    }

    public init(from decoder: Decoder) throws {
        let c = try Self.strict(decoder, CodingKeys.self)
        func text(_ key: CodingKeys) throws -> String? { try c.decodeIfPresent(String.self, forKey: key) }
        func number(_ key: CodingKeys) throws -> Double? { try c.decodeIfPresent(Double.self, forKey: key) }
        (form, part, leather, metal, thread, name) = (try text(.form), try text(.part), try text(.leather), try text(.metal), try text(.thread), try text(.name))
        (height, span, tilt, lean, turn) = (try number(.height), try number(.span), try number(.tilt), try number(.lean), try number(.turn))
        (width, thickness, edge, overlap, detail) = (try number(.width), try number(.thickness), try number(.edge), try number(.overlap), try number(.detail))
        (sweep, dip, panels) = (try number(.sweep), try number(.dip), try c.decodeIfPresent(Int.self, forKey: .panels))
        (holes, eyelets) = (try c.decodeIfPresent(Int.self, forKey: .holes), try c.decodeIfPresent(Int.self, forKey: .eyelets))
        (closed, stitched, bow) = (try c.decodeIfPresent(Bool.self, forKey: .closed), try c.decodeIfPresent(Bool.self, forKey: .stitched), try c.decodeIfPresent(Bool.self, forKey: .bow))
        points = try c.decodeIfPresent([[Double]].self, forKey: .points)
        fittings = try c.decodeIfPresent([Piece].self, forKey: .fittings)
    }

    private struct AnyKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// A misspelled setting is an answer, not a silence.
    fileprivate static func strict<K: CodingKey & CaseIterable>(_ decoder: Decoder, _ keys: K.Type) throws -> KeyedDecodingContainer<K> {
        let known = K.allCases.map(\.stringValue)
        if let stray = try decoder.container(keyedBy: AnyKey.self).allKeys.map(\.stringValue).sorted().first(where: { !known.contains($0) }) {
            throw PolyCoreError.invalidOperation("A strap has no setting '\(stray)'. Use \(known.joined(separator: ", ")).")
        }
        return try decoder.container(keyedBy: keys)
    }

    /// The strap with these settings.
    public func applied(to old: Strap?) throws -> Strap {
        func choice<T: RawRepresentable & CaseIterable>(_ text: String?, _ key: String, _ type: T.Type) throws -> T? where T.RawValue == String {
            guard let text else { return nil }
            guard let found = T(rawValue: text.lowercased()) else { throw PolyCoreError.invalidOperation("'\(text)' is not a choice for \(key). Use \(T.allCases.map(\.rawValue).joined(separator: ", ")).") }
            return found
        }
        let form = try choice(form, "form", Strap.Form.self) ?? old?.form ?? .strap, around = try choice(part, "part", Strap.Part.self)
        if around != nil, points != nil { throw PolyCoreError.invalidOperation("Give a part of the body or points, not both.") }
        var route: Strap.Route
        if let points {
            guard points.allSatisfy({ $0.count == 3 }) else { throw PolyCoreError.invalidOperation("Each point needs three numbers.") }
            route = .init(along: points.map { [$0[0], $0[1], $0[2]] }, isClosed: closed ?? (old?.route.part == nil ? old?.route.isClosed ?? false : false))
        } else if let around, old?.route.part == nil {
            route = form == .lacing ? .init(up: around, from: 0.1, span: 0.5) : [.leftShoulder, .rightShoulder].contains(around) ? .init(up: around, from: 0.5, span: 0.6) : .init(around: around)
        } else if let known = old?.route {
            route = known
            route.part = around ?? known.part
            if known.part == nil { route.isClosed = closed ?? known.isClosed }
        } else {
            throw PolyCoreError.invalidOperation("Say where the strap goes: a part (\(Strap.Part.allCases.map(\.rawValue).joined(separator: ", "))), or points on the surface.")
        }
        if route.part != nil {
            if closed != nil { throw PolyCoreError.invalidOperation("closed is for a strap along points. Use span for one that goes up a part.") }
            route.height = height ?? route.height
            route.span = span ?? route.span
            (route.tilt, route.lean, route.turn) = (tilt ?? route.tilt, lean ?? route.lean, turn ?? route.turn)
            route.sweep = sweep ?? route.sweep
            route.isClosed = route.span == 0 && route.sweep == 360
        } else if sweep != nil || height != nil || span != nil || tilt != nil || lean != nil || turn != nil {
            throw PolyCoreError.invalidOperation("height, span, sweep, tilt, lean and turn are for a strap on a part of the body.")
        }
        var strap = old ?? Strap.usual(form, route)
        // Another form has its own usual sizes, and a strap needs something to close it.
        if let old, old.form != form { strap = Strap.usual(form, route) }
        (strap.form, strap.route) = (form, route)
        (strap.width, strap.thickness, strap.edge, strap.overlap, strap.detail) = (width ?? strap.width, thickness ?? strap.thickness, edge ?? strap.edge, overlap ?? strap.overlap, detail ?? strap.detail)
        (strap.holes, strap.eyelets, strap.isStitched, strap.hasBow) = (holes ?? strap.holes, eyelets ?? strap.eyelets, stitched ?? strap.isStitched, bow ?? strap.hasBow)
        (strap.panels, strap.dip) = (panels ?? strap.panels, dip ?? strap.dip)
        if let fittings {
            strap.fittings = try fittings.map { piece in
                guard let kind = try choice(piece.kind, "kind", Strap.Fitting.Kind.self) else { throw PolyCoreError.invalidOperation("Name the kind of each fitting.") }
                return .init(kind, at: piece.place ?? 0, size: piece.size ?? 1, count: piece.count ?? 1, spacing: piece.spacing ?? 0.05)
            }
        }
        strap.leather = try Self.color(leather, "leather") ?? strap.leather
        strap.metal = try Self.color(metal, "metal") ?? strap.metal
        strap.thread = try Self.color(thread, "thread") ?? strap.thread
        if let problem = strap.problem { throw PolyCoreError.invalidOperation(problem) }
        return strap
    }

    private static func color(_ text: String?, _ key: String) throws -> SIMD3<Double>? {
        guard let text else { return nil }
        let digits = text.hasPrefix("#") ? text.dropFirst() : text[...]
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { throw PolyCoreError.invalidOperation("The color for \(key) has to look like #6b4a2f.") }
        func linear(_ shift: UInt32) -> Double { let c = Double(value >> shift & 255) / 255; return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return [linear(16), linear(8), linear(0)]
    }
}

public extension DocumentSnapshot {
    /// What a script or an agent asks for: a ready set, one strap that is added or changed, or straps that come off. One undo step.
    func strapChange(on wearer: ObjectID, set: StrapSet? = nil, edit: StrapEdit? = nil, target: ObjectID? = nil, remove: Bool = false) throws -> (command: DocumentCommand, straps: [ObjectID]) {
        let old = target.flatMap { objects[$0] }
        if let target, old != nil, wearer != self.wearer(ofStrap: target) { throw PolyCoreError.invalidOperation("“\(old?.name ?? "")” is not a strap that this character wears.") }
        if remove {
            guard set == nil, edit == nil else { throw PolyCoreError.invalidOperation("Remove straps on their own, without a set or settings.") }
            let gone = old == nil ? straps(on: wearer) : [target!]
            guard target == nil || old != nil, !gone.isEmpty else { throw PolyCoreError.invalidOperation("There is no such strap to remove.") }
            return (.batch(commands: [.deleteObjects(objectIDs: gone, keepChildren: true)], label: gone.count == 1 ? "Remove Strap" : "Remove Straps"), [])
        }
        if let set {
            guard edit == nil, target == nil else { throw PolyCoreError.invalidOperation("Add a set on its own. Then change its straps one by one.") }
            let made = try strapSetCommand(set, on: wearer)
            return (made.command, made.objects)
        }
        guard let edit else { throw PolyCoreError.invalidOperation("Name a set (\(StrapSet.allCases.map(\.rawValue).joined(separator: ", "))), or give the settings of a strap.") }
        if old != nil, edit.name != nil { throw PolyCoreError.invalidOperation("name is for a new strap. Rename an existing one as any other object.") }
        let made = try strapCommand(edit.applied(to: old?.strap), on: wearer, replacing: old?.id, objectID: target ?? ObjectID(), name: edit.name)
        return (made.command, [made.objectID])
    }

    /// Each strap for a reply, with everything that can be set.
    func strapReport(_ ids: [ObjectID]) -> [(id: ObjectID, name: String, triangles: Int, strap: Strap, hooks: [String])] {
        ids.compactMap { id in
            guard let object = objects[id], let strap = object.strap, let data = object.kind.meshData, let mesh = meshes[data.meshID] else { return nil }
            var bones = Set<Int>()
            for pull in data.skinBinding?.vertexWeights.values.map({ $0 }) ?? [] { for k in 0..<4 where pull.weights[k] > 0 { bones.insert(Int(pull.jointIndices[k])) } }
            let joints = data.skinBinding.flatMap { skeletons[$0.skeletonID]?.joints } ?? []
            return (id, object.name, mesh.triangleCount, strap, bones.sorted().filter(joints.indices.contains).map { joints[$0].name }.filter { $0.hasPrefix(Self.hookPrefix) })
        }
    }
}
