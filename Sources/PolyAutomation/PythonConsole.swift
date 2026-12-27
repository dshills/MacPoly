import Foundation
import PolyCore

public struct PythonConsoleError: LocalizedError, Sendable {
    public let line: Int
    public let message: String
    public var errorDescription: String? { "Line \(line) · \(message)" }
}

private enum ConsoleValue: Sendable {
    case number(Double), text(String), object(ObjectID), vector(SIMD3<Double>)
    case objects([ObjectID]), range(Int), module, context, data
}

/// Bindings are scoped to one console session and never serialized. Object
/// references resolve by UUID against the current active scene on each use.
public struct ConsoleBindings: Sendable {
    fileprivate var document: DocumentID?
    fileprivate var values: [String: ConsoleValue] = [:]
    public init() {}
}

public struct ConsoleReview: Sendable {
    public let source: String
    public let output: String
    public let edits: [String]
    public let automation: AutomationPlan
    public let nextBindings: ConsoleBindings
    fileprivate let initialSelection: SelectionState

    public func validate(source: String, snapshot: DocumentSnapshot, selection: SelectionState) throws {
        guard source.utf8.elementsEqual(self.source.utf8), snapshot.documentID == automation.documentID,
              snapshot.revision == automation.revision, selection == initialSelection else {
            throw AutomationError("The input, selection or scene changed. Review the statements again.")
        }
    }
}

/// Prompt recall keeps an unfinished draft. Recalling a command never executes it.
public struct ConsoleHistory: Sendable {
    public private(set) var entries: [String] = []
    private var cursor: Int?
    private var draft = ""
    public var canRecallPrevious: Bool { (cursor ?? entries.count) > 0 }
    public var canRecallNext: Bool { cursor != nil }
    public init() {}

    public mutating func record(_ source: String) {
        cursor = nil
        draft = ""
        guard source.utf8.count <= PythonConsole.maxBytes, entries.last != source else { return }
        entries.append(source)
        if entries.count > 32 { entries.removeFirst() }
    }

    public mutating func previous(from input: String) -> String {
        guard canRecallPrevious else { return input }
        if cursor == nil { draft = input }
        let index = (cursor ?? entries.count) - 1
        cursor = index
        return entries[index]
    }

    public mutating func next(from input: String) -> String {
        guard let cursor else { return input }
        if cursor + 1 == entries.count {
            self.cursor = nil
            return draft
        }
        self.cursor = cursor + 1
        return entries[cursor + 1]
    }
}

/// A closed, typed Python subset. Only this table maps mesh operators to
/// automation primitives. Neither user text nor names are sent to a host evaluator.
public enum PythonConsole {
    public static let maxBytes = 32 << 10
    static let primitives = [
        "primitive_cube_add": "cube", "primitive_plane_add": "plane",
        "primitive_uv_sphere_add": "sphere", "primitive_cylinder_add": "cylinder",
        "primitive_cone_add": "cone", "primitive_torus_add": "torus"
    ]

    public static func prepare(_ source: String, snapshot: DocumentSnapshot, selection: SelectionState = .init(),
                               bindings: ConsoleBindings = .init(),
                               cancelled: () -> Bool = { false }) throws -> ConsoleReview {
        if cancelled() { throw CancellationError() }
        guard selection.mode == .object, selection.activePlacementID == nil else {
            throw AutomationError("Use Object mode and select the source object before running a console statement.")
        }
        let program = try ConsoleSyntax.parse(source)
        let evaluation = Evaluation(scene: snapshot, selection: selection, bindings: bindings)
        for instruction in program { try evaluation.run(instruction, cancelled: cancelled) }
        if cancelled() { throw CancellationError() }
        // Re-validate the complete transaction, including aggregate edit and reply
        // budgets, before offering a single revision-guarded undo group.
        let operations = evaluation.commands.isEmpty ? [["op":"selection.get"]] : evaluation.commands
        let plan = try AutomationRegistry.prepare(evaluation.request(operations), snapshot: snapshot,
                                                 selection: selection, cancelled: cancelled)
        return ConsoleReview(source: source, output: evaluation.output, edits: evaluation.edits,
                             automation: plan, nextBindings: evaluation.bindings, initialSelection: selection)
    }
}

private final class Evaluation {
    typealias Expression = ConsoleSyntax.Expression
    typealias Command = [String: Any]
    typealias Value = ConsoleValue
    private var scene: DocumentSnapshot
    private var selection: SelectionState
    private var line = 1, instructions = 0, expressionDepth = 0
    var bindings: ConsoleBindings
    var commands = [Command](), edits = [String](), output = ""

    init(scene: DocumentSnapshot, selection: SelectionState, bindings: ConsoleBindings) {
        self.scene = scene
        self.selection = selection
        self.bindings = bindings.document == scene.documentID ? bindings : ConsoleBindings()
        self.bindings.document = scene.documentID
    }

