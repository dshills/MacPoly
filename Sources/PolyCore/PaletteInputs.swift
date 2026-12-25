import Foundation
import simd

/// Color settings of geometry nodes that follow the palette, such as the walls of a building.
public extension GeometryNodeGraph {
    /// Sets what this object uses for an input. A color chosen by hand no longer follows the palette. Nil returns to the default.
    mutating func choose(_ value: NodeValue?, for id: String) {
        inputValues[id] = value
        inputColors[id] = nil
    }

    /// Lets a color input follow a palette color from now on.
    mutating func follow(_ slot: Int, of palette: ProjectPalette, for id: String) throws {
        guard let input = inputs.first(where: { $0.id == id }), input.kind == .color, case .color(let now) = value(of: input) else {
            throw PolyCoreError.invalidOperation("Only a color can follow the palette.")
        }
        guard let paint = palette.paint(slot: slot) else { throw PolyCoreError.invalidOperation("This color is no longer in the palette.") }
        inputValues[id] = .color(SIMD4(paint.color, now.w))
        inputColors[id] = slot
    }

    /// The graph in the colors of a palette. What followed a color that has gone keeps its look. Without a palette nothing follows.
    internal func following(_ palette: ProjectPalette?) -> GeometryNodeGraph {
        var next = self
        for (id, slot) in inputColors {
            guard let palette, (try? next.follow(slot, of: palette, for: id)) != nil else { next.inputColors[id] = nil; continue }
        }
        return next
    }
}

public extension DocumentSnapshot {
    /// Lets a color input of an object's graph follow a palette color, in one undo step.
    func followingPaletteColor(_ slot: Int, input id: String, of object: ObjectID) throws -> DocumentCommand {
        guard let palette else { throw PolyCoreError.invalidOperation("Make a palette first.") }
        guard var graph = objects[object]?.kind.meshData?.geometryGraph else { throw PolyCoreError.invalidOperation("This object has no geometry nodes.") }
        try graph.follow(slot, of: palette, for: id)
        return .setGeometryGraph(objectID: object, graph: graph)
    }

    internal func recoloringGraphs(_ change: (GeometryNodeGraph) throws -> GeometryNodeGraph) rethrows -> [ObjectID: SceneObject] {
        var next = objects
        for (id, object) in objects {
            guard var data = object.kind.meshData, let graph = data.geometryGraph else { continue }
            let made = try change(graph)
            guard made != graph else { continue }
            data.geometryGraph = made
            next[id]?.kind = .mesh(data)
        }
        return next
    }
}

extension ProjectPalette {
    /// Adds the colors that a graph offers as settings, under the names of those settings. The same color under the same name is
    /// shared, so a street needs its walls only once. `left` gets the names of colors that found no room.
    mutating func join(_ graph: GeometryNodeGraph, owner: String, left: inout [String]) throws -> GeometryNodeGraph {
        var next = graph
        for input in graph.inputs where input.kind == .color && graph.inputColors[input.id] == nil {
            guard case .color(let c) = graph.value(of: input), c.min() >= 0, c.max() <= 1 else { continue }
            let color = SIMD3(c.x, c.y, c.z)
            let name = input.name.trimmingCharacters(in: .whitespacesAndNewlines), short = name.isEmpty || name.utf8.count > 90 ? Self.word(for: color) : name
            // ‘Walls’, ‘Walls 2’ and so on.
            let known = colors.first { swatch in
                swatch.name.lowercased().hasPrefix(short.lowercased()) && paint(slot: swatch.slot).map { simd_abs($0.color - color).max() < 1e-6 } == true
            }
            guard known != nil || colors.count < Self.maximumColors else {
                if !left.contains("\(owner) \(name)") { left.append("\(owner) \(name)") }
                continue
            }
            try next.follow(try known?.slot ?? add(short, .init(color: color)), of: self, for: input.id)
        }
        return next
    }
}
