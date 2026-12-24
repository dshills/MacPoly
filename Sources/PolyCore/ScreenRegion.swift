import CoreGraphics
import Foundation
import simd

/// How a new pick changes what is selected already.
public enum SelectionCombine: String, CaseIterable, Sendable, Codable {
    case replace, add, subtract
}

/// The shape that a drag draws to select with.
public enum SelectionShape: String, CaseIterable, Sendable, Codable {
    case box, lasso, brush
}

/// A closed outline on the screen in logical points. Parts that it winds around are inside, also where a lasso crosses itself.
public struct ScreenRegion: Sendable, Equatable {
    public let points: [SIMD2<Double>]
    public let bounds: CGRect

    public init(outline: [SIMD2<Double>]) {
        points = outline.count > 64 ? ScreenRegion.thinned(outline) : outline
        guard let first = points.first else { bounds = .null; return }
        var low = first, high = first
        for p in points { low = simd_min(low, p); high = simd_max(high, p) }
        bounds = CGRect(x: low.x, y: low.y, width: high.x - low.x, height: high.y - low.y)
    }

    public init(rect: CGRect) {
        let a = SIMD2(Double(rect.minX), Double(rect.minY)), b = SIMD2(Double(rect.maxX), Double(rect.maxY))
        self.init(outline: [a, SIMD2(b.x, a.y), b, SIMD2(a.x, b.y)])
    }

    /// What a round brush covers on its way from one point to the next.
    public init(brushFrom start: SIMD2<Double>, to end: SIMD2<Double>, radius: Double) {
        let along = end - start, angle = simd_length(along) > 1e-9 ? atan2(along.y, along.x) : 0
        // Half a circle around the end, then half around the start.
        self.init(outline: (0...16).map { end + radius * SIMD2(cos(angle - .pi / 2 + .pi * Double($0) / 16), sin(angle - .pi / 2 + .pi * Double($0) / 16)) }
            + (0...16).map { start + radius * SIMD2(cos(angle + .pi / 2 + .pi * Double($0) / 16), sin(angle + .pi / 2 + .pi * Double($0) / 16)) })
    }

    /// Drops points closer than half a point to the line between their neighbours.
    private static func thinned(_ points: [SIMD2<Double>]) -> [SIMD2<Double>] {
        var tolerance = 0.5, result = points
        repeat {
            var kept = [Bool](repeating: false, count: result.count), open = [(0, result.count - 1)]
            kept[0] = true
            kept[result.count - 1] = true
            while let (a, b) = open.popLast() {
                var far = tolerance, at = -1
                let span = result[b] - result[a], length = simd_length(span)
                for i in a + 1..<max(b, a + 1) {
                    let d = result[i] - result[a]
                    let away = length > 1e-9 ? abs(span.x * d.y - span.y * d.x) / length : simd_length(d)
                    if away > far { far = away; at = i }
                }
                if at > 0 { kept[at] = true; open.append((a, at)); open.append((at, b)) }
            }
            result = zip(result, kept).filter(\.1).map(\.0)
            tolerance *= 2
        } while result.count > 512
        return result
    }

    /// The parts of a horizontal line that lie inside, from left to right.
    public func spans(y: Double) -> [ClosedRange<Double>] {
        guard points.count > 2 else { return [] }
        var crossings: [(x: Double, turn: Int)] = []
        var a = points[points.count - 1]
        for b in points {
            if (a.y <= y) != (b.y <= y) {
                crossings.append((a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x), b.y > a.y ? 1 : -1))
            }
            a = b
        }
        crossings.sort { $0.x < $1.x }
        var result: [ClosedRange<Double>] = [], winding = 0, start = 0.0
        for crossing in crossings {
            if winding == 0 { start = crossing.x }
            winding += crossing.turn
            if winding == 0 { result.append(start...crossing.x) }
        }
        return result
    }

    public func contains(_ p: SIMD2<Double>) -> Bool {
        guard p.x >= bounds.minX, p.x <= bounds.maxX, p.y >= bounds.minY, p.y <= bounds.maxY else { return false }
        return spans(y: p.y).contains { $0.contains(p.x) }
    }

    public func intersects(segment a: SIMD2<Double>, _ b: SIMD2<Double>) -> Bool {
        if contains(a) || contains(b) { return true }
        var p = points.last ?? .zero
        for q in points {
            if Self.crosses(a, b, p, q) { return true }
            p = q
        }
        return false
    }

    public func intersects(triangle a: SIMD2<Double>, _ b: SIMD2<Double>, _ c: SIMD2<Double>) -> Bool {
        let low = simd_min(a, simd_min(b, c)), high = simd_max(a, simd_max(b, c))
        guard points.count > 2, low.x <= bounds.maxX, high.x >= bounds.minX, low.y <= bounds.maxY, high.y >= bounds.minY else { return false }
        if intersects(segment: a, b) || intersects(segment: b, c) || intersects(segment: c, a) { return true }
        // The whole region can lie inside a large triangle.
        let p = points[0]
        let signs = [Self.side(a, b, p), Self.side(b, c, p), Self.side(c, a, p)]
        return signs.allSatisfy { $0 >= 0 } || signs.allSatisfy { $0 <= 0 }
    }

    private static func side(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ p: SIMD2<Double>) -> Double {
        (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
    }

    private static func crosses(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ p: SIMD2<Double>, _ q: SIMD2<Double>) -> Bool {
        side(a, b, p) * side(a, b, q) <= 0 && side(p, q, a) * side(p, q, b) <= 0 && simd_distance_squared(p, q) > 0
            && min(a.x, b.x) <= max(p.x, q.x) && min(p.x, q.x) <= max(a.x, b.x)
            && min(a.y, b.y) <= max(p.y, q.y) && min(p.y, q.y) <= max(a.y, b.y)
    }
}

