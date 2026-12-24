import Foundation

/// Changing a graph together with what else in the document points at it: keys, drivers and other graphs.
public extension GeometryNodeGraph {
    /// An input with its range narrowed to what every setting it feeds can take. An input may offer
    /// less than a setting allows, never more.
    func narrowed(_ input: GeometryGraphInput) -> GeometryGraphInput {
        guard [.float, .int, .vec3].contains(input.kind) else { return input }
        var result = input
        for target in input.targets where target.place == .setting {
            guard let range = nodes.first(where: { $0.id == target.nodeID }).flatMap({ parameter(target.key, of: $0) })?.range else { continue }
            result.minimum = max(result.minimum ?? -.infinity, range.lowerBound)
            result.maximum = min(result.maximum ?? .infinity, range.upperBound)
        }
        return result
    }

    /// The nearest value that the input and everything it feeds can take.
    func clamped(_ value: NodeValue, for input: GeometryGraphInput) -> NodeValue { narrowed(input).clamped(value) }

    /// Checks the graph as stored, then as it runs, with the value of every input in its place.
    func resolvedForEvaluation() throws -> GeometryNodeGraph {
        try validateForEvaluation()
        guard !inputs.isEmpty || !groups.isEmpty else { return self }
        let applied = unfolded()
        try applied.validateForEvaluation()
        return applied
    }

    /// Give a node other fields. Values that the object offers go to the object, and
    /// offers of sockets that are gone are dropped.
    func replacingFields(of id: NodeID, with fields: GeometryFieldProgram?) throws -> GeometryNodeGraph {
        var draft = self
        guard let i = draft.nodes.firstIndex(where: { $0.id == id }) else {
            throw PolyCoreError.invalidOperation("The node is no longer present in this graph.")
        }
        draft.nodes[i].fields = fields
        draft.pruneInputs()
        for input in draft.inputs {
            for target in input.targets where target.nodeID == id {
                let value: NodeValue? = switch target.place {
                case .field: fields?.sockets.first { $0.id == target.key }?.value
                case .lookup: fields?.nodes.first { $0.id == target.key }.map { .string($0.key ?? "") }
                case .setting: nil
                }
                guard let value, value != self.value(of: input) else { continue }
                guard draft.narrowed(input).accepts(value) else {
                    throw PolyCoreError.invalidOperation("The value for “\(input.name)” is outside the range set on the object.")
                }
                draft = draft.setting(value, for: target)
            }
        }
        return draft
    }
}

public extension DocumentSnapshot {
    /// Keys and drivers of a node setting follow it to the input that now feeds it. Otherwise they
    /// would keep moving a number that nothing reads.
    func followingGeometryInputs(_ animation: PropertyAnimation) -> PropertyAnimation {
        func moved(_ path: AnimatedPath) -> AnimatedPath {
            guard path.channel == .geometryInput, let key = path.key, let element = path.element,
                  let graph = objects[ObjectID(rawValue: path.owner)]?.kind.meshData?.geometryGraph, graph.id.rawValue != element else { return path }
            let target = GeometryGraphInput.Target(NodeID(rawValue: element), key: key)
            guard let input = graph.inputs.first(where: { $0.targets.contains(target) }),
                  GeometryNodeGraph.animationKeys(of: input) == [input.id] else { return path }
            return AnimatedPath(path.owner, .geometryInput, element: graph.id.rawValue, key: input.id)
        }
        var result = animation
        // What already moves the input wins. The older one had no effect.
        var keyed = Set(animation.curves.map { [$0.clipID.uuidString, $0.target.description] })
        for (i, curve) in animation.curves.enumerated() {
            let target = moved(curve.target)
            guard target != curve.target, keyed.insert([curve.clipID.uuidString, target.description]).inserted else { continue }
            result.curves[i] = PropertyCurve(id: curve.id, clipID: curve.clipID, target: target, keys: curve.keys,
                                             extrapolation: curve.extrapolation, channel: curve.channel)
        }
        var driven = Set(animation.drivers.map(\.target))
        for (i, driver) in animation.drivers.enumerated() {
            let place = moved(driver.target), target = place == driver.target || driven.insert(place).inserted ? place : driver.target
            result.drivers[i] = PropertyDriver(target: target, expression: driver.expression, variables: driver.variables.mapValues(moved))
        }
        return result
    }

