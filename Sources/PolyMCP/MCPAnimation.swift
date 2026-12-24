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
            MCPToolSchema(name: "animation_edit", description: "Edit keys and curves as one undo step. Choose keys with keys, or with any of object, curves, fromFrame and toFrame. move shifts time and value, scaleTime stretches time about pivotFrame, handle turns one curve handle, interpolation sets step, linear or cubicHermite, ease shapes the segments that start at the keys, delete removes keys. copy places the keys at toTimeFrame, also on another object or clip. duplicate shifts copies by frames. cut is copy and removes the originals. modifiers and extrapolation set one curve as a whole. Moved and pasted keys replace other keys at the same time. insert sets the exact value at a frame, either on one curve named in curves, or on object with channel, which starts the curve when there is none. editableCopy makes and activates a copy of the whole clip, for clips that animation_curves reports as readOnly because physics made them. Their markers can be edited and are shared with sourceClip.",
                inputSchema: S.object(properties: [
                    "clip": clip,
                    "operation": S.string("Operation", enumValues: ["move", "scaleTime", "handle", "interpolation", "ease", "delete", "copy", "duplicate", "cut", "modifiers", "extrapolation", "insert", "editableCopy"]),
                    "keys": S.array(items: strings, description: "Key UUIDs from animation_curves."),
                    "curves": S.array(items: strings, description: "Curve UUIDs, or labels such as Position."),
                    "object": S.string("Choose keys of this object, skeleton or material (name or UUID)."),
                    "fromFrame": S.number("First frame of the chosen keys."),
                    "toFrame": S.number("Last frame of the chosen keys."),
                    "frames": S.number("move, duplicate: frames to shift by, may be a fraction."),
                    "value": S.number("move: amount added to the value. Degrees for rotation."),
                    "frame": S.number("insert: frame of the key."),
                    "channel": S.string("insert without curves: position, rotation or scale of the object or of bone, or a single value of the object, skeleton or material.", enumValues: ["position", "rotation", "scale"] + AnimatedChannel.allCases.filter { $0 != .jointAngle }.map(\.rawValue)),
                    "bone": S.string("insert with channel: bone name or UUID. object then names the skeleton."),
                    "element": S.string("insert with channel: UUID of the constraint, shape key, modifier or node graph that holds the value."),
                    "key": S.string("insert with channel geometryInput, shaderInput or custom: name of the input or property."),
                    "newValue": S.numberOrVec3("insert: a number, or [x, y, z]. Rotation takes three angles in degrees."),
                    "axes": S.array(items: .object(["type": .string("integer")]), description: "move: axes the value applies to, 0 to 2. Default all."),
                    "pivotFrame": S.number("scaleTime: frame that stays in place."),
                    "factor": S.number("scaleTime: above 0. 2 is half the speed."),
                    "axis": S.integer("handle: 0 for X or a single value, 1 for Y, 2 for Z."),
                    "side": S.string("handle: side of the key", enumValues: ["incoming", "outgoing"]),
                    "slope": S.number("handle: units a second."),
                    "weight": S.number("handle: share of the segment it spans, 0 to 1. Default a third."),
                    "aligned": S.boolean("handle: turn the other handle too. Default true."),
                    "interpolation": S.string("insert (default linear), interpolation", enumValues: ["step", "linear", "cubicHermite"]),
                    "ease": S.string("ease: shape. none makes the speed even. back and elastic overshoot.", enumValues: ["none"] + KeyEaseCurve.Shape.allCases.map(\.rawValue)),
                    "direction": S.string("ease: where it acts. Default easeInOut.", enumValues: KeyEaseCurve.Direction.allCases.map(\.rawValue)),
                    "toTimeFrame": S.number("copy, cut: frame of the first pasted key."),
                    "toObject": S.string("copy, cut: another object name or UUID. Bones and shapes match by name."),
                    "toClip": S.string("copy, cut: another clip name or UUID."),
                    "modifiers": S.array(items: S.object(properties: [
                        "type": S.string("Kind", enumValues: ["affine", "limit", "wave", "noise", "stepped"]),
                        "scale": S.number("affine: factor. Default 1."), "offset": S.number("affine: added amount. Default 0."),
                        "minimum": S.number("limit: lowest value."), "maximum": S.number("limit: highest value."),
                        "amplitude": S.number("wave, noise: height."), "hertz": S.number("wave, noise: how often a second."),
                        "seed": S.integer("noise: another whole number gives another pattern. Default 0."),
                        "frames": S.number("stepped: frames to hold.")
                    ], required: ["type"]), description: "The curve's modifiers, applied top to bottom. {type: affine, scale, offset}, {type: limit, minimum, maximum}, {type: wave, amplitude, hertz}, {type: noise, amplitude, hertz, seed} or {type: stepped, frames}. Rotation takes stepped only."),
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
                ], required: ["operation"])),
            MCPToolSchema(name: "animation_strips", description: "Edit the strips and layers of a clip, each call as one undo step. A strip plays a clip inside this one. Layers are listed from the bottom up, and higher ones cover or blend with lower ones. inspect lists everything. add plays source on a layer, or on a new top layer. set changes exact values. For a crossfade let two strips on one layer overlap with move, then give the later one a fade at its start. editKeys isolates one strip so that its source clip can be edited, and without strips ends that.",
                inputSchema: S.object(properties: [
                    "clip": clip,
                    "operation": S.string("Operation", enumValues: ["inspect", "add", "set", "move", "trim", "fade", "split", "duplicate", "delete", "mute", "muteLayer", "soloLayer", "renameLayer", "editKeys"]),
                    "strips": S.array(items: strings, description: "Strip UUIDs from inspect. set, trim, fade and editKeys take one."),
                    "layer": S.string("add, muteLayer, soloLayer, renameLayer: layer name or UUID."),
                    "source": S.string("add: name or UUID of the clip to play. A clip may play itself on top of its own keys."),
                    "frame": S.number("add: first frame. trim: new frame of the edge. split: where to cut."),
                    "edge": S.string("trim, fade: which end of the strip.", enumValues: ["start", "end"]),
                    "frames": S.number("move, duplicate: frames to shift by. duplicate defaults to right after the originals. fade: length."),
                    "layers": S.integer("move: layers up, or down when negative. One past the top makes a new layer."),
                    "on": S.boolean("mute, muteLayer, soloLayer: default true."),
                    "name": S.string("renameLayer: new name."),
                    "start": S.number("set: first frame. The strip keeps its length."),
                    "end": S.number("set: last frame. The motion is stretched to fit."),
                    "speed": S.number("set: 1 plays the source at its own speed, 2 twice as fast. Changes the end. Not together with end."),
                    "sourceStart": S.number("set: first frame of the source to play."),
                    "sourceEnd": S.number("set: last frame of the source to play."),
                    "fadeIn": S.number("set: frames."), "fadeOut": S.number("set: frames."),
                    "repeats": S.integer("set: 1 to 4096. Without speed the strip keeps its length, so more repeats play faster."),
                    "backwards": S.boolean("set: play the source backwards."),
                    "blend": S.string("set: how it meets the layers below.", enumValues: ActionMix.allCases.map(\.rawValue)),
                    "muted": S.boolean("set: leave the strip out."),
                    "strength": S.number("set: 0 to 1."),
                    "rises": S.boolean("set: strength grows from nothing to full over the whole strip."),
                    "fromObject": S.string("set: object in the source whose motion is moved to toObject. An empty string plays everything again."),
                    "toObject": S.string("set: object that takes the motion of fromObject.")
                ], required: ["operation"])),
            MCPToolSchema(name: "animation_clip", description: "Show, rename or retime a clip and make it the one that plays, as one undo step. Without settings it only reports. Every answer lists all clips.",
                inputSchema: S.object(properties: [
                    "clip": clip,
                    "activate": S.boolean("Make this the clip that plays and that other tools use by default."),
                    "name": S.string("New name."),
                    "startFrame": S.integer("First frame."), "endFrame": S.integer("Last frame."),
                    "frameRate": S.integer("Frames a second. Keys keep their times in seconds."),
                    "frameRateDenominator": S.integer("For rates such as 30000/1001. Default 1.")
                ]))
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
        case "insert":
            let goal: CurveTarget, label: String
            if let channel = try optionalText("channel", args) {
                guard args["curves"] == nil else { throw animationError("Give curves or channel, not both.") }
                goal = try insertTarget(channel, args, in: snapshot)
                label = channel
            } else {
                let curve = try oneCurve()
                (goal, label) = (curve.target, curve.label)
            }
            let size = goal.componentCount
            guard let raw = args["newValue"] else { throw animationError("Give newValue.") }
            let numbers = raw.arrayValue?.map(\.doubleValue) ?? [raw.doubleValue]
            guard !numbers.contains(nil), numbers.count == (size == 1 ? 1 : 3) else {
                throw animationError("newValue of ‘\(label)’ is \(size == 1 ? "a number" : goal.isRotation ? "[x, y, z] in degrees" : "[x, y, z]").")
            }
            let v = numbers.compactMap { $0 }
            let value: KeyframeValue = size == 1 ? .scalar(v[0]) : goal.isRotation ? .quat(Quatd.fromEulerXYZDegrees([v[0], v[1], v[2]])) : .vec3([v[0], v[1], v[2]])
            guard let mode = InterpolationMode(rawValue: try optionalText("interpolation", args) ?? "linear") else { throw animationError("Use step, linear or cubicHermite.") }
            edits = [(clip.id, .paste(KeyClipboard(value, interpolation: mode, on: goal, name: label), at: try ticks(number("frame", args), clip), onto: nil))]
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

        let label = ["cut": "Cut Keys", "copy": "Paste Keys", "duplicate": "Duplicate Keys", "insert": "Set Key"][operation] ?? edits[0].1.undoLabel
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

    /// The channel a first key goes to. Pasting checks that the project still has it.
    private func insertTarget(_ channel: String, _ args: [String: JSONValue], in snapshot: DocumentSnapshot) throws -> CurveTarget {
        let owner = try curveOwner(try requireString("object", in: args), in: snapshot)
        let element = try optionalText("element", args).map { text in
            guard let id = UUID(uuidString: text) else { throw animationError("element is a UUID.") }
            return id
        }
        var joint: JointID?
        if let name = try optionalText("bone", args) {
            guard let rig = snapshot.skeletons[SkeletonID(rawValue: owner)] else { throw animationError("object names no skeleton, so it has no bone ‘\(name)’.") }
            let found = rig.joints.filter { $0.id.uuidString.caseInsensitiveCompare(name) == .orderedSame || $0.name == name }
            guard found.count == 1 else { throw animationError(found.isEmpty ? "‘\(rig.name)’ has no bone ‘\(name)’." : "Several bones are named ‘\(name)’. Use the UUID.") }
            joint = found[0].id
        }
        let object = ObjectID(rawValue: owner), rig = SkeletonID(rawValue: owner)
        switch channel {
        case "position": return .track(joint.map { .jointTranslation(rig, $0) } ?? .objectTranslation(object))
        case "rotation": return .track(joint.map { .jointRotation(rig, $0) } ?? .objectRotation(object))
        case "scale": return .track(joint.map { .jointScale(rig, $0) } ?? .objectScale(object))
        default:
            guard let property = AnimatedChannel(rawValue: channel) else { throw animationError("Unknown channel ‘\(channel)’.") }
            return .property(AnimatedPath(owner, property, element: element ?? joint?.rawValue, key: try optionalText("key", args)))
        }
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

    // MARK: - Strips

    func handleAnimationStrips(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        var snapshot = await host.readSnapshot()
        let clip = try resolveClip(args["clip"]?.stringValue, in: snapshot)
        let operation = try requireString("operation", in: args), on = try optionalFlag("on", args, default: true)

        func strips() throws -> Set<UUID> {
            guard let names = args["strips"]?.arrayValue?.map({ $0.stringValue.flatMap(UUID.init) }), !names.isEmpty, !names.contains(nil) else {
                throw animationError("strips is a list of strip UUIDs. List them with inspect.")
            }
            return Set(names.compactMap { $0 })
        }
        func strip() throws -> ActionStrip {
            let ids = try strips()
            guard ids.count == 1, let found = clip.strip(ids.first!) else { throw animationError("Give exactly one strip of this clip. List them with inspect.") }
            return found
        }
        func layer() throws -> UUID {
            let name = try requireString("layer", in: args)
            let found = (clip.action?.layers ?? []).filter { $0.id.uuidString.caseInsensitiveCompare(name) == .orderedSame || $0.name == name }
            guard let first = found.first else { throw animationError("No layer ‘\(name)’ in this clip.") }
            guard found.count == 1 else { throw animationError("Several layers are named ‘\(name)’. Use the UUID.") }
            return first.id
        }
        func edge() throws -> StripEdge {
            switch try requireString("edge", in: args) {
            case "start": return .start
            case "end": return .end
            default: throw animationError("Use start or end for edge.")
            }
        }

        let edit: StripEdit?
        switch operation {
        case "inspect": edit = nil
        case "add":
            let source = try resolveClip(try requireString("source", in: args), in: snapshot)
            edit = .add(source.id, layer: args["layer"] == nil ? nil : try layer(), at: try ticks(number("frame", args), clip))
        case "set": edit = .update(try changed(try strip(), args, clip: clip, in: snapshot))
        case "move":
            guard args["frames"] != nil || args["layers"] != nil else { throw animationError("Give frames, layers or both.") }
            var up = 0
            if let raw = args["layers"] {
                guard let value = raw.intValue, (-256...256).contains(value) else { throw animationError("layers is a whole number from -256 to 256.") }
                up = value
            }
            edit = .move(try strips(), ticks: try ticks(optionalNumber("frames", args) ?? 0, clip), layers: up)
        case "trim": edit = .trim(try strip().id, try edge(), to: try ticks(number("frame", args), clip))
        case "fade": edit = .fade(try strip().id, try edge(), length: try ticks(number("frames", args), clip))
        case "split": edit = .split(try strips(), at: try ticks(number("frame", args), clip))
        case "duplicate": edit = .duplicate(try strips(), ticks: try optionalNumber("frames", args).map { try ticks($0, clip) })
        case "delete": edit = .delete(try strips())
        case "mute": edit = .mute(try strips(), on)
        case "muteLayer": edit = .muteLayer(try layer(), on)
        case "soloLayer": edit = .soloLayer(try layer(), on)
        case "renameLayer": edit = .renameLayer(try layer(), try requireString("name", in: args))
        case "editKeys": edit = .editKeys(args["strips"] == nil ? nil : try strip().id)
        default: throw animationError("Unknown operation ‘\(operation)’.")
        }
        var chosen = Set<UUID>()
        if let edit {
            let next = try snapshot.command(for: edit, clipID: clip.id)
            chosen = next.selection
            snapshot = try await host.applyCommand(next.command, label: edit.undoLabel).snapshot
        }

        let shown = snapshot.clips[clip.id] ?? clip
        func frame(_ tick: Int64, _ timing: AnimationClip? = nil) -> JSONValue { .double((timing ?? shown).frame(atTick: tick)) }
        func row(_ strip: ActionStrip) -> JSONValue {
            let source = snapshot.clips[strip.clipID]
            var item: [String: JSONValue] = [
                "strip": .string(strip.id.uuidString), "source": .string(strip.clipID.uuidString), "sourceName": .string(source?.name ?? ""),
                "start": frame(strip.start), "end": frame(strip.end), "sourceStart": frame(strip.sourceStart, source), "sourceEnd": frame(strip.sourceEnd, source),
                "fadeIn": frame(strip.blendIn), "fadeOut": frame(strip.blendOut), "repeats": .int(Int64(strip.repeats)), "backwards": .bool(strip.reversed)]
            item["speed"] = .double((Double(strip.sourceEnd) - Double(strip.sourceStart)) * Double(strip.repeats) / max(1, Double(strip.end) - Double(strip.start)))
            item["blend"] = .string(strip.mix.rawValue)
            item["muted"] = .bool(strip.muted)
            item["strength"] = .double(strip.influence)
            item["rises"] = .bool(!strip.influenceKeys.isEmpty)
            if let slot = strip.slot {
                item["fromObject"] = .string(snapshot.objects[slot.source]?.name ?? slot.source.uuidString)
                item["toObject"] = .string(snapshot.objects[slot.target]?.name ?? slot.target.uuidString)
            }
            return .object(item)
        }
        let layers: [JSONValue] = (shown.action?.layers ?? []).map { layer in
            .object(["layer": .string(layer.id.uuidString), "name": .string(layer.name), "muted": .bool(layer.muted), "solo": .bool(layer.solo),
                     "strips": .array(layer.strips.map(row))])
        }
        var report: [String: JSONValue] = [
            "clip": .string(clip.id.uuidString), "clipName": .string(shown.name), "layers": .array(layers),
            "changed": .array(chosen.map(\.uuidString).sorted().map { .string($0) })]
        if let open = shown.action?.tweakStripID { report["editingKeysOf"] = .string(open.uuidString) }
        if let reason = snapshot.keyEditRefusal(clipID: clip.id) { report["readOnly"] = .string(reason) }
        return .json(.object(report))
    }

    /// The strip with the settings of the details panel.
    private func changed(_ old: ActionStrip, _ args: [String: JSONValue], clip: AnimationClip, in snapshot: DocumentSnapshot) throws -> ActionStrip {
        guard let source = snapshot.clips[old.clipID] else { throw animationError("The clip this strip plays is missing.") }
        guard args["end"] == nil || args["speed"] == nil else { throw animationError("Give end or speed, not both.") }
        var strip = old
        func tick(_ key: String, _ timing: AnimationClip) throws -> Int64? { try optionalNumber(key, args).map { try ticks($0, timing) } }
        if let start = try tick("start", clip) {
            let end = strip.end.addingReportingOverflow(start - strip.start)
            guard !end.overflow else { throw animationError("A strip cannot move that far.") }
            (strip.start, strip.end) = (start, end.partialValue)
        }
        if let start = try tick("sourceStart", source) { strip.sourceStart = start }
        if let end = try tick("sourceEnd", source) { strip.sourceEnd = end }
        if let raw = args["repeats"] {
            guard let repeats = raw.intValue, (1...4096).contains(repeats) else { throw animationError("repeats is a whole number from 1 to 4096.") }
            strip.repeats = repeats
        }
        if let end = try tick("end", clip) { strip.end = end }
        if let speed = try optionalNumber("speed", args) {
            guard (0.001...1000).contains(speed) else { throw animationError("speed is between 0.001 and 1000.") }
            guard strip.sourceEnd > strip.sourceStart else { throw animationError("The strip plays a single frame, which has no speed. Give end.") }
            let length = (Double(strip.sourceEnd) - Double(strip.sourceStart)) * Double(strip.repeats) / speed
            guard length < 1e17 else { throw animationError("The strip would get too long. Use a higher speed.") }
            strip.end = strip.start + max(1, Int64(length.rounded()))
        }
        if let length = try tick("fadeIn", clip) { strip.blendIn = length }
        if let length = try tick("fadeOut", clip) { strip.blendOut = length }
        strip.reversed = try optionalFlag("backwards", args, default: strip.reversed)
        strip.muted = try optionalFlag("muted", args, default: strip.muted)
        if let name = try optionalText("blend", args) {
            guard let mix = ActionMix(rawValue: name) else { throw animationError("Use \(ActionMix.allCases.map(\.rawValue).joined(separator: ", ")) for blend.") }
            strip.mix = mix
        }
        if let strength = try optionalNumber("strength", args) { strip.influence = strength }
        if args["rises"] != nil {
            strip.influenceKeys = try optionalFlag("rises", args, default: false) ? [.init(offset: 0, value: 0), .init(offset: strip.end - strip.start, value: 1)] : []
        }
        if let raw = args["fromObject"] {
            guard let from = raw.stringValue else { throw animationError("fromObject is an object name or UUID.") }
            strip.slot = from.isEmpty ? nil : .init(source: try resolveObject(from, in: snapshot).id, target: try resolveObject(try requireString("toObject", in: args), in: snapshot).id)
        } else if args["toObject"] != nil { throw animationError("Give fromObject together with toObject.") }
        guard strip != old else { throw animationError("Give at least one setting that changes the strip.") }
        return strip
    }

    // MARK: - Clips

    func handleAnimationClip(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        var snapshot = await host.readSnapshot()
        let clip = try resolveClip(args["clip"]?.stringValue, in: snapshot)
        func whole(_ key: String) throws -> Int? {
            guard let raw = args[key] else { return nil }
            guard let value = raw.intValue, (-1_000_000_000...1_000_000_000).contains(value) else { throw animationError("\(key) is a whole number within 1,000,000,000.") }
            return value
        }
        var commands = [DocumentCommand]()
        let name = try optionalText("name", args), start = try whole("startFrame"), end = try whole("endFrame")
        if name != nil || start != nil || end != nil {
            // A loop key right after the last frame moves along with it.
            let loop = clip.terminalKeyFrame.flatMap { old in end.map { $0 + old - clip.endFrame } }
            commands.append(.updateClipRange(clipID: clip.id, fps: nil, startFrame: start, endFrame: end, terminalKeyFrame: loop, name: name))
        }
        let rate = try whole("frameRate"), divisor = try whole("frameRateDenominator")
        guard divisor == nil || rate != nil else { throw animationError("Give frameRate together with frameRateDenominator.") }
        if let rate {
            // Stored only when it differs from the clip's own rate.
            var action = clip.action ?? ActionSettings()
            action.frameRate = rate == clip.fps && (divisor ?? 1) == 1 ? nil : try RationalRate(rate, divisor ?? 1)
            commands.append(.setAction(clipID: clip.id, settings: action == ActionSettings() ? nil : action))
        }
        if try optionalFlag("activate", args, default: false), snapshot.renderSettings.activeClipID != clip.id {
            var settings = snapshot.renderSettings
            settings.activeClipID = clip.id
            commands.append(.updateRenderSettings(settings))
        }
        if !commands.isEmpty { snapshot = try await host.applyCommand(.batch(commands: commands, label: "Change Animation"), label: nil).snapshot }
        let active = snapshot.renderSettings.activeClipID
        let rows: [JSONValue] = snapshot.clips.values.sorted { ($0.name, $0.id) < ($1.name, $1.id) }.map { item in
            .object(["clip": .string(item.id.uuidString), "name": .string(item.name), "active": .bool(item.id == active), "startFrame": .int(Int64(item.startFrame)),
                     "endFrame": .int(Int64(item.endFrame)), "fps": .double(item.preciseFPS), "layers": .int(Int64(item.action?.layers.count ?? 0)),
                     "readOnly": .bool(snapshot.keyEditRefusal(clipID: item.id) != nil)])
        }
        return .json(.object(["clip": .string(clip.id.uuidString), "clips": .array(rows)]))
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