public extension SelectionState {
    mutating func combine(objects ids: [ObjectID], _ way: SelectionCombine) {
        activePlacementID = nil
        switch way {
        case .replace: selectedObjectIDs = ids
        case .add: selectedObjectIDs += ids.filter { !selectedObjectIDs.contains($0) }
        case .subtract:
            let gone = Set(ids)
            selectedObjectIDs.removeAll { gone.contains($0) }
        }
        if way != .subtract || activeObjectID.map({ !selectedObjectIDs.contains($0) }) != false { activeObjectID = selectedObjectIDs.last }
    }

    mutating func combine(components found: [(object: ObjectID, ids: Set<UInt64>)], _ way: SelectionCombine) {
        if way == .replace { clearComponentSelection() }
        for (object, ids) in found where !ids.isEmpty {
            var parts = components(for: object)
            if way == .subtract { parts[domain].subtract(ids) } else { parts[domain].formUnion(ids) }
            if way != .subtract { parts.active = ids.min() }
            else if parts.active.map({ !parts[domain].contains($0) }) == true { parts.active = parts[domain].min() }
            setComponents(parts, for: object)
        }
        let hits = found.filter { !$0.ids.isEmpty }
        if way != .subtract, let first = hits.first, !hits.contains(where: { $0.object == activeObjectID }) { focusComponents(on: first.object) }
    }
}

public extension DocumentSnapshot {
    /// What a lasso over the picture of a camera touches: whole objects, or the parts of one mesh. Hidden things stay out.
    /// A part counts when one of its points, or its middle, lies inside and nothing covers it.
    func parts(inside region: ScreenRegion, viewProjection: simd_double4x4, viewport: SIMD2<Double>, eye: SIMD3<Double>,
               object: ObjectID? = nil, domain: ComponentDomain = .face, covered: Bool = false) throws -> [(object: ObjectID, ids: Set<UInt64>)] {
        let shown = objectOrder.filter { effectiveViewportVisible(objectID: $0) && objects[$0]?.kind.meshData != nil }
        let surfaces: [MeshSurfaceIndex] = covered ? [] : try shown.compactMap { id in
            guard let mesh = objects[id]?.kind.meshData.flatMap({ meshes[$0.meshID] }), mesh.faceCount > 0 else { return nil }
            let visible = mesh.hasHiddenFaces ? try mesh.hidingSculptedFaces() : mesh
            return try visible.makeSurfaceIndex(targetToSource: worldMatrix(objectID: id), documentID: documentID).get()
        }
        func isInside(_ point: SIMD3<Double>) -> Bool {
            guard let place = CameraMath.project(worldPoint: point, viewProjection: viewProjection, viewportSize: viewport),
                  (0...1).contains(place.z), region.contains(SIMD2(place.x, place.y)),
                  let ray = CameraMath.screenRay(screenPoint: SIMD2(place.x, place.y), inverseViewProjection: viewProjection.inverse, viewportSize: viewport),
                  let direction = ray.direction.normalized() else { return false }
            let distance = simd_dot(point - ray.origin, direction)
            return !surfaces.contains { surface in
                surface.raycast(origin: ray.origin, direction: direction).map { $0.distance < distance * (1 - 1e-5) - 1e-6 } ?? false
            }
        }
        var result: [(object: ObjectID, ids: Set<UInt64>)] = []
        for id in object.map({ [$0] }) ?? shown {
            guard let mesh = objects[id]?.kind.meshData.flatMap({ meshes[$0.meshID] }) else { continue }
            let world = worldMatrix(objectID: id), visible = mesh.visibleComponents()
            var places: [UInt64: SIMD3<Double>] = [:], inside: Set<UInt64> = []
            for vertex in mesh.vertices where visible?.vertices.contains(vertex.id) != false {
                let place = world.transformPoint(SIMD3<Double>(pgVec3d: vertex.position))
                places[vertex.id] = place
                if isInside(place) { inside.insert(vertex.id) }
            }
            var ids = domain == .vertex ? inside : []
            if domain == .edge {
                for edge in mesh.edges where visible?.edges.contains(edge.id) != false {
                    guard let a = places[edge.v0], let b = places[edge.v1] else { continue }
                    if inside.contains(edge.v0) || inside.contains(edge.v1) || isInside((a + b) / 2) { ids.insert(edge.id) }
                }
            } else if domain == .face {
                // The points of a face can belong to a neighbor in front, so only its middle counts.
                for face in mesh.faces where visible?.faces.contains(face.id) != false {
                    if isInside(world.transformPoint(mesh.faceCenter(faceID: face.id))) { ids.insert(face.id) }
                }
            }
            if object != nil || !ids.isEmpty || !inside.isEmpty { result.append((id, ids)) }
        }
        return result
    }
}
