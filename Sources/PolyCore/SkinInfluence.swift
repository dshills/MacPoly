import Foundation

/// The bones that move one point of a mesh, and how much. Most points follow up to four bones. A point can follow up to eight.
/// The strongest four come first, so code that looks for the strongest bone only needs `weights`.
public struct VertexSkinInfluence: Sendable, Hashable {
    public var jointIndices: SIMD4<UInt16>
    /// Bones five to eight. They count only where `moreWeights` is above zero.
    public private(set) var moreJoints: SIMD4<UInt16> = .zero
    public var weights: SIMD4<Float>
    public private(set) var moreWeights: SIMD4<Float> = .zero

    /// The most bones that one point can follow.
    public static let most = 8

    public init(jointIndices: SIMD4<UInt16> = .zero, weights: SIMD4<Float> = SIMD4<Float>(1, 0, 0, 0)) {
        self.jointIndices = jointIndices
        let clamped = SIMD4<Float>(
            max(0, weights.x),
            max(0, weights.y),
            max(0, weights.z),
            max(0, weights.w)
        )
        let sum = clamped.x + clamped.y + clamped.z + clamped.w
        if sum > 1e-6 {
            self.weights = clamped / sum
        } else {
            self.weights = SIMD4<Float>(1, 0, 0, 0)
        }
    }

    /// Both halves exactly as given, such as from a file.
    public init(exactly joints: SIMD8<UInt16>, weights: SIMD8<Float>) {
        jointIndices = joints.lowHalf
        moreJoints = joints.highHalf
        self.weights = weights.lowHalf
        moreWeights = weights.highHalf
    }

    /// The strongest `limit` of these shares, brought to a sum of one. A bone that comes twice counts once with both shares.
    /// Equal shares go by the number of the bone, so the order in which they arrive does not matter.
    /// Without any share the point has no bones at all.
    public init?(shares: some Sequence<(bone: UInt16, share: Float)>, limit: Int) {
        var all = [(bone: UInt16, share: Float)]()
        for one in shares where one.share > 0 {
            if let known = all.firstIndex(where: { $0.bone == one.bone }) { all[known].share += one.share } else { all.append(one) }
        }
        all.sort { $0.share != $1.share ? $0.share > $1.share : $0.bone < $1.bone }
        let kept = all.prefix(min(max(1, limit), Self.most)), sum = kept.reduce(Float(0)) { $0 + $1.share }
        guard sum.isFinite, sum > 0 else { return nil }
        var joints = SIMD8<UInt16>.zero, values = SIMD8<Float>.zero
        for (k, one) in kept.enumerated() { joints[k] = one.bone; values[k] = one.share / sum }
        // Rounding leaves a trace. The strongest bone takes it.
        values[0] += 1 - values.sum()
        self.init(exactly: joints, weights: values)
    }

    /// Whether the point follows more than four bones.
    public var usesMore: Bool { moreWeights != .zero }
    /// The places to look at with `joint` and `share`: four, or eight for a point that uses them.
    public var slots: Range<Int> { 0..<(usesMore ? Self.most : 4) }
    public func joint(_ slot: Int) -> UInt16 { slot < 4 ? jointIndices[slot] : moreJoints[slot - 4] }
    public func share(_ slot: Int) -> Float { slot < 4 ? weights[slot] : moreWeights[slot - 4] }
    /// Every bone with a share above zero.
    public var shares: [(bone: UInt16, share: Float)] { slots.compactMap { share($0) > 0 ? (joint($0), share($0)) : nil } }
    /// How much one bone moves the point.
    public func total(of bone: UInt16) -> Float { slots.reduce(0) { joint($1) == bone ? $0 + share($1) : $0 } }

    /// The point with its four strongest bones, for work that takes four. A point that follows no more than that is unchanged.
    public var four: VertexSkinInfluence { usesMore ? Self(shares: shares, limit: 4) ?? self : self }

    /// The same shares with other numbers for the bones, such as after an armature lost some.
    public func renumbered(_ number: (UInt16) -> UInt16) -> VertexSkinInfluence {
        var result = self
        for k in 0..<4 { result.jointIndices[k] = number(jointIndices[k]) }
        if usesMore { for k in 0..<4 { result.moreJoints[k] = number(moreJoints[k]) } }
        return result
    }

    /// How many bones a point may follow when it is made from these. Four, unless one of them already follows more.
    public static func room(_ others: some Sequence<VertexSkinInfluence>) -> Int { others.contains(where: \.usesMore) ? most : 4 }
}

extension VertexSkinInfluence: Codable {
    private enum CodingKeys: String, CodingKey { case jointIndices, weights, moreJoints, moreWeights }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        jointIndices = try c.decode(SIMD4<UInt16>.self, forKey: .jointIndices)
        weights = try c.decode(SIMD4<Float>.self, forKey: .weights)
        moreJoints = try c.decodeIfPresent(SIMD4<UInt16>.self, forKey: .moreJoints) ?? .zero
        moreWeights = try c.decodeIfPresent(SIMD4<Float>.self, forKey: .moreWeights) ?? .zero
    }

    /// A point with up to four bones is written as it always was.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(jointIndices, forKey: .jointIndices)
        try c.encode(weights, forKey: .weights)
        guard usesMore else { return }
        try c.encode(moreJoints, forKey: .moreJoints)
        try c.encode(moreWeights, forKey: .moreWeights)
    }
}

public extension MeshSkinBinding {
    /// How many points follow more than four bones.
    var pointsWithMoreBones: Int { vertexWeights.values.count(where: \.usesMore) }
    var usesMoreBones: Bool { vertexWeights.values.contains(where: \.usesMore) }
}
