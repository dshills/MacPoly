import CoreFoundation
import Foundation
import PolyCore

/// Read and write OTIO JSON directly. No adapters, Python plug-ins or media
/// linkers execute while inspecting a timeline.
public enum OTIOExchange {
    public enum Paths: Sendable { case relative, absolute }

    public struct Imported: Sendable {
        /// Paths are relative to the OTIO file, including relocated references.
        public let timeline: SequenceTimeline
        public let warnings: [String]
    }

    private typealias Object = [String: Any]
    private static let limit = 16 << 20

    private static func time(_ frames: Int, _ rate: RationalRate) -> Object {
        ["OTIO_SCHEMA": "RationalTime.1", "rate": rate.value, "value": frames]
    }

    private static func range(_ first: Int, _ count: Int, _ rate: RationalRate) -> Object {
        ["OTIO_SCHEMA": "TimeRange.1", "start_time": time(first, rate), "duration": time(count, rate)]
    }

    private static func item(_ type: String, _ name: String = "") -> Object {
        ["OTIO_SCHEMA": type, "name": name, "metadata": Object(), "source_range": NSNull(),
         "effects": [], "markers": [], "enabled": true, "color": NSNull()]
    }

    private static func kind(_ path: String, audio: Bool) throws -> SequenceMediaKind {
        let ext = (path as NSString).pathExtension.lowercased()
        if audio && ["wav", "aiff", "aif", "caf", "m4a", "mp3", "aac", "flac"].contains(ext) { return .sound }
        if !audio && ["png", "jpg", "jpeg", "tif", "tiff", "exr"].contains(ext) { return .still }
        if !audio && ["mp4", "mov", "m4v", "avi"].contains(ext) { return .movie }
        throw SequenceError("Unsupported OTIO media or track type for \((path as NSString).lastPathComponent).")
    }

