import Foundation
import simd

/// A setting that a graph offers on the objects using it. One input can feed
/// several nodes. Its ID is the link key, so renaming it keeps values and keys.
public struct GeometryGraphInput: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable, Hashable {
        case float, int, bool, vec3, color, object, collection
    }

    /// Where the value goes.
    public struct Target: Codable, Sendable, Hashable {
        public enum Place: String, Codable, Sendable, Hashable {
            /// A setting of the node.
            case setting
            /// The default of a socket in the node's fields.
            case field
            /// The object looked up by a field operation. The key is its ID.
            case lookup
        }
        public var nodeID: NodeID
        public var place: Place
        public var key: String

        public init(_ nodeID: NodeID, _ place: Place = .setting, key: String) {
            self.nodeID = nodeID
            self.place = place
            self.key = key
        }
    }

    public let id: String
    public var name: String
    public var kind: Kind
    public var value: NodeValue
    public var minimum: Double?
    public var maximum: Double?
    public var targets: [Target]
    /// The heading it is shown under, if it has its own.
    public var panel: String?

    public init(id: String, name: String, kind: Kind, value: NodeValue, minimum: Double? = nil,
                maximum: Double? = nil, targets: [Target] = [], panel: String? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.value = value
        self.minimum = minimum
        self.maximum = maximum
        self.targets = targets
        self.panel = panel
    }

    public func accepts(_ value: NodeValue) -> Bool {
        guard value.isFiniteValue else { return false }
        switch (kind, value) {
        case (.float, .float), (.int, .int): return within(value.floatValue!)
        case (.vec3, .vec3(let v)): return within(v.min()) && within(v.max())
        case (.bool, .bool), (.color, .color): return true
        case (.object, .string(let id)), (.collection, .string(let id)): return id.isEmpty || UUID(uuidString: id) != nil
        default: return false
        }
    }

    private func within(_ x: Double) -> Bool { x >= minimum ?? -.infinity && x <= maximum ?? .infinity }

    /// Keep an animated or driven value usable.
    public func clamped(_ value: NodeValue) -> NodeValue {
        func fit(_ x: Double) -> Double { min(maximum ?? .infinity, max(minimum ?? -.infinity, x)) }
        switch value {
        case .float(let x): return .float(fit(x))
        case .int(let x):
            // Whole numbers inside the range, also when the range ends between them.
            let y = min(maximum?.rounded(.down) ?? .infinity, max(minimum?.rounded(.up) ?? -.infinity, Double(x)))
            return .int(Int(exactly: y) ?? x)
        case .vec3(let v): return .vec3(SIMD3(fit(v.x), fit(v.y), fit(v.z)))
        default: return value
        }
    }
}

/// What a graph reads from the rest of the scene.
public struct GeometryReference: Hashable, Sendable {
    public enum Source: Hashable, Sendable {
        case geometry(ObjectID)
        case curve(ObjectID)
        case collection(CollectionID)
    }
    public let source: Source
    public let nodeName: String
    /// False when the source's own coordinates are used, so moving it changes nothing.
    public let relative: Bool
}

private func inputFailure(_ text: String) -> PolyCoreError { .invalidOperation(text) }

public extension GeometryNodeGraph {
    static let inputLimit = 128

    func value(of input: GeometryGraphInput) -> NodeValue { inputValues[input.id] ?? input.value }

