import PolyCore
import XCTest

/// Set MACPOLY_ANIMATION_TIMING to print what one step of a key drag costs. Only an optimized build gives useful numbers.
final class AnimationTimingTests: XCTestCase {
    func testDragCost() throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_ANIMATION_TIMING"] != nil else { throw XCTSkip("Set MACPOLY_ANIMATION_TIMING to measure") }
        for line in try AnimationTiming.run() { print(line) }
    }
}

enum AnimationTiming {
    /// 200 rows with 100 keys each: position, rotation and scale of 60 objects and 20 property curves. Handles, eases and modifiers on some.
    static func run() throws -> [String] {
        var doc = DocumentSnapshot.makeDefault()
        let source = doc.objects[doc.defaultInitialSelection.activeObjectID!]!
        let ids = (0..<60).map { _ in ObjectID() }, clip = ClipID(), step = TimeClock.ticksPerSecond / 24 * 4
        func keys(_ value: (Double) -> KeyframeValue, _ mode: InterpolationMode) -> [Keyframe] {
            (0..<100).map { i in
                let bent = mode == .cubicHermite ? [0.5, 0, 0.1] : nil
                return Keyframe(tick: Int64(i) * step, value: value(Double(i)), interpolation: mode, inTangent: bent, outTangent: bent)
            }
        }
        var shot = AnimationClip(id: clip, name: "Shot", endFrame: 400), channels = [ActionChannel](), curves = [PropertyCurve]()
        for (i, id) in ids.enumerated() {
            doc.objects[id] = SceneObject(id: id, name: "Box \(i)", collectionID: source.collectionID, kind: source.kind)
            doc.objectOrder.append(id)
            shot.tracks += [
                .init(target: .objectTranslation(id), keyframes: keys({ .vec3([$0, sin($0), 1]) }, .cubicHermite)),
                .init(target: .objectRotation(id), keyframes: keys({ .quat(Quatd(axis: [0, 0, 1], angleDegrees: $0 * 20)) }, .linear)),
                .init(target: .objectScale(id), keyframes: keys({ .vec3([1 + $0 / 100, 1, 1]) }, .linear))]
            let moved = shot.tracks[i * 3], turned = shot.tracks[i * 3 + 1]
            channels.append(.init(trackID: moved.id, handles: moved.keyframes.map { .init(keyID: $0.id, outgoing: 0.5) }, modifiers: [.noise(amplitude: 0.1, hertz: 2, seed: 1)]))
            channels.append(.init(trackID: turned.id, eases: turned.keyframes.map { .init(keyID: $0.id, curve: .init(.back)) }))
            if i < 20 { curves.append(.init(clipID: clip, target: .init(id.rawValue, .locationX), keys: keys({ .scalar($0) }, .linear))) }
        }
        shot.action = ActionSettings(channels: channels)
        doc.clips[clip] = shot
        doc.propertyAnimation = PropertyAnimation(curves: curves)
        doc = try doc.validatedAnimation()
        let rows = doc.animationCurves(clipID: clip), all = Set(rows.flatMap { row in row.keys.map { KeyRef(curve: row.id, key: $0.id) } })
        var lines = ["\(rows.count) rows, \(all.count) keys"]
        let choices: [(String, Set<KeyRef>)] = [
            ("all keys", all), ("one row", Set(rows[0].keys.map { .init(curve: rows[0].id, key: $0.id) })),
            ("half the keys", Set(rows.flatMap { row in row.keys.suffix(50).map { KeyRef(curve: row.id, key: $0.id) } }))]
        for (name, refs) in choices {
            for scaled in [false, true] {
                let history = TransactionHistory(initialSnapshot: doc)
                _ = try history.beginPreview(label: "Move Keys").get()
                var edit = [Double](), command = [Double](), list = [Double]()
                for i in 0..<120 {
                    let change: KeyCurveEdit = scaled ? .scaleTime(refs, pivot: 0, factor: 1 + Double(i + 1) / 1000)
                        : .move(refs, ticks: Int64(i + 1) * 1000, value: Double(i) / 500, axes: [0, 1, 2])
                    var start = clock()
                    _ = try doc.applying(change, clipID: clip)
                    edit.append(Double(clock() - start) / 1000)
                    start = clock()
                    let next = try history.updatePreview(command: .editCurves(clipID: clip, edit: change)).get().snapshot
                    command.append(Double(clock() - start) / 1000)
                    start = clock()
                    _ = next.animationCurves(clipID: clip)
                    list.append(Double(clock() - start) / 1000)
                }
                func p(_ values: [Double]) -> String {
                    let sorted = values.sorted()
                    return String(format: "p50 %.2f p95 %.2f", sorted[60], sorted[114])
                }
                lines.append("\(scaled ? "scale" : "move") \(name), CPU ms: edit \(p(edit)), command \(p(command)), rows \(p(list))")
            }
        }
        return lines
    }
}

private extension DocumentSnapshot {
    /// Fails here, not in the measured part, when the scene itself is wrong.
    func validatedAnimation() throws -> DocumentSnapshot {
        try validateActions()
        return self
    }
}
