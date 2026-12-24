import Foundation
import simd

private func groupFailure(_ text: String) -> PolyCoreError { .invalidOperation(text) }

public extension GeometryNodeGroup {
    /// A group from its edited inside.
    init(body: GeometryNodeGraph) {
        self.init(id: .init(rawValue: body.id.rawValue), name: body.name, nodes: body.nodes, links: body.links, inputs: body.inputs)
    }

    internal func renamed(id: NodeGroupID, name: String, groups: [NodeGroupID: NodeGroupID]) -> Self {
        var result = Self(id: id, name: name, nodes: nodes, links: links, inputs: inputs)
        for i in result.nodes.indices { result.nodes[i].group = result.nodes[i].group.map { groups[$0] ?? $0 } }
        return result
    }
}

public extension GeometryNodeGraph {
    /// True for the inside of a group.
    var isGroupBody: Bool { nodes.contains { $0.ports != nil } }

    /// Checks a graph, or the inside of a group while it is edited.
    func validateWhileEditing() throws {
        try validateGroups()
        try validateNodes(inGroup: isGroupBody)
    }

    /// Turn nodes into one group node. The result stays exactly the same. Settings that are shown on the object, and those
    /// in `keeping`, become settings of the group.
    mutating func makeGroup(of ids: Set<NodeID>, name: String, keeping: [GeometryGraphInput.Target] = [], as host: NodeID = .init()) throws {
        let chosen = nodes.filter { ids.contains($0.id) && $0.kind != .groupInput && $0.kind != .groupOutput }
        guard !chosen.isEmpty else { throw groupFailure("Choose the nodes that should become a group. The input and output of the graph stay outside.") }
        let inside = Set(chosen.map(\.id))
        if let between = nodeBetween(inside) {
            throw groupFailure("“\(between.name)” sits between the chosen nodes. Choose it too, or leave out the nodes after it.")
        }
        let byID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        struct End: Hashable { let node: NodeID, socket: String }
        func ports(_ found: [(end: End, name: String, type: NodeSocketType)], _ stem: String) -> [(end: End, port: GeometryGroupPort)] {
            var result: [(End, GeometryGroupPort)] = []
            for (i, item) in found.enumerated() {
                let same = found.filter { $0.name == item.name }.count > 1
                let number = found[...i].filter { $0.name == item.name }.count
                result.append((item.end, .init(id: "\(stem)\(i + 1)", name: same ? "\(item.name) \(number)" : item.name, type: item.type)))
            }
            return result
        }
        // One place to go in for every outside result that is used, and one to come out for every inside result used outside.
        var into: [(end: End, name: String, type: NodeSocketType)] = [], out = into
        for link in links {
            guard let from = byID[link.fromNodeID], let to = byID[link.toNodeID], let port = outputPorts(of: from).first(where: { $0.id == link.fromSocket }) else { continue }
            let end = End(node: from.id, socket: port.id)
            if inside.contains(to.id), !inside.contains(from.id), !into.contains(where: { $0.end == end }) {
                into.append((end, from.kind == .groupInput && from.ports == nil ? "Surface" : from.name, port.type))
            }
            if inside.contains(from.id), !inside.contains(to.id), !out.contains(where: { $0.end == end }) { out.append((end, port.name, port.type)) }
        }
        if out.isEmpty {
            // Nothing is connected yet, so offer what the last nodes make.
            for node in chosen {
                for port in outputPorts(of: node) where !links.contains(where: { $0.fromNodeID == node.id && $0.fromSocket == port.id }) {
                    out.append((End(node: node.id, socket: port.id), port.name, port.type))
                }
            }
        }
        let goingIn = ports(into, "in"), comingOut = ports(out, "out")
        let low = chosen.reduce(chosen[0].canvasPosition) { simd_min($0, $1.canvasPosition) }
        let high = chosen.reduce(chosen[0].canvasPosition) { simd_max($0, $1.canvasPosition) }
        let start = GeometryNode(name: "Goes In", kind: .groupInput, canvasPosition: SIMD2(low.x - 260, (low.y + high.y) / 2), ports: goingIn.map(\.port))
        let end = GeometryNode(name: "Comes Out", kind: .groupOutput, canvasPosition: SIMD2(high.x + 260, (low.y + high.y) / 2), ports: comingOut.map(\.port))

        var body = GeometryNodeGraph(name: name.trimmingCharacters(in: .whitespacesAndNewlines), groups: groups)
        body.nodes = (goingIn.isEmpty ? [] : [start]) + chosen.map { node in
            GeometryNode(id: node.id.inside(host), name: node.name, kind: node.kind, canvasPosition: node.canvasPosition,
                         parameters: node.parameters, fields: node.fields, muted: node.muted, group: node.group, ports: node.ports, each: node.each)
        } + [end]
        for link in links where inside.contains(link.toNodeID) {
            if inside.contains(link.fromNodeID) {
                body.links.append(NodeLink(fromNodeID: link.fromNodeID.inside(host), fromSocket: link.fromSocket,
                                           toNodeID: link.toNodeID.inside(host), toSocket: link.toSocket))
            } else if let port = goingIn.first(where: { $0.end == End(node: link.fromNodeID, socket: link.fromSocket) })?.port {
                body.links.append(NodeLink(fromNodeID: start.id, fromSocket: port.id, toNodeID: link.toNodeID.inside(host), toSocket: link.toSocket))
            }
        }
        body.links += comingOut.map { NodeLink(fromNodeID: $0.end.node.inside(host), fromSocket: $0.end.socket, toNodeID: end.id, toSocket: $0.port.id) }

        var next = self
        var values: [String: NodeValue] = [:]
        func within(_ target: GeometryGraphInput.Target) -> GeometryGraphInput.Target { .init(target.nodeID.inside(host), target.place, key: target.key) }
        for i in next.inputs.indices {
            let mine = next.inputs[i].targets.filter { inside.contains($0.nodeID) }
            guard !mine.isEmpty else { continue }
            var input = next.inputs[i]
            input.targets = mine.map(within)
            body.inputs.append(input)
            next.inputs[i].targets.removeAll(where: mine.contains)
            next.inputs[i].targets.append(.init(host, key: input.id))
        }
        for target in keeping where inside.contains(target.nodeID) && !inputs.contains(where: { $0.targets.contains(target) }) {
            let node = byID[target.nodeID]!
            try body.expose(within(target), name: parameter(target.key, of: node)?.label ?? target.key)
            values[body.inputs.last!.id] = body.inputs.last!.value
        }
        let group = GeometryNodeGroup(id: .init(), name: body.name, nodes: body.nodes, links: body.links, inputs: body.inputs)
        next.formatVersion = max(2, formatVersion)
        next.groups.append(group)
        // The group takes the place of its last node, so nothing that feeds it comes later.
        let place = next.nodes.lastIndex { inside.contains($0.id) }!
        next.nodes[place] = GeometryNode(id: host, name: group.name, kind: .group, canvasPosition: (low + high) / 2, parameters: values, group: group.id)
        next.nodes.removeAll { inside.contains($0.id) }
        next.links.removeAll { inside.contains($0.fromNodeID) && inside.contains($0.toNodeID) }
        var linked = Set<String>()
        next.links = next.links.compactMap { link in
            if inside.contains(link.toNodeID) {
                guard let port = goingIn.first(where: { $0.end == End(node: link.fromNodeID, socket: link.fromSocket) })?.port, linked.insert(port.id).inserted else { return nil }
                return NodeLink(id: link.id, fromNodeID: link.fromNodeID, fromSocket: link.fromSocket, toNodeID: host, toSocket: port.id)
            }
            guard inside.contains(link.fromNodeID) else { return link }
            guard let port = comingOut.first(where: { $0.end == End(node: link.fromNodeID, socket: link.fromSocket) })?.port else { return nil }
            return NodeLink(id: link.id, fromNodeID: host, fromSocket: port.id, toNodeID: link.toNodeID, toSocket: link.toSocket)
        }
        next.pruneGroups()
        try next.validateWhileEditing()
        self = next
    }

