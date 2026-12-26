import Foundation
import simd

/// The ready groups that are made to be drawn with: one path goes in, and a finished, low-poly thing comes out.
/// Sizes are real, in meters. An object that should be larger is scaled, so every part grows together.
enum DrawnGroups {
    private typealias T = GeometryGraphInput.Target

    // Each preview rebuilds its geometry graph, but the built-in definitions never change.
    private static let ropeGroup = rope()
    private static let vineGroup = vine()
    private static let fenceGroup = woodFence()

    static func make(_ ready: GeometryReadyGroup) -> GeometryNodeGroup? {
        switch ready {
        case .rope: ropeGroup
        case .vine: vineGroup
        case .woodFence: fenceGroup
        case .fence, .roof: nil
        }
    }

    /// Fewer triangles in three steps. Step 0 is the group as it is.
    static func values(_ ready: GeometryReadyGroup, step: Int) -> [String: NodeValue] {
        let i = min(2, max(0, step))
        guard i > 0 else { return [:] }
        return switch ready {
        case .rope: ["step": .float([0.07, 0.1, 0.15][i]), "coil": .float([0.42, 0.6, 0.9][i])]
        case .vine: ["step": .float([0.15, 0.2, 0.3][i]), "sides": .int([5, 4, 3][i]), "leafSpacing": .float([0.06, 0.09, 0.15][i]),
                     "leafSize": .float([0.18, 0.2, 0.24][i])]
        case .woodFence: ["sides": .int([6, 4, 3][i]), "spacing": .float([1.1, 1.1, 1.5][i])]
        case .fence, .roof: [:]
        }
    }

    // MARK: - Parts that all of them use

    private struct Work {
        var build = GeometryStarter.Builder()
        let path: NodeID

        init() {
            path = build.add("Goes In", .groupInput, 0, 0)
            build.nodes[0].ports = [.init(id: "path", name: "Path", type: .curve)]
        }

        /// A tube that remembers its middle line, so that later formulas can place each of its points anew.
        mutating func tube(_ name: String, along curve: NodeID, socket: String = "Curve", sides: Int, smooth: Bool, row: Double, column: Double) -> NodeID {
            var f = Formula()
            let place = f.op(.position)
            let middle = build.add("\(name) Middle", .storeOnCurve, column, row, ["name": .string("Middle")], f.result("value", place))
            f = Formula()
            let direction = f.op(.curveTangent)
            let along = build.add("\(name) Direction", .storeOnCurve, column + 1, row, ["name": .string("Along")], f.result("value", direction))
            f = Formula()
            let number = f.times(f.op(.index), f.number(1))
            let ring = build.add("\(name) Rings", .storeOnCurve, column + 2, row, ["name": .string("Ring")], f.result("value", number))
            let sweep = build.add(name, .curveToMesh, column + 3, row, ["sides": .int(sides), "smooth": .bool(smooth)])
            build.link(curve, socket, middle, "Curve")
            build.link(middle, "Curve", along, "Curve")
            build.link(along, "Curve", ring, "Curve")
            build.link(ring, "Curve", sweep, "Curve")
            return sweep
        }

        mutating func paint(_ name: String, _ from: NodeID, column: Double, row: Double, _ program: GeometryFieldProgram) -> NodeID {
            let node = build.add(name, .storeValue, column, row, ["name": .string("Drawn Colors"), "on": .string("vertex"), "pointColors": .bool(true)], program)
            build.link(from, "Geometry", node, "Geometry")
            return node
        }

        /// Copies become one mesh, which a game draws in one go and which detail levels and collision can use.
        mutating func oneMesh(_ from: NodeID, column: Double) -> NodeID {
            let node = build.add("One Mesh", .realizeInstances, column, 0)
            build.link(from, "Geometry", node, "Geometry")
            return node
        }

