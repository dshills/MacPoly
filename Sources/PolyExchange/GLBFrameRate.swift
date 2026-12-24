import Foundation

/// glTF keeps time in seconds. Its keys still show how many frames a second they were made for.
enum GLBFrameRate {
    /// The first usual rate that puts every key on a frame. Some exports, ours too, add keys between the frames,
    /// so a rate with a key on every frame counts as well. Nil when nothing fits.
    static func find(_ times: [Double]) -> Int? {
        guard let first = times.min(), let last = times.max(), last > 0 else { return nil }
        /// The frame of a key. Files keep single precision, and some programs add up small steps.
        func frame(_ time: Double, _ rate: Int) -> Int? {
            let value = time * Double(rate), whole = value.rounded()
            return abs(value - whole) <= 0.01 + time * 1e-4 && abs(whole) < 1e9 ? Int(whole) : nil
        }
        let rates = [24, 25, 30, 48, 50, 60, 120]
        return rates.first { rate in times.allSatisfy { frame($0, rate) != nil } } ?? rates.first { rate in
            let frames = Set(times.compactMap { frame($0, rate) }), all = (last - first) * Double(rate)
            return frames.count > 4 && Double(frames.count) >= all.rounded(.down)
        }
    }

    /// Every key time of one animation. Channels usually share them.
    static func times(_ animation: Any, _ read: (Int) throws -> [Double]) throws -> [Double] {
        guard let samplers = (animation as? [String: Any])?["samplers"] as? [Any] else { return [] }
        return try Set(samplers.compactMap { GLBImporter.intValue(($0 as? [String: Any])?["input"]) }).flatMap(read)
    }
}