    func validateInputs() throws {
        guard !inputs.isEmpty || !inputValues.isEmpty || !inputColors.isEmpty else { return }
        guard formatVersion >= 2, inputs.count <= Self.inputLimit else {
            throw inputFailure("Use at most \(Self.inputLimit) inputs on a version 2 graph.")
        }
        var known: [String: GeometryGraphInput] = [:]
        var used = Set<GeometryGraphInput.Target>()
        for input in inputs {
            let bytes = input.id.utf8
            guard !bytes.isEmpty, bytes.count <= 64, bytes.allSatisfy({
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
            }), known.updateValue(input, forKey: input.id) == nil else {
                throw inputFailure("Input “\(input.name)” needs its own ID of letters, digits, dashes or underscores.")
            }
            guard !input.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, input.name.utf8.count <= 128 else {
                throw inputFailure("Give every input a name of up to 128 characters.")
            }
            if let panel = input.panel, Self.cleanHeading(panel) != panel || panel.count > Self.headingLimit {
                throw inputFailure("A heading needs up to \(Self.headingLimit) characters, without spaces around it.")
            }
            guard input.minimum?.isFinite ?? true, input.maximum?.isFinite ?? true,
                  input.minimum ?? -.infinity <= input.maximum ?? .infinity else {
                throw inputFailure("The smallest value of “\(input.name)” is above its largest.")
            }
            guard input.targets.count <= 64 else { throw inputFailure("“\(input.name)” feeds too many settings.") }
            for target in input.targets {
                guard used.insert(target).inserted else {
                    throw inputFailure("Two inputs feed the same setting “\(target.key)”.")
                }
                guard let kinds = accepted(by: target) else {
                    throw inputFailure("“\(input.name)” feeds a setting that is no longer there.")
                }
                guard kinds.contains(input.kind) else {
                    throw inputFailure("“\(input.name)” cannot feed “\(target.key)”, which needs another type.")
                }
            }
            guard narrowed(input).accepts(input.value) else { throw refusal(of: "default", for: input) }
        }
        for (id, value) in inputValues {
            guard let input = known[id] else { throw inputFailure("There is no input with the ID “\(id)”.") }
            guard narrowed(input).accepts(value) else { throw refusal(of: "value", for: input) }
        }
        for (id, slot) in inputColors where known[id]?.kind != .color || !(0..<ProjectPalette.maximumColors).contains(slot) {
            throw inputFailure("The input “\(id)” cannot follow a palette color.")
        }
    }

    private func refusal(of what: String, for input: GeometryGraphInput) -> PolyCoreError {
        let known = narrowed(input)
        let limits = switch (known.minimum, known.maximum) {
        case (let low?, let high?): low <= high ? " It takes \(low.formatted()) to \(high.formatted())." : " Its range and the range of its setting do not meet."
        case (let low?, nil): " It takes at least \(low.formatted())."
        case (nil, let high?): " It takes at most \(high.formatted())."
        default: ""
        }
        return inputFailure("The \(what) of “\(input.name)” has the wrong type or is outside its range.\(limits)")
    }

    /// The input kinds a setting takes, or nil when the setting does not exist.
    func accepted(by target: GeometryGraphInput.Target) -> Set<GeometryGraphInput.Kind>? {
        guard let node = nodes.first(where: { $0.id == target.nodeID }) else { return nil }
        func kinds(_ value: NodeValue, _ reference: GeometryNodeParameter.Reference?) -> Set<GeometryGraphInput.Kind>? {
            switch value {
            case .float: [.float, .int]
            case .int: [.int]
            case .bool: [.bool]
            case .vec3: [.vec3]
            case .color: [.color]
            case .string: reference.map { $0 == .collection ? [.collection] : [.object] }
            }
        }
        switch target.place {
        case .setting:
            let known = parameter(target.key, of: node)
            guard let value = node.kind.needsSceneGraph || node.kind == .group ? known?.value : node.parameters[target.key] ?? known?.value else { return nil }
            return kinds(value, known?.reference)
        case .field:
            guard let socket = node.fields?.sockets.first(where: { $0.id == target.key }) else { return nil }
            // A socket carries the type of its whole program, so whole and decimal numbers do not mix.
            if case .float = socket.value { return [.float] }
            return kinds(socket.value, nil)
        case .lookup:
            guard node.fields?.nodes.contains(where: { $0.id == target.key && $0.op.looksUpObject }) == true else { return nil }
            return [.object]
        }
    }

    /// The graph with every input's value in place. Evaluation and cache
    /// addresses use only this, so a changed value is always noticed.
    func applyingInputs() -> GeometryNodeGraph {
        guard !inputs.isEmpty else { return self }
        var result = self
        result.inputs = []
        result.inputValues = [:]
        result.inputColors = [:]
        var row: [NodeID: Int] = [:]
        for (i, node) in nodes.enumerated() { row[node.id] = i }
        for input in inputs {
            let value = clamped(value(of: input), for: input)
            for target in input.targets {
                guard let i = row[target.nodeID] else { continue }
                switch target.place {
                case .setting:
                    result.nodes[i].parameters[target.key] = value
                case .field:
                    if let j = result.nodes[i].fields?.sockets.firstIndex(where: { $0.id == target.key }) {
                        result.nodes[i].fields?.sockets[j].value = value
                    }
                case .lookup:
                    if let j = result.nodes[i].fields?.nodes.firstIndex(where: { $0.id == target.key }) {
                        let id = value.stringValue ?? ""
                        result.nodes[i].fields?.nodes[j].key = id.isEmpty ? nil : id
                    }
                }
            }
        }
        return result
    }

