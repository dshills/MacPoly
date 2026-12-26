import Foundation
import simd

/// Turns the line of a hand into a calm path that lies on what it was drawn on.
public struct DrawnStroke: Sendable {
    public struct Sample: Sendable, Hashable {
        public var position: SIMD3<Double>
        /// Points away from the surface. Nil where the hand was beside everything.
        public var normal: SIMD3<Double>?
        public init(_ position: SIMD3<Double>, normal: SIMD3<Double>? = nil) { self.position = position; self.normal = normal }
    }

    public struct Settings: Sendable, Hashable {
        /// 0 follows the hand closely, 1 draws long, quiet bends.
        public var calm = 0.5
        /// The length in meters over which the thing bends well: long for a fence, short for a vine.
        public var habit = 0.15
        /// How far the path stays above the surface.
        public var lift = 0.0
        /// The path carries the direction of the surface. Off for things that stand upright.
        public var hugs = true
        public init() {}
    }

    /// Finds the surface near a point, along the line through it in the direction given.
    public typealias Surface = (_ point: SIMD3<Double>, _ normal: SIMD3<Double>, _ reach: Double) -> CurveDrawing.Hit?

    /// `grain` is the length of one point of the screen where the stroke was drawn, or 0 for places given as numbers.
    public static func path(_ samples: [Sample], grain: Double = 0, settings: Settings, surface: Surface) throws -> CurveSource {
        guard samples.count <= CurveFit.sampleLimit else {
            throw PolyCoreError.invalidOperation("This stroke has more than \(CurveFit.sampleLimit) samples. Draw it in shorter strokes.")
        }
        guard samples.allSatisfy({ $0.position.isFinite && $0.normal?.isFinite != false }), grain.isFinite, grain >= 0,
              settings.calm.isFinite, settings.habit.isFinite, settings.habit > 0, settings.lift.isFinite else {
            throw PolyCoreError.invalidOperation("The stroke has a place that is not a number.")
        }
        var kept: [Sample] = []
        for sample in samples where kept.last.map({ simd_distance($0.position, sample.position) > 1e-6 }) ?? true { kept.append(sample) }
        var along = [0.0]
        for (a, b) in zip(kept, kept.dropFirst()) { along.append(along.last! + simd_distance(a.position, b.position)) }
        guard kept.count > 1, let length = along.last, length.isFinite, length > max(1e-5, grain * 4) else {
            throw PolyCoreError.invalidOperation("The stroke is too short. Drag a longer line.")
        }

        let calm = min(1, max(0, settings.calm))
        // The shake of a hand is about as wide on every screen, so a far view needs more steadying than a close one.
        let wide = min(length / 4, 2 * calm * max(settings.habit, grain * 14))
        let count = min(1_200, max(8, Int((length / max(wide / 5, length / 1_200, 1e-6)).rounded(.up))))
        let step = length / Double(count)
        var row = 0
        var line: [Sample] = (0...count).map { i in
            let at = min(length, Double(i) * step)
            while row + 2 < along.count, along[row + 1] < at { row += 1 }
            let a = kept[row], b = kept[row + 1], t = min(1, max(0, (at - along[row]) / (along[row + 1] - along[row])))
            let normal: SIMD3<Double>? = switch (a.normal, b.normal) {
            case (let u?, let v?): (u * (1 - t) + v * t).normalized() ?? u
            case (let u, let v): t < 0.5 ? u : v
            }
            return Sample(simd_mix(a.position, b.position, SIMD3(repeating: t)), normal: normal)
        }
        if wide > step * 0.5 { line = smoothed(line, reach: wide / step) }

        // Smoothing cuts corners, through a wall or into the air. Go back to the surface everywhere.
        let search = max(wide * 1.5, settings.habit, grain * 20)
        for i in line.indices {
            guard let normal = line[i].normal, let hit = surface(line[i].position, normal, search), hit.point.isFinite, var out = hit.normal.normalized() else { continue }
            // Thin walls answer with either side.
            if simd_dot(out, normal) < 0 { out = -out }
            line[i].position = hit.point
            line[i].normal = out
        }
        // Around an edge the direction turns over a short way instead of at once.
        let turned = smoothed(line, reach: max(1, min(6, settings.habit / step * 0.3)))
        for i in line.indices where line[i].normal != nil { line[i].normal = turned[i].normal }
        for i in line.indices { if let normal = line[i].normal { line[i].position += normal * settings.lift } }

        let tolerance = max(grain * 0.8, wide * 0.05, settings.habit * 0.02, length * 1e-5)
        let points = try CurveFit.bezier(line.map { CurvePoint($0.position) }, tolerance: tolerance, cornerDegrees: 80)
        var curve = CurveSource(points: points, basis: .bezier, bevelRadius: max(0.001, settings.habit * 0.1))
        if settings.hugs { try turn(&curve, toward: line) }
        try curve.validate()
        return curve
    }