    /// A node outside that both needs one of `inside` and feeds one. Grouping around it would make a circle.
    private func nodeBetween(_ inside: Set<NodeID>) -> GeometryNode? {
        func reach(_ start: Set<NodeID>, _ step: (NodeLink) -> (from: NodeID, to: NodeID)) -> Set<NodeID> {
            var next: [NodeID: [NodeID]] = [:]
            for link in links { let (a, b) = step(link); next[a, default: []].append(b) }
            var found = Set<NodeID>(), waiting = Array(start)
            while let id = waiting.popLast() { for other in next[id] ?? [] where found.insert(other).inserted { waiting.append(other) } }
            return found
        }
        let both = reach(inside) { ($0.fromNodeID, $0.toNodeID) }.intersection(reach(inside) { ($0.toNodeID, $0.fromNodeID) }).subtracting(inside)
        return nodes.first { both.contains($0.id) }
    }

    /// Put the nodes of a group back in its place, with the values it had here. Settings in `keeping` are shown on the object.
    /// Returns the identities of the nodes that came out.
    @discardableResult
    mutating func ungroup(_ id: NodeID, keeping: Set<String> = []) throws -> [NodeID] {
        guard let i = nodes.firstIndex(where: { $0.id == id }), let group = group(of: nodes[i]) else { throw groupFailure("Choose a group to take apart.") }
        guard !nodes[i].muted else { throw groupFailure("Turn “\(nodes[i].name)” on before taking it apart.") }
        guard nodes[i].each == nil else { throw groupFailure("“\(nodes[i].name)” runs once for each part. Set Run Once For to Everything Together before taking it apart.") }
        var next = self
        let body = group.body(with: groups)
        func outside(_ input: GeometryGraphInput) -> [GeometryGraphInput.Target] { input.targets.map { .init($0.nodeID.inside(id), $0.place, key: $0.key) } }
        for input in group.inputs {
            let target = GeometryGraphInput.Target(id, key: input.id)
            if let j = next.inputs.firstIndex(where: { $0.targets.contains(target) }) {
                next.inputs[j].panel = next.inputs[j].panel ?? heading(of: next.inputs[j])
                next.inputs[j].targets.removeAll { $0 == target }
                next.inputs[j].targets += outside(input)
            } else if keeping.contains(input.id) {
                var shown = body.narrowed(input)
                shown.targets = outside(input)
                shown.value = setting(input.id, of: nodes[i])
                var free = input.id, n = 2
                while next.inputs.contains(where: { $0.id == free }) { free = "\(input.id)-\(n)"; n += 1 }
                next.inputs.append(.init(id: free, name: shown.name, kind: shown.kind, value: shown.value, minimum: shown.minimum,
                                         maximum: shown.maximum, targets: shown.targets, panel: heading(of: input.id, on: nodes[i])))
            }
        }
        let before = Set(nodes.map(\.id))
        next.unfold(at: i, named: false)
        next.pruneGroups()
        next.pruneInputs()
        try next.validateWhileEditing()
        self = next
        return next.nodes.map(\.id).filter { !before.contains($0) }
    }

