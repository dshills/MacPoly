import Foundation
import simd

/// Writes a small formula as field nodes.
private struct Formula {
    var sockets: [GeometryFieldSocket] = []
    var nodes: [GeometryFieldNode] = []

    mutating func socket(_ id: String, _ name: String, _ value: NodeValue) -> String {
        sockets.append(.init(id: id, name: name, value: value))
        nodes.append(.init(id, .input, key: id))
        return id
    }
    mutating func op(_ op: GeometryFieldOperation, _ inputs: [String: String] = [:], key: String? = nil, value: NodeValue? = nil) -> String {
        if let same = nodes.first(where: { $0.op == op && $0.inputs == inputs && $0.key == key && $0.value == value }) { return same.id }
        let id = "step\(nodes.count + 1)"
        nodes.append(.init(id, op, inputs: inputs, value: value, key: key))
        return id
    }
    mutating func number(_ x: Double) -> String { op(.constant, value: .float(x)) }
    mutating func color(_ c: SIMD3<Double>) -> String { op(.constant, value: .color(SIMD4(c, 1))) }
    mutating func stored(_ name: String, _ type: GeometryFieldType) -> String {
        let id = "step\(nodes.count + 1)"
        nodes.append(.stored(id, name, type))
        return id
    }
    mutating func position(_ part: GeometryFieldOperation) -> String { op(part, ["vector": op(.position)]) }
    mutating func times(_ a: String, _ b: String) -> String { op(.multiply, ["a": a, "b": b]) }
    mutating func plus(_ a: String, _ b: String) -> String { op(.add, ["a": a, "b": b]) }
    mutating func minus(_ a: String, _ b: String) -> String { op(.subtract, ["a": a, "b": b]) }
    mutating func below(_ a: String, _ b: String) -> String { op(.lessThan, ["a": a, "b": b]) }
    mutating func both(_ a: String, _ b: String) -> String { op(.and, ["a": a, "b": b]) }
    mutating func choose(_ condition: String, _ yes: String, _ no: String) -> String { op(.select, ["condition": condition, "a": yes, "b": no]) }
    func result(_ output: String, _ node: String) -> GeometryFieldProgram { .init(sockets: sockets, nodes: nodes, outputs: [output: node]) }

    /// A new place for every point.
    mutating func place(_ x: String, _ y: String, _ z: String) -> GeometryFieldProgram {
        let place = op(.combine, ["x": x, "y": y, "z": z])
        return result("position", place)
    }

    /// Stretches a shape of one meter and moves it.
    static func box(_ size: SIMD3<Double>, at middle: SIMD3<Double> = .zero) -> GeometryFieldProgram {
        var f = Formula(), axes: [String] = []
        for (i, part) in [GeometryFieldOperation.x, .y, .z].enumerated() {
            let place = f.position(part), size = f.number(size[i]), long = f.times(place, size), middle = f.number(middle[i])
            axes.append(f.plus(long, middle))
        }
        return f.place(axes[0], axes[1], axes[2])
    }

    /// The same color everywhere, as a setting.
    static func paint(_ color: SIMD3<Double>) -> GeometryFieldProgram {
        var f = Formula()
        let color = f.socket("color", "Color", .color(SIMD4(color, 1)))
        return f.result("value", color)
    }
}

/// A house front where every floor and every window can be different. Walls are split into cells, each cell stores what it
/// is, and the group “Window” runs once for every cell.
enum GeometryBuildingStarter {
    private typealias T = GeometryGraphInput.Target
    static let windowGroup = NodeGroupID(rawValue: UUID(uuid: (0x4D, 0x50, 0x47, 0x52, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 1, 3)))
    private static let paint = "Paint"
    private static let roofColor = SIMD3(0.07, 0.07, 0.08), doorColor = SIMD3(0.02, 0.12, 0.10), glassColor = SIMD3(0.03, 0.055, 0.09), litColor = SIMD3(1.0, 0.62, 0.20)

