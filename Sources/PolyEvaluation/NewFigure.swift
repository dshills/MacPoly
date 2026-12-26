import Foundation
import PolyCore
import simd

/// Adds a figure that looks good at once: a drawn one comes with hair that swings in its moves.
public enum NewFigure {
    /// The hair of a new drawn figure, unless somebody chooses another.
    public static let usualHair = LayeredCut.layered

    /// Try the center and then alternate sides of the row. Keep the rest pose
    /// clear of the starter cube and leave floors available for standing on.
    public static func freePlace(height: Double, long: Double? = nil, turn: Double = 0,
                                 among taken: [BoundingBox3d], in scene: DocumentSnapshot) -> SIMD3<Double> {
        let obstacles = taken.filter { $0.isValid && $0.max.y > 0.05 && $0.min.y < height }
        guard !obstacles.isEmpty else { return .zero }
        let halfWidth = height * (long == nil ? 0.54 : 0.35), halfDepth = (long ?? height * 0.5) / 2
        let angle = turn * .pi / 180, c = abs(cos(angle)), s = abs(sin(angle))
        let x = c * halfWidth + s * halfDepth, z = s * halfWidth + c * halfDepth
        let room = BoundingBox3d(min: [-x, 0, -z], max: [x, height, z])
        guard obstacles.contains(where: { -x < $0.max.x && x > $0.min.x && -z < $0.max.z && z > $0.min.z }) else { return .zero }

        // Separate silhouettes along the horizontal camera axis. A row along
        // world X alone can put a small animal completely behind the cube.
        var right = SIMD3<Double>(1, 0, 0)
        if let camera = scene.renderSettings.activeCameraID {
            let axis = scene.worldMatrix(objectID: camera).columns.0
            let horizontal = SIMD3(axis.x, 0, axis.z)
            if simd_length_squared(horizontal) > 1e-8 { right = simd_normalize(horizontal) }
        }
        let half = simd_dot(room.extents, simd_abs(right)) / 2
        let spans = obstacles.map { box -> ClosedRange<Double> in
            let mid = simd_dot(box.center, right)
            let radius = simd_dot(box.extents, simd_abs(right)) / 2 + half
            return (mid - radius)...(mid + radius)
        }
        for step in 1...30 {
            for side in [1.0, -1] {
                let offset = Double(step) * side * height * 0.2
                if !spans.contains(where: { $0.contains(offset) }) { return offset * right }
            }
        }
        return RestingPlace.offset(for: room, among: obstacles)
    }

    public struct Made: Sendable {
        public let command: DocumentCommand
        public let skeletonID: SkeletonID
        public let moves: [MadeMove]
        public let hairID: ObjectID?
    }

    /// One undo step. Without `hair`, or with a natural face, the figure has its painted hair only.
    public static func add(_ body: CharacterBody, name: String, objectID: ObjectID = ObjectID(), at place: SIMD3<Double> = .zero, turn: Double = 0, expressions: Bool = true, blinks: Bool = true,
                           moves: HumanMoveSettings = .init(), hair: LayeredCut? = usualHair, to scene: DocumentSnapshot) throws -> Made {
        let made = try scene.characterCommand(body, name: name, objectID: objectID, at: place, turn: turn, expressions: expressions, blinks: blinks, moves: moves)
        guard let hair, body.face.style == .anime else { return Made(command: made.command, skeletonID: made.skeletonID, moves: made.moves, hairID: nil) }
        func next(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
            var next = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
            next.revision = scene.revision
            return next
        }
        let bald = try next(made.command, scene), locks = try bald.drawnHairCommand(hair, on: objectID)
        let done = try next(HairMotion.adding(to: locks.command, of: made.skeletonID, in: bald), bald)
        return Made(command: scene.change(to: done, label: "Add \(name)"), skeletonID: made.skeletonID, moves: made.moves, hairID: locks.objectID)
    }
}
