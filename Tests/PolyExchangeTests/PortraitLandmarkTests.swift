import CoreGraphics
import PolyCore
@testable import PolyExchange
import XCTest

final class PortraitLandmarkTests: XCTestCase {
    func testUnderChinTraceFollowsRisingAndFallingProfiles() throws {
        for slope in [-0.19, 0.0, 0.27] {
            let angle = try XCTUnwrap(PortraitLandmarks.underChinAngle { x, y in
                let bg = Double(75 + y)
                // A small occlusion should not steer the fit.
                let offset = x == 20 ? 5.0 : 0.0
                if x < 0 || Double(y) >= 5 + slope * Double(x - 16) + offset {
                    return [bg, bg, bg]
                }
                return [175, 105, 80]
            })
            XCTAssertEqual(tan(angle), slope, accuracy: 0.025)
        }
    }

    func testUnderChinTraceLeavesUnreliablePhotosAlone() {
        typealias RGB = SIMD3<Double>
        let bg = RGB(repeating: 120), skin = RGB(170, 70, 60)
        XCTAssertNil(PortraitLandmarks.underChinAngle { _, _ in bg })
        XCTAssertNil(PortraitLandmarks.underChinAngle { x, y in
            if y > 10 { return nil }
            return x < 0 || y >= 0 ? bg : skin
        })
        XCTAssertNil(PortraitLandmarks.underChinAngle { x, y in
            x == -7 || (x > 0 && y < 3) ? skin : bg
        })
        XCTAssertNil(PortraitLandmarks.underChinAngle { x, y in
            x < 0 || y > 8 || (0...4).contains(y) ? bg : skin
        })
        XCTAssertNil(PortraitLandmarks.underChinAngle { x, y in
            x < 0 || y > (x % 4 == 0 ? -4 : 6) ? bg : skin
        })
    }

    func testUnderChinFitExcludesMouthIslandsAndCompressedCollar() {
        func weight(_ row: Int, _ width: Double = 0, _ depth: Double = 49) -> Double {
            PortraitLandmarks.throatWeight(row: row, depth: depth, width: width, z: 36, t: 1)
        }
        for row in [0, 302, 316, 411, 432, 436, 462] {
            XCTAssertEqual(weight(row), 0)
        }
        XCTAssertEqual(weight(382), 1)
        XCTAssertEqual(weight(382, 56), 0)
        XCTAssertEqual(weight(382, 0, 7), 0)
        XCTAssertLessThan(weight(410), weight(403))
    }

    func testCheekFalloffProtectsLipsDuringLargeJawChanges() {
        for lipExtent in [20.0, 27, 33] {
            for width in [-9.0, -5, 0, 4, 9] {
                var previous = -1.0
                for step in 0...128 {
                    let radius = Double(step) / 2
                    let shift = width * PortraitLandmarks.cheekFalloff(
                        width, radius: radius, lipExtent: lipExtent)
                    let ordinary = PortraitLandmarks.ramp(16, 56, radius)
                    if abs(width) <= 5 {
                        XCTAssertEqual(shift, width * ordinary)
                    } else if radius <= min(32, lipExtent) {
                        XCTAssertEqual(shift, (width < 0 ? -5 : 5) * ordinary, accuracy: 1e-12)
                    }
                    if radius >= 56 { XCTAssertEqual(shift, width) }
                    XCTAssertGreaterThan(radius + shift, previous)
                    previous = radius + shift
                }
            }
        }
    }

    func testVisibleApertureIsIndependentOfEyeSpacingAndHeightDifference() throws {
        typealias V = SIMD3<Double>
        func ring(_ center: V) -> [V] {
            var points = Array(repeating: center, count: 4255)
            points[0] -= [13.45, 4.27, 0]
            points[1] += [13.45, 4.27, 0]
            return points
        }
        let left = ring([-27, -2, 60])
        let right = ring([32, 3, 61])
        let opening = try XCTUnwrap(PortraitLandmarks.aperture(left + right))
        XCTAssertEqual(opening.x, 26, accuracy: 1e-10)
        XCTAssertEqual(opening.y, 8, accuracy: 1e-10)
        XCTAssertNil(PortraitLandmarks.aperture(left + left))
        XCTAssertNil(PortraitLandmarks.aperture(left + right.dropLast()))
    }

    func testJawInterpolationAndReversedFalloffs() {
        let samples: [SIMD2<Double>] = [[0.2, 70], [0.5, 60], [0.8, 40]]
        XCTAssertEqual(PortraitLandmarks.curve(samples, -1), 70)
        XCTAssertEqual(PortraitLandmarks.curve(samples, 0.5), 60)
        XCTAssertEqual(PortraitLandmarks.curve(samples, 1), 40)
        let at = PortraitLandmarks.curve(samples, 0.67)
        XCTAssertTrue((40...60).contains(at))
        XCTAssertEqual(PortraitLandmarks.ramp(25, 5, 1), 1)
        XCTAssertEqual(PortraitLandmarks.ramp(25, 5, 15), 0.5)
        XCTAssertEqual(PortraitLandmarks.ramp(25, 5, 29), 0)
    }