    /// Exchange groups for newer versions and keep every value and link that still fits.
    func replacing(_ newer: [GeometryNodeGroup]) -> GeometryNodeGraph {
        var result = self
        for group in newer {
            if let i = result.groups.firstIndex(where: { $0.id == group.id }) { result.groups[i] = group } else { result.groups.append(group) }
        }
        result.pruneGroups()
        // From the inside out, because an input that goes in one group can feed nothing in the next.
        var order: [NodeGroupID] = []
        for group in result.groups { for inner in result.groupsNeeded(by: group.id) where !order.contains(inner.id) { order.append(inner.id) } }
        for id in order {
            guard let i = result.groups.firstIndex(where: { $0.id == id }) else { continue }
            var body = result.groups[i].body(with: result.groups)
            body.settle()
            result.groups[i] = .init(body: body)
        }
        result.settle()
        return result
    }

    /// Drop values and links of group nodes that their group no longer takes.
    private mutating func settle() {
        for i in nodes.indices where nodes[i].kind == .group {
            guard let group = group(of: nodes[i]) else { continue }
            let body = group.body(with: groups)
            if var each = nodes[i].each {
                each.settings = each.settings.filter { key, source in group.inputs.first { $0.id == key }.map { source.fits($0.kind) } == true }
                nodes[i].each = each
            }
            nodes[i].parameters = nodes[i].parameters.filter { key, value in
                group.inputs.first { $0.id == key }.map { body.narrowed($0).accepts(value) } == true
            }
        }
        let byID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        let now = self
        links.removeAll { link in
            guard let from = byID[link.fromNodeID], let to = byID[link.toNodeID], from.kind == .group || to.kind == .group else { return false }
            guard let type = now.outputSockets(of: from)[link.fromSocket] else { return true }
            return now.inputSockets(of: to)[link.toSocket] != type
        }
        pruneInputs()
        for input in inputs where input.targets.contains(where: { byID[$0.nodeID]?.kind == .group }) {
            guard let i = inputs.firstIndex(where: { $0.id == input.id }) else { continue }
            inputs[i].value = clamped(input.value, for: input)
            if let value = inputValues[input.id], !narrowed(input).accepts(value) { inputValues[input.id] = nil }
        }
    }

