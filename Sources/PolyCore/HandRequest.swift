import Foundation
import simd

/// What to do with the hands of a character: a ready pose, sliders on top of it, and something to close around.
public struct HandRequest: Sendable, Equatable {
    public enum Side: String, Sendable, CaseIterable, Codable {
        case left, right, both
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }

    public var skeletonID: SkeletonID
    public var side: Side
    /// The pose to begin with, and one to go toward by `amount` from 0 to 1.
    public var pose: HandPose.Ready, toward: HandPose.Ready?, amount: Double
    /// From -1 to 1.
    public var curl: Double, spread: Double, thumb: Double
    /// The thing that the fingers close around.
    public var gripID: ObjectID?
    /// How to hold it.
    public var grasp: HandGrasp
    /// Whether the palm goes to the thing first: what the hand carries settles into it, and to anything else the hand moves with its arm.
    public var movesWrist: Bool
    /// Nil sets the still pose, and every clip that moves these fingers for its whole length.
    public var clipID: ClipID?
    /// Only a key at this frame of the clip, instead of its whole length.
    public var frame: Int?

    public init(skeletonID: SkeletonID, side: Side = .both, pose: HandPose.Ready = .relaxed, toward: HandPose.Ready? = nil, amount: Double = 0.5, curl: Double = 0, spread: Double = 0, thumb: Double = 0,
                gripID: ObjectID? = nil, movesWrist: Bool = true, clipID: ClipID? = nil, frame: Int? = nil, grasp: HandGrasp = .auto) {
        self.skeletonID = skeletonID
        self.side = side
        self.pose = pose
        self.toward = toward
        self.amount = amount
        self.curl = curl
        self.spread = spread
        self.thumb = thumb
        self.gripID = gripID
        self.movesWrist = movesWrist
        self.clipID = clipID
        self.frame = frame
        self.grasp = grasp
    }

    /// The pose without anything in the hand.
    public var plain: HandPose { (toward.map { pose.pose.blended($0.pose, amount) } ?? pose.pose).adjusted(curl: curl, spread: spread, thumb: thumb) }

    /// What is wrong with the numbers, in words.
    public var problem: String? {
        guard (0...1).contains(amount) else { return "The amount goes from 0 to 1." }
        guard [curl, spread, thumb].allSatisfy({ (-1...1).contains($0) }) else { return "Curl, spread and thumb go from -1 to 1." }
        guard frame == nil || clipID != nil else { return "A frame needs a clip." }
        return nil
    }
}

public struct HandResult: Sendable {
    public var command: DocumentCommand
    /// Which hands hold on, how many fingers touch, and which clips changed.
    public var touching: [HandRequest.Side: Int]
    public var clips: [String]
    public var notes: [String]
    public init(command: DocumentCommand, touching: [HandRequest.Side: Int], clips: [String], notes: [String]) {
        self.command = command
        self.touching = touching
        self.clips = clips
        self.notes = notes
    }
}