    /// Everything read from other objects, after inputs are applied.
    var references: [GeometryReference] {
        let graph = unfolded(parts: false)
        var result: [GeometryReference] = []
        for node in graph.nodes where !node.muted {
            let relative = node.setting("space") != .string("original")
            switch node.kind {
            case .objectInfo, .objectCurve:
                if let id = node.setting("object").stringValue.flatMap(ObjectID.init(uuidString:)) {
                    result.append(.init(source: node.kind == .objectInfo ? .geometry(id) : .curve(id), nodeName: node.name, relative: relative))
                }
            case .collectionInfo:
                if let id = node.setting("collection").stringValue.flatMap(CollectionID.init(uuidString:)) {
                    result.append(.init(source: .collection(id), nodeName: node.name, relative: relative))
                }
            default: break
            }
            guard let fields = node.fields else { continue }
            for field in fields.nodes + fields.groups.flatMap(\.nodes) where field.op.looksUpObject {
                if let id = field.key.flatMap(ObjectID.init(uuidString:)) {
                    result.append(.init(source: .geometry(id), nodeName: node.name, relative: true))
                }
            }
        }
        return result
    }

    /// Objects read by name, without the members of collections.
    var referencedObjects: Set<ObjectID> {
        Set(references.compactMap { reference in
            switch reference.source {
            case .geometry(let id), .curve(let id): id
            case .collection: nil
            }
        })
    }

    /// True when the result depends on something besides this graph and its mesh.
    var readsScene: Bool {
        allNodes.contains { node in
            [.objectInfo, .objectCurve, .collectionInfo].contains(node.kind)
                || (node.fields.map { $0.nodes + $0.groups.flatMap(\.nodes) } ?? []).contains { $0.op.looksUpObject }
        }
    }

    var usesSimulation: Bool { allNodes.contains { $0.fields?.usesSimulation == true } }

    /// Needs the reader that introduced curves, scene references and inputs.
    var usesSceneFeatures: Bool {
        guard inputs.isEmpty, inputValues.isEmpty else { return true }
        return allNodes.contains { node in
            if node.kind.needsSceneGraph || node.kind == .extrudeMesh && (node.fields != nil || node.parameters["individual"] != nil) { return true }
            return (node.fields.map { $0.nodes + $0.groups.flatMap(\.nodes) } ?? []).contains { $0.op.needsSceneGraph }
        }
    }

    /// Follow copies of the objects and collections this graph reads.
    func remappingReferences(objects: [ObjectID: ObjectID], collections: [CollectionID: CollectionID] = [:]) -> GeometryNodeGraph {
        remappingReferences(object: { objects[$0] ?? $0 }, collection: { collections[$0] ?? $0 })
    }

    internal func remappingReferences(object mapObject: (ObjectID) -> ObjectID, collection mapCollection: (CollectionID) -> CollectionID) -> GeometryNodeGraph {
        followingReferences(object: { text, _ in ObjectID(uuidString: text).map { mapObject($0).uuidString } ?? text },
                            collection: { text in CollectionID(uuidString: text).map { mapCollection($0).uuidString } ?? text })
    }

    /// Rewrites every field that names an object or a collection, also in muted nodes and in groups. An empty text clears the field.
    internal func followingReferences(object: (String, GeometryNodeParameter.Reference) -> String, collection: (String) -> String) -> GeometryNodeGraph {
        guard readsScene || (inputs + groups.flatMap(\.inputs)).contains(where: { $0.kind == .object || $0.kind == .collection }) else { return self }
        var result = followingItems(object: object, collection: collection)
        for i in result.groups.indices {
            // Its own groups are followed in their own turn. Here they only tell which settings hold an item.
            let body = groups[i].body(with: groups).followingItems(object: object, collection: collection)
            result.groups[i].nodes = body.nodes
            result.groups[i].inputs = body.inputs
        }
        return result
    }