        mutating func group(_ ready: GeometryReadyGroup, _ last: NodeID, column: Double) -> GeometryNodeGroup {
            build.finish(last, column: column)
            let end = build.nodes.count - 1
            build.nodes[end].name = "Comes Out"
            build.nodes[end].ports = [.init(id: "result", name: ready.title, type: .geometry)]
            build.links[build.links.count - 1].toSocket = "result"
            let mark = ready.mark
            // Fixed identities, so that the group is the same one everywhere.
            return GeometryNodeGroup(id: ready.groupID, name: ready.title, nodes: build.nodes, links: build.links.enumerated().map { i, link in
                NodeLink(id: UUID(uuid: (0x4D, 0x50, 0x47, 0x4C, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, mark, UInt8(i + 1))), fromNodeID: link.fromNodeID,
                         fromSocket: link.fromSocket, toNodeID: link.toNodeID, toSocket: link.toSocket)
            }, inputs: build.inputs)
        }

        mutating func panels(_ names: [String: String]) {
            for i in build.inputs.indices { build.inputs[i].panel = names[build.inputs[i].id] }
        }
    }

    private static func fields(_ key: String, _ nodes: [NodeID]) -> [T] { nodes.map { T($0, .field, key: key) } }

    /// 1 on the edges that stand out and -1 in the grooves between the strands, from the place of a point in its ring.
    private static func strand(_ f: inout Formula) -> String {
        let six = f.number(6), at = f.op(.modulo, ["a": f.op(.index), "b": six])
        return f.op(.cosine, ["value": f.times(at, f.number(.pi))])
    }

    // MARK: - Rope

    /// Three strands. A tube with six sides whose every second edge sinks in, and whose rings turn as it goes on.
    private static func rope() -> GeometryNodeGroup {
        var work = Work()
        let even = work.build.add("Even Steps", .resampleCurve, 1, 0, ["mode": .string("length"), "length": .float(0.07)])
        let thick = work.build.add("Thickness", .setCurveRadius, 2, 0, ["radius": .float(0.035)])
        work.build.link(work.path, "path", even, "Curve")
        work.build.link(even, "Curve", thick, "Curve")
        let tube = work.tube("Rope", along: thick, sides: 6, smooth: true, row: 0, column: 3)

        var f = Formula()
        let step = f.socket("step", "Step", .float(0.07)), coil = f.socket("coil", "One Full Turn", .float(0.42)), depth = f.socket("depth", "Groove", .float(0.3))
        let middle = f.stored("Middle", .vec3), along = f.stored("Along", .vec3), ring = f.stored("Ring", .float)
        let out = f.op(.subtractVectors, ["a": f.op(.position), "b": middle])
        let turns = f.op(.divide, ["a": f.times(ring, step), "b": coil]), angle = f.times(turns, f.number(2 * .pi))
        let side = f.op(.cross, ["a": along, "b": out])
        let turned = f.op(.addVectors, ["a": f.op(.scaleVector, ["vector": out, "scale": f.op(.cosine, ["value": angle])]),
                                        "b": f.op(.scaleVector, ["vector": side, "scale": f.op(.sine, ["value": angle])])])
        // From 1 on an edge down to 1 - depth in a groove.
        let sink = f.times(f.minus(f.number(1), strand(&f)), f.times(depth, f.number(0.5)))
        let place = f.op(.addVectors, ["a": middle, "b": f.op(.scaleVector, ["vector": turned, "scale": f.minus(f.number(1), sink)])])
        let twist = work.build.add("Twist the Strands", .setPosition, 7, 0, [:], f.result("position", place))
        work.build.link(tube, "Geometry", twist, "Geometry")

        f = Formula()
        let light = f.socket("light", "Rope", .color(SIMD4(0.62, 0.43, 0.22, 1))), dark = f.socket("dark", "Grooves", .color(SIMD4(0.24, 0.14, 0.07, 1)))
        let share = f.times(f.plus(strand(&f), f.number(1)), f.number(0.5))
        let tint = f.op(.mixColor, ["a": dark, "b": light, "factor": share])
        let painted = work.paint("Color", twist, column: 8, row: 0, f.result("value", tint))

        work.build.offer("thickness", "Thickness", .float(0.035), 0.002...10, [T(thick, key: "radius")])
        work.build.offer("coil", "Length of One Turn", .float(0.42), 0.01...100, fields("coil", [twist]))
        work.build.offer("depth", "Groove Depth", .float(0.3), 0...0.7, fields("depth", [twist]))
        work.build.offer("step", "Distance between Rings", .float(0.07), 0.005...20, [T(even, key: "length")] + fields("step", [twist]))
        work.build.offer("light", "Rope Color", .color(SIMD4(0.62, 0.43, 0.22, 1)), nil, fields("light", [painted]), .color)
        work.build.offer("dark", "Groove Color", .color(SIMD4(0.24, 0.14, 0.07, 1)), nil, fields("dark", [painted]), .color)
        work.panels(["thickness": "Shape", "coil": "Shape", "depth": "Shape", "step": "Detail", "light": "Colors", "dark": "Colors"])
        return work.group(.rope, painted, column: 9)
    }