    static func graph() -> GeometryNodeGraph {
        var build = GeometryStarter.Builder()
        func wall(_ name: String, _ row: Double, side: Bool) -> NodeID {
            let cells = build.add("\(name) Cells", .primitiveGrid, 0, row, ["width": .float(1), "depth": .float(1), "segX": .int(side ? 3 : 5), "segZ": .int(5)])
            var f = Formula()
            let width = f.socket("width", "Width", .float(12)), depth = f.socket("depth", "Depth", .float(8))
            let floors = f.socket("floors", "Floors", .int(5)), height = f.socket("height", "Floor Height", .float(3.2))
            let half = f.number(0.5), across = f.position(.x), down = f.position(.z)
            let up = f.minus(half, down), tall = f.times(floors, height), y = f.times(up, tall)
            let program: GeometryFieldProgram
            if side {
                let zero = f.number(0), x = f.times(width, half), long = f.times(across, depth), z = f.minus(zero, long)
                program = f.place(x, y, z)
            } else {
                let x = f.times(across, width), z = f.times(depth, half)
                program = f.place(x, y, z)
            }
            let stand = build.add(name, .setPosition, 1, row, [:], program)
            build.link(cells, "Geometry", stand, "Geometry")
            return stand
        }
        let front = wall("Front Wall", 0, side: false), side = wall("Side Wall", 1, side: true)
        let half = build.add("Two Walls", .joinGeometry, 2, 0)
        let turned = build.add("Turn Around", .transform, 3, 1, ["rotationDegrees": .vec3(SIMD3(0, 180, 0))])
        let walls = build.add("Four Walls", .joinGeometry, 4, 0)
        build.link(front, "Geometry", half, "GeometryA")
        build.link(side, "Geometry", half, "GeometryB")
        build.link(half, "Geometry", turned, "Geometry")
        build.link(half, "Geometry", walls, "GeometryA")
        build.link(turned, "Geometry", walls, "GeometryB")

        func store(_ name: String, _ column: Double, _ program: GeometryFieldProgram, after: NodeID) -> NodeID {
            let node = build.add("Store \(name)", .storeValue, column, 0, ["name": .string(name)], program)
            build.link(after, "Geometry", node, "Geometry")
            return node
        }
        var f = Formula()
        let height = f.socket("height", "Floor Height", .float(3.2)), y = f.position(.y), level = f.op(.divide, ["a": y, "b": height]), whole = f.op(.floor, ["value": level])
        let floor = store("Floor", 5, f.result("value", whole), after: walls)

        f = Formula()
        do {
            // The middle cell of the front. With an even number of cells, the one right of the middle.
            let width = f.socket("width", "Width", .float(12)), count = f.socket("cells", "Front Windows", .int(5))
            let x = f.position(.x), share = f.op(.divide, ["a": x, "b": width]), place = f.times(share, count)
            let low = f.number(-0.25), high = f.number(0.75), right = f.below(low, place), left = f.below(place, high), middle = f.both(right, left)
            let out = f.op(.normal), ahead = f.op(.z, ["vector": out]), some = f.number(0.5), facing = f.below(some, ahead)
            let number = f.stored("Floor", .float), ground = f.below(number, some), here = f.both(middle, facing)
            _ = f.both(here, ground)
        }
        let doorProgram = f.result("value", f.nodes.last!.id)
        let door = store("Door", 6, doorProgram, after: floor)

        f = Formula()
        let seed = f.socket("seed", "Seed", .int(4)), share = f.socket("share", "Balconies", .float(0.3))
        var chance = f.op(.random, ["seed": seed])
        let chosen = f.below(chance, share), number = f.stored("Floor", .float), some = f.number(0.5), above = f.below(some, number), balconyHere = f.both(chosen, above)
        let balcony = store("Balcony", 7, f.result("value", balconyHere), after: door)

        f = Formula()
        // Counts from the other end of the same chance, so that lights and balconies do not go together.
        let lightSeed = f.socket("seed", "Seed", .int(4)), lights = f.socket("share", "Lights On", .float(0.35))
        chance = f.op(.random, ["seed": lightSeed])
        let one = f.number(1), rest = f.minus(one, chance), on = f.below(rest, lights)
        let light = store("Light", 8, f.result("value", on), after: balcony)

        f = Formula()
        let wallColor = f.socket("wall", "Walls", .color(SIMD4(0.50, 0.21, 0.12, 1))), groundColor = f.socket("ground", "Ground Floor", .color(SIMD4(0.33, 0.29, 0.23, 1)))
        let which = f.stored("Floor", .float), limit = f.number(0.5), ground = f.below(which, limit), color = f.choose(ground, groundColor, wallColor)
        let painted = store(paint, 9, f.result("value", color), after: light)

        let window = window()
        let windows = build.add("Window for Every Cell", .group, 9, 1)
        let i = build.nodes.count - 1
        build.nodes[i].group = window.id
        build.nodes[i].each = GeometryEachPart(.face, settings: [
            "cellWidth": .init(.width), "cellHeight": .init(.height),
            "door": .init(.stored, name: "Door"), "balcony": .init(.stored, name: "Balcony"), "light": .init(.stored, name: "Light")
        ], placed: true)
        build.link(light, "Geometry", windows, GeometryEachPart.port.id)

        let sheet = build.add("Roof Sheet", .primitiveGrid, 7, 2, ["width": .float(1), "depth": .float(1), "segX": .int(1), "segZ": .int(1)])
        f = Formula()
        let width = f.socket("width", "Width", .float(12)), depth = f.socket("depth", "Depth", .float(8)), floors = f.socket("floors", "Floors", .int(5))
        let tall = f.socket("height", "Floor Height", .float(3.2)), rx = f.position(.x), rz = f.position(.z)
        let roofX = f.times(rx, width), roofY = f.times(floors, tall), roofZ = f.times(rz, depth)
        let roof = build.add("Roof", .setPosition, 8, 2, [:], f.place(roofX, roofY, roofZ))
        let roofPaint = build.add("Roof Color", .storeValue, 9, 2, ["name": .string(paint)], Formula.paint(roofColor))
        let edge = build.add("Roof Edge", .meshEdgesToCurve, 9, 3, ["radius": .float(0.28)])
        let cornice = build.add("Cornice", .curveToMesh, 10, 3, ["sides": .int(4), "smooth": .bool(false)])
        let trim = build.add("Cornice Color", .storeValue, 11, 3, ["name": .string(paint)], Formula.paint(SIMD3(0.75, 0.70, 0.60)))
        let top = build.add("Roof and Cornice", .joinGeometry, 12, 2), body = build.add("Walls and Windows", .joinGeometry, 11, 0), all = build.add("Whole Building", .joinGeometry, 13, 0)
        build.link(sheet, "Geometry", roof, "Geometry")
        build.link(roof, "Geometry", roofPaint, "Geometry")
        build.link(roof, "Geometry", edge, "Geometry")
        build.link(edge, "Curve", cornice, "Curve")
        build.link(cornice, "Geometry", trim, "Geometry")
        build.link(roofPaint, "Geometry", top, "GeometryA")
        build.link(trim, "Geometry", top, "GeometryB")
        build.link(painted, "Geometry", body, "GeometryA")
        build.link(windows, window.outgoing[0].id, body, "GeometryB")
        build.link(body, "Geometry", all, "GeometryA")
        build.link(top, "Geometry", all, "GeometryB")

        f = Formula()
        let colors = f.stored(paint, .color)
        let show = build.add("Show the Colors", .storeValue, 14, 0, ["name": .string("Building Colors"), "pointColors": .bool(true)], f.result("value", colors))
        build.link(all, "Geometry", show, "Geometry")
        build.finish(show, column: 15)

        let frontCells = build.nodes[0].id, sideCells = build.nodes[2].id
        func fields(_ key: String, _ nodes: [NodeID]) -> [T] { nodes.map { T($0, .field, key: key) } }
        build.offer("width", "Width", .float(12), 2...200, fields("width", [front, side, door, roof]))
        build.offer("depth", "Depth", .float(8), 2...200, fields("depth", [front, side, roof]))
        build.offer("floors", "Floors", .int(5), 1...64, [T(frontCells, key: "segZ"), T(sideCells, key: "segZ")] + fields("floors", [front, side, roof]))
        build.offer("height", "Floor Height", .float(3.2), 2.4...20, fields("height", [front, side, floor, roof]))
        build.offer("front", "Front Windows", .int(5), 1...64, [T(frontCells, key: "segX")] + fields("cells", [door]))
        build.offer("side", "Side Windows", .int(3), 1...64, [T(sideCells, key: "segX")])
        build.offer("simple", "Low Detail", .bool(false), nil, [T(windows, key: "simple")])
        build.offer("windowWidth", "Window Width", .float(1.2), 0.3...10, [T(windows, key: "windowWidth")])
        build.offer("windowHeight", "Window Height", .float(1.7), 0.3...10, [T(windows, key: "windowHeight")])
        build.offer("panesAcross", "Panes Across", .int(2), 1...8, [T(windows, key: "panesAcross")])
        build.offer("panesDown", "Panes Down", .int(1), 1...8, [T(windows, key: "panesDown")])
        build.offer("balconies", "Balconies", .float(0.3), 0...1, fields("share", [balcony]))
        build.offer("lights", "Lights On", .float(0.35), 0...1, fields("share", [light]))
        build.offer("seed", "Different Every Time", .int(4), 0...9999, fields("seed", [balcony, light]))
        build.offer("wallColor", "Walls", .color(SIMD4(0.50, 0.21, 0.12, 1)), nil, fields("wall", [painted]), .color)
        build.offer("groundColor", "Ground Floor", .color(SIMD4(0.33, 0.29, 0.23, 1)), nil, fields("ground", [painted]), .color)
        build.offer("trimColor", "Frames and Trim", .color(SIMD4(0.75, 0.70, 0.60, 1)), nil, [T(windows, key: "trim")] + fields("color", [trim]), .color)
        build.offer("roofColor", "Roof", .color(SIMD4(roofColor, 1)), nil, fields("color", [roofPaint]), .color)
        build.offer("doorColor", "Door", .color(SIMD4(doorColor, 1)), nil, [T(windows, key: "doorColor")], .color)
        build.offer("glassColor", "Glass", .color(SIMD4(glassColor, 1)), nil, [T(windows, key: "glass")], .color)
        build.offer("litColor", "Lit Windows", .color(SIMD4(litColor, 1)), nil, [T(windows, key: "lit")], .color)
        let panels = ["simple": "Windows", "width": "Size", "depth": "Size", "floors": "Size", "height": "Size", "front": "Windows", "side": "Windows", "windowWidth": "Windows",
                      "windowHeight": "Windows", "panesAcross": "Windows", "panesDown": "Windows", "balconies": "Variety", "lights": "Variety", "seed": "Variety", "wallColor": "Colors", "groundColor": "Colors", "trimColor": "Colors",
                      "roofColor": "Colors", "doorColor": "Colors", "glassColor": "Colors", "litColor": "Colors"]
        for i in build.inputs.indices { build.inputs[i].panel = panels[build.inputs[i].id] }
        return GeometryNodeGraph(name: "Building", nodes: build.nodes, links: build.links, formatVersion: 2, inputs: build.inputs, groups: [window])
    }

