import Foundation

/// Which frames a scene plays. Playback, the timeline, new clips, tools and scripts all ask here.
extension DocumentSnapshot {
    /// The clip on the timeline: the chosen one, or the first of the others.
    public var shownClip: AnimationClip? {
        renderSettings.activeClipID.flatMap { clips[$0] } ?? clips.values.min { $0.id < $1.id }
    }

    /// The frames that play now, both ends included.
    public var shownFrames: ClosedRange<Int> {
        if let clip = shownClip { return clip.startFrame...max(clip.startFrame, clip.endFrame) }
        let frames = framesWithoutClip
        return frames.lowerBound...frames.upperBound - 1
    }

    /// What plays without a clip: two seconds from frame 0, all smoke and fire before and after them, baked or not, and particles to their
    /// last birth. Particles that begin early only fill the first frame, so their beginning does not count.
    /// Faces that blink get ten seconds, because the first blink can take longer than two.
    public var framesWithoutClip: Range<Int> {
        let planned = objects.values.compactMap { $0.volume?.simulation }.filter { $0.frameCount > 0 }.map { $0.startFrame..<$0.endFrame + 1 }
        let baked = volumeBakes.values.map { $0.startFrame..<$0.startFrame + $0.frameCount }
        let births = objects.values.compactMap { $0.particles?.endFrame }.filter { $0 >= 0 }.map { 0..<$0 + 1 }
        return (planned + baked + births).reduce(0..<(hasBlinking ? 240 : 48)) { min($0.lowerBound, $1.lowerBound)..<max($0.upperBound, $1.upperBound) }
    }

    /// The frame to show without a clip, after `count` frames of playback from `start`. It loops.
    public func frameWithoutClip(_ count: Int, from start: Int) -> Int {
        let frames = framesWithoutClip, place = (start + count - frames.lowerBound) % frames.count
        return frames.lowerBound + (place < 0 ? place + frames.count : place)
    }

    /// A clip for a scene without one. It plays what the scene played before, so a first key never cuts off smoke or fire.
    public func newClip(id: ClipID = ClipID(), name: String = "Main") -> AnimationClip {
        let frames = framesWithoutClip
        return AnimationClip(id: id, name: name, fps: 24, startFrame: frames.lowerBound, endFrame: frames.upperBound - 1, terminalKeyFrame: frames.upperBound)
    }

    /// Whether a clip is still as it was made: two seconds, without keys, strips or markers.
    func isUntouched(_ clip: AnimationClip) -> Bool {
        clip.startFrame == 0 && clip.endFrame == 47 && clip.tracks.isEmpty && clip.action.map { $0.layers.isEmpty && $0.markers.isEmpty } != false
            && propertyAnimation?.curves.contains { $0.clipID == clip.id } != true
    }

    /// Fits new smoke or fire and the timeline to each other. The timeline grows while nobody has worked on it. After that it stays, and the
    /// bake becomes as long as the animation, unless `keepsFrames` says that someone chose its frames.
    public func timing(of volume: SceneVolume, keepsFrames: Bool = false) -> VolumeTiming {
        guard let gas = volume.simulation, gas.frameCount > 0 else { return VolumeTiming(volume: volume, commands: [], frames: shownFrames, message: nil) }
        let shown = shownFrames, wanted = min(shown.lowerBound, gas.startFrame)...max(shown.upperBound, gas.endFrame), title = volume.kind.title.lowercased()
        guard wanted != shown else { return VolumeTiming(volume: volume, commands: [], frames: shown, message: nil) }
        let grown = "The timeline now runs to frame \(wanted.upperBound), as long as the \(title)."
        guard let clip = shownClip else { return VolumeTiming(volume: volume, commands: [], frames: wanted, message: grown) }
        if isUntouched(clip), let command = try? clipCommand(clipID: clip.id, name: nil, startFrame: wanted.lowerBound, endFrame: wanted.upperBound) {
            return VolumeTiming(volume: volume, commands: [command], frames: wanted, message: grown)
        }
        guard !keepsFrames else {
            return VolumeTiming(volume: volume, commands: [], frames: shown, message: "The animation still runs from frame \(shown.lowerBound) to \(shown.upperBound), so the rest of the \(title) does not play.")
        }
        var fitted = volume
        fitted.simulation?.startFrame = shown.lowerBound
        fitted.simulation?.endFrame = min(shown.upperBound, shown.lowerBound + gas.frameCount - 1)
        var made = VolumeTiming(volume: fitted, commands: [], frames: shown, message: "The \(title) ends with your animation, at frame \(fitted.simulation?.endFrame ?? 0).")
        // Longer frames move no keys. A clip that a run writes keeps its length.
        let last = shown.lowerBound + gas.frameCount - 1
        if last > shown.upperBound, keyEditRefusal(clipID: clip.id) == nil, let command = try? clipCommand(clipID: clip.id, name: nil, startFrame: nil, endFrame: last) {
            var whole = volume
            whole.simulation?.startFrame = shown.lowerBound
            whole.simulation?.endFrame = last
            made.whole = .init(volume: whole, timeline: command, lastFrame: last)
        }
        return made
    }
}

extension DocumentSnapshot {
    /// Says so when particles are born after the last frame that plays. That happens only when someone names their frames.
    public func timelineNote(particles id: ObjectID) -> String? {
        guard let particles = objects[id]?.particles, particles.endFrame > shownFrames.upperBound else { return nil }
        return "The animation still runs from frame \(shownFrames.lowerBound) to \(shownFrames.upperBound), so particles born later do not play."
    }
}

/// New smoke or fire that fits the timeline.
public struct VolumeTiming: Sendable {
    public let volume: SceneVolume
    /// They belong in the undo step that adds the volume.
    public let commands: [DocumentCommand]
    /// What the scene plays afterwards.
    public let frames: ClosedRange<Int>
    /// Says what was fitted to what. Nil when both already agreed.
    public let message: String?
    /// The way to the full length, when the animation cut the bake short.
    public fileprivate(set) var whole: Whole?

    public struct Whole: Sendable {
        public let volume: SceneVolume
        public let timeline: DocumentCommand
        public let lastFrame: Int
    }
}
