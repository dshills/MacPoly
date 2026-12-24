import Foundation
import simd

/// A complete affine inverse. Rotated nonuniform scales need not have a TRS inverse.
public struct ChildOfInverse: Hashable, Codable, Sendable {
    public let values: [Double]
    public static let identity = ChildOfInverse(unchecked: [1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1])

    private init(unchecked: [Double]) { values = unchecked }

    public init(values: [Double]) throws {
        guard values.count == 16, values.allSatisfy(\.isFinite),
              values[3] == 0, values[7] == 0, values[11] == 0, values[15] == 1 else {
            throw PolyCoreError.invalidOperation("Carried By requires a finite affine inverse in column order.")
        }
        self.init(unchecked: values)
        let m = matrix
        func unit(_ column: Int) -> SIMD3<Double> {
            simd_normalize(SIMD3(m[column].x, m[column].y, m[column].z))
        }
        let normalized = simd_double3x3(columns: (unit(0), unit(1), unit(2)))
        guard abs(simd_determinant(normalized)) > 1e-12, m.inverse.isFinite else {
            throw PolyCoreError.invalidOperation("The Carried By inverse is singular or ill-conditioned.")
        }
    }

    public init(targetWorld: simd_double4x4) throws {
        let inv = targetWorld.inverse
        guard inv.isFinite, targetWorld.isFinite, abs(inv[0].w) < 1e-10, abs(inv[1].w) < 1e-10,
              abs(inv[2].w) < 1e-10, abs(inv[3].w - 1) < 1e-10 else {
            throw PolyCoreError.invalidOperation("Cannot set the Carried By inverse from a singular target.")
        }
        var entries = [Double]()
        for i in 0..<4 { entries += [inv[i].x, inv[i].y, inv[i].z, i == 3 ? 1 : 0] }
        try self.init(values: entries)
    }

    public var matrix: simd_double4x4 {
        func column(_ i: Int) -> SIMD4<Double> { [values[i], values[i+1], values[i+2], values[i+3]] }
        return simd_double4x4(columns: (column(0), column(4), column(8), column(12)))
    }

    public init(from decoder: Decoder) throws {
        try self.init(values: decoder.singleValueContainer().decode([Double].self))
    }

    public func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        try box.encode(values)
    }
}

public extension ObjectConstraintKind {
    var dependency: ObjectID? {
        switch self {
        case .trackTo(let id, _, _), .copyLocation(let id, _, _, _, _), .copyRotation(let id, _, _, _),
             .copyScale(let id, _, _, _), .orbitAround(let id, _, _, _, _): id
        case .followCurve(let id, _, _, _), .childOf(let id, _): id
        // The skeleton itself is no object. See `FollowNode`.
        case .attachToBone(let attachment): attachment.bone.characterID
        case .limitLocation, .limitRotation, .followPath: nil
        case .rule(let rule): rule.target
        }
    }
}

public extension DocumentSnapshot {
    /// Keep Child Of references resolvable even while muted. Dynamic influence
    /// can add edges during playback, so the evaluator also checks every pose.
    @discardableResult
    func validateChildOf() throws -> Bool {
        var roots = [ObjectID]()
        for obj in objects.values {
            for c in obj.constraints {
                guard case .childOf(let target, _) = c.kind else { continue }
                guard objects[target] != nil else {
                    throw PolyCoreError.invalidOperation("The object that carries ‘\(obj.name)’ through ‘\(c.shownName)’ is gone. Choose another object there, or remove ‘\(c.shownName)’.")
                }
                guard target != obj.id else { throw PolyCoreError.invalidOperation("‘\(obj.name)’ cannot carry itself. Choose another object for ‘\(c.shownName)’.") }
                guard (0...1).contains(c.influence) else { throw PolyCoreError.invalidOperation("Set the influence of ‘\(c.shownName)’ on ‘\(obj.name)’ between 0 and 1.") }
                roots.append(obj.id)
            }
        }
        guard !roots.isEmpty else { return false }
        var done = Set<ObjectID>()
        var visiting = [ObjectID: Int]()
        var path = [ObjectID]()
        for root in roots where !done.contains(root) {
            var pending: [(ObjectID, Bool)] = [(root, false)]
            while let (id, exit) = pending.popLast() {
                if exit {
                    done.insert(id)
                    visiting[id] = nil
                    path.removeLast()
                    continue
                }
                guard !done.contains(id), let obj = objects[id] else { continue }
                if let index = visiting[id] {
                    let names = (Array(path[index...]) + [id]).compactMap { objects[$0]?.name }
                    throw PolyCoreError.invalidOperation("These follow each other in a circle: " + names.joined(separator: " → "))
                }
                guard Set(obj.constraints.map(\.id)).count == obj.constraints.count else {
                    throw PolyCoreError.invalidOperation("Duplicate constraint ID on ‘\(obj.name)’.")
                }
                visiting[id] = path.count
                path.append(id)
                pending.append((id, true))
                for c in obj.constraints.reversed() where c.enabled && c.influence > 0 {
                    for target in c.dependencies { pending.append((target, false)) }
                }
                if let parent = obj.parentID { pending.append((parent, false)) }
            }
        }
        return true
    }
}