    /// One cell of a wall: a window, a window with a balcony, or the front door. X runs along the wall, Y up and Z out of it.
    private static func window() -> GeometryNodeGroup {
        var build = GeometryStarter.Builder()
        func color(_ name: String, _ row: Double, _ column: Double, _ program: GeometryFieldProgram, _ from: NodeID) -> NodeID {
            let node = build.add(name, .storeValue, column, row, ["name": .string(paint)], program)
            build.link(from, "Geometry", node, "Geometry")
            return node
        }
        func join(_ name: String, _ column: Double, _ row: Double, _ a: NodeID, _ b: NodeID) -> NodeID {
            let node = build.add(name, .joinGeometry, column, row)
            build.link(a, "Geometry", node, "GeometryA")
            build.link(b, "Geometry", node, "GeometryB")
            return node
        }
        /// A sheet of glass with bars on all of its edges.
        func pane(_ name: String, _ row: Double, _ columns: Int, _ rows: Int, _ place: GeometryFieldProgram) -> (grid: NodeID, sheet: NodeID, bars: NodeID, program: GeometryFieldProgram) {
            let grid = build.add("\(name) Panes", .primitiveGrid, 0, row, ["width": .float(1), "depth": .float(1), "segX": .int(columns), "segZ": .int(rows)])
            let sheet = build.add(name, .setPosition, 1, row, [:], place)
            let lines = build.add("\(name) Lines", .meshEdgesToCurve, 2, row, ["radius": .float(0.06)])
            let bars = build.add("\(name) Bars", .curveToMesh, 3, row, ["sides": .int(4), "smooth": .bool(false), "capEnds": .bool(false)])
            build.link(grid, "Geometry", sheet, "Geometry")
            build.link(sheet, "Geometry", lines, "Geometry")
            build.link(lines, "Curve", bars, "Curve")
            return (grid, sheet, bars, place)
        }
        let trimColor = SIMD3(0.75, 0.70, 0.60)
        func box(_ name: String, _ row: Double, _ program: GeometryFieldProgram) -> NodeID {
            let cube = build.add("\(name) Block", .primitiveCube, 0, row, ["size": .float(1)]), shaped = build.add(name, .setPosition, 1, row, [:], program)
            build.link(cube, "Geometry", shaped, "Geometry")
            return shaped
        }
        func sized(_ body: (inout Formula, String, String) -> GeometryFieldProgram) -> GeometryFieldProgram {
            var f = Formula()
            let width = f.socket("width", "Window Width", .float(1.2)), height = f.socket("height", "Window Height", .float(1.7))
            return body(&f, width, height)
        }

        let glass = pane("Glass", 0, 2, 1, sized { f, width, height in
            let x = f.position(.x), down = f.position(.z), wide = f.times(x, width), zero = f.number(0), up = f.minus(zero, down), y = f.times(up, height), out = f.number(0.03)
            return f.place(wide, y, out)
        })
        let sill = box("Sill", 1, sized { f, width, height in
            let more = f.number(0.35), wide = f.plus(width, more), x0 = f.position(.x), x = f.times(x0, wide)
            let thick = f.number(0.12), y0 = f.position(.y), y1 = f.times(y0, thick), below = f.number(-0.5), base = f.times(height, below), y2 = f.plus(y1, base), drop = f.number(0.08), y = f.minus(y2, drop)
            let deep = f.number(0.32), z0 = f.position(.z), z1 = f.times(z0, deep), ahead = f.number(0.12), z = f.plus(z1, ahead)
            return f.place(x, y, z)
        })
        let slab = box("Balcony Floor", 2, sized { f, width, height in
            let more = f.number(0.9), wide = f.plus(width, more), x0 = f.position(.x), x = f.times(x0, wide)
            let thick = f.number(0.18), y0 = f.position(.y), y1 = f.times(y0, thick), below = f.number(-0.5), base = f.times(height, below), y2 = f.plus(y1, base), drop = f.number(0.2), y = f.minus(y2, drop)
            let deep = f.number(1.1), z0 = f.position(.z), z1 = f.times(z0, deep), ahead = f.number(0.55), z = f.plus(z1, ahead)
            return f.place(x, y, z)
        })
        // One flat strip of bars, folded around the three open sides.
        let railing = pane("Railing", 3, 12, 1, sized { f, width, height in
            let two = f.number(2), u = f.position(.x), t = f.times(u, two), low = f.number(-0.5), high = f.number(0.5)
            let along = f.op(.clamp, ["value": t, "low": low, "high": high]), more = f.number(0.8), wide = f.plus(width, more), x = f.times(along, wide)
            let v = f.position(.z), up = f.minus(high, v), tall = f.number(0.95), y1 = f.times(up, tall), base = f.times(height, low), y2 = f.plus(y1, base), drop = f.number(0.11), y = f.minus(y2, drop)
            let far = f.op(.absolute, ["value": t]), past0 = f.minus(far, high), zero = f.number(0), past = f.op(.maximum, ["a": past0, "b": zero])
            let front = f.number(1.04), back0 = f.times(past, two), back = f.times(back0, front), z = f.minus(front, back)
            return f.place(x, y, z)
        })
        func fromFloor(_ width: Double, _ height: Double, _ out: Double) -> GeometryFieldProgram {
            var f = Formula()
            let cell = f.socket("cellHeight", "Floor Height", .float(3.2)), x0 = f.position(.x), w = f.number(width), x = f.times(x0, w)
            let half = f.number(0.5), v = f.position(.z), up = f.minus(half, v), tall = f.number(height), y1 = f.times(up, tall), base = f.times(cell, half), y = f.minus(y1, base), z = f.number(out)
            return f.place(x, y, z)
        }
        let door = pane("Door", 4, 2, 1, fromFloor(1.7, 2.35, 0.03))
        var f = Formula()
        do {
            let cell = f.socket("cellHeight", "Floor Height", .float(3.2)), x0 = f.position(.x), w = f.number(2.5), x = f.times(x0, w)
            let y0 = f.position(.y), thick = f.number(0.16), y1 = f.times(y0, thick), half = f.number(0.5), base = f.times(cell, half), y2 = f.minus(y1, base), high = f.number(2.6), y = f.plus(y2, high)
            let z0 = f.position(.z), deep = f.number(1.1), z1 = f.times(z0, deep), ahead = f.number(0.5), z = f.plus(z1, ahead)
            _ = f.place(x, y, z)
        }
        let canopy = box("Canopy", 5, f.result("position", f.nodes.last!.id))
        f = Formula()
        do {
            let wide = f.socket("cellWidth", "Cell Width", .float(2.4)), cell = f.socket("cellHeight", "Floor Height", .float(3.2)), x0 = f.position(.x), x = f.times(x0, wide)
            let y0 = f.position(.y), thick = f.number(0.16), y1 = f.times(y0, thick), half = f.number(0.5), base = f.times(cell, half), y = f.plus(y1, base)
            let z0 = f.position(.z), deep = f.number(0.2), z = f.times(z0, deep)
            _ = f.place(x, y, z)
        }
        let band = box("Band above the Floor", 6, f.result("position", f.nodes.last!.id))

        f = Formula()
        let light = f.socket("light", "Light", .bool(false)), warm = f.socket("lit", "Lit", .color(SIMD4(litColor, 1))), dark = f.socket("glass", "Glass", .color(SIMD4(glassColor, 1))), shine = f.choose(light, warm, dark)
        let f0Shine = f.result("value", shine), glassPaint = color("Glass Color", 0, 4, f0Shine, glass.sheet)
        let bars = join("Bars and Sill", 4, 1, glass.bars, sill), trim = color("Frame Color", 1, 5, Formula.paint(trimColor), bars)
        let window = join("Window", 6, 0, glassPaint, trim)
        let slabColor = color("Balcony Color", 2, 4, Formula.paint(trimColor), slab), railColor = color("Railing Color", 3, 4, Formula.paint(SIMD3(0.025, 0.028, 0.035)), railing.bars)
        let balcony = join("Balcony", 6, 2, slabColor, railColor), withBalcony = join("Window and Balcony", 7, 1, window, balcony)
        let pick = build.add("Balcony?", .switchGeometry, 8, 0)
        build.link(window, "Geometry", pick, "GeometryA")
        build.link(withBalcony, "Geometry", pick, "GeometryB")
        let doorPaint = color("Door Color", 4, 4, Formula.paint(doorColor), door.sheet), frame = join("Door Frame and Canopy", 4, 5, door.bars, canopy)
        let frameColor = color("Door Frame Color", 5, 5, Formula.paint(trimColor), frame), entrance = join("Entrance", 7, 4, doorPaint, frameColor)
        let choice = build.add("Door?", .switchGeometry, 9, 0)
        build.link(pick, "Geometry", choice, "GeometryA")
        build.link(entrance, "Geometry", choice, "GeometryB")
        let bandColor = color("Band Color", 6, 5, Formula.paint(trimColor), band), full = join("With Band", 10, 0, choice, bandColor)

        // The same cell from a few flat pieces, for buildings far away and for games.
        func flat(_ name: String, _ row: Double, columns: Int = 1, _ program: GeometryFieldProgram) -> NodeID {
            let grid = build.add("\(name) Sheet", .primitiveGrid, 0, row, ["width": .float(1), "depth": .float(1), "segX": .int(columns), "segZ": .int(1)])
            let sheet = build.add(name, .setPosition, 1, row, [:], program)
            build.link(grid, "Geometry", sheet, "Geometry")
            return sheet
        }
        func upright(_ border: Double, _ out: Double) -> GeometryFieldProgram {
            sized { f, width, height in
                let more = f.number(border), wide = f.plus(width, more), high = f.plus(height, more), x0 = f.position(.x), x = f.times(x0, wide)
                let v = f.position(.z), zero = f.number(0), up = f.minus(zero, v), y = f.times(up, high), z = f.number(out)
                return f.place(x, y, z)
            }
        }
        let flatGlass = flat("Flat Glass", 7, upright(0, 0.04)), flatFrame = flat("Flat Frame", 8, upright(0.24, 0.02))
        let panels = flat("Balcony Panels", 9, columns: 4, railing.program), flatDoorFrame = flat("Flat Door Frame", 10, fromFloor(1.95, 2.48, 0.02))
        f = Formula()
        do {
            let wide = f.socket("cellWidth", "Cell Width", .float(2.4)), cell = f.socket("cellHeight", "Floor Height", .float(3.2)), x0 = f.position(.x), x = f.times(x0, wide)
            let v = f.position(.z), zero = f.number(0), up = f.minus(zero, v), thick = f.number(0.16), y1 = f.times(up, thick)
            let half = f.number(0.48), base = f.times(cell, half), y = f.plus(y1, base), z = f.number(0.03)
            _ = f.place(x, y, z)
        }
        let flatBand = flat("Flat Band", 11, f.result("position", f.nodes.last!.id))
        let flatGlassColor = color("Flat Glass Color", 7, 4, f0Shine, flatGlass), flatTrim = color("Flat Frame Color", 8, 5, Formula.paint(trimColor), flatFrame)
        let panelColor = color("Panel Color", 9, 4, Formula.paint(SIMD3(0.025, 0.028, 0.035)), panels)
        let flatWindow = join("Flat Window", 6, 7, flatGlassColor, flatTrim), plainBalcony = join("Plain Balcony", 6, 9, slabColor, panelColor)
        let flatWithBalcony = join("Flat Window and Balcony", 7, 8, flatWindow, plainBalcony)
        let flatPick = build.add("Plain Balcony?", .switchGeometry, 8, 7)
        build.link(flatWindow, "Geometry", flatPick, "GeometryA")
        build.link(flatWithBalcony, "Geometry", flatPick, "GeometryB")
        let flatDoorTrim = join("Flat Door Frame and Canopy", 4, 10, flatDoorFrame, canopy), flatDoorColor = color("Flat Door Frame Color", 10, 5, Formula.paint(trimColor), flatDoorTrim)
        let flatEntrance = join("Flat Entrance", 7, 10, doorPaint, flatDoorColor), flatChoice = build.add("Flat Door?", .switchGeometry, 9, 7)
        build.link(flatPick, "Geometry", flatChoice, "GeometryA")
        build.link(flatEntrance, "Geometry", flatChoice, "GeometryB")
        let flatBandColor = color("Flat Band Color", 11, 5, Formula.paint(trimColor), flatBand), low = join("Low Detail Cell", 10, 7, flatChoice, flatBandColor)
        let all = build.add("Low Detail?", .switchGeometry, 11, 1)
        build.link(full, "Geometry", all, "GeometryA")
        build.link(low, "Geometry", all, "GeometryB")
        f = Formula()
        let colors = f.stored(paint, .color)
        let show = build.add("Show the Colors", .storeValue, 12, 0, ["name": .string("Building Colors"), "pointColors": .bool(true)], f.result("value", colors))
        build.link(all, "Geometry", show, "Geometry")
        build.finish(show, column: 13)
        let end = build.nodes.count - 1
        build.nodes[end].name = "Comes Out"
        build.nodes[end].ports = [.init(id: "building", name: "Window", type: .geometry)]
        build.links[build.links.count - 1].toSocket = "building"

        func fields(_ key: String, _ nodes: [NodeID]) -> [T] { nodes.map { T($0, .field, key: key) } }
        build.offer("windowWidth", "Window Width", .float(1.2), 0.3...10, fields("width", [glass.sheet, sill, slab, railing.sheet, flatGlass, flatFrame, panels]))
        build.offer("windowHeight", "Window Height", .float(1.7), 0.3...10, fields("height", [glass.sheet, sill, slab, railing.sheet, flatGlass, flatFrame, panels]))
        build.offer("panesAcross", "Panes Across", .int(2), 1...8, [T(glass.grid, key: "segX")])
        build.offer("panesDown", "Panes Down", .int(1), 1...8, [T(glass.grid, key: "segZ")])
        build.offer("balcony", "Balcony", .bool(false), nil, [T(pick, key: "switch"), T(flatPick, key: "switch")])
        build.offer("door", "Door", .bool(false), nil, [T(choice, key: "switch"), T(flatChoice, key: "switch")])
        build.offer("simple", "Low Detail", .bool(false), nil, [T(all, key: "switch")])
        build.offer("light", "Light On", .bool(false), nil, fields("light", [glassPaint, flatGlassColor]))
        build.offer("trim", "Frame Color", .color(SIMD4(trimColor, 1)), nil, fields("color", [trim, slabColor, frameColor, bandColor, flatTrim, flatDoorColor, flatBandColor]), .color)
        build.offer("doorColor", "Door Color", .color(SIMD4(doorColor, 1)), nil, fields("color", [doorPaint]), .color)
        build.offer("glass", "Glass Color", .color(SIMD4(glassColor, 1)), nil, fields("glass", [glassPaint, flatGlassColor]), .color)
        build.offer("lit", "Light Color", .color(SIMD4(litColor, 1)), nil, fields("lit", [glassPaint, flatGlassColor]), .color)
        build.offer("cellWidth", "Cell Width", .float(2.4), nil, fields("cellWidth", [band, flatBand]))
        build.offer("cellHeight", "Cell Height", .float(3.2), nil, fields("cellHeight", [door.sheet, canopy, band, flatDoorFrame, flatBand]))
        return GeometryNodeGroup(id: windowGroup, name: "Window", nodes: build.nodes, links: build.links.enumerated().map { i, link in
            // Fixed identities, so that the group is the same one everywhere.
            NodeLink(id: UUID(uuid: (0x4D, 0x50, 0x47, 0x4C, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 3, UInt8(i + 1))), fromNodeID: link.fromNodeID,
                     fromSocket: link.fromSocket, toNodeID: link.toNodeID, toSocket: link.toSocket)
        }, inputs: build.inputs)
    }
}

