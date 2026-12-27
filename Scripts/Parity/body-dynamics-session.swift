// An isolated Studio history check. No windows, event injection or drawing.
import SwiftUI
import PolyCore
import PolyEvaluation
@testable import MacPoly

@main @MainActor struct DynamicsHistory {
    static func main() throws {
        let studio = CharacterStudioSession()
        defer { studio.stop() }
        studio.recipe = StudioCharacter(.theo)
        studio.recipe.fittings.outerwear = .jacket
        let binding = studio.field(\.breastDynamics)
        let legacy = studio.recipe
        binding.wrappedValue = BreastDynamics()
        let linked = studio.recipe
        var value = binding.wrappedValue!
        value.right = value.left
        binding.wrappedValue = value
        let split = studio.recipe
        studio.editing(true)
        for hz in [3.5, 4.0, 5.0, 4.5] {
            value.right?.frequency = hz
            binding.wrappedValue = value
        }
        studio.editing(false)
        let dragged = studio.recipe
        precondition(dragged.breastDynamics?.right?.frequency == 4.5)
        precondition(dragged.breastDynamics?.left == linked.breastDynamics?.left)
        studio.undo()
        precondition(studio.recipe == split)
        studio.editing(true)
        value.shape.projection = 0.5
        binding.wrappedValue = value
        precondition(studio.recipe != split)
        studio.cancelDynamicsGesture()
        studio.editing(false)
        precondition(studio.recipe == split)
        studio.redo()
        precondition(studio.recipe == dragged)
        var number = binding.wrappedValue!
        number.right?.frequency = 6.25
        binding.wrappedValue = number
        let entered = studio.recipe
        precondition(entered.breastDynamics == number)
        let read = try StudioCharacter.read(entered.encoded())
        precondition(read.breastDynamics == number)
        for previous in [dragged, split, linked, legacy] {
            studio.undo()
            precondition(studio.recipe == previous)
        }
        print("Passed add, unlink, right drag, undo, cancel, redo, numeric commit and recipe round trip.")
    }
}