    private func followingItems(object: (String, GeometryNodeParameter.Reference) -> String, collection: (String) -> String) -> GeometryNodeGraph {
        // A lookup without an object has no key at all.
        func lookup(_ key: String?) -> String? { key.map { object($0, .object) }.flatMap { $0.isEmpty ? nil : $0 } }
        var result = self
        for i in result.nodes.indices {
            for setting in parameters(of: result.nodes[i]) {
                guard let reference = setting.reference, let text = result.nodes[i].parameters[setting.key]?.stringValue else { continue }
                result.nodes[i].parameters[setting.key] = .string(reference == .collection ? collection(text) : object(text, reference))
            }
            guard result.nodes[i].fields != nil else { continue }
            for j in result.nodes[i].fields!.nodes.indices where result.nodes[i].fields!.nodes[j].op.looksUpObject {
                result.nodes[i].fields!.nodes[j].key = lookup(result.nodes[i].fields!.nodes[j].key)
            }
            for g in result.nodes[i].fields!.groups.indices {
                for j in result.nodes[i].fields!.groups[g].nodes.indices where result.nodes[i].fields!.groups[g].nodes[j].op.looksUpObject {
                    result.nodes[i].fields!.groups[g].nodes[j].key = lookup(result.nodes[i].fields!.groups[g].nodes[j].key)
                }
            }
        }
        for i in result.inputs.indices {
            let input = result.inputs[i]
            guard input.kind == .object || input.kind == .collection else { continue }
            func moved(_ value: NodeValue) -> NodeValue {
                guard let text = value.stringValue else { return value }
                return .string(input.kind == .collection ? collection(text) : object(text, reference(of: input) ?? .object))
            }
            result.inputs[i].value = moved(input.value)
            if let value = result.inputValues[input.id] { result.inputValues[input.id] = moved(value) }
        }
        return result
    }

    /// The keys that animate an input: its ID, with the axis or channel after a slash for vectors and colors.
    static func animationKeys(of input: GeometryGraphInput) -> [String] {
        switch input.kind {
        case .float, .int, .bool: [input.id]
        case .vec3: ["x", "y", "z"].map { "\(input.id)/\($0)" }
        case .color: ["r", "g", "b", "a"].map { "\(input.id)/\($0)" }
        case .object, .collection: []
        }
    }

    private func animated(_ key: String) -> (input: GeometryGraphInput, part: Int)? {
        let id = key.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? key
        guard let input = inputs.first(where: { $0.id == id }), let part = Self.animationKeys(of: input).firstIndex(of: key) else { return nil }
        return (input, part)
    }

    /// The number a key on an input starts from.
    func animatedValue(_ key: String) -> Double? {
        guard let (input, part) = animated(key) else { return nil }
        switch value(of: input) {
        case .bool(let on): return on ? 1 : 0
        case .vec3(let v): return v[part]
        case .color(let c): return c[part]
        case let number: return number.floatValue
        }
    }

    /// Put a keyed or driven number in place, inside the input's range.
    mutating func animate(_ key: String, to number: Double) {
        guard let (input, part) = animated(key), number.isFinite else { return }
        switch value(of: input) {
        case .bool: inputValues[input.id] = .bool(number >= 0.5)
        case .int: inputValues[input.id] = clamped(.int(Int(max(-1e15, min(1e15, number)).rounded())), for: input)
        case .float: inputValues[input.id] = clamped(.float(number), for: input)
        case .vec3(var v): v[part] = number; inputValues[input.id] = clamped(.vec3(v), for: input)
        case .color(var c): c[part] = number; inputValues[input.id] = .color(c)
        case .string: break
        }
    }

    /// Take the structure of another graph and keep this object's choices that still fit.
    func adoptingStructure(of other: GeometryNodeGraph) -> GeometryNodeGraph {
        var result = other
        result.inputValues = inputValues.filter { id, value in other.inputs.first { $0.id == id }.map(other.narrowed)?.accepts(value) == true }
        result.inputColors = inputColors.filter { result.inputValues[$0.key] != nil }
        return result
    }