    /// A new node that uses a group, which comes along with everything it needs.
    mutating func addGroup(_ id: NodeGroupID, from source: [GeometryNodeGroup], at position: SIMD2<Double>, node: NodeID = .init()) throws {
        let library = GeometryNodeGraph(groups: source), needed = library.groupsNeeded(by: id)
        guard let group = needed.last else { throw groupFailure("This group is no longer in the project.") }
        if isGroupBody, needed.contains(where: { $0.id.rawValue == self.id.rawValue }) {
            throw groupFailure("“\(group.name)” cannot go inside itself.")
        }
        var next = self
        next.formatVersion = max(2, formatVersion)
        for group in needed where !next.groups.contains(where: { $0.id == group.id }) { next.groups.append(group) }
        next.nodes.append(GeometryNode(id: node, name: group.name, kind: .group, canvasPosition: position, group: id))
        try next.validateWhileEditing()
        self = next
    }
}

// MARK: - Groups of the whole document

public extension DocumentSnapshot {
    private func graph(_ id: ObjectID) -> GeometryNodeGraph? { objects[id]?.kind.meshData?.geometryGraph }

    /// Every group that an object or the library has, by name. The library comes first when there are several versions.
    var geometryGroups: [GeometryNodeGroup] {
        var found: [NodeGroupID: GeometryNodeGroup] = [:]
        for group in nodeGroups { found[group.id] = group }
        for id in objectOrder { for group in graph(id)?.groups ?? [] where found[group.id] == nil { found[group.id] = group } }
        return found.values.sorted { ($0.name.lowercased(), $0.id.uuidString) < ($1.name.lowercased(), $1.id.uuidString) }
    }

    func objects(usingGeometryGroup id: NodeGroupID) -> [ObjectID] {
        objectOrder.filter { graph($0)?.groups.contains { $0.id == id } == true }
    }