    /// Preserve exact native rate terms as supplemental metadata. Ordinary
    /// readers use the standard RationalTime values and track order.
    public static func write(_ timeline: SequenceTimeline, mediaRoot: URL, to url: URL,
                             paths: Paths = .relative, replace: Bool = false) throws {
        try timeline.validate()
        guard url.isFileURL, url.pathExtension.lowercased() == "otio", mediaRoot.isFileURL,
              timeline.nested.isEmpty, !timeline.root.strips.isEmpty else {
            throw SequenceError("Choose a local .otio file and flatten nested edits into media cuts first.")
        }
        let directory = url.deletingLastPathComponent()
        let base = URL(fileURLWithPath: mediaRoot.path, isDirectory: true)
        let copy = try timeline.rebased(from: base, to: directory)
        let assets = Dictionary(uniqueKeysWithValues: copy.assets.map { ($0.id, $0) })
        let rate = copy.rate
        let edit = copy.root
        let groups = Dictionary(grouping: edit.strips, by: \.channel)
        var tracks = [Object]()
        for channel in groups.keys.sorted() {
            var children = [Object]()
            var position = 0
            var trackKind: String?
            func gap(until frame: Int) {
                guard frame > position else { return }
                var blank = item("Gap.1")
                blank["source_range"] = range(0, frame - position, rate)
                children.append(blank)
            }
            for strip in groups[channel]!.sorted(by: { $0.start < $1.start }) {
                guard strip.start >= position else {
                    throw SequenceError("Separate overlapping strips on channel \(channel) before OTIO export.")
                }
                guard case .asset(let id) = strip.source, let asset = assets[id],
                      [.movie, .sound, .still].contains(asset.kind) else {
                    throw SequenceError("Render “\(strip.name)” to a movie, still or sound file first.")
                }
                guard (asset.frameRate ?? rate).value == rate.value, (strip.speed?.value ?? 1) == 1,
                      !strip.muted, strip.fadeIn == 0, strip.fadeOut == 0, strip.curves.isEmpty,
                      strip.framing == nil || strip.framing == .stretch, strip.transition == .dissolve,
                      strip.gain == 1, strip.pan == 0, strip.opacity == 1, strip.exposure == 0,
                      strip.translation == .zero, strip.scale == 1, strip.rotation == 0 else {
                    throw SequenceError("Bake effects, retiming, framing or mixed media rates on “\(strip.name)” first.")
                }
                let audio = asset.kind == .sound
                let lane = audio ? "Audio" : "Video"
                guard trackKind == nil || trackKind == lane else {
                    throw SequenceError("Move picture and sound to separate channels before OTIO export.")
                }
                trackKind = lane
                let first = strip.sourceIn + strip.trimOffset + (asset.kind == .movie ? asset.firstFrame : 0)
                guard first <= 10_000_000, !asset.path.contains("{frame}"),
                      try kind(asset.path, audio: audio) == asset.kind else {
                    throw SequenceError("Check the source start and media type for “\(strip.name)”.")
                }
                let media = try asset.url(root: directory)
                guard (try? media.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                    throw SequenceError("Relink offline media “\(media.lastPathComponent)” before exporting.")
                }
                gap(until: strip.start)
                var clip = item("Clip.2", strip.name)
                clip["source_range"] = range(first, strip.duration, rate)
                // Retain the original audio sample phase when a fractional-rate
                // edit split a sound strip between two 48 kHz sample boundaries.
                if audio, strip.trimOffset > 0 {
                    clip["metadata"] = ["macpoly_trim": strip.trimOffset, "macpoly_in": strip.sourceIn,
                                        "macpoly_length": strip.originalDuration ?? strip.duration]
                }
                let reference: Object = ["OTIO_SCHEMA": "ExternalReference.1", "metadata": Object(),
                    "name": "", "available_range": NSNull(), "available_image_bounds": NSNull(),
                    "target_url": try location(paths == .relative ? asset.path : media.path)]
                clip["media_references"] = ["DEFAULT_MEDIA": reference]
                clip["active_media_reference_key"] = "DEFAULT_MEDIA"
                children.append(clip)
                position = strip.end
            }
            gap(until: edit.duration)
            var track = item("Track.1", "Channel \(channel)")
            track["metadata"] = ["macpoly_channel": channel]
            track["children"] = children
            track["kind"] = trackKind
            tracks.append(track)
        }
        var stack = item("Stack.1", "tracks")
        stack["children"] = tracks
        stack["markers"] = edit.markers.map { marker -> Object in
            ["OTIO_SCHEMA": "Marker.3", "name": marker.name, "metadata": Object(),
             "color": ["OTIO_SCHEMA": "Color.1", "r": 1.0, "g": 0.0, "b": 0.0, "a": 1.0, "name": "Red"],
             "marked_range": range(marker.frame, 0, rate), "comment": ""]
        }
        let metadata: Object = ["macpoly_width": copy.width, "macpoly_height": copy.height,
            "macpoly_rate_n": rate.numerator, "macpoly_rate_d": rate.denominator]
        let root: Object = ["OTIO_SCHEMA": "Timeline.1", "name": edit.name, "metadata": metadata,
                            "global_start_time": time(copy.timecodeStart, rate), "tracks": stack]
        let data = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys, .withoutEscapingSlashes])
        guard data.count <= limit else { throw SequenceError("OTIO export exceeds the 16 MiB profile limit.") }
        if replace { try data.write(to: url, options: .atomic) }
        else {
            let staging = directory.appendingPathComponent(".otio-\(UUID().uuidString)")
            try data.write(to: staging, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: staging) }
            try FileManager.default.moveItem(at: staging, to: url)
        }
    }

    private static func location(_ path: String) throws -> String {
        guard !path.contains("\\"), !path.contains(":"), !path.contains("?"), !path.contains("#"),
              !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw SequenceError("Rename media using regular local path components before exporting OTIO.")
        }
        return path.hasPrefix("/") ? "file://" + encoded : encoded
    }

    /// Every reference stays under the chosen directory. Relink is an explicit
    /// operation on one flat folder. Ambiguous replacements fail the whole edit.
    private struct Media {
        let file: URL
        let root: ExchangeRoot
        let relink: Bool
        var references = [String: String]()
        var assets = [SequenceAsset]()
        var ids = [String: UUID]()

        mutating func resolve(_ raw: String, audio: Bool) throws -> UUID {
            let value = raw.hasPrefix("file:///") ? String(raw.dropFirst(7)) : raw
            guard (1...16384).contains(value.utf8.count), let path = value.removingPercentEncoding,
                  !path.hasPrefix("//"), !path.contains(":"), !path.contains("\\"),
                  !path.contains("?"), !path.contains("#"), !path.contains("{frame}"),
                  !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                throw SequenceError("OTIO media must use a plain local path or file:/// URL.")
            }
            let kind = try OTIOExchange.kind(path, audio: audio)
            let name = (path as NSString).lastPathComponent
            let resolved: URL
            do {
                let relative: String
                let anchor: URL
                if relink {
                    relative = name
                    anchor = root.root.appendingPathComponent("Edit.otio")
                } else if path.hasPrefix("/") {
                    let components = (path as NSString).pathComponents
                    let prefix = root.root.pathComponents
                    guard components.starts(with: prefix) else { throw SequenceError("Outside authorized directory.") }
                    relative = components.dropFirst(prefix.count).joined(separator: "/")
                    anchor = root.root.appendingPathComponent("Edit.otio")
                } else {
                    relative = path
                    anchor = file
                }
                resolved = try root.resolve(location(relative), relativeTo: anchor)
            } catch {
                throw SequenceError("“\(name)” is offline, linked through a symlink or outside the media folder. Choose a common parent or import with relinking.")
            }
            if relink, let old = references[resolved.path], old != path {
                throw SequenceError("Two different OTIO sources use “\(name)”. Relink them separately in the source edit.")
            }
            references[resolved.path] = path
            if let id = ids[resolved.path] { return id }
            guard assets.count < 4096 else { throw SequenceError("Too many OTIO source files.") }
            let asset = SequenceAsset(resolved.path, kind: kind)
            assets.append(asset)
            ids[resolved.path] = asset.id
            return asset.id
        }
    }

    private static func number(_ input: Any?) throws -> Double {
        guard let n = input as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else {
            throw SequenceError("OTIO timing and dimensions require finite numbers.")
        }
        return n.doubleValue
    }

    private static func integer(_ input: Any?) throws -> Int {
        let n = try number(input)
        guard let result = Int(exactly: n), (0...100_000_000).contains(result) else {
            throw SequenceError("Use whole, nonnegative OTIO frame numbers inside the supported range.")
        }
        return result
    }

    /// Continued fractions recover common rates like 24000/1001 without
    /// treating an explicitly authored decimal 23.976 as that different rate.
    private static func rational(_ input: Any?) throws -> RationalRate {
        let value = try number(input)
        // Blender serializes its integer fps divided by a Float fps_base.
        // Identify that exact binary quotient, never a nearby decimal rate.
        for fps in [24, 30, 48, 60, 120] where value == Double(fps) / Double(Float(1.001)) {
            return try RationalRate(fps * 1000, 1001)
        }
        var n = 1, d = 0, previousN = 0, previousD = 1, fraction = value
        while (1...1_000_000).contains(fraction) {
            let a = Int(fraction)
            (previousN, n) = (n, n * a + previousN)
            (previousD, d) = (d, d * a + previousD)
            guard n <= 1_000_000, d <= 1_000_000 else { break }
            if abs(Double(n) / Double(d) - value) <= value.ulp * 4 { return try RationalRate(n, d) }
            fraction = 1 / (fraction - Double(a))
        }
        throw SequenceError("Cannot represent the OTIO rate exactly. Use an explicit rational frame rate.")
    }

    private static func ticks(_ input: Any?, _ rate: RationalRate) throws -> Int {
        guard let t = input as? Object, t["OTIO_SCHEMA"] as? String == "RationalTime.1" else {
            throw SequenceError("Missing OTIO RationalTime.")
        }
        let src = try rational(t["rate"])
        var frame = try number(t["value"])
        let raw = try number(t["rate"])
        if frame != frame.rounded(), src.denominator == 1001,
           raw == Double(src.numerator / 1000) / Double(Float(1.001)) {
            // Fractional audio offsets can use that same rounded fps_base.
            // Accept only a rescaling that lands on an exact frame within FP error.
            let restored = frame * src.value / raw
            if abs(restored - restored.rounded()) <= restored.ulp * 64 { frame = restored.rounded() }
        }
        let n = Int128(try integer(frame)) * Int128(rate.numerator) * Int128(src.denominator)
        let d = Int128(src.numerator) * Int128(rate.denominator)
        guard n % d == 0, n / d <= 100_000_000 else {
            throw SequenceError("OTIO timing falls between edit frames or exceeds the frame limit.")
        }
        return Int(n / d)
    }

    private static func interval(_ input: Any?, _ rate: RationalRate) throws -> (start: Int, length: Int) {
        guard let r = input as? Object, r["OTIO_SCHEMA"] as? String == "TimeRange.1" else {
            throw SequenceError("Missing OTIO source range.")
        }
        return try (ticks(r["start_time"], rate), ticks(r["duration"], rate))
    }

    private static func present(_ input: Any?) -> Bool { input != nil && !(input is NSNull) }

    private static func check(_ node: Object, stack: Bool = false) throws {
        let enabled = node["enabled"] as? NSNumber
        guard node["enabled"] == nil || (enabled.map {
            CFGetTypeID($0) == CFBooleanGetTypeID() && $0.boolValue
        } == true), (node["effects"] == nil || (node["effects"] as? [Any])?.isEmpty == true),
              stack || node["markers"] == nil || (node["markers"] as? [Any])?.isEmpty == true else {
            throw SequenceError("Flatten OTIO effects, muted items and per-clip markers before import.")
        }
    }

    private static func clip(_ node: Object, audio: Bool, rate: RationalRate,
                             media: inout Media) throws -> (UUID, Int, Int) {
        if let meta = node["metadata"] as? Object, let blender = meta["blender"] as? Object,
           let strip = blender["strip"] as? Object {
            func defaults(_ fields: Object, _ values: [String: Double]) throws {
                for (key, fallback) in values {
                    if let parameter = fields[key], try number(parameter) != fallback {
                        throw SequenceError("Bake Blender strip parameter “\(key)” before importing.")
                    }
                }
            }
            try defaults(strip, ["volume": 1, "pan": 0, "blend_alpha": 1, "speed_factor": 1,
                                 "color_multiply": 1, "color_saturation": 1, "strobe": 1, "stream_index": 0])
            if let transform = strip["transform"] as? Object {
                try defaults(transform, ["scale_x": 1, "scale_y": 1, "offset_x": 0, "offset_y": 0, "rotation": 0])
            }
            if let crop = strip["crop"] as? Object {
                try defaults(crop, ["min_x": 0, "min_y": 0, "max_x": 0, "max_y": 0])
            }
            for flag in ["use_flip_x", "use_flip_y", "use_reverse_frames", "use_deinterlace", "use_multiview"]
                where strip[flag] as? Bool == true {
                throw SequenceError("Bake Blender strip option “\(flag)” before importing.")
            }
            if let blend = strip["blend_type"] as? String, blend != "ALPHA_OVER" {
                throw SequenceError("Bake Blender blend mode “\(blend)” before importing.")
            }
            for name in ["modifiers", "retiming_keys"] where present(strip[name]) {
                guard (strip[name] as? [Any])?.isEmpty == true else {
                    throw SequenceError("Bake Blender strip “\(name)” before importing.")
                }
            }
        }
        let ref: Object?
        if node["OTIO_SCHEMA"] as? String == "Clip.1" { ref = node["media_reference"] as? Object }
        else {
            guard let references = node["media_references"] as? Object, references.count == 1,
                  let key = node["active_media_reference_key"] as? String else {
                throw SequenceError("Keep a single active media reference for each OTIO clip.")
            }
            ref = references[key] as? Object
        }
        guard let ref, ref["OTIO_SCHEMA"] as? String == "ExternalReference.1",
              let target = ref["target_url"] as? String else {
            throw SequenceError("Resolve missing, generated or sequence media to local OTIO external references.")
        }
        let available = present(ref["available_range"]) ? try interval(ref["available_range"], rate) : nil
        let source = present(node["source_range"]) ? try interval(node["source_range"], rate) : available
        guard let source, source.start >= (available?.start ?? 0), source.length > 0,
              source.start + source.length <= available.map({ $0.start + $0.length }) ?? 100_000_000 else {
            throw SequenceError("OTIO source range is missing or falls outside available media for \(target).")
        }
        let id = try media.resolve(target, audio: audio)
        return (id, source.start - (available?.start ?? 0), source.length)
    }

    public static func load(from url: URL, mediaRoot: URL? = nil, relinkByName: Bool = false,
                            width: Int = 1920, height: Int = 1080) throws -> Imported {
        guard url.isFileURL, url.pathExtension.lowercased() == "otio", !relinkByName || mediaRoot != nil else {
            throw SequenceError("Choose an OTIO JSON file and a local media folder for relinking.")
        }
        let directory = url.deletingLastPathComponent()
        let source = try ExchangeRoot(directory)
        let data = try source.read(location(url.lastPathComponent), relativeTo: url, maximumBytes: limit)
        try StrictJSONValidator.validate(data)
        guard let doc = try JSONSerialization.jsonObject(with: data) as? Object,
              doc["OTIO_SCHEMA"] as? String == "Timeline.1",
              let stack = doc["tracks"] as? Object, stack["OTIO_SCHEMA"] as? String == "Stack.1",
              !present(stack["source_range"]), let tracks = stack["children"] as? [Object],
              (1...128).contains(tracks.count) else {
            throw SequenceError("Choose one untrimmed OTIO Timeline.1 with 1–128 flat tracks.")
        }
        try check(stack, stack: true)
        let meta = doc["metadata"] as? Object ?? [:]
        let first = tracks.lazy.compactMap { track in
            (track["children"] as? [Object])?.first?["source_range"] as? Object
        }.first
        let start = doc["global_start_time"] as? Object
        let firstTime = first?["duration"] as? Object
        let value = try rational(start?["rate"] ?? firstTime?["rate"])
        var rate = value
        if meta["macpoly_rate_n"] != nil || meta["macpoly_rate_d"] != nil {
            rate = try RationalRate(integer(meta["macpoly_rate_n"]), integer(meta["macpoly_rate_d"]))
            guard rate.value == value.value else { throw SequenceError("Conflicting OTIO time base and metadata.") }
        }
        var warnings = Set<String>()
        if meta.keys.contains(where: { !$0.hasPrefix("macpoly_") }) {
            warnings.insert("Application-specific timeline metadata is omitted.")
        }
        if relinkByName { warnings.insert("Media relinked by filename. Verify the replacement takes.") }
        if meta["macpoly_width"] == nil || meta["macpoly_height"] == nil {
            warnings.insert("Using the current canvas for unspecified dimensions.")
        }
        var media = try Media(file: url, root: ExchangeRoot(mediaRoot ?? directory), relink: relinkByName)
        var edit = SequenceEdit(name: doc["name"] as? String ?? "Edit", duration: 0)
        var last = 0, total = 0
        for (index, track) in tracks.enumerated() {
            try check(track)
            guard track["OTIO_SCHEMA"] as? String == "Track.1", !present(track["source_range"]),
                  let kind = track["kind"] as? String, ["Video", "Audio"].contains(kind),
                  let children = track["children"] as? [Object], children.count <= 16512 - total else {
                throw SequenceError("Flatten nested or trimmed OTIO tracks and use video and audio cuts only.")
            }
            total += children.count
            let info = track["metadata"] as? Object
            let blender = info?["blender"] as? Object
            let channel = try (info?["macpoly_channel"] ?? blender?["channel"]).map(integer) ?? (index + 1)
            guard (1...128).contains(channel), channel > last else {
                throw SequenceError("OTIO channels must follow the track order without duplicates.")
            }
            last = channel
            if track["name"] as? String != "Channel \(channel)" {
                warnings.insert("Tracks use numbered channels. Track names and custom metadata are omitted.")
            }
            var position = 0
            for node in children {
                try check(node)
                switch node["OTIO_SCHEMA"] as? String {
                case "Gap.1":
                    position += try interval(node["source_range"], rate).length
                case "Clip.1", "Clip.2":
                    let (asset, first, count) = try clip(node, audio: kind == "Audio", rate: rate, media: &media)
                    var strip = SequenceStrip(node["name"] as? String ?? "", source: .asset(asset),
                                              start: position, duration: count, channel: channel)
                    strip.sourceIn = first
                    if let data = node["metadata"] as? Object {
                        if data.keys.contains(where: { !$0.hasPrefix("macpoly_") }) {
                            warnings.insert("Clip metadata and application-specific labels are omitted.")
                        }
                        if kind == "Audio", let offset = data["macpoly_trim"], let original = data["macpoly_in"],
                           let length = data["macpoly_length"] {
                            let trim = try integer(offset), start = try integer(original), total = try integer(length)
                            if start + trim == first, trim + count <= total {
                                strip.sourceIn = start
                                strip.trimOffset = trim
                                strip.originalDuration = total
                            }
                        }
                    }
                    edit.strips.append(strip)
                    position += count
                default:
                    throw SequenceError("OTIO transitions, nested clips and generators require a flattened edit.")
                }
                guard position <= 10_000_000, edit.strips.count <= 8192 else {
                    throw SequenceError("OTIO timeline is too large.")
                }
            }
            if children.isEmpty { warnings.insert("Empty tracks are omitted.") }
            edit.duration = max(edit.duration, position)
        }
        guard !edit.strips.isEmpty else { throw SequenceError("No OTIO media cuts were found.") }
        guard let markers = (stack["markers"] ?? [Object]()) as? [Object], markers.count <= 4096 else {
            throw SequenceError("Invalid OTIO marker list.")
        }
        for marker in markers {
            let range = try interval(marker["marked_range"], rate)
            guard ["Marker.2", "Marker.3"].contains(marker["OTIO_SCHEMA"] as? String ?? ""),
                  range.length <= 1, let name = marker["name"] as? String else {
                throw SequenceError("Use point markers with names on the top-level OTIO stack.")
            }
            edit.markers.append(.init(range.start, name))
        }
        if !markers.isEmpty { warnings.insert("Markers retain names and frames only.") }
        var timeline = try SequenceTimeline(width: meta["macpoly_width"].map(integer) ?? width,
            height: meta["macpoly_height"].map(integer) ?? height, rate: rate, root: edit, assets: media.assets)
        if present(doc["global_start_time"]) { timeline.timecodeStart = try ticks(doc["global_start_time"], rate) }
        return try Imported(timeline: timeline.rebased(from: directory, to: directory), warnings: warnings.sorted())
    }
}