    // MARK: - Vine

    /// A thin stem with folded leaves on both sides. The normal of the path points away from the wall, and so do the leaves.
    private static func vine() -> GeometryNodeGroup {
        var work = Work()
        let even = work.build.add("Even Steps", .resampleCurve, 1, 0, ["mode": .string("length"), "length": .float(0.15)])
        var f = Formula()
        let size = f.socket("thickness", "Thickness", .float(0.018)), one = f.number(1), zero = f.number(0)
        let fade = f.op(.mapRange, ["value": f.op(.curveParameter), "fromLow": zero, "fromHigh": one, "toLow": one, "toHigh": f.number(0.35)])
        let radius = f.times(size, fade)
        let thick = work.build.add("Thinner toward the Tip", .setCurveRadius, 2, 0, [:], f.result("radius", radius))
        work.build.link(work.path, "path", even, "Curve")
        work.build.link(even, "Curve", thick, "Curve")
        let stem = work.build.add("Stem", .curveToMesh, 3, 0, ["sides": .int(5), "smooth": .bool(true)])
        work.build.link(thick, "Curve", stem, "Curve")
        let stemColor = work.paint("Stem Color", stem, column: 4, row: 0, Formula.paint(SIMD3(0.20, 0.20, 0.06)))

        // A cone with six sides has seven points: the stalk in its notch, two lobes at the back, two at the sides, the rib in the middle and the tip.
        // It stays closed, so a leaf can be seen from both sides, and it has only ten triangles.
        // The stalk lies lower than the lobes, or the underside would show through the top.
        let cone = work.build.add("Leaf Shape", .primitiveCone, 0, 2, ["radiusBottom": .float(1), "radiusTop": .float(0), "height": .float(2), "segments": .int(6)])
        f = Formula()
        do {
            let x = f.position(.x), y = f.position(.y), z = f.position(.z), none = f.number(0)
            let tip = f.below(none, y), rib = f.below(f.number(0.75), z), front = f.below(none, z), back = f.below(f.number(-0.75), z)
            func pick(_ values: [Double]) -> String {
                let v = values.map { f.number($0) }
                return f.choose(tip, v[0], f.choose(rib, v[1], f.choose(front, v[2], f.choose(back, v[3], v[4]))))
            }
            let wide = f.times(x, pick([0, 0, 0.53, 0.38, 0])), high = pick([-0.14, 0.09, -0.03, 0, -0.04]), long = pick([1, 0.5, 0.36, -0.06, 0.08])
            _ = f.place(wide, high, long)
        }
        let leaf = work.build.add("Fold the Leaf", .setPosition, 1, 2, [:], f.result("position", f.nodes.last!.id))
        work.build.link(cone, "Geometry", leaf, "Geometry")
        f = Formula()
        do {
            // Lighter toward the tip and on the rib.
            let light = f.socket("light", "Leaf Tips", .color(SIMD4(0.30, 0.46, 0.10, 1))), dark = f.socket("dark", "Leaves", .color(SIMD4(0.09, 0.22, 0.05, 1)))
            _ = f.op(.mixColor, ["a": dark, "b": light, "factor": f.position(.z)])
        }
        let leafColor = work.paint("Leaf Color", leaf, column: 2, row: 2, f.result("value", f.nodes.last!.id))

        let spots = work.build.add("Leaf Places", .curveToPoints, 1, 1, ["mode": .string("length"), "length": .float(0.06), "upright": .bool(false)])
        work.build.link(work.path, "path", spots, "Curve")
        f = Formula()
        do {
            let seed = f.socket("seed", "Seed", .int(5)), size = f.socket("size", "Leaf Size", .float(0.18)), one = f.number(1), zero = f.number(0)
            let some = f.op(.random, ["seed": seed]), vary = f.op(.mapRange, ["value": some, "fromLow": zero, "fromHigh": one, "toLow": f.number(0.65), "toHigh": f.number(1.15)])
            let young = f.op(.mapRange, ["value": f.op(.curveParameter), "fromLow": f.number(0.6), "fromHigh": one, "toLow": one, "toHigh": f.number(0.5)])
            _ = f.times(size, f.times(vary, young))
        }
        let leaves = work.build.add("Leaves", .instanceOnPoints, 3, 1, ["alignNormal": .bool(true)], f.result("scale", f.nodes.last!.id))
        work.build.link(spots, "Points", leaves, "Points")
        work.build.link(leafColor, "Geometry", leaves, "Instance")
        f = Formula()
        do {
            // One leaf to the left, the next to the right, each turned toward the way the vine grows.
            let seed = f.socket("seed", "Seed", .int(5)), chance = f.op(.random, ["seed": f.op(.constant, value: .int(11))]), own = f.op(.random, ["seed": seed])
            let mixed = f.op(.modulo, ["a": f.plus(chance, own), "b": f.number(1)]), turn = f.plus(f.number(10), f.times(mixed, f.number(70)))
            let side = f.op(.modulo, ["a": f.op(.index), "b": f.number(2)]), left = f.below(side, f.number(0.5)), other = f.minus(f.number(180), turn), zero = f.number(0)
            _ = f.op(.combine, ["x": zero, "y": f.choose(left, turn, other), "z": zero])
        }
        let sides = work.build.add("Left and Right", .rotateInstances, 4, 1, ["local": .bool(true)], f.result("rotation", f.nodes.last!.id))
        f = Formula()
        do {
            let seed = f.socket("seed", "Seed", .int(5)), lift = f.socket("lift", "Lift", .float(28)), chance = f.op(.random, ["seed": seed]), zero = f.number(0)
            // More or less lifted than the others, and a little rolled.
            let up = f.times(f.minus(zero, lift), f.plus(f.number(0.4), f.times(chance, f.number(1.2)))), roll = f.times(f.minus(chance, f.number(0.5)), f.number(50))
            _ = f.op(.combine, ["x": up, "y": zero, "z": roll])
        }
        let lifted = work.build.add("Away from the Wall", .rotateInstances, 5, 1, ["local": .bool(true)], f.result("rotation", f.nodes.last!.id))
        work.build.link(leaves, "Geometry", sides, "Geometry")
        work.build.link(sides, "Geometry", lifted, "Geometry")
        let all = work.build.add("Stem and Leaves", .joinGeometry, 6, 0)
        work.build.link(stemColor, "Geometry", all, "GeometryA")
        work.build.link(lifted, "Geometry", all, "GeometryB")

        work.build.offer("thickness", "Stem Thickness", .float(0.018), 0.001...5, fields("thickness", [thick]))
        work.build.offer("leafSize", "Leaf Size", .float(0.18), 0.005...20, fields("size", [leaves]))
        work.build.offer("leafSpacing", "Distance between Leaves", .float(0.06), 0.005...20, [T(spots, key: "length")])
        work.build.offer("lift", "Lift from the Wall", .float(28), 0...80, fields("lift", [lifted]))
        work.build.offer("seed", "Different Leaves", .int(5), 0...9999, fields("seed", [leaves, sides, lifted]))
        work.build.offer("step", "Distance between Rings", .float(0.15), 0.005...20, [T(even, key: "length")])
        work.build.offer("sides", "Stem Sides", .int(5), 3...16, [T(stem, key: "sides")])
        work.build.offer("dark", "Leaf Color", .color(SIMD4(0.09, 0.22, 0.05, 1)), nil, fields("dark", [leafColor]), .color)
        work.build.offer("light", "Leaf Tip Color", .color(SIMD4(0.30, 0.46, 0.10, 1)), nil, fields("light", [leafColor]), .color)
        work.build.offer("stem", "Stem Color", .color(SIMD4(0.20, 0.20, 0.06, 1)), nil, fields("color", [stemColor]), .color)
        work.panels(["thickness": "Shape", "leafSize": "Leaves", "leafSpacing": "Leaves", "lift": "Leaves", "seed": "Leaves", "step": "Detail", "sides": "Detail",
                     "dark": "Colors", "light": "Colors", "stem": "Colors"])
        return work.group(.vine, work.oneMesh(all, column: 7), column: 8)
    }