    /// Offer a setting on the object. The current value becomes the default.
    mutating func expose(_ target: GeometryGraphInput.Target, name: String) throws {
        guard let kind = accepted(by: target)?.sorted(by: { $0.rawValue < $1.rawValue }).first(where: { $0 != .int || accepted(by: target)?.count == 1 }),
              let node = nodes.first(where: { $0.id == target.nodeID }) else {
            throw inputFailure("This setting cannot be offered as an input.")
        }
        let value: NodeValue, range: ClosedRange<Double>?
        switch target.place {
        case .setting:
            value = setting(target.key, of: node)
            range = parameter(target.key, of: node)?.range
        case .field:
            value = node.fields!.sockets.first { $0.id == target.key }!.value
            range = nil
        case .lookup:
            value = .string(node.fields?.nodes.first { $0.id == target.key }?.key ?? "")
            range = nil
        }
        let stem = target.key.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }.prefix(48)
        var id = stem.isEmpty ? "input" : String(stem), n = 2
        while inputs.contains(where: { $0.id == id }) { id = "\(stem)-\(n)"; n += 1 }
        var candidate = self
        candidate.formatVersion = max(2, formatVersion)
        let numeric: NodeValue = if kind == .float, let x = value.floatValue { .float(x) } else { value }
        candidate.inputs.append(.init(id: id, name: name, kind: kind, value: numeric, minimum: range?.lowerBound,
                                      maximum: range?.upperBound, targets: [target]))
        try candidate.validateWhileEditing()
        self = candidate
    }

    /// Change a setting where it is stored: on the object when an input feeds it, otherwise on the node.
    func setting(_ value: NodeValue, for target: GeometryGraphInput.Target) -> GeometryNodeGraph {
        var result = self
        if let input = inputs.first(where: { $0.targets.contains(target) }) {
            let same: NodeValue = if input.kind == .float, let x = value.floatValue { .float(x) }
                else if input.kind == .int, let x = value.floatValue, let whole = Int(exactly: x.rounded()) { .int(whole) } else { value }
            result.inputValues[input.id] = clamped(same, for: input)
        } else if let i = nodes.firstIndex(where: { $0.id == target.nodeID }) {
            if target.place == .setting {
                // Only normalize new edits. Old cubes may have separate axis
                // parameters and must keep evaluating as originally authored.
                if nodes[i].kind == .primitiveCube, target.key == "size",
                   let range = nodes[i].kind.parameter(target.key)?.range {
                    func fit(_ x: Double) -> Double { min(range.upperBound, max(range.lowerBound, x)) }
                    guard value.isFiniteValue else { return self }
                    if let side = value.floatValue {
                        result.nodes[i].parameters[target.key] = .float(fit(side))
                    } else if case .vec3(let v) = value {
                        result.nodes[i].parameters[target.key] = .vec3([fit(v.x), fit(v.y), fit(v.z)])
                    } else { return self }
                } else {
                    result.nodes[i].parameters[target.key] = value
                }
            } else if target.place == .field, let j = nodes[i].fields?.sockets.firstIndex(where: { $0.id == target.key }) {
                result.nodes[i].fields?.sockets[j].value = value
            }
        }
        return result
    }

    /// Stop offering a setting. What this object chose stays in the graph.
    mutating func removeInput(_ id: String) {
        guard let input = inputs.first(where: { $0.id == id }) else { return }
        var only = self
        only.inputs = [input]
        only.inputValues = inputValues.filter { $0.key == id }
        nodes = only.applyingInputs().nodes
        inputs.removeAll { $0.id == id }
        choose(nil, for: id)
    }

    /// Drop links to nodes or settings that are gone, and inputs left without any.
    mutating func pruneInputs() {
        guard !inputs.isEmpty else { return }
        let before = self
        for i in inputs.indices {
            let kind = inputs[i].kind
            inputs[i].targets.removeAll { before.accepted(by: $0)?.contains(kind) != true }
        }
        let gone = Set(inputs.filter(\.targets.isEmpty).map(\.id))
        inputs.removeAll { gone.contains($0.id) }
        for id in gone { choose(nil, for: id) }
    }
}

