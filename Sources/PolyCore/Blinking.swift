import Foundation

/// A face that blinks by itself. When it blinks follows from the time and from the object alone, so scrubbing,
/// playing and rendering frames in any order all show the same eyes at the same time.
public struct Blinking: Codable, Hashable, Sendable {
    /// The keys that close the eyes: one for each eye, or one for both.
    public var keys: [ShapeKeyID]
    public init(keys: [ShapeKeyID]) { self.keys = keys }

    /// Seconds from one blink to the next, on average.
    public static let pause = 4.0
    /// A clip that is shorter than this keeps the eyes open. Blinking in every round of a quick walk would look nervous.
    public static let shortestClip = 2.0
    static let closing = 0.08, opening = 0.16, hold = 0.02

    /// How far the eyes are closed, from 0 to 1, `time` seconds after the start of a clip that is `length` seconds long.
    /// Every blink lies within the clip as a whole, so the eyes are open at both ends and a loop joins up.
    public static func amount(at time: Double, length: Double?, fps: Double, owner: UUID) -> Double {
        guard time.isFinite, time >= 0, fps > 0, length.map({ $0 >= shortestClip && time <= $0 }) ?? true else { return 0 }
        /// The middle of a blink lies on a frame, so that every blink shows closed eyes at least once.
        func framed(_ t: Double) -> Double { (t * fps).rounded() / fps }
        func fits(_ middle: Double) -> Bool { length.map { middle + hold + opening <= $0 } ?? true }
        let round = (time / pause).rounded(.down), first = framed(1.2 + 1.6 * chance(owner, 0))
        var middle = framed(round * pause + 1.2 + 1.6 * chance(owner, UInt64(min(round, 1e15))))
        // A clip that ends before its first blink gets one near its middle.
        if let length, !fits(first) { middle = framed(length * (0.4 + 0.2 * chance(owner, 0))) }
        guard fits(middle) else { return 0 }
        let away = time - middle, open = away < 0 ? (-away - hold) / closing : (away - hold) / opening
        let t = min(max(open, 0), 1)
        return 1 - t * t * (3 - 2 * t)
    }

    /// An even number from 0 to 1 that is always the same for this object and round.
    private static func chance(_ owner: UUID, _ round: UInt64) -> Double {
        var state: UInt64 = 0xcbf2_9ce4_8422_2325
        withUnsafeBytes(of: owner.uuid) { for byte in $0 { state = (state ^ UInt64(byte)) &* 0x100_0000_01b3 } }
        state = state &+ round &* 0x9e37_79b9_7f4a_7c15
        state = (state ^ (state >> 30)) &* 0xbf58_476d_1ce4_e5b9
        state = (state ^ (state >> 27)) &* 0x94d0_49bb_1331_11eb
        return Double((state ^ (state >> 31)) >> 11) / Double(UInt64(1) << 53)
    }
}

public extension MeshObjectData {
    /// The keys that close the eyes, found by name: a left and a right one, or one for both.
    var blinkKeys: [ShapeKeyID] {
        let found = shapeKeys.filter { $0.name.lowercased().contains("blink") }
        for key in found {
            if let other = SkeletonResource.oppositeSideName(key.name), let partner = found.first(where: { $0.name == other }) { return [key.id, partner.id] }
        }
        return found.first.map { [$0.id] } ?? []
    }

    func validateBlinking() throws {
        guard let blinking else { return }
        let known = Set(shapeKeys.map(\.id))
        guard (1...8).contains(blinking.keys.count), Set(blinking.keys).count == blinking.keys.count, blinking.keys.allSatisfy(known.contains) else {
            throw PolyCoreError.invalidOperation("Automatic blinking needs shape keys of this object, each once.")
        }
    }
}

public extension DocumentSnapshot {
    /// Turns automatic blinking of a face on or off.
    func blinkingCommand(_ on: Bool, for objectID: ObjectID) throws -> DocumentCommand {
        guard let data = objects[objectID]?.kind.meshData else { throw PolyCoreError.invalidOperation("Choose an object with a face.") }
        guard on else { return .setBlinking(objectID: objectID, blinking: nil) }
        let keys = data.blinkKeys
        guard !keys.isEmpty else { throw PolyCoreError.invalidOperation("Blinking needs a shape key that closes the eyes. Add one with “blink” in its name, such as eyeBlinkLeft.") }
        return .setBlinking(objectID: objectID, blinking: Blinking(keys: keys))
    }

    var hasBlinking: Bool { objects.values.contains { $0.kind.meshData?.blinking != nil } }

    /// For games that blink the eyes themselves.
    func withoutBlinking() -> DocumentSnapshot {
        var scene = self
        for (id, object) in objects {
            guard var data = object.kind.meshData, data.blinking != nil else { continue }
            data.blinking = nil
            scene.objects[id]?.kind = .mesh(data)
        }
        return scene
    }
}

public extension AnimationClip {
    /// Seconds of one round of this clip.
    var blinkLength: Double {
        TimeClock.ticksToSeconds(tick(atFrame: max(terminalKeyFrame ?? endFrame, endFrame + 1)) - startTick)
    }
}