    /// `graphs`, and those of other objects that change with them because they use a group that was edited.
    /// Only objects with the same version follow. A version that came from another project stays as it is.
    func followingGroupEdits(_ graphs: [(id: ObjectID, graph: GeometryNodeGraph?)]) -> [(id: ObjectID, graph: GeometryNodeGraph?)] {
        var result = graphs
        for (id, new) in graphs {
            guard let new, let old = graph(id), !old.groups.isEmpty else { continue }
            let edited = new.groups.compactMap { group in old.group(group.id).flatMap { $0 == group ? nil : (old: $0, new: group) } }
            guard !edited.isEmpty else { continue }
            for other in objectOrder where !graphs.contains(where: { $0.id == other }) {
                let row = result.firstIndex { $0.id == other }
                guard let current = row.map({ result[$0].graph }) ?? graph(other) else { continue }
                let mine = edited.filter { current.group($0.new.id) == $0.old }.map(\.new)
                guard !mine.isEmpty else { continue }
                let needed = mine.flatMap { new.groupsNeeded(by: $0.id) }.filter { group in current.group(group.id) == nil }
                let next = current.replacing(mine + needed)
                if let row { result[row].graph = next } else { result.append((other, next)) }
            }
        }
        return result
    }

    /// A graph that is new to an object may bring a group that this document has in another version. It gets one of its own.
    func separatingGroups(of graph: GeometryNodeGraph, for id: ObjectID) -> GeometryNodeGraph {
        guard !graph.groups.isEmpty else { return graph }
        let mine = self.graph(id)
        return separatingGroups(of: [graph], from: objectOrder.filter { $0 != id }) { mine?.group($0) != nil }[0]
    }

    /// Objects that arrived together share the groups they get.
    internal mutating func separateGroupsOfNewObjects(since before: DocumentSnapshot) {
        guard objects.count > before.objects.count, libraryLinks == before.libraryLinks else { return }
        let new = objectOrder.filter { before.objects[$0] == nil && graph($0)?.groups.isEmpty == false }
        guard !new.isEmpty else { return }
        for (id, graph) in zip(new, separatingGroups(of: new.map { self.graph($0)! }, from: before.objectOrder.filter { objects[$0] != nil })) {
            guard var object = objects[id], var data = object.kind.meshData, data.geometryGraph != graph else { continue }
            data.geometryGraph = graph
            object.kind = .mesh(data)
            objects[id] = object
        }
    }

    internal func separatingGroups(of graphs: [GeometryNodeGraph], from others: [ObjectID], except: (NodeGroupID) -> Bool = { _ in false }) -> [GeometryNodeGraph] {
        var known = Dictionary(uniqueKeysWithValues: nodeGroups.map { ($0.id, $0) })
        for other in others { for group in graph(other)?.groups ?? [] where known[group.id] == nil { known[group.id] = group } }
        guard !known.isEmpty else { return graphs }
        let incoming = graphs.flatMap(\.groups)
        var fresh: [NodeGroupID: NodeGroupID] = [:]
        for group in incoming where fresh[group.id] == nil && !except(group.id) && known[group.id].map({ $0 != group }) == true { fresh[group.id] = .init() }
        guard !fresh.isEmpty else { return graphs }
        // What holds one of them now differs from the document as well.
        while let group = incoming.first(where: { fresh[$0.id] == nil && known[$0.id] != nil && $0.nodes.contains { $0.group.map { fresh[$0] != nil } == true } }) {
            fresh[group.id] = .init()
        }
        var taken = Set(known.values.map(\.name)), names: [NodeGroupID: String] = [:]
        for group in incoming where fresh[group.id] != nil && names[group.id] == nil {
            var name = group.name, n = 2
            while !taken.insert(name).inserted { name = "\(group.name) \(n)"; n += 1 }
            names[group.id] = name
        }
        return graphs.map { graph in
            var result = graph
            result.groups = graph.groups.map { $0.renamed(id: fresh[$0.id] ?? $0.id, name: names[$0.id] ?? $0.name, groups: fresh) }
            for i in result.nodes.indices { result.nodes[i].group = result.nodes[i].group.map { fresh[$0] ?? $0 } }
            return result
        }
    }