    /// A weighted mean over the neighbours. Both ends stay where they are, because past an end the line goes on mirrored.
    private static func smoothed(_ line: [Sample], reach: Double) -> [Sample] {
        let last = line.count - 1, sigma = max(0.3, reach / 2), far = min(last, Int((sigma * 2.5).rounded(.up)))
        guard far > 0 else { return line }
        let weights = (0...far).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }
        func place(_ i: Int) -> SIMD3<Double> {
            i < 0 ? line[0].position * 2 - line[-i].position : i > last ? line[last].position * 2 - line[2 * last - i].position : line[i].position
        }
        return line.indices.map { i in
            var sum = line[i].position, total = 1.0, normal = line[i].normal ?? .zero
            for k in 1...far {
                sum += (place(i - k) + place(i + k)) * weights[k]
                total += 2 * weights[k]
                normal += ((line[max(0, i - k)].normal ?? .zero) + (line[min(last, i + k)].normal ?? .zero)) * weights[k]
            }
            return Sample(sum / total, normal: line[i].normal == nil ? nil : normal.normalized() ?? line[i].normal)
        }
    }

    /// Tilts every point so that the normal of the curve is the normal of the surface.
    private static func turn(_ curve: inout CurveSource, toward line: [Sample]) throws {
        let density = 16, frames = try curve.frames(samplesPerSegment: density)
        guard frames.count == (curve.points.count - 1) * density + 1 else { return }
        var before = 0.0, row = 0
        for i in curve.points.indices {
            let place = curve.points[i].position, frame = frames[i * density]
            // The points of the curve are places of the line, in the same order.
            var best = row
            for j in row..<line.count where simd_distance_squared(line[j].position, place) < simd_distance_squared(line[best].position, place) { best = j }
            row = best
            var tilt = before
            if let normal = line[best].normal, let want = (normal - frame.tangent * simd_dot(normal, frame.tangent)).normalized() {
                tilt = atan2(simd_dot(frame.tangent, simd_cross(frame.normal, want)), simd_dot(frame.normal, want))
                tilt += ((before - tilt) / (2 * .pi)).rounded() * 2 * .pi
            }
            if i == 0 { tilt = remainder(tilt, 2 * .pi) }
            curve.points[i].tilt = tilt
            before = tilt
        }
    }
}

// MARK: - Things to draw with

public extension GeometryNodeGroup {
    /// One path goes in and geometry comes out, so a stroke can become this.
    var canBeDrawn: Bool {
        incoming.count == 1 && incoming[0].type == .curve && outgoing.contains { $0.type == .geometry || $0.type == .curve }
    }
}

/// One thing to draw with, and how a stroke becomes it.
public struct DrawnPiece: Sendable, Hashable, Identifiable {
    public let group: GeometryNodeGroup
    /// The group and those inside it.
    public let source: [GeometryNodeGroup]
    public var id: NodeGroupID { group.id }
    public var name: String { group.name }
    public var ready: GeometryReadyGroup? { GeometryReadyGroup.allCases.first { $0.groupID == group.id } }

    public init(_ group: GeometryNodeGroup, from source: [GeometryNodeGroup]) throws {
        guard group.canBeDrawn else {
            throw PolyCoreError.invalidOperation("“\(group.name)” cannot be drawn. A group to draw with takes one curve and gives geometry.")
        }
        self.group = group
        self.source = source
    }

    /// Posts and other upright things stand on the ground. Everything else lies on what it is drawn on.
    public var stands: Bool {
        GeometryNodeGraph(groups: [group] + source.filter { $0.id != group.id }).groupsNeeded(by: group.id)
            .contains { $0.nodes.contains { $0.kind == .curveToPoints && $0.setting("upright") == .bool(true) } }
    }

    private func meters(_ key: String, values: [String: NodeValue]) -> Double? {
        guard let input = group.inputs.first(where: { $0.id == key || $0.name.lowercased() == key }) else { return nil }
        return (values[input.id] ?? input.value).floatValue
    }

    /// `size` 1 is the real size.
    public func stroke(calm: Double, size: Double, values: [String: NodeValue] = [:]) -> DrawnStroke.Settings {
        var result = DrawnStroke.Settings()
        result.calm = calm
        let upright = stands, thickness = meters("thickness", values: values)
        result.hugs = !upright
        result.habit = size * min(5, max(0.02, upright ? (meters("spacing", values: values) ?? 1) * 0.7 : (thickness ?? 0.03) * 5 + 0.1))
        result.lift = upright ? 0 : size * (thickness ?? 0) * 0.9
        return result
    }

    /// The settings for fewer triangles, from 0 to `steps` - 1.
    public static let steps = 3
    public func values(step: Int) -> [String: NodeValue] {
        guard let ready else { return [:] }
        let body = group.inputs
        return DrawnGroups.values(ready, step: step).filter { key, _ in body.contains { $0.id == key } }
    }
}

