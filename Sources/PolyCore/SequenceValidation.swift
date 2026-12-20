import Foundation

public extension SequenceTimeline {
    func validate() throws {
        guard (1...2).contains(formatVersion), (16...4096).contains(width), (16...4096).contains(height),
              (1...120).contains(rate.value), (0...100_000_000).contains(timecodeStart),
              assets.count <= 4096, nested.count <= 128 else {
            throw SequenceError("Unsupported sequence dimensions, version, rate or resource count.")
        }
        var assetIDs = Set<UUID>()
        for asset in assets {
            guard assetIDs.insert(asset.id).inserted, (1...4096).contains(asset.path.utf8.count),
                  !asset.path.contains("://"), !asset.path.utf8.contains(0),
                  (0...10_000_000).contains(asset.firstFrame),
                  (0.1...1000).contains((asset.frameRate ?? rate).value),
                  asset.kind != .imageSequence || asset.path.components(separatedBy: "{frame}").count == 2 else {
                throw SequenceError("Duplicate asset ID, invalid frame rate or malformed media path.")
            }
        }
        let frameable = Set(assets.filter { $0.kind != .scene && $0.kind != .sound }.map(\.id))
        let edits = [root] + nested
        guard Set(edits.map(\.id)).count == edits.count else { throw SequenceError("Duplicate sequence ID.") }
        let byID = Dictionary(uniqueKeysWithValues: edits.map { ($0.id, $0) })
        var strips = Set<UUID>(), depth = [UUID: Int](), pending = Set<UUID>()
        var expanded = [UUID: Int]()
        func visit(_ edit: SequenceEdit) throws -> Int {
            if let known = depth[edit.id] { return known }
            guard pending.count < 16, pending.insert(edit.id).inserted else {
                throw SequenceError("Recursive or excessively nested sequence \(edit.name).")
            }
            defer { pending.remove(edit.id) }
            guard (1...10_000_000).contains(edit.duration), edit.markers.count <= 4096,
                  edit.markers.allSatisfy({ (0..<edit.duration).contains($0.frame) && $0.name.utf8.count <= 255 }),
                  edit.name.utf8.count <= 255 else { throw SequenceError("Invalid sequence range, name or marker.") }
            var maximum = 1, total = edit.strips.count
            for strip in edit.strips {
                guard strips.insert(strip.id).inserted, strips.count <= 8192,
                      (0..<edit.duration).contains(strip.start), (1...edit.duration).contains(strip.duration),
                      strip.end <= edit.duration, (1...128).contains(strip.channel),
                      (0...10_000_000).contains(strip.trimOffset), (0...10_000_000).contains(strip.sourceIn),
                      (0.01...100).contains(strip.speed?.value ?? 1),
                      strip.name.utf8.count <= 255 else { throw SequenceError("Invalid strip or duplicate identity.") }
                if strip.framing != nil {
                    guard formatVersion == 2, case .asset(let id) = strip.source, frameable.contains(id) else {
                        throw SequenceError("Framing requires a visual media strip and a version 2 edit.")
                    }
                }
                let length = strip.originalDuration ?? strip.duration
                guard (1...10_000_000).contains(length), strip.trimOffset + strip.duration <= length,
                      (0...length).contains(strip.fadeIn), (0...length).contains(strip.fadeOut),
                      (0...16).contains(strip.gain), abs(strip.pan) <= 1, (0...1).contains(strip.opacity),
                      abs(strip.exposure) <= 32, (0.001...1000).contains(strip.scale),
                      abs(strip.rotation) <= 1e6, abs(strip.translation.x) <= 1e6, abs(strip.translation.y) <= 1e6 else {
                    throw SequenceError("Invalid automation or trim for \(strip.name).")
                }
                for (name, keys) in strip.curves {
                    guard let param = SequenceParameter(rawValue: name), keys.count <= 4096 else {
                        throw SequenceError("Unknown or oversized automation curve.")
                    }
                    var previous = -1
                    let range: ClosedRange<Double>
                    switch param {
                    case .opacity: range = 0...1
                    case .gain: range = 0...16
                    case .pan: range = -1...1
                    case .exposure: range = -32...32
                    case .scale: range = 0.001...1000
                    default: range = -1e6...1e6
                    }
                    for key in keys {
                        guard key.frame > previous, key.frame <= length, range.contains(key.value) else {
                            throw SequenceError("Automation keys must be ordered and in bounds.")
                        }
                        previous = key.frame
                    }
                }
                switch strip.source {
                case .asset(let id):
                    guard assetIDs.contains(id) else { throw SequenceError("Missing asset in \(strip.name).") }
                case .nested(let id):
                    guard let child = byID[id] else { throw SequenceError("Missing nested sequence.") }
                    let d = try visit(child)
                    let last = try strip.sourceFrame(at: strip.end - 1, timelineRate: rate)
                    guard d < 16, last < child.duration else { throw SequenceError("Nested edit ends too early.") }
                    maximum = max(maximum, 1+d)
                    total += expanded[id]!
                    guard total <= 65_536 else { throw SequenceError("Too many expanded strips.") }
                case .solid(let c), .title(_, let c, _):
                    guard (0..<4).allSatisfy({ abs(c[$0]) <= 1e6 }), (0...1).contains(c.w) else {
                        throw SequenceError("Invalid strip color.")
                    }
                    if case .title(let title, _, let size) = strip.source {
                        guard title.utf8.count <= 4096, (1...4096).contains(size) else {
                            throw SequenceError("Invalid title or point size.")
                        }
                    }
                }
            }
            expanded[edit.id] = total
            depth[edit.id] = maximum
            return maximum
        }
        for edit in edits { _ = try visit(edit) }
    }
}
