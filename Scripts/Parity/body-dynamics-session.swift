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
        let natural = try legacy.applyingDynamicsPreset(.naturalV1)
        try studio.addNaturalDynamics()
        precondition(studio.recipe == natural)
        try studio.addNaturalDynamics()
        studio.undo()
        precondition(studio.recipe == legacy)
        studio.redo()
        precondition(studio.recipe == natural)
        studio.undo()
        precondition(studio.recipe == legacy)
        print("Passed Natural v1, repeat without duplicate undo, redo and restore.")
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
        let stroke = [AnatomyMask.Stamp(side: .left, x: 0, y: 0, radius: 0.9, value: 0),
                      AnatomyMask.Stamp(side: .left, x: 0.15, y: 0, radius: 0.9, value: 0)]
        try studio.applyAnatomyMask(stroke, to: entered)
        let painted = studio.recipe
        precondition(painted.version == 3 && painted.breastDynamics?.mask == stroke)
        let reopened = try StudioCharacter.read(painted.encoded())
        precondition(reopened == painted)
        studio.undo()
        precondition(studio.recipe == entered && studio.canRedo)
        func mustRefuse(_ items: [AnatomyMask.Stamp]?, _ base: StudioCharacter) {
            do {
                try studio.applyAnatomyMask(items, to: base)
                fatalError("Accepted invalid paint")
            } catch { precondition(studio.recipe == entered && studio.canRedo) }
        }
        mustRefuse(nil, painted)
        mustRefuse([], entered)
        mustRefuse(Array(repeating: stroke[0], count: 257), entered)
        studio.redo()
        precondition(studio.recipe == painted)
        try studio.applyAnatomyMask([.init(side: .both, x: 0, y: 0, radius: 0.9, value: 0)], to: painted)
        let mirrored = studio.recipe
        let sample = try mirrored.breastDynamics!.maskInfluence(left: false, x: 0, y: 0)
        precondition(sample == 0)
        try studio.applyAnatomyMask(nil, to: mirrored)
        precondition(studio.recipe == entered && studio.recipe.version == 2)
        for previous in [mirrored, painted, entered] {
            studio.undo()
            precondition(studio.recipe == previous)
        }
        print("Passed multi-mark stroke, stale origin, empty/oversize refusal, redo, mirror, clear and v3 reopening.")
        for previous in [dragged, split, linked, legacy] {
            studio.undo()
            precondition(studio.recipe == previous)
        }
        let lower = studio.field(\.lowerBodyDynamics)
        lower.wrappedValue = .init()
        let base = studio.recipe
        studio.editing(true)
        for height in [0.44, 0.46, 0.48] { lower.wrappedValue?.seatHeight = height }
        studio.editing(false)
        let seated = studio.recipe
        precondition(seated.lowerBodyDynamics?.seatHeight == 0.48)
        studio.undo()
        precondition(studio.recipe == base)
        studio.redo()
        try studio.applyAnatomyMask(stroke, to: seated, region: .glutes)
        let marked = studio.recipe
        precondition(marked.lowerBodyDynamics?.glutes.mask == stroke && marked.lowerBodyDynamics?.thighs.mask == nil)
        do {
            try studio.applyAnatomyMask(stroke, to: seated, region: .thighs)
            fatalError("Accepted stale lower-body paint")
        } catch { precondition(studio.recipe == marked) }
        try studio.applyAnatomyMask(stroke, to: marked, region: .thighs)
        let both = try StudioCharacter.read(studio.recipe.encoded())
        precondition(both.version == 4 && both.lowerBodyDynamics?.thighs.mask == stroke)
        studio.editing(true)
        lower.wrappedValue?.thighs.left.frequency = 7
        studio.cancelDynamicsGesture()
        studio.editing(false)
        precondition(studio.recipe == both)
        for previous in [marked, seated, base, legacy] {
            studio.undo()
            precondition(studio.recipe == previous)
        }
        let upper = studio.field(\.upperBodyDynamics)
        upper.wrappedValue = .init()
        let torso = studio.recipe
        studio.editing(true)
        for amount in [0.1,0.25,0.7] { upper.wrappedValue?.breathAmount = amount }
        studio.editing(false)
        let breathing = studio.recipe
        precondition(breathing.upperBodyDynamics?.breathAmount == 0.7)
        studio.undo()
        precondition(studio.recipe == torso)
        studio.redo()
        upper.wrappedValue?.breathing = .hold
        let held = studio.recipe
        studio.editing(true)
        upper.wrappedValue?.waist.left.frequency = 7
        studio.cancelDynamicsGesture()
        studio.editing(false)
        precondition(studio.recipe == held)
        for region: DynamicsRegion in [.abdomen,.waist,.upperArms] {
            try studio.applyAnatomyMask(stroke, to: held, region: region)
            let saved = try StudioCharacter.read(studio.recipe.encoded())
            precondition(saved.version == 5 && saved == studio.recipe && region.mask(in: saved) == stroke)
            do {
                try studio.applyAnatomyMask(nil, to: held, region: region)
                fatalError("Accepted stale upper mask")
            } catch { precondition(studio.recipe == saved) }
            studio.undo()
            precondition(studio.recipe == held)
        }
        for previous in [breathing, torso, legacy] {
            studio.undo()
            precondition(studio.recipe == previous)
        }
        print("Passed upper pair masks, stale refusal, hold, breath slider, undo, cancel, redo and v5 reopening.")
        print("Passed seat slider, independent lower maps, stale paint rejection, cancel, undo and v4 reopening.")
        print("Passed add, unlink, right drag, undo, cancel, redo, numeric commit and recipe round trip.")
    }
}
