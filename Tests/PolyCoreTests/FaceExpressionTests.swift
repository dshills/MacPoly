import XCTest
import simd
@testable import PolyCore

/// A new figure can blink, smile, open its mouth and move its brows at once.
final class FaceExpressionTests: XCTestCase {
    private typealias Look = [FaceExpression: Double]

    private func places(_ made: CharacterBody.Made, _ look: Look) -> [UInt64: SIMD3<Double>] {
        var at = Dictionary(uniqueKeysWithValues: made.mesh.vertices.map { ($0.id, SIMD3($0.position.x, $0.position.y, $0.position.z)) })
        for item in made.expressions { if let share = look[item.expression] { for (id, delta) in item.deltas { at[id]! += delta * share } } }
        return at
    }

    private func points(_ made: CharacterBody.Made, _ part: CharacterBody.Part) -> Set<UInt64> {
        let slot = made.slots.firstIndex(of: part)!
        return Set(made.mesh.faces.filter { Int($0.materialSlot) == slot }.flatMap { made.mesh.corners[Int($0.cornerStart)..<Int($0.cornerStart + $0.cornerCount)].map(\.vertexID) })
    }

    func testNaturalSmilePreservesLipQuadsAtHighestDetail() throws {
        let made = try CharacterBody(.hero, detail: .highest, hand: nil).make(name: "Smile")
        let lips = try XCTUnwrap(made.slots.firstIndex(of: .lips))
        let skin = try XCTUnwrap(made.slots.firstIndex(of: .skin))
        let faces = made.mesh.faces.filter { Int($0.materialSlot) == lips || Int($0.materialSlot) == skin }
        XCTAssertFalse(faces.isEmpty)
        XCTAssertTrue(faces.allSatisfy { $0.cornerCount == 4 }, "The resting smile should not split quads around the mouth.")
    }

    func testEveryBuildAndDetailHasTheExpressions() throws {
        for build in CharacterBody.Build.allCases {
            for detail in [CharacterBody.Detail.lowPoly, .medium] {
                let body = CharacterBody(build, detail: detail), made = try body.make(name: "Test"), u = body.height * body.head
                XCTAssertEqual(made.expressions.map(\.expression), FaceExpression.basic)
                let known = Set(made.mesh.vertices.map(\.id)), hair = points(made, .hair)
                for (expression, deltas) in made.expressions {
                    let note = "\(build) \(detail) \(expression)"
                    XCTAssertGreaterThan(deltas.count, 3, note)
                    XCTAssertLessThan(deltas.count, made.mesh.vertices.count / 10, note)
                    XCTAssertTrue(known.isSuperset(of: deltas.keys), note)
                    let far = deltas.values.map { simd_length($0) }.max()!
                    XCTAssertTrue((u * 0.015...u * 0.12).contains(far), "\(note) moves \(far / u) heads")
                    // Hair hangs on the bones, so nothing may move below its edge.
                    if expression.rawValue.hasPrefix("brow") { XCTAssertTrue(hair.isDisjoint(with: deltas.keys), note) }
                }
            }
        }
    }

