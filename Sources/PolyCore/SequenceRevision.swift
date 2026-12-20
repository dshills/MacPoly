import Foundation

public extension SequenceTimeline {
    /// Insert a revised range from a separately rendered image sequence.
    /// Use the same source numbering, even when speed and trims are fractional.
    @discardableResult
    mutating func replaceFrames(of stripID: UUID, in interval: Range<Int>, from path: String) throws -> UUID {
        try validate()
        var candidate = self
        func replace(in edit: inout SequenceEdit) throws -> (UUID, SequenceAsset)? {
            guard let index = edit.strips.firstIndex(where: { $0.id == stripID }) else { return nil }
            var segment = edit.strips[index]
            guard !interval.isEmpty, interval.lowerBound >= segment.start, interval.upperBound <= segment.end,
                  case .asset(let id) = segment.source,
                  let old = assets.first(where: { $0.id == id }), old.kind == .imageSequence else {
                throw SequenceError("Choose frames inside one numbered image strip.")
            }
            let revision = SequenceAsset(path, kind: .imageSequence, rate: old.frameRate, firstFrame: old.firstFrame)
            var pieces = [SequenceStrip]()
            if interval.lowerBound > segment.start {
                let rest = try segment.split(at: interval.lowerBound)
                pieces.append(segment)
                segment = rest
            }
            let tail = interval.upperBound < segment.end ? try segment.split(at: interval.upperBound) : nil
            segment.source = .asset(revision.id)
            pieces.append(segment)
            if let tail { pieces.append(tail) }
            edit.strips.replaceSubrange(index...index, with: pieces)
            return (segment.id, revision)
        }
        var result = try replace(in: &candidate.root)
        for i in candidate.nested.indices where result == nil {
            result = try replace(in: &candidate.nested[i])
        }
        guard let (segment, revision) = result else { throw SequenceError("The selected strip was removed.") }
        candidate.assets.append(revision)
        try candidate.validate()
        self = candidate
        return segment
    }
}