    /// Make a group from nodes of an object's graph, as one undo step. Keys and drivers move to the group's settings.
    func makingGeometryGroup(of nodes: Set<NodeID>, named name: String, on id: ObjectID, as host: NodeID = .init()) throws -> DocumentCommand {
        guard var graph = graph(id) else { throw groupFailure("This object has no geometry nodes.") }
        let moving = animatedSettings(of: id).filter { path in path.element.map { nodes.contains(.init(rawValue: $0)) } == true }
        let targets = moving.compactMap { path in path.element.flatMap { node in path.key.map { GeometryGraphInput.Target(.init(rawValue: node), key: $0) } } }
        try graph.makeGroup(of: nodes, name: name, keeping: targets, as: host)
        let group = graph.nodes.first { $0.id == host }.flatMap(graph.group(of:))
        return setting(graph, on: id, moving: moving, label: "Make Group") { path in
            let target = GeometryGraphInput.Target(NodeID(rawValue: path.element!).inside(host), key: path.key!)
            return group?.inputs.first { $0.targets.contains(target) }.map { AnimatedPath(path.owner, .geometryInput, element: host.rawValue, key: $0.id) }
        }
    }

    /// Take a group on an object apart, as one undo step. Keys and drivers move to settings shown on the object.
    func ungroupingGeometry(_ node: NodeID, on id: ObjectID) throws -> DocumentCommand {
        guard var graph = graph(id) else { throw groupFailure("This object has no geometry nodes.") }
        let group = graph.nodes.first { $0.id == node }.flatMap(graph.group(of:))
        let moving = animatedSettings(of: id).filter { $0.element == node.rawValue }
        try graph.ungroup(node, keeping: Set(moving.compactMap(\.key)))
        return setting(graph, on: id, moving: moving, label: "Ungroup") { path in
            guard let first = group?.inputs.first(where: { $0.id == path.key })?.targets.first else { return nil }
            let target = GeometryGraphInput.Target(first.nodeID.inside(node), first.place, key: first.key)
            return graph.inputs.first { $0.targets.contains(target) }.map { AnimatedPath(path.owner, .geometryInput, element: graph.id.rawValue, key: $0.id) }
        }
    }

    /// Change a group wherever it is used, as one undo step. `edit` gets its inside as a graph.
    func editingGeometryGroup(_ id: NodeGroupID, label: String, removingKeys: Bool = false, edit: (inout GeometryNodeGraph) throws -> Void) throws -> DocumentCommand {
        guard let group = geometryGroups.first(where: { $0.id == id }) else { throw groupFailure("This group is no longer in the project.") }
        guard let object = objects(sharing: group).first, let graph = graph(object) else {
            return try editingLibraryGroup(group, label: label, edit: edit)
        }
        var body = group.body(with: graph.groups)
        try edit(&body)
        try body.validateWhileEditing()
        return settingGeometryGraphs([(object, graph.replacing(body.groups.filter { $0.id != id } + [.init(body: body)]))], label: label, removingKeys: removingKeys)
    }

    /// Settings of nodes on an object that keys or drivers use.
    private func animatedSettings(of id: ObjectID) -> [AnimatedPath] {
        guard let animation = propertyAnimation, let graph = graph(id) else { return [] }
        let paths = animation.curves.map(\.target) + animation.drivers.flatMap { [$0.target] + $0.variables.values }
        var seen = Set<AnimatedPath>()
        return paths.filter { $0.channel == .geometryInput && $0.owner == id.rawValue && $0.key != nil && $0.element != graph.id.rawValue && seen.insert($0).inserted }
            .sorted { $0.description < $1.description }
    }