public extension DocumentSnapshot {
    /// Collections and all their sub-collections, in scene order.
    func geometryMembers(of id: CollectionID) -> [ObjectID] {
        var family: Set<CollectionID> = [id]
        var added = true
        while added {
            added = false
            for (key, item) in collections where !family.contains(key) {
                if let parent = item.parentID, family.contains(parent) { family.insert(key); added = true }
            }
        }
        return objectOrder.filter { objects[$0].map { family.contains($0.collectionID) && $0.kind.meshData != nil } ?? false }
    }

    /// Every object that can change what a graph makes.
    func geometryDependencies(of graph: GeometryNodeGraph) -> Set<ObjectID> {
        graph.referencedObjects.union(geometrySources(of: graph)).filter { objects[$0] != nil }
    }

    /// Other objects with the same graph, whatever values they chose for its inputs.
    func objectsSharingGeometryGraph(with id: ObjectID) -> [ObjectID] {
        guard let graph = objects[id]?.kind.meshData?.geometryGraph else { return [] }
        return objectOrder.filter { $0 != id && objects[$0]?.kind.meshData?.geometryGraph?.id == graph.id }
    }

    /// One undo step that gives `targets` the graph of `id`. Each keeps its own input values that still fit.
    func sharingGeometryGraph(from id: ObjectID, to targets: [ObjectID], removingKeys: Bool = false) throws -> DocumentCommand? {
        let graphs = try geometryGraphs(sharedBy: id, with: targets)
        guard !graphs.isEmpty else { return nil }
        return .batch(commands: [settingGeometryGraphs(graphs, label: "Share Geometry Nodes", removingKeys: removingKeys)], label: "Share Geometry Nodes")
    }

    /// Objects whose finished geometry a graph reads.
    func geometrySources(of graph: GeometryNodeGraph) -> [ObjectID] {
        guard graph.readsScene else { return [] }
        return graph.references.flatMap { reference -> [ObjectID] in
            switch reference.source {
            case .geometry(let target): [target]
            case .collection(let target): geometryMembers(of: target)
            case .curve: []
            }
        }
    }

    /// Every object whose result `host` needs, each after its own sources, and the
    /// length of the longest row. Call only without a loop.
    func geometryOrder(from host: ObjectID, graph: GeometryNodeGraph) -> (objects: [ObjectID], depth: Int) {
        var order: [ObjectID] = []
        var depths: [ObjectID: Int] = [:]
        var stack: [(id: ObjectID, next: [ObjectID], depth: Int)] = [(host, geometrySources(of: graph).reversed(), 0)]
        while var top = stack.popLast() {
            guard let target = top.next.popLast() else {
                depths[top.id] = top.depth
                if top.id != host { order.append(top.id) }
                if var parent = stack.popLast() { parent.depth = max(parent.depth, top.depth + 1); stack.append(parent) }
                continue
            }
            let known = depths[target]
            if let known { top.depth = max(top.depth, known + 1) }
            stack.append(top)
            if known == nil {
                stack.append((target, objects[target]?.kind.meshData?.geometryGraph.map(geometrySources)?.reversed() ?? [], 0))
            }
        }
        return (order, depths[host] ?? 0)
    }

    /// Names every object on a path by which a graph would need its own result.
    /// Modifiers and constraints read base meshes and transforms, which do not
    /// depend on any graph, so only graph references can close a loop.
    func geometryLoop(from host: ObjectID, graph: GeometryNodeGraph? = nil) -> [String]? {
        var done = Set<ObjectID>()
        var path: [ObjectID] = []
        // An explicit stack, so that a long chain cannot exhaust a worker's own.
        var stack: [(id: ObjectID, next: [ObjectID])] = []
        func sources(_ id: ObjectID) -> [ObjectID] {
            (id == host && graph != nil ? graph : objects[id]?.kind.meshData?.geometryGraph)
                .map { geometrySources(of: $0).reversed() } ?? []
        }
        stack.append((host, sources(host)))
        path.append(host)
        while var top = stack.popLast() {
            guard let target = top.next.popLast() else {
                done.insert(top.id)
                path.removeLast()
                continue
            }
            stack.append(top)
            if let start = path.firstIndex(of: target) {
                return (path[start...] + [target]).map { objects[$0]?.name ?? "?" }
            }
            guard !done.contains(target) else { continue }
            path.append(target)
            stack.append((target, sources(target)))
        }
        return nil
    }
}
