import Foundation
import PolyCore
import simd

extension MCPToolRegistry {
    static let animationSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let clip = S.string("Clip name or UUID, defaults to active.")
        let strings = JSONValue.object(["type": .string("string")])
        return [
            MCPToolSchema(name: "animation_curves", description: "List the animation curves of a clip: position, rotation, scale, bones, shape weights, light, camera, and property curves of materials, modifiers and more. Reports each curve's keys, handles, eases, modifiers and what follows the keys. Use the returned UUIDs with animation_edit.",
                inputSchema: S.object(properties: [
                    "clip": clip,
                    "object": S.string("Only curves of this object, skeleton or material (name or UUID)."),
                    "keys": S.boolean("List every key. Default true. At most 5000 keys are listed.")
                ])),
            MCPToolSchema(name: "animation_edit", description: "Edit keys and curves as one undo step. Choose keys with keys, or with any of object, curves, fromFrame and toFrame. move shifts time and value, scaleTime stretches time about pivotFrame, handle turns one curve handle, interpolation sets step, linear or cubicHermite, ease shapes the segments that start at the keys, delete removes keys. copy places the keys at toTimeFrame, also on another object or clip. duplicate shifts copies by frames. cut is copy and removes the originals. modifiers and extrapolation set one curve as a whole. Moved and pasted keys replace other keys at the same time. editableCopy makes and activates a copy of the whole clip, for clips that animation_curves reports as readOnly because physics made them. Their markers can be edited and are shared with sourceClip.",
                inputSchema: S.object(properties: [
                    "clip": clip,
                    "operation": S.string("Operation", enumValues: ["move", "scaleTime", "handle", "interpolation", "ease", "delete", "copy", "duplicate", "cut", "modifiers", "extrapolation", "editableCopy"]),
                    "keys": S.array(items: strings, description: "Key UUIDs from animation_curves."),
                    "curves": S.array(items: strings, description: "Curve UUIDs, or labels such as Position."),
                    "object": S.string("Choose keys of this object, skeleton or material (name or UUID)."),
                    "fromFrame": S.number("First frame of the chosen keys."),
                    "toFrame": S.number("Last frame of the chosen keys."),
                    "frames": S.number("move, duplicate: frames to shift by, may be a fraction."),
                    "value": S.number("move: amount added to the value. Degrees for rotation."),
                    "axes": S.array(items: .object(["type": .string("integer")]), description: "move: axes the value applies to, 0 to 2. Default all."),
                    "pivotFrame": S.number("scaleTime: frame that stays in place."),
                    "factor": S.number("scaleTime: above 0. 2 is half the speed."),
                    "axis": S.integer("handle: 0 for X or a single value, 1 for Y, 2 for Z."),
                    "side": S.string("handle: side of the key", enumValues: ["incoming", "outgoing"]),
                    "slope": S.number("handle: units a second."),
                    "weight": S.number("handle: share of the segment it spans, 0 to 1. Default a third."),
                    "aligned": S.boolean("handle: turn the other handle too. Default true."),
                    "interpolation": S.string("interpolation", enumValues: ["step", "linear", "cubicHermite"]),
                    "ease": S.string("ease: shape. none makes the speed even. back and elastic overshoot.", enumValues: ["none"] + KeyEaseCurve.Shape.allCases.map(\.rawValue)),
                    "direction": S.string("ease: where it acts. Default easeInOut.", enumValues: KeyEaseCurve.Direction.allCases.map(\.rawValue)),
                    "toTimeFrame": S.number("copy, cut: frame of the first pasted key."),
                    "toObject": S.string("copy, cut: another object name or UUID. Bones and shapes match by name."),
                    "toClip": S.string("copy, cut: another clip name or UUID."),
                    "modifiers": S.array(items: .object([:]), description: "The curve's modifiers, applied top to bottom. {type: affine, scale, offset}, {type: limit, minimum, maximum}, {type: wave, amplitude, hertz}, {type: noise, amplitude, hertz, seed} or {type: stepped, frames}. Rotation takes stepped only."),
                    "extrapolation": S.string("What the curve does outside its keys. Rotation takes constant, cycle and pingPong.", enumValues: TrackExtrapolation.allCases.map(\.rawValue))
                ], required: ["operation"])),
            MCPToolSchema(name: "animation_markers", description: "List, add, change or remove timeline markers. A marker may bind a camera: from its frame on, the shot uses that camera. Every answer lists all markers, and the shot camera when frame is given.",
                inputSchema: S.object(properties: [
                    "clip": clip,
                    "operation": S.string("Operation", enumValues: ["inspect", "add", "update", "remove"]),
                    "marker": S.string("update, remove: marker UUID or name."),
                    "name": S.string("Marker name."),
                    "frame": S.number("Frame of the marker, or for inspect the frame whose shot camera to report."),
                    "camera": S.string("Camera name or UUID to bind. An empty string removes the camera.")
                ], required: ["operation"]))
        ]
    }()

    // MARK: - Curves

    func handleAnimationCurves(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let clip = try resolveClip(args["clip"]?.stringValue, in: snapshot)
        return .json(try curveReport(clip, args: args, in: snapshot))
    }

    private func curveReport(_ clip: AnimationClip, args: [String: JSONValue], in snapshot: DocumentSnapshot,
                             only: Set<CurveID>? = nil) throws -> JSONValue {
        let owner = try optionalText("object", args).map { try curveOwner($0, in: snapshot) }
        let listKeys = try optionalFlag("keys", args, default: true)
        var left = 5000, omitted = 0
        let curves = snapshot.animationCurves(clipID: clip.id).filter { (owner == nil || $0.owner == owner) && only?.contains($0.id) != false }
        let rows = curves.map { curve -> JSONValue in
            var row: [String: JSONValue] = [
                "curve": .string(curve.id.trackID.uuidString), "name": .string(snapshot.curveName(curve.target)), "label": .string(curve.label),
                "owner": .string(curve.owner.uuidString), "values": .int(Int64(curve.componentCount)), "keyCount": .int(Int64(curve.keys.count)),
                "extrapolation": .string(curve.extrapolation.rawValue),
                "modifiers": .array((curve.channel?.modifiers ?? []).map { modifierJSON($0, clip: clip) })
            ]
            if case .property(let path) = curve.target { row["property"] = .string(path.channel.rawValue) }
            guard listKeys else { return .object(row) }
            let handles = Dictionary((curve.channel?.handles ?? []).map { ($0.keyID, $0) }) { a, _ in a }
            let eases = Dictionary((curve.channel?.eases ?? []).map { ($0.keyID, $0.curve) }) { a, _ in a }
            let shown = curve.keys.prefix(left)
            left -= shown.count
            omitted += curve.keys.count - shown.count
            row["keys"] = .array(shown.map { key in
                var item: [String: JSONValue] = ["key": .string(key.id.uuidString), "frame": .double(clip.frame(atTick: key.tick)), "tick": .int(key.tick),
                                                 "interpolation": .string(key.interpolation.rawValue)]
                switch key.value {
                case .scalar(let value): item["value"] = .double(value)
                case .vec3(let value): item["value"] = .from(value)
                case .quat(let value): item["degrees"] = .from(value.toEulerXYZDegrees())
                }
                if key.interpolation == .cubicHermite || key.inTangent != nil {
                    item["incomingSlope"] = key.inTangent.map { .array($0.map(JSONValue.double)) }
                    item["outgoingSlope"] = key.outTangent.map { .array($0.map(JSONValue.double)) }
                }
                if let handle = handles[key.id] {
                    item["incomingWeight"] = .double(handle.incoming)
                    item["outgoingWeight"] = .double(handle.outgoing)
                }
                if let ease = eases[key.id] {
                    item["ease"] = .string(ease.shape.rawValue)
                    item["direction"] = .string(ease.direction.rawValue)
                }
                return .object(item)
            })
            return .object(row)
        }
        var report: [String: JSONValue] = ["clip": .string(clip.id.uuidString), "clipName": .string(clip.name), "fps": .double(clip.preciseFPS), "curves": .array(rows)]
        if omitted > 0 { report["keysNotListed"] = .int(Int64(omitted)) }
        if let reason = snapshot.keyEditRefusal(clipID: clip.id) { report["readOnly"] = .string(reason) }
        if let source = snapshot.sourceClip(ofSolved: clip.id) { report["sourceClip"] = .string(source.id.uuidString) }
        return .object(report)
    }

    private func modifierJSON(_ modifier: ActionModifier, clip: AnimationClip) -> JSONValue {
        switch modifier {
        case .affine(let scale, let offset): .object(["type": .string("affine"), "scale": .double(scale), "offset": .double(offset)])
        case .limit(let low, let high): .object(["type": .string("limit"), "minimum": .double(low), "maximum": .double(high)])
        case .wave(let size, let hertz): .object(["type": .string("wave"), "amplitude": .double(size), "hertz": .double(hertz)])
        case .noise(let size, let hertz, let seed):
            .object(["type": .string("noise"), "amplitude": .double(size), "hertz": .double(hertz), "seed": .int(seed)])
        case .stepped(let ticks): .object(["type": .string("stepped"), "frames": .double(clip.frame(atTick: ticks))])
        }
    }

    // MARK: - Edits

    func handleAnimationEdit(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let clip = try resolveClip(args["clip"]?.stringValue, in: snapshot)
        let operation = try requireString("operation", in: args)
        if operation == "editableCopy" {
            let copy = try snapshot.editableCopyCommand(of: clip.id)
            let next = try await host.applyCommand(copy.command, label: nil).snapshot
            guard case .object(var report) = try curveReport(next.clips[copy.clip.id] ?? copy.clip, args: ["keys": .bool(false)], in: next) else { return .json(.null) }
            report["operation"] = .string(operation)
            report["note"] = snapshot.editableCopyNote(of: clip.id).map { .string($0) }
            return .json(.object(report))
        }
        let all = snapshot.animationCurves(clipID: clip.id)
        let curves = try chosenCurves(args, from: all, in: snapshot)
        var target = clip, edits = [(ClipID, KeyCurveEdit)](), notes = [String]()

        func keys() throws -> Set<KeyRef> { try chosenKeys(args, from: curves, clip: clip) }
        func oneCurve() throws -> AnimationCurve {
            guard args["curves"] != nil, curves.count == 1 else {
                throw animationError("Name exactly one curve in curves. Labels match on every object, so add object or use the UUID.")
            }
            return curves[0]
        }
        func paste(_ refs: Set<KeyRef>, at tick: Int64, into: AnimationClip, onto: ObjectID?) throws {
            let copied = try snapshot.copyingKeys(refs, clipID: clip.id)
            let skipped = snapshot.channelsSkipped(pasting: copied, onto: onto)
            if operation == "cut", !skipped.isEmpty {
                throw animationError("Nothing was cut, because these channels have no place there. \(skipped.joined(separator: " "))")
            }
            notes += skipped
            if operation == "cut" { edits.append((clip.id, .delete(refs))) }
            edits.append((into.id, .paste(copied, at: tick, onto: onto)))
        }

        switch operation {
        case "move":
            guard args["frames"] != nil || args["value"] != nil else { throw animationError("Give frames, value or both.") }
            let axes = try args["axes"].map { raw -> Set<Int> in
                guard let list = raw.arrayValue?.map(\.intValue), !list.contains(nil) else { throw animationError("axes is a list of whole numbers from 0 to 2.") }
                return Set(list.compactMap { $0 })
            } ?? [0, 1, 2]
            edits = [(clip.id, .move(try keys(), ticks: try ticks(optionalNumber("frames", args) ?? 0, clip), value: try optionalNumber("value", args) ?? 0, axes: axes))]
        case "scaleTime":
            edits = [(clip.id, .scaleTime(try keys(), pivot: try ticks(number("pivotFrame", args), clip), factor: try number("factor", args)))]
        case "handle":
            let refs = try keys()
            guard refs.count == 1, let ref = refs.first else { throw animationError("Choose exactly one key for its handle.") }
            let side = try requireString("side", in: args)
            guard ["incoming", "outgoing"].contains(side) else { throw animationError("Use incoming or outgoing for side.") }
            guard let axis = args["axis"].map(\.intValue) ?? 0 else { throw animationError("axis is a whole number from 0 to 2.") }
            edits = [(clip.id, .tangent(ref, axis: axis, incoming: side == "incoming", slope: try number("slope", args),
                                        weight: try optionalNumber("weight", args) ?? 1.0 / 3, aligned: try optionalFlag("aligned", args, default: true)))]
        case "interpolation":
            guard let mode = InterpolationMode(rawValue: try requireString("interpolation", in: args)) else { throw animationError("Use step, linear or cubicHermite.") }
            edits = [(clip.id, .interpolation(try keys(), mode))]
        case "ease":
            let name = try requireString("ease", in: args), direction = try optionalText("direction", args) ?? "easeInOut"
            var ease: KeyEaseCurve?
            if name != "none" {
                guard let shape = KeyEaseCurve.Shape(rawValue: name), let way = KeyEaseCurve.Direction(rawValue: direction) else {
                    throw animationError("Use none, \(KeyEaseCurve.Shape.allCases.map(\.rawValue).joined(separator: ", ")), with easeIn, easeOut or easeInOut.")
                }
                ease = .init(shape, way)
            }
            edits = [(clip.id, .ease(try keys(), ease))]
        case "delete":
            // An empty choice must not mean everything.
            guard ["keys", "curves", "object", "fromFrame", "toFrame"].contains(where: { args[$0] != nil }) else {
                throw animationError("Choose what to delete with keys, curves, object, fromFrame or toFrame.")
            }
            edits = [(clip.id, .delete(try keys()))]
        case "copy", "cut":
            if args["toClip"] != nil { target = try resolveClip(try requireString("toClip", in: args), in: snapshot) }
            let onto = try optionalText("toObject", args).map { try resolveObject($0, in: snapshot).id }
            try paste(try keys(), at: try ticks(number("toTimeFrame", args), target), into: target, onto: onto)
        case "duplicate":
            let refs = try keys(), shift = try ticks(number("frames", args), clip)
            let first = curves.flatMap { curve in curve.keys.filter { refs.contains(.init(curve: curve.id, key: $0.id)) }.map(\.tick) }.min() ?? 0
            let (tick, overflow) = first.addingReportingOverflow(shift)
            guard !overflow else { throw animationError("The keys would land outside the time range.") }
            try paste(refs, at: tick, into: clip, onto: nil)
        case "modifiers":
            guard let list = args["modifiers"]?.arrayValue else { throw animationError("modifiers is a list. An empty list removes them.") }
            edits = [(clip.id, .modifiers(try oneCurve().id, try list.map { try modifier($0, clip: clip) }))]
        case "extrapolation":
            guard let mode = TrackExtrapolation(rawValue: try requireString("extrapolation", in: args)) else {
                throw animationError("Use \(TrackExtrapolation.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            edits = [(clip.id, .extrapolation(try oneCurve().id, mode))]
        default: throw animationError("Unknown operation ‘\(operation)’.")
        }

        let label = ["cut": "Cut Keys", "copy": "Paste Keys", "duplicate": "Duplicate Keys"][operation] ?? edits[0].1.undoLabel
        let commands = edits.map { DocumentCommand.editCurves(clipID: $0.0, edit: $0.1) }
        let next = try await host.applyCommand(commands.count == 1 ? commands[0] : .batch(commands: commands, label: label), label: label).snapshot
        let changed = Set(next.keysLost(in: snapshot, clipID: target.id)), lost = snapshot.keysLost(in: next, clipID: target.id)
        var touched = Set(changed.union(lost).map(\.curve))
        if touched.isEmpty { touched = Set(curves.map(\.id)) }
        guard case .object(var report) = try curveReport(next.clips[target.id] ?? target, args: [:], in: next, only: touched) else { return .json(.null) }
        report["operation"] = .string(operation)
        report["keysAdded"] = .array(changed.map { .string($0.key.uuidString) }.sorted { $0.stringValue! < $1.stringValue! })
        let left = target.id == clip.id ? 0 : snapshot.keysLost(in: next, clipID: clip.id).count
        report["keysRemoved"] = .int(Int64(lost.count + left))
        if !notes.isEmpty { report["skipped"] = .array(notes.map(JSONValue.string)) }
        return .json(.object(report))
    }

    private func chosenCurves(_ args: [String: JSONValue], from all: [AnimationCurve], in snapshot: DocumentSnapshot) throws -> [AnimationCurve] {
        var result = all
        if let name = try optionalText("object", args) {
            let owner = try curveOwner(name, in: snapshot)
            result = result.filter { $0.owner == owner }
        }
        guard let raw = args["curves"] else { return result }
        guard let names = raw.arrayValue?.map(\.stringValue), !names.contains(nil), !names.isEmpty else { throw animationError("curves is a list of UUIDs or labels.") }
        var ids = Set<CurveID>()
        for name in names.compactMap({ $0 }) {
            let found = result.filter { $0.id.trackID.uuidString.caseInsensitiveCompare(name) == .orderedSame || $0.label.caseInsensitiveCompare(name) == .orderedSame }
            guard !found.isEmpty else { throw animationError("No curve ‘\(name)’ here. List them with animation_curves.") }
            ids.formUnion(found.map(\.id))
        }
        return result.filter { ids.contains($0.id) }
    }

    private func chosenKeys(_ args: [String: JSONValue], from curves: [AnimationCurve], clip: AnimationClip) throws -> Set<KeyRef> {
        var wanted: Set<String>?
        if let raw = args["keys"] {
            guard let list = raw.arrayValue?.map(\.stringValue), !list.contains(nil) else { throw animationError("keys is a list of key UUIDs.") }
            wanted = Set(list.compactMap { $0?.uppercased() })
        }
        let from = try optionalNumber("fromFrame", args).map { try ticks($0, clip) } ?? .min
        let to = try optionalNumber("toFrame", args).map { try ticks($0, clip) } ?? .max
        guard from <= to else { throw animationError("fromFrame must not be after toFrame.") }
        var refs = Set<KeyRef>(), seen = Set<String>()
        for curve in curves {
            for key in curve.keys where (from...to).contains(key.tick) {
                if wanted != nil {
                    let name = key.id.uuidString.uppercased()
                    guard wanted!.contains(name) else { continue }
                    seen.insert(name)
                }
                refs.insert(.init(curve: curve.id, key: key.id))
            }
        }
        if let missing = wanted?.subtracting(seen).sorted().first { throw animationError("Key \(missing) is not among these curves. List the keys with animation_curves.") }
        guard !refs.isEmpty else { throw animationError("No keys match. List them with animation_curves.") }
        return refs
    }

    private func modifier(_ raw: JSONValue, clip: AnimationClip) throws -> ActionModifier {
        guard let item = raw.objectValue else { throw animationError("Each modifier is an object with a type.") }
        switch item["type"]?.stringValue {
        case "affine": return .affine(scale: try optionalNumber("scale", item) ?? 1, offset: try optionalNumber("offset", item) ?? 0)
        case "limit": return .limit(minimum: try number("minimum", item), maximum: try number("maximum", item))
        case "wave": return .wave(amplitude: try number("amplitude", item), hertz: try number("hertz", item))
        case "noise":
            guard let seed = item["seed"].map(\.intValue) ?? 0 else { throw animationError("seed is a whole number.") }
            return .noise(amplitude: try number("amplitude", item), hertz: try number("hertz", item), seed: Int64(seed))
        case "stepped": return .stepped(ticks: try ticks(number("frames", item), clip))
        default: throw animationError("Modifier types are affine, limit, wave, noise and stepped.")
        }
    }

    // MARK: - Markers

    func handleAnimationMarkers(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        var snapshot = await host.readSnapshot()
        let clip = try resolveClip(args["clip"]?.stringValue, in: snapshot)
        let operation = try requireString("operation", in: args)
        var markers = clip.action?.markers ?? []
        let tick = try optionalNumber("frame", args).map { try ticks($0, clip) }

        func camera(_ old: ObjectID?) throws -> ObjectID? {
            guard let raw = args["camera"] else { return old }
            guard let name = raw.stringValue else { throw animationError("camera is a name or UUID. An empty string removes it.") }
            return name.isEmpty ? nil : try resolveObject(name, in: snapshot).id
        }
        func index() throws -> Int {
            let name = try requireString("marker", in: args)
            let found = markers.indices.filter { markers[$0].id.uuidString.caseInsensitiveCompare(name) == .orderedSame || markers[$0].name == name }
            guard let first = found.first else { throw animationError("No marker ‘\(name)’ in this clip.") }
            guard found.count == 1 else { throw animationError("Several markers are named ‘\(name)’. Use the UUID.") }
            return first
        }
        switch operation {
        case "inspect": break
        case "add":
            guard let tick else { throw animationError("Give the frame of the marker.") }
            markers.append(.init(name: try requireString("name", in: args), tick: tick, camera: try camera(nil)))
        case "update":
            let at = try index()
            if args["name"] != nil { markers[at].name = try requireString("name", in: args) }
            if let tick { markers[at].tick = tick }
            markers[at].camera = try camera(markers[at].camera)
        case "remove": markers.remove(at: try index())
        default: throw animationError("Use inspect, add, update or remove.")
        }
        if operation != "inspect" {
            snapshot = try await host.applyCommand(.setMarkers(clipID: clip.id, markers: markers), label: nil).snapshot
        }
        let stored = snapshot.clips[clip.id]?.action?.markers ?? []
        var report: [String: JSONValue] = ["clip": .string(clip.id.uuidString), "markers": .array(stored.sorted { $0.tick < $1.tick }.map { marker in
            var item: [String: JSONValue] = ["marker": .string(marker.id.uuidString), "name": .string(marker.name), "frame": .double(clip.frame(atTick: marker.tick))]
            if let id = marker.camera {
                item["camera"] = .string(id.uuidString)
                item["cameraName"] = snapshot.objects[id].map { .string($0.name) }
            }
            return .object(item)
        })]
        if let tick, let id = snapshot.shotCamera(clipID: clip.id, tick: tick) {
            report["shotCamera"] = .string(id.uuidString)
            report["shotCameraName"] = snapshot.objects[id].map { .string($0.name) }
        }
        return .json(.object(report))
    }

    // MARK: - Arguments

    private func animationError(_ message: String) -> MCPToolError { MCPToolError(code: "ANIMATION_EDIT", message: message) }

    private func number(_ key: String, _ args: [String: JSONValue]) throws -> Double {
        guard let value = try optionalNumber(key, args) else { throw animationError("Give a number for \(key).") }
        return value
    }

    private func optionalNumber(_ key: String, _ args: [String: JSONValue]) throws -> Double? {
        guard let raw = args[key] else { return nil }
        guard let value = raw.doubleValue else { throw animationError("\(key) must be a finite number.") }
        return value
    }

    private func optionalText(_ key: String, _ args: [String: JSONValue]) throws -> String? {
        try args[key].map { _ in try requireString(key, in: args) }
    }

    private func optionalFlag(_ key: String, _ args: [String: JSONValue], default standard: Bool) throws -> Bool {
        guard let raw = args[key] else { return standard }
        guard let value = raw.boolValue else { throw animationError("\(key) must be true or false.") }
        return value
    }

    /// Whole frames land exactly on the clip's frames.
    private func ticks(_ frames: Double, _ clip: AnimationClip) throws -> Int64 {
        guard abs(frames) <= 100_000_000 else { throw animationError("Frames must be within 100,000,000 of zero.") }
        if let frame = Int(exactly: frames) { return clip.tick(atFrame: frame) }
        return Int64((frames / clip.preciseFPS * Double(TimeClock.ticksPerSecond)).rounded())
    }

    /// Objects first, then skeletons and materials.
    private func curveOwner(_ name: String, in snapshot: DocumentSnapshot) throws -> UUID {
        if let id = UUID(uuidString: name) { return id }
        if let object = try? resolveObject(name, in: snapshot) { return object.id.rawValue }
        if let rig = snapshot.skeletons.values.filter({ $0.name == name }).min(by: { $0.id < $1.id }) { return rig.id.rawValue }
        if let material = snapshot.materials.values.filter({ $0.name == name }).min(by: { $0.id < $1.id }) { return material.id.rawValue }
        throw animationError("No object, skeleton or material is named ‘\(name)’.")
    }
}
