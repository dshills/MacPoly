import Foundation
import PolyCore
import PolyEvaluation

/// Turning constraints, attachments, drivers, bone rules and physics into keys, for agents. The app's sheet runs the same code.
extension MCPToolRegistry {
    static let motionKeySchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [MCPToolSchema(
            name: "motion_to_keys",
            description: "Turn what moves objects and bones (constraints, attachments, drivers, goals, physics) into plain keys that look the same on every frame.",
            inputSchema: S.object(properties: [
                "action": S.string("list says what moves the objects. preview works out the keys and changes nothing. apply does it in one undo step.", enumValues: ["list", "preview", "apply"]),
                "objects": S.array(items: S.string("Name or ID."), description: "Objects to free. A character includes its bones."),
                "sources": S.array(items: S.string("One kind.", enumValues: SourceKind.allCases.map(\.rawValue)),
                                   description: "Only these kinds: rules are constraints and attachments, bones are goals and bone rules. Default all that list shows, except blinking, which becomes keys only when named here."),
                "clip": S.string("Animation name or ID. Default the active one. Without any animation, one is made."),
                "startFrame": S.integer("First frame. Default the start of the animation. Outside the frames only the objects' own keys play."),
                "endFrame": S.integer("Last frame. Default the end of the animation."),
                "toleranceMM": S.number("How far anything may be from where it was, in mm. At least 0.01. Default 1. Larger means fewer keys."),
                "everyFrame": S.boolean("true sets a key on every frame and ignores toleranceMM."),
                "afterwards": S.string("What happens to constraints, goals and physics. Drivers are always removed. Default switch_off.", enumValues: ["switch_off", "remove"]),
                "otherClips": S.boolean("Also write keys into the other animations that would change. Default true.")
            ], required: ["action", "objects"]))]
    }()

    enum SourceKind: String, CaseIterable {
        case rules, bones, drivers, blinking, physics
        init(_ source: MotionKeys.Source) {
            self = switch source {
            case .rules: .rules
            case .bones: .bones
            case .driver: .drivers
            case .blinking: .blinking
            case .physics: .physics
            }
        }
    }

    func handleMotionKeys(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func fail(_ message: String, _ next: String) -> MCPToolError { MCPToolError(code: "MOTION_KEYS", message: message, suggestedAction: next) }
        let known = Self.motionKeySchemas[0].inputSchema.objectValue?["properties"]?.objectValue ?? [:]
        if let stray = args.keys.sorted().first(where: { known[$0] == nil }) {
            throw fail("motion_to_keys has no setting '\(stray)'. Nothing was changed.", "Use \(known.keys.sorted().joined(separator: ", ")).")
        }
        func whole(_ key: String) throws -> Int? {
            guard let raw = args[key], !raw.isNull else { return nil }
            guard let value = raw.doubleValue.flatMap({ Int(exactly: $0) }) else { throw fail("'\(key)' is not a whole number.", "Give '\(key)' as a whole number, such as 24.") }
            return value
        }
        func flag(_ key: String, _ standard: Bool) throws -> Bool {
            guard let raw = args[key], !raw.isNull else { return standard }
            guard let value = raw.boolValue else { throw fail("'\(key)' is not true or false.", "Give '\(key)' as true or false.") }
            return value
        }
        func texts(_ key: String) throws -> [String]? {
            guard let raw = args[key], !raw.isNull else { return nil }
            guard let list = raw.arrayValue, case let words = list.compactMap(\.stringValue), words.count == list.count else {
                throw fail("'\(key)' is not a list of names.", "Give '\(key)' as a list of text.")
            }
            return words
        }
        let action = try requireString("action", in: args), scene = await host.readSnapshot()
        guard ["list", "preview", "apply"].contains(action) else { throw fail("There is no action '\(action)'.", "Use list, preview or apply.") }
        guard let names = try texts("objects"), !names.isEmpty else { throw fail("Nothing to work on.", "Give 'objects' as a list of names.") }
        var objects = [ObjectID]()
        for name in names { let id = try resolveObject(name, in: scene).id; if !objects.contains(id) { objects.append(id) } }

        var items = MotionKeys.sources(of: objects, in: scene)
        if let kinds = try texts("sources") {
            let wanted = try Set(kinds.map { word in
                guard let kind = SourceKind(rawValue: word) else { throw fail("There is no source '\(word)'.", "Use \(SourceKind.allCases.map(\.rawValue).joined(separator: ", ")).") }
                return kind
            })
            items.removeAll { !wanted.contains(SourceKind($0.source)) }
        } else if action != "list" { items.removeAll { !$0.isChosenAtFirst } }
        let list = JSONValue.array(items.map { .object(["kind": .string(SourceKind($0.source).rawValue), "text": .string($0.title)]) })
        if action == "list" { return .json(.object(["revision": .int(Int64(scene.revision)), "sources": list])) }

        var options = MotionKeys.Options()
        if let clip = args["clip"], !clip.isNull {
            guard let name = clip.stringValue else { throw fail("'clip' is not text.", "Give the name of an animation.") }
            options.clipID = try resolveClip(name, in: scene).id
        }
        if let first = try whole("startFrame"), let last = try whole("endFrame") {
            guard first <= last else { throw fail("The first frame comes after the last.", "Give startFrame below endFrame.") }
            options.frames = first...last
        } else if args["startFrame"]?.isNull == false || args["endFrame"]?.isNull == false {
            throw fail("A part of the animation needs both ends.", "Give startFrame and endFrame, or neither.")
        }
        if let raw = args["toleranceMM"], !raw.isNull {
            guard let mm = raw.doubleValue, mm.isFinite, mm >= 0.01 else { throw fail("'toleranceMM' is too small or not a number.", "Give at least 0.01, or everyFrame true.") }
            options.tolerance = mm / 1000
        }
        if try flag("everyFrame", false) { options.tolerance = nil }
        options.otherClips = try flag("otherClips", true)
        if let raw = args["afterwards"], !raw.isNull {
            switch raw.stringValue {
            case "switch_off": options.afterwards = .switchOff
            case "remove": options.afterwards = .remove
            default: throw fail("'afterwards' is not known.", "Use switch_off or remove.")
            }
        }

        let result: MotionKeys.Result
        do { result = try await MotionKeys.work(Set(items.map(\.source)), in: scene, options: options) } catch let refusal as MotionKeys.Refusal {
            let name = refusal.alsoNeeds.flatMap { scene.objects[$0]?.name }
            throw fail(refusal.message, name.map { "Add '\($0)' to 'objects'." } ?? "Use action list to see what moves the objects.")
        } catch is CancellationError {
            throw MCPToolError(code: "CANCELLED", message: "The work was cancelled. Nothing changed.")
        } catch let error as PolyCoreError { throw fail(error.localizedDescription, "Nothing was changed.") }

        var report: [String: JSONValue] = [
            "sources": list, "keys": .int(Int64(result.keys)), "keysOnEveryFrame": .int(Int64(result.sampled)),
            "largestErrorMM": .double((result.worst?.error ?? 0) * 1000), "driversRemoved": .int(Int64(result.driversRemoved)),
            "notes": .array(result.notes.map { .string($0) }),
            "clips": .array(result.clips.map {
                .object(["clip": .string($0.name), "clipID": .string($0.clipID.uuidString), "keys": .int(Int64($0.keys)), "keysOnEveryFrame": .int(Int64($0.sampled)),
                         "largestErrorMM": .double($0.error * 1000), "atFrame": .int(Int64($0.frame))])
            })
        ]
        if action == "preview" {
            report["revision"] = .int(Int64(scene.revision))
            report["changed"] = .bool(false)
            return .json(.object(report))
        }
        // A long scene takes a while. Keys made from an older document must not land on newer work.
        let now = await host.readSnapshot()
        guard now.revision == scene.revision, now.documentID == scene.documentID else {
            throw MCPToolError(code: "DOCUMENT_CHANGED", message: "The document changed during the work. Nothing was applied. Run it again.")
        }
        report["revision"] = .int(Int64(try await host.applyCommand(result.command, label: result.command.undoLabel).snapshot.revision))
        report["changed"] = .bool(true)
        report["afterwards"] = .string(options.afterwards == .remove ? "removed" : "switched off")
        return .json(.object(report))
    }
}