    private func error(_ message: String) -> PythonConsoleError { .init(line: line, message: message) }
    func request(_ actions: [Command]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["version": 1, "label": "Console", "commands": actions])
    }

    private func stage(_ command: Command, _ summary: String, _ cancelled: () -> Bool) throws {
        guard commands.count < 128 else { throw error("Use at most 128 edits per submission.") }
        let preview = try AutomationRegistry.preview(request([command]), snapshot: scene,
                                                     selection: selection, cancelled: cancelled)
        scene = preview.scene
        selection = preview.plan.selection
        commands.append(command)
        edits.append(summary)
    }

    private func object(_ id: ObjectID) throws -> SceneObject {
        guard let object = scene.objects[id], scene.belongsToSelectedScene(id) else {
            throw error("Object missing from this scene. Refresh its reference.")
        }
        return object
    }

    private func bind(_ name: String, to value: Value) throws {
        guard !["bpy", "print", "str", "len", "range", "import", "for", "in", "True", "False", "None"].contains(name),
              bindings.values[name] != nil || bindings.values.count < 64 else {
            throw error("Use a non-reserved variable name and at most 64 bindings.")
        }
        switch value {
        case .object, .number, .vector, .text: bindings.values[name] = value
        default: throw error("Bind objects, numbers, strings or three-component values only.")
        }
    }

    private func display(_ value: Value) throws -> String {
        switch value {
        case .number(let n): return Int(exactly: n).map { String($0) } ?? String(n)
        case .text(let text): return text
        case .object(let id): return try object(id).name
        case .vector(let v): return "(\(v.x), \(v.y), \(v.z))"
        case .objects(let list):
            guard list.count <= 64 else { throw error("Too many objects to display. Use len() instead.") }
            return try list.map { try object($0).name }.joined(separator: ", ")
        default: throw error("Print an object, vector, number or string.")
        }
    }

    private func arithmetic(_ op: String, _ lhs: Value, _ rhs: Value) throws -> Value {
        if op == "+", case .text(let a) = lhs, case .text(let b) = rhs {
            guard a.utf8.count + b.utf8.count <= 256 else { throw error("String exceeds 256 UTF-8 bytes.") }
            return .text(a + b)
        }
        guard case .number(let a) = lhs, case .number(let b) = rhs else {
            throw error("Arithmetic requires numbers. Use + to join strings.")
        }
        let value: Double
        switch op {
        case "+": value = a + b
        case "-": value = a - b
        case "*": value = a * b
        case "/" where b != 0: value = a / b
        default: throw error("Division by zero.")
        }
        guard value.isFinite else { throw error("Numeric overflow.") }
        return .number(value)
    }

    private func index(_ value: Value, count: Int) throws -> Int {
        guard case .number(let n) = value, let i = Int(exactly: n), i >= 0, i < count else {
            throw error("Expected a nonnegative index in range.")
        }
        return i
    }

    private func axis(_ field: String) throws -> Int {
        guard let index = ["x", "y", "z"].firstIndex(of: field) else {
            throw error("Expected x, y or z.")
        }
        return index
    }

    // Blender local xyz maps to MacPoly x,z,-y. Scale components permute
    // without the sign change. The adapter leaves the object's rotation alone.
    private func property(_ name: String, of object: SceneObject) throws -> Value {
        switch name {
        case "name": return .text(object.name)
        case "location":
            let t = object.transform.translation
            return .vector(SIMD3(t.x, -t.z, t.y))
        case "scale":
            let s = object.transform.scale
            return .vector(SIMD3(s.x, s.z, s.y))
        default: throw error("Object properties are name, location and scale.")
        }
    }

    private func evaluate(_ expression: Expression) throws -> Value {
        guard expressionDepth < 16 else { throw error("Simplify this expression.") }
        expressionDepth += 1
        defer { expressionDepth -= 1 }
        switch expression {
        case .text(let text): return .text(text)
        case .number(let n): return .number(n)
        case .variable("bpy"): return .module
        case .variable(let name):
            guard let value = bindings.values[name] else { throw error("Unknown variable ‘\(name)’.") }
            if case .object(let id) = value { _ = try object(id) }
            return value
        case .vector(let entries):
            guard entries.count == 3 else { throw error("Expected three components.") }
            var value = SIMD3<Double>.zero
            for i in 0..<3 {
                guard case .number(let n) = try evaluate(entries[i]) else { throw error("Expected numeric components.") }
                value[i] = n
            }
            return .vector(value)
        case .field(let base, let key):
            switch (try evaluate(base), key) {
            case (.module, "context"): return .context
            case (.module, "data"): return .data
            case (.data, "objects"): return .objects(scene.objectOrder.filter(scene.belongsToSelectedScene))
            case (.context, "selected_objects"): return .objects(selection.selectedObjectIDs)
            case (.context, "object"), (.context, "active_object"):
                guard let id = selection.activeObjectID else { throw error("Select an active object first.") }
                _ = try object(id)
                return .object(id)
            case (.object(let id), _): return try property(key, of: object(id))
            case (.vector(let v), _): return try .number(v[axis(key)])
            default: throw error("Unsupported bpy property ‘\(key)’.")
            }
        case .item(let base, let expression):
            let key = try evaluate(expression)
            switch try evaluate(base) {
            case .objects(let ids):
                if case .text(let name) = key {
                    let found = ids.filter { scene.objects[$0]?.name == name }
                    guard found.count == 1 else { throw error("Expected exactly one object named ‘\(name)’.") }
                    return .object(found[0])
                }
                return try .object(ids[index(key, count: ids.count)])
            case .vector(let v): return try .number(v[index(key, count: 3)])
            default: throw error("Only object lists and vectors support indexing.")
            }
        case .arithmetic(let op, let a, let b): return try arithmetic(op, evaluate(a), evaluate(b))
        case .builtin(let name, let arg):
            let value = try evaluate(arg)
            switch (name, value) {
            case ("len", .objects(let ids)): return .number(Double(ids.count))
            case ("str", .number), ("str", .text): return try .text(display(value))
            case ("range", .number): return try .range(index(value, count: 65))
            default: throw error("Use len(objects), str(number) or range(0…64).")
            }
        }
    }

    private func assign(_ lhs: Expression, _ value: Value, cancelled: () -> Bool) throws {
        if case .variable(let key) = lhs { return try bind(key, to: value) }
        var target = lhs
        var component: Int?
        switch lhs {
        case .field(let field, let name) where ["x","y","z"].contains(name):
            target = field
            component = try axis(name)
        case .item(let field, let key):
            target = field
            component = try index(evaluate(key), count: 3)
        default: break
        }
        guard case .field(let base, let key) = target, case .object(let id) = try evaluate(base) else {
            throw error("Assign a variable, name, location or scale.")
        }
        let obj = try object(id)
        if key == "name", component == nil, case .text(let name) = value {
            guard !name.isEmpty, name.trimmingCharacters(in: .whitespacesAndNewlines) == name,
                  !scene.objects.values.contains(where: { $0.name == name && $0.id != id }) else {
                throw error("Use a unique name with no surrounding whitespace.")
            }
            return try stage(["op":"object.rename", "id":id.uuidString, "name":name],
                             "Rename \(obj.name) → \(name)", cancelled)
        }
        guard case .vector(var v) = try property(key, of: obj) else { throw error("Name must be a string.") }
        if let component, case .number(let n) = value { v[component] = n }
        else if component == nil, case .vector(let vector) = value { v = vector }
        else { throw error("Expected a numeric component or three-component vector.") }
        let location = key == "location"
        let native = [v.x, v.z, location ? -v.y : v.y]
        try stage(["op":"object.transform", "id":id.uuidString, location ? "translation" : "scale":native],
                  "\(obj.name).\(key) = \(display(.vector(v)))", cancelled)
    }

    private func create(_ name: String, _ args: [String: Expression], _ cancelled: () -> Bool) throws {
        guard let primitive = PythonConsole.primitives[name] else { throw error("Unknown primitive.") }
        let position: SIMD3<Double>
        if let arg = args["location"] {
            guard case .vector(let v) = try evaluate(arg) else { throw error("Expected a location vector.") }
            position = v
        } else { position = .zero }
        let id = ObjectID()
        let base = primitive.capitalized
        var title = base
        let titles = Set(scene.objects.values.map(\.name))
        var suffix = 0
        while titles.contains(title) {
            suffix += 1
            title = base + String(format: ".%03d", suffix)
        }
        try stage(["op":"object.add", "primitive":primitive, "name":title, "id":id.uuidString,
                   "meshID":MeshID().uuidString], "Add \(title)", cancelled)
        if position != .zero {
            try stage(["op":"object.transform", "id":id.uuidString, "translation":[position.x, position.z, -position.y]],
                      "\(title).location = \(display(.vector(position)))", cancelled)
        }
    }

    func run(_ step: ConsoleSyntax.Instruction, cancelled: () -> Bool) throws {
        if cancelled() { throw CancellationError() }
        line = step.line
        instructions += 1
        guard instructions <= 512 else { throw error("Limit execution to 512 statements including loop iterations.") }
        do {
            switch step.operation {
            case .module: break
            case .show(let args):
                let text = try args.map { try display(evaluate($0)) }.joined(separator: " ")
                guard output.utf8.count + text.utf8.count < 16384 else { throw error("Console output exceeds 16 KiB.") }
                output += text + "\n"
            case .assign(let target, let op, let expression):
                var value = try evaluate(expression)
                if op != "=" { value = try arithmetic(String(op.prefix(1)), evaluate(target), value) }
                try assign(target, value, cancelled: cancelled)
            case .create(let name, let args): try create(name, args, cancelled)
            case .loop(let name, let argument):
                let entries: [Value]
                switch try evaluate(argument) {
                case .range(let count): entries = (0..<count).map { .number(Double($0)) }
                case .objects(let ids) where ids.count <= 64: entries = ids.map(Value.object)
                default: throw error("Loop over up to 64 objects or range(0…64).")
                }
                for entry in entries {
                    try bind(name, to: entry)
                    for child in step.body { try run(child, cancelled: cancelled) }
                }
            }
        } catch is CancellationError { throw CancellationError() }
        catch let issue as PythonConsoleError { throw issue }
        catch { throw self.error(error.localizedDescription) }
    }
}