    func testLeftIsTheLeftOfTheFigure() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            let made = try CharacterBody(detail: detail).make(name: "Test"), rest = places(made, [:])
            for (expression, deltas) in made.expressions {
                guard let side = expression.side else { continue }
                XCTAssertGreaterThan(deltas.reduce(0) { $0 + rest[$1.key]!.x * side * simd_length($1.value) }, 0, expression.rawValue)
            }
        }
    }

    func testTheFaceDoesWhatTheNamesSay() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            let body = CharacterBody(detail: detail), made = try body.make(name: "Test"), u = body.height * body.head, rest = places(made, [:]), brows = points(made, .brows), lips = points(made, .lips)
            func middle(_ ids: Set<UInt64>, _ at: [UInt64: SIMD3<Double>]) -> SIMD3<Double> { ids.reduce(SIMD3.zero) { $0 + at[$1]! } / Double(ids.count) }
            let up = places(made, [.browInnerUp: 1, .browOuterUpLeft: 1, .browOuterUpRight: 1]), down = places(made, [.browDownLeft: 1, .browDownRight: 1])
            XCTAssertGreaterThan(middle(brows, up).y, middle(brows, rest).y + u * 0.02)
            XCTAssertLessThan(middle(brows, down).y, middle(brows, rest).y - u * 0.008)
            func opening(_ at: [UInt64: SIMD3<Double>]) -> Double { let near = lips.filter { abs(rest[$0]!.x) < u * 0.02 }.map { at[$0]!.y }; return near.max()! - near.min()! }
            XCTAssertGreaterThan(opening(places(made, [.jawOpen: 1])), opening(rest) + u * 0.05)
            let smile = places(made, [.mouthSmileLeft: 1, .mouthSmileRight: 1]), corner = lips.max { rest[$0]!.x < rest[$1]!.x }!
            XCTAssertGreaterThan(smile[corner]!.y, rest[corner]!.y + u * 0.02)
            XCTAssertGreaterThan(smile[corner]!.x, rest[corner]!.x + u * 0.01)
        }
    }

    /// Brows that dip toward the nose look angry, and a new figure should look friendly.
    func testTheFaceIsFriendlyAtRestAndSmilesWithTheEyes() throws {
        for build in CharacterBody.Build.allCases {
            for detail in [CharacterBody.Detail.lowPoly, .medium] {
                let body = CharacterBody(build, detail: detail), made = try body.make(name: "Test"), u = body.height * body.head, chin = body.height * (1 - body.head), note = "\(build) \(detail)"
                let rest = places(made, [:]), brow = points(made, .brows).filter { rest[$0]!.x > 0 }.map { rest[$0]! }
                func level(_ part: [SIMD3<Double>]) -> Double { (part.map(\.y).max()! + part.map(\.y).min()!) / 2 }
                let near = brow.map(\.x).min()!, far = brow.map(\.x).max()!, inner = brow.filter { $0.x < near + u * 0.03 }, outer = brow.filter { $0.x > far - u * 0.03 }
                XCTAssertGreaterThan(level(inner), level(outer) - u * 0.004, note)
                // Raised brows stay clear of the hair.
                let up = places(made, [.browInnerUp: 1, .browOuterUpLeft: 1, .browOuterUpRight: 1]), top = points(made, .brows).map { up[$0]!.y }.max()!
                if detail == .lowPoly { XCTAssertLessThan(top, chin + u * (0.55 - 0.018), note); continue }
                let lips = points(made, .lips), corner = rest[lips.max { rest[$0]!.x < rest[$1]!.x }!]!, middle = lips.map { rest[$0]! }.filter { abs($0.x) < u * 0.02 }
                XCTAssertGreaterThan(corner.y, level(middle) + u * 0.002, note)
                // The lower lid and the cheek take part in a smile.
                let smile = made.expressions.first { $0.expression == .mouthSmileLeft }!.deltas
                func lift(_ x: Double, _ y: Double) -> Double { smile.filter { let p = rest[$0.key]!; return p.z > 0 && simd_distance(SIMD2(p.x, p.y), SIMD2(x * u, chin + y * u)) < u * 0.03 }.map(\.value.y).max() ?? 0 }
                XCTAssertGreaterThan(lift(0.142, 0.470), u * 0.004, note)
                XCTAssertGreaterThan(lift(0.160, 0.360), u * 0.010, note)
            }
        }
    }

    /// Lids that meet hide the ball: seen from the front, nothing of the eye is nearer than the skin.
    func testClosedLidsHideTheEye() throws {
        for detail in [CharacterBody.Detail.medium, .high] {
            let body = CharacterBody(detail: detail), made = try body.make(name: "Test"), u = body.height * body.head, eyeAt = SIMD2(0.142 * u, body.height * (1 - body.head) + 0.5 * u), rest = places(made, [:])
            // Only the faces around this eye count, which keeps the test quick.
            let near = made.mesh.faces.filter { made.mesh.corners[Int($0.cornerStart)..<Int($0.cornerStart + $0.cornerCount)].contains { let p = rest[$0.vertexID]!; return p.z > 0 && simd_distance(SIMD2(p.x, p.y), eyeAt) < 0.11 * u } }
            func visible(_ look: Look) -> Int {
                let at = places(made, look), middle = eyeAt, n = 60, step = 0.13 * u / Double(n)
                var depth = [Double](repeating: -.infinity, count: n * n), eye = [Bool](repeating: false, count: n * n)
                let parts: Set<CharacterBody.Part> = [.eyes, .eyeWhites, .pupils]
                for face in near {
                    let p = made.mesh.corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].map { at[$0.vertexID]! }
                    for k in 1..<(p.count - 1) {
                        let a = p[0], b = p[k], c = p[k + 1], area = (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y)
                        guard abs(area) > 1e-14 else { continue }
                        func span(_ low: Double, _ high: Double, _ center: Double) -> ClosedRange<Int>? {
                            let a = max(0, Int(((low - center) / step + Double(n) / 2).rounded(.down)) - 1), b = min(n - 1, Int(((high - center) / step + Double(n) / 2).rounded(.up)) + 1)
                            return a <= b ? a...b : nil
                        }
                        guard let columns = span(min(a.x, b.x, c.x), max(a.x, b.x, c.x), middle.x), let rows = span(min(a.y, b.y, c.y), max(a.y, b.y, c.y), middle.y) else { continue }
                        for i in columns { for j in rows {
                            let x = middle.x + (Double(i) - Double(n) / 2 + 0.5) * step, y = middle.y + (Double(j) - Double(n) / 2 + 0.5) * step
                            let v = ((x - a.x) * (c.y - a.y) - (c.x - a.x) * (y - a.y)) / area, w = ((b.x - a.x) * (y - a.y) - (x - a.x) * (b.y - a.y)) / area
                            guard v >= 0, w >= 0, v + w <= 1 else { continue }
                            let z = a.z + (b.z - a.z) * v + (c.z - a.z) * w
                            if z > depth[j * n + i] { depth[j * n + i] = z; eye[j * n + i] = parts.contains(made.slots[Int(face.materialSlot)]) }
                        } }
                    }
                }
                return eye.count { $0 }
            }
            let open = visible([:]), closed = visible([.eyeBlinkLeft: 1])
            XCTAssertGreaterThan(open, 300, "\(detail)")
            XCTAssertLessThan(closed, open / 25, "\(detail): \(closed) of \(open) points of the eye still show.")
        }
    }

    func testANewHeroHasKeysAndSlidersInOneStep() throws {
        let scene = DocumentSnapshot.makeEmpty(), id = ObjectID(), body = CharacterBody()
        let made = try scene.characterCommand(body, name: "Hero", objectID: id, moves: .init(moves: [.walk]))
        let done = try DocumentReducer.apply(command: made.command, to: scene, selection: .init()).get().snapshot
        let data = try XCTUnwrap(done.objects[id]?.kind.meshData)
        XCTAssertEqual(data.shapeKeys.map(\.name), FaceExpression.basic.map(\.rawValue))
        XCTAssertTrue(data.shapeKeys.allSatisfy { $0.weight == 0 && !$0.usesShapeTools })
        XCTAssertEqual(data.faceControls.map(\.name), ["Brows", "Blink", "Smile", "Open Mouth"])
        XCTAssertNoThrow(try data.validateFaceControls())
        XCTAssertNotNil(data.skinBinding)
        XCTAssertTrue(data.materialSlots.contains { $0.flatMap { done.materials[$0]?.name } == "Hero Brows" })

        // Sideways moves the eye that the viewer sees on that side.
        let blink = try XCTUnwrap(data.faceControls.first { $0.name == "Blink" })
        let winked = try DocumentReducer.apply(command: try done.movingFaceControl(blink.id, of: id, to: [1, 0]), to: done, selection: .init()).get().snapshot
        let after = try XCTUnwrap(winked.objects[id]?.kind.meshData), moved = try XCTUnwrap(after.faceControls.first { $0.id == blink.id })
        XCTAssertEqual(moved.links.filter { $0.direction.amount(moved.value) > 0 }.compactMap { after.shapeKeys.key($0.shapeKeyID)?.name }, ["eyeBlinkLeft"])

        let plain = try scene.characterCommand(body, name: "Hero", objectID: id, expressions: false, moves: .init(moves: []))
        let bare = try DocumentReducer.apply(command: plain.command, to: scene, selection: .init()).get().snapshot
        XCTAssertEqual(bare.objects[id]?.kind.meshData?.shapeKeys, [])
        XCTAssertEqual(bare.objects[id]?.kind.meshData?.faceControls, [])
    }
}