public extension DocumentSnapshot {
    /// Adds a building as an object of its own, with values for its sliders.
    func addingBuilding(named name: String? = nil, at place: SIMD3<Double> = .zero, values: [String: NodeValue] = [:]) throws -> (command: DocumentCommand, id: ObjectID) {
        var graph = GeometryStarter.building.graph()
        graph.inputValues = values
        // Colors with these names in the palette are meant for it.
        if let palette {
            for input in graph.inputs where input.kind == .color && values[input.id] == nil {
                if let color = palette.swatch(named: input.name) { try graph.follow(color.slot, of: palette, for: input.id) }
            }
        }
        try graph.validateForEvaluation()
        // Its own mesh is only seen when the graph is removed.
        let block = try MeshHandle.cube(size: SIMD3(12, 16, 8)).applyTransform(Transform(translation: [0, 8, 0]).matrix).get().mesh
        let taken = Set(objects.values.map(\.name))
        var free = name ?? "Building", n = 2
        while name == nil, taken.contains(free) { free = "Building \(n)"; n += 1 }
        // The colors are on the points. Any material but a white one would darken them.
        let white = MaterialResource(name: "Building", baseColorFactor: .one, metallicFactor: 0, roughnessFactor: 0.8)
        let known = materials.values.first { $0.name == white.name && $0.baseColorFactor == white.baseColorFactor && $0.roughnessFactor == white.roughnessFactor && $0.metallicFactor == 0 }
        let object = SceneObject(name: free, collectionID: rootCollectionID, transform: Transform(translation: place),
                                 kind: .mesh(.init(meshID: block.meshID, materialSlots: [known?.id ?? white.id])))
        return (.batch(commands: (known == nil ? [.createMaterial(material: white)] : []) + [
            .addObject(object: object, mesh: block), .setGeometryGraph(objectID: object.id, graph: graph), .selectObjects(ids: [object.id])
        ], label: "Add Building"), object.id)
    }
}