    private func setting(_ graph: GeometryNodeGraph, on id: ObjectID, moving paths: [AnimatedPath], label: String,
                         to place: (AnimatedPath) -> AnimatedPath?) -> DocumentCommand {
        let edit = DocumentCommand.setGeometryGraph(objectID: id, graph: graph)
        guard let animation = propertyAnimation, !paths.isEmpty else { return .batch(commands: [edit], label: label) }
        var places: [AnimatedPath: AnimatedPath] = [:]
        for path in paths { places[path] = place(path) }
        // Keys cannot point at a setting before it is there, so they step aside while the graph changes.
        var without = animation, with = animation
        without.curves.removeAll { places[$0.target] != nil }
        without.drivers.removeAll { places[$0.target] != nil || $0.variables.values.contains { places[$0] != nil } }
        with.curves = animation.curves.map { curve in
            guard let target = places[curve.target] else { return curve }
            return PropertyCurve(id: curve.id, clipID: curve.clipID, target: target, keys: curve.keys, extrapolation: curve.extrapolation, channel: curve.channel)
        }
        with.drivers = animation.drivers.map {
            PropertyDriver(target: places[$0.target] ?? $0.target, expression: $0.expression, variables: $0.variables.mapValues { places[$0] ?? $0 })
        }
        return .batch(commands: [.setPropertyAnimation(without), edit, .setPropertyAnimation(with)], label: label)
    }
}

extension DocumentSnapshot {
    /// Give other objects the new version of a group they use.
    mutating func apply(groupEdits: [(id: ObjectID, graph: GeometryNodeGraph?)]) throws {
        for (id, graph) in groupEdits {
            guard var object = objects[id], var data = object.kind.meshData else { continue }
            guard !effectiveLocked(objectID: id) else { throw groupFailure("“\(object.name)” uses this group too and is locked. Unlock it first.") }
            do { try graph?.validateForEvaluation() } catch let error as PolyCoreError {
                throw groupFailure("“\(object.name)” uses this group too and cannot follow the change. \(error.errorDescription ?? "\(error)")")
            }
            data.geometryGraph = graph
            object.kind = .mesh(data)
            objects[id] = object
        }
        for (id, _) in groupEdits {
            if let loop = geometryLoop(from: id) {
                throw groupFailure("“\(objects[id]?.name ?? "?")” uses this group too, and its geometry nodes would go in a circle: \(loop.joined(separator: " → ")).")
            }
        }
    }
}

public enum GeometryGroupSide: String, Sendable, Hashable { case `in`, out }

/// Changing what goes into and comes out of the group whose inside this is.
public extension GeometryNodeGraph {
    private func end(_ side: GeometryGroupSide) -> Int? { nodes.firstIndex { $0.kind == (side == .in ? .groupInput : .groupOutput) && $0.ports != nil } }

    func ports(_ side: GeometryGroupSide) -> [GeometryGroupPort] { end(side).flatMap { nodes[$0].ports } ?? [] }

    @discardableResult
    mutating func addPort(_ side: GeometryGroupSide, name: String, type: NodeSocketType) -> String {
        if end(side) == nil {
            let left = nodes.map(\.canvasPosition.x).min() ?? 0, right = nodes.map(\.canvasPosition.x).max() ?? 0, y = nodes.first?.canvasPosition.y ?? 0
            nodes.append(GeometryNode(name: side == .in ? "Goes In" : "Comes Out", kind: side == .in ? .groupInput : .groupOutput,
                                      canvasPosition: SIMD2(side == .in ? left - 260 : right + 260, y), ports: []))
        }
        let i = end(side)!, stem = side.rawValue
        var n = nodes[i].ports!.count + 1
        while nodes[i].ports!.contains(where: { $0.id == "\(stem)\(n)" }) { n += 1 }
        nodes[i].ports!.append(.init(id: "\(stem)\(n)", name: name, type: type))
        return "\(stem)\(n)"
    }

    mutating func renamePort(_ side: GeometryGroupSide, _ id: String, to name: String) {
        guard let i = end(side), let j = nodes[i].ports!.firstIndex(where: { $0.id == id }) else { return }
        nodes[i].ports![j].name = name
    }

    mutating func removePort(_ side: GeometryGroupSide, _ id: String) {
        guard let i = end(side) else { return }
        let node = nodes[i].id
        nodes[i].ports!.removeAll { $0.id == id }
        links.removeAll { side == .in ? $0.fromNodeID == node && $0.fromSocket == id : $0.toNodeID == node && $0.toSocket == id }
        if side == .in, nodes[i].ports!.isEmpty { nodes.remove(at: i) }
    }
}