    /// The names of keyed and driven values that `graphs` would leave without a place, and the
    /// animation without them. Nil when nothing is lost.
    func geometryKeysLost(to graphs: [(id: ObjectID, graph: GeometryNodeGraph?)]) -> (names: [String], kept: PropertyAnimation)? {
        guard let animation = propertyAnimation else { return nil }
        var next = self
        var owners = Set<UUID>()
        for (id, graph) in graphs {
            guard var object = next.objects[id], var data = object.kind.meshData else { continue }
            data.geometryGraph = graph
            object.kind = .mesh(data)
            next.objects[id] = object
            owners.insert(id.rawValue)
        }
        let followed = next.followingGeometryInputs(animation)
        func gone(_ path: AnimatedPath) -> Bool {
            path.channel == .geometryInput && owners.contains(path.owner)
                && (try? path.defaultValue(in: next, custom: animation.custom)) == nil
        }
        func name(_ path: AnimatedPath) -> String {
            guard let object = objects[ObjectID(rawValue: path.owner)] else { return path.channel.rawValue }
            let graph = object.kind.meshData?.geometryGraph
            if path.channel == .geometryInput, let key = path.key {
                let id = key.split(separator: "/").first.map(String.init)
                if graph?.id.rawValue == path.element, let input = graph?.inputs.first(where: { $0.id == id }) { return "\(input.name) on \(object.name)" }
                if let node = graph?.nodes.first(where: { $0.id.rawValue == path.element }) {
                    return "\(graph?.parameter(key, of: node)?.label ?? key) of \(node.name) on \(object.name)"
                }
            }
            return "a driver on \(object.name)"
        }
        var names: [String] = [], kept = animation
        kept.curves = []
        kept.drivers = []
        for (old, new) in zip(animation.curves, followed.curves) {
            if gone(new.target) { names.append(name(old.target)) } else { kept.curves.append(old) }
        }
        for (old, new) in zip(animation.drivers, followed.drivers) {
            if gone(new.target) || new.variables.values.contains(where: gone) { names.append(name(old.target)) } else { kept.drivers.append(old) }
        }
        var seen = Set<String>()
        names = names.filter { seen.insert($0).inserted }
        return names.isEmpty ? nil : (names, kept)
    }

    /// One undo step that gives objects their graphs. Keys that lose their place are removed in the
    /// same step when `removingKeys` is set. Otherwise the change is refused.
    func settingGeometryGraphs(_ graphs: [(id: ObjectID, graph: GeometryNodeGraph?)], label: String, removingKeys: Bool = false) -> DocumentCommand {
        let edits = graphs.map { DocumentCommand.setGeometryGraph(objectID: $0.id, graph: $0.graph) }
        if removingKeys, let lost = geometryKeysLost(to: followingGroupEdits(graphs)) {
            return .batch(commands: [.setPropertyAnimation(lost.kept)] + edits, label: label)
        }
        // A single change on its own would go by the general label.
        return edits.count == 1 && label == "Edit Geometry Nodes" ? edits[0] : .batch(commands: edits, label: label)
    }

    /// What each target would get from the graph of `id`. Each keeps its own input values that still fit.
    /// Refuses a graph that would make an object read its own result.
    func geometryGraphs(sharedBy id: ObjectID, with targets: [ObjectID]) throws -> [(id: ObjectID, graph: GeometryNodeGraph?)] {
        guard let graph = objects[id]?.kind.meshData?.geometryGraph else { return [] }
        var next = self
        var result: [(id: ObjectID, graph: GeometryNodeGraph?)] = []
        for target in targets {
            guard var object = next.objects[target], var data = object.kind.meshData else { throw PolyCoreError.objectNotFound(target) }
            let own = data.geometryGraph?.adoptingStructure(of: graph) ?? graph
            result.append((target, own))
            data.geometryGraph = own
            object.kind = .mesh(data)
            next.objects[target] = object
        }
        for target in targets {
            if let loop = next.geometryLoop(from: target) {
                throw PolyCoreError.invalidOperation("This graph cannot be shared with “\(objects[target]?.name ?? "?")”, because geometry nodes would go in a circle: \(loop.joined(separator: " → ")).")
            }
        }
        return result
    }

    /// Key an input of an object's graph at `tick`, every axis or channel of it.
    func keyingGeometryInput(_ inputID: String, to value: NodeValue, of id: ObjectID, clip: ClipID, tick: Int64) throws -> DocumentCommand {
        guard var graph = objects[id]?.kind.meshData?.geometryGraph, let input = graph.inputs.first(where: { $0.id == inputID }) else {
            throw PolyCoreError.invalidOperation("There is no input with the ID “\(inputID)”.")
        }
        let parts = GeometryNodeGraph.animationKeys(of: input)
        guard !parts.isEmpty else { throw PolyCoreError.invalidOperation("“\(input.name)” chooses an item and cannot be keyed.") }
        guard graph.narrowed(input).accepts(value) else {
            throw PolyCoreError.invalidOperation("The value for “\(input.name)” has the wrong type or is outside its range.")
        }
        graph.inputValues[input.id] = value
        var data = propertyAnimation ?? .init()
        for key in parts {
            guard let number = graph.animatedValue(key) else { continue }
            let path = AnimatedPath(id.rawValue, .geometryInput, element: graph.id.rawValue, key: key)
            var curve = data.curves.first { $0.target == path && $0.clipID == clip } ?? PropertyCurve(clipID: clip, target: path, keys: [])
            if let i = curve.keys.firstIndex(where: { $0.tick == tick }) { curve.keys[i].value = .scalar(number) } else {
                curve.keys.append(.init(tick: tick, value: .scalar(number), interpolation: input.kind == .bool ? .step : .linear))
                curve.keys.sort { $0.tick < $1.tick }
            }
            data.curves.removeAll { $0.id == curve.id }
            data.curves.append(curve)
        }
        return .setPropertyAnimation(data)
    }
}