    // MARK: - Wooden fence

    /// Posts that stand upright and two boards that run straight from post to post, whatever the hand did between them.
    private static func woodFence() -> GeometryNodeGroup {
        var work = Work()
        let even = work.build.add("From Post to Post", .resampleCurve, 1, 0, ["mode": .string("length"), "length": .float(1.1)])
        let thick = work.build.add("Board", .setCurveRadius, 2, 0, ["radius": .float(0.05)])
        work.build.link(work.path, "path", even, "Curve")
        work.build.link(even, "Curve", thick, "Curve")
        let tube = work.tube("Boards", along: thick, sides: 4, smooth: false, row: 0, column: 3)
        func board(_ share: Double, _ seed: Int) -> GeometryFieldProgram {
            var f = Formula()
            let height = f.socket("height", "Height", .float(1)), share = f.socket("share", "Part of the Height", .float(share))
            let wide = f.socket("board", "Board Width", .float(0.11)), slim = f.socket("slim", "Board Thickness", .float(0.035))
            let middle = f.stored("Middle", .vec3), along = f.stored("Along", .vec3), zero = f.number(0), one = f.number(1), half = f.number(0.5)
            let up = f.op(.combine, ["x": zero, "y": one, "z": zero]), side = f.op(.normalize, ["vector": f.op(.cross, ["a": along, "b": up])])
            // The four points of a ring become the corners of a board that stands on its narrow side.
            let corner = f.op(.modulo, ["a": f.op(.index), "b": f.number(4)]), right = f.below(corner, f.number(1.5))
            let top = f.both(f.below(half, corner), f.below(corner, f.number(2.5)))
            let outward = f.times(f.choose(right, half, f.number(-0.5)), slim), upward = f.times(f.choose(top, half, f.number(-0.5)), wide)
            // Every joint sits a little higher or lower, as if put up by hand.
            let uneven = f.times(f.op(.noise, ["vector": middle, "scale": f.number(0.9), "seed": f.op(.constant, value: .int(seed))]), f.number(0.04))
            let level = f.plus(f.plus(f.times(height, share), uneven), upward)
            let place = f.op(.addVectors, ["a": f.op(.addVectors, ["a": middle, "b": f.op(.scaleVector, ["vector": side, "scale": outward])]),
                                           "b": f.op(.scaleVector, ["vector": up, "scale": level])])
            return f.result("position", place)
        }
        let top = work.build.add("Top Board", .setPosition, 7, 0, [:], board(0.8, 3)), low = work.build.add("Lower Board", .setPosition, 7, 1, [:], board(0.4, 8))
        work.build.link(tube, "Geometry", top, "Geometry")
        work.build.link(tube, "Geometry", low, "Geometry")
        let boards = work.build.add("Both Boards", .joinGeometry, 8, 0)
        work.build.link(top, "Geometry", boards, "GeometryA")
        work.build.link(low, "Geometry", boards, "GeometryB")
        let boardColor = work.paint("Board Color", boards, column: 9, row: 0, Formula.paint(SIMD3(0.42, 0.25, 0.13)))

        let block = work.build.add("Post Shape", .primitiveCylinder, 0, 2, ["radius": .float(0.06), "height": .float(1), "segments": .int(6)])
        var f = Formula()
        do {
            let height = f.socket("height", "Height", .float(1)), x = f.position(.x), y = f.position(.y), z = f.position(.z), zero = f.number(0), top = f.below(zero, y)
            // Cut at a slant on top, wider at the foot, and set into the ground.
            let slant = f.plus(height, f.times(x, f.number(0.7))), deep = f.times(height, f.number(-0.14)), foot = f.choose(top, f.number(0.88), f.number(1.12))
            _ = f.place(f.times(x, foot), f.choose(top, slant, deep), f.times(z, foot))
        }
        let post = work.build.add("Cut the Post", .setPosition, 1, 2, [:], f.result("position", f.nodes.last!.id))
        let flat = work.build.add("Hard Edges", .shadeSmooth, 2, 2, ["smooth": .bool(false)])
        work.build.link(block, "Geometry", post, "Geometry")
        work.build.link(post, "Geometry", flat, "Geometry")
        let postColor = work.paint("Post Color", flat, column: 3, row: 2, Formula.paint(SIMD3(0.27, 0.15, 0.08)))
        let spots = work.build.add("Post Places", .curveToPoints, 1, 1, ["mode": .string("length"), "length": .float(1.1), "upright": .bool(true)])
        work.build.link(work.path, "path", spots, "Curve")
        let posts = work.build.add("Posts", .instanceOnPoints, 4, 1, ["minScale": .float(0.95), "maxScale": .float(1.06), "seed": .int(4), "alignNormal": .bool(true)])
        work.build.link(spots, "Points", posts, "Points")
        work.build.link(postColor, "Geometry", posts, "Instance")
        f = Formula()
        do {
            let crooked = f.socket("crooked", "Crooked", .float(3)), half = f.number(0.5)
            func chance(_ seed: Int) -> String { f.minus(f.op(.random, ["seed": f.op(.constant, value: .int(seed))]), half) }
            let a = chance(21), b = chance(22), c = chance(23), two = f.number(2)
            _ = f.op(.combine, ["x": f.times(f.times(a, two), crooked), "y": f.times(f.times(b, f.number(12)), crooked), "z": f.times(f.times(c, two), crooked)])
        }
        let lean = work.build.add("Put Up by Hand", .rotateInstances, 5, 1, ["local": .bool(true)], f.result("rotation", f.nodes.last!.id))
        work.build.link(posts, "Geometry", lean, "Geometry")
        let all = work.build.add("Boards and Posts", .joinGeometry, 10, 0)
        work.build.link(boardColor, "Geometry", all, "GeometryA")
        work.build.link(lean, "Geometry", all, "GeometryB")

        work.build.offer("height", "Height", .float(1), 0.05...50, fields("height", [top, low, post]))
        work.build.offer("spacing", "Distance between Posts", .float(1.1), 0.05...100, [T(even, key: "length"), T(spots, key: "length")])
        work.build.offer("post", "Post Thickness", .float(0.06), 0.003...10, [T(block, key: "radius")])
        work.build.offer("board", "Board Width", .float(0.11), 0.005...10, fields("board", [top, low]))
        work.build.offer("slim", "Board Thickness", .float(0.035), 0.002...10, fields("slim", [top, low]))
        work.build.offer("crooked", "Crooked Posts", .float(3), 0...15, fields("crooked", [lean]))
        work.build.offer("sides", "Post Sides", .int(6), 3...16, [T(block, key: "segments")])
        work.build.offer("boards", "Board Color", .color(SIMD4(0.42, 0.25, 0.13, 1)), nil, fields("color", [boardColor]), .color)
        work.build.offer("posts", "Post Color", .color(SIMD4(0.27, 0.15, 0.08, 1)), nil, fields("color", [postColor]), .color)
        work.panels(["height": "Shape", "spacing": "Shape", "post": "Shape", "board": "Shape", "slim": "Shape", "crooked": "Shape", "sides": "Detail",
                     "boards": "Colors", "posts": "Colors"])
        return work.group(.woodFence, work.oneMesh(all, column: 11), column: 12)
    }
}
