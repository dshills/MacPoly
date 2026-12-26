import Foundation
import PolyCore

/// Adds a figure that looks good at once: a drawn one comes with hair that swings in its moves.
public enum NewFigure {
    /// The hair of a new drawn figure, unless somebody chooses another.
    public static let usualHair = LayeredCut.layered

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