public extension DocumentSnapshot {
    /// What can be drawn with: the ready things first, then groups of this project and its library.
    func drawnPieces() -> [DrawnPiece] {
        let all = geometryGroupSource(), first: [GeometryReadyGroup] = [.rope, .vine, .woodFence]
        let ready = first.compactMap { one in all.first { $0.id == one.groupID } }, known = Set(first.map(\.groupID))
        return (ready + all.filter { !known.contains($0.id) }).compactMap { try? DrawnPiece($0, from: all) }
    }

    /// A group of `source`, ready to draw with here. Nothing changes here until the first stroke brings it along.
    func drawnPiece(_ id: NodeGroupID, from source: DocumentSnapshot) throws -> DrawnPiece {
        let own = GeometryNodeGraph(groups: source.geometryGroupSource()).groupsNeeded(by: id)
        guard let group = own.last else { throw LibraryError("This group is no longer in its project.") }
        let piece = try DrawnPiece(group, from: own)
        if source.documentID == documentID { return piece }
        if arrived(own) != nil {
            let all = geometryGroupSource()
            if let here = all.first(where: { $0.id == id }) { return try DrawnPiece(here, from: all) }
        }
        guard !source.readsHelpers(GeometryNodeGraph(using: own)) else {
            throw LibraryError("“\(group.name)” reads other objects of its project. Add it to an object here first, then draw with it.")
        }
        guard let fresh = separating(own), let mine = fresh.groups.first(where: { $0.id == fresh.id }) else { throw LibraryError("“\(group.name)” could not be brought in.") }
        return try DrawnPiece(mine, from: fresh.groups)
    }

    /// A new object that is a curve with the group on it. `path` is in the world.
    /// The object is scaled instead of the settings, so that all parts of the thing grow together.
    func drawing(_ piece: DrawnPiece, along path: CurveSource, size: Double = 1, values: [String: NodeValue] = [:], step: Int = 0,
                 named name: String? = nil, as object: ObjectID = .init(), mesh: MeshID = .init(), white: MaterialID = .init(), node: NodeID = .init()) throws -> DocumentCommand {
        guard size.isFinite, size >= 1e-3, size <= 1e3 else { throw PolyCoreError.invalidOperation("Use a size from 0.001 to 1000. 1 is the real size.") }
        guard let start = path.points.first?.position else { throw PolyCoreError.invalidOperation("The path has no points.") }
        let transform = Transform(translation: start, scale: SIMD3(repeating: size))
        var local = path
        func inside(_ p: SIMD3<Double>) -> SIMD3<Double> { (p - start) / size }
        for i in local.points.indices {
            local.points[i].position = inside(local.points[i].position)
            local.points[i].incoming = local.points[i].incoming.map(inside)
            local.points[i].outgoing = local.points[i].outgoing.map(inside)
        }
        local.bevelRadius /= size
        // The colors are on the points. Any material but a white one would darken them.
        let paper = MaterialResource(id: white, name: "Drawn Things", baseColorFactor: .one, metallicFactor: 0, roughnessFactor: 0.85)
        let known = materials.values.filter { $0.name == paper.name && $0.baseColorFactor == paper.baseColorFactor && $0.roughnessFactor == paper.roughnessFactor && $0.metallicFactor == 0 }
            .min { $0.id.uuidString < $1.id.uuidString }
        let taken = Set(objects.values.map(\.name))
        var free = name ?? piece.name, n = 2
        while name == nil, taken.contains(free) { free = "\(piece.name) \(n)"; n += 1 }
        let made = SceneObject(id: object, name: free, collectionID: sceneLayout?.activeScene?.placements.keys.sorted().first ?? rootCollectionID, transform: transform,
                               kind: .mesh(MeshObjectData(meshID: mesh, materialSlots: [known?.id ?? paper.id])))
        let start0: [DocumentCommand] = (known == nil ? [.createMaterial(material: paper)] : []) + [.addGeometry(object: made, source: .curve(local))]
        let with = try DocumentReducer.apply(command: .batch(commands: start0, label: "Draw"), to: self, selection: .init()).get().snapshot
        var graph = try with.addingGeometryGroup(piece.id, to: object, placement: .replace, values: piece.values(step: step).merging(values) { $1 }, node: node, from: piece.source)
        // Colors with these names in the palette are meant for it.
        if let palette {
            for input in graph.inputs where input.kind == .color {
                let key = input.targets.first?.key
                guard key.map({ values[$0] == nil }) ?? true, let color = palette.swatch(named: input.name) else { continue }
                try graph.follow(color.slot, of: palette, for: input.id)
            }
        }
        return .batch(commands: start0 + [.setGeometryGraph(objectID: object, graph: graph), .selectObjects(ids: [object])], label: "Draw \(piece.name)")
    }
}