    func testBrowRidgeShapesTheArchAndKeepsTheLashesFixed() throws {
        typealias Point = SIMD2<Double>
        let hairs = (0...400).map { Point(10 + Double($0) / 10, 18) }
        let marks: [Point] = [[12, 17], [30, 20], [48, 18]]
        let arch = try XCTUnwrap(PortraitLandmarks.Brow(hairs: hairs, marks: marks, floor: 7) { p in
            let x = abs(p.x)
            let y = x < 21 ? 17.0 : (x < 37 ? 20.0 : 18.0)
            return abs(p.y - y) <= 1 ? 50 : 155
        })
        let inner = arch.shift([12, 18, 72]), peak = arch.shift([30, 18, 65])
        let tail = arch.shift([48, 18, 52])
        XCTAssertTrue((0.8...1).contains(inner.x))
        XCTAssertTrue((-1 ... -0.8).contains(tail.x))
        XCTAssertLessThan(inner.y, -0.3)
        XCTAssertGreaterThan(peak.y, 1)
        XCTAssertLessThan(tail.y, peak.y)
        XCTAssertEqual(arch.shift([-12, 18, 72]), Point(-inner.x, inner.y))
        XCTAssertEqual(arch.shift([12, 18, 71.85]), inner, "Carry the root with the skin")
        XCTAssertEqual(arch.shift([24, 7, 70]), .zero, "Highest lash tip")
        XCTAssertEqual(arch.shift([31, 2, 65]), .zero)
        XCTAssertEqual(arch.shift([65, 18, 54]), .zero)
        XCTAssertEqual(arch.shift([22, 18, -60]), .zero)
        XCTAssertEqual(arch.shift([32, 40, 72]), .zero)
    }

    func testBrowCorrectionRequiresBilateralContrastAcrossTheArch() {
        typealias Point = SIMD2<Double>
        let hairs = (0...400).map { Point(10 + Double($0) / 10, 18) }
        let marks: [Point] = [[12, 17], [30, 20], [48, 18]]
        func fit(_ light: (Point) -> Double?) -> PortraitLandmarks.Brow? {
            PortraitLandmarks.Brow(hairs: hairs, marks: marks, floor: 7, light: light)
        }
        XCTAssertNil(fit { _ in nil })
        XCTAssertNil(fit { 220 - $0.y * 5 })
        XCTAssertNil(fit { abs($0.y - 18) <= 1 ? 149 : 160 })
        XCTAssertNil(fit { $0.x > 0 && abs($0.y - 18) <= 1 ? 30 : 160 })
        XCTAssertNil(fit { abs($0.y - ($0.x > 0 ? 16 : 20)) <= 1 ? 30 : 160 })
        XCTAssertNil(fit { abs($0.x) < 32 && abs($0.y - 18) <= 1 ? 30 : 160 })
    }

    func testPhotoSlotsReplaceOnlyTheirOwnOffsetsAndUndo() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube()
        let artist = ShapeKey(name: "Hand sculpt", weight: 0.35)
        let item = SceneObject(name: "Port", collectionID: scene.rootCollectionID, transform: .identity,
                               kind: .mesh(MeshObjectData(meshID: mesh.meshID, shapeKeys: [artist])))
        let id = item.id, root = scene.rootCollectionID
        scene.objects[id] = item
        scene.objectOrder = [id]
        scene.collections[root]?.objectIDs = [id]
        scene.meshes[mesh.meshID] = mesh
        let ids = StudioPhotoFit.ids(id)
        let fit = ids.indices.map { i in
            ShapeKey(id: ids[i], name: StudioPhotoFit.names[i], weight: 1,
                     vertexDeltas: [mesh.vertices[i].id: [0, 0, 0.001]])
        }
        XCTAssertEqual(try StudioPhotoFit.validatedKeys(in: scene, person: id), [])
        let history = TransactionHistory(initialSnapshot: scene)
        XCTAssertTrue(history.commit(command: StudioPhotoFit.command(fit, for: id, existing: [artist])).isCommitted)
        let first = history.currentSnapshot
        XCTAssertEqual(try StudioPhotoFit.validatedKeys(in: first, person: id), fit)
        var changed = fit
        changed[1].weight = 0.4
        XCTAssertTrue(history.commit(command: StudioPhotoFit.command(changed, for: id, existing: [artist] + fit)).isCommitted)
        XCTAssertEqual(history.currentSnapshot.objects[id]?.kind.meshData?.shapeKeys, [artist] + changed)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), first.semanticHash())
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash())

        func refuses(_ keys: [ShapeKey]) {
            var copy = scene
            copy.objects[id]?.kind = .mesh(MeshObjectData(meshID: mesh.meshID, shapeKeys: keys))
            XCTAssertThrowsError(try StudioPhotoFit.validatedKeys(in: copy, person: id))
        }
        refuses([ShapeKey(name: StudioPhotoFit.names[2])])
        refuses([fit[0]])
        refuses(fit + [ShapeKey(name: "Derived", basis: ids[1])])
        var renamed = fit
        renamed[0].name = "Mine"
        refuses(renamed)
        var muted = fit
        muted[3].isMuted = true
        refuses(muted)
        var animated = first
        let clip = AnimationClip(name: "Test", fps: 24, startFrame: 0, endFrame: 24,
                                 tracks: [.init(target: .shapeKeyWeight(id, ids[1]), keyframes: [])])
        animated.clips[clip.id] = clip
        XCTAssertThrowsError(try StudioPhotoFit.validatedKeys(in: animated, person: id))
    }
}
