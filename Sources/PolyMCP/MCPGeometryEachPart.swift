import Foundation
import PolyCore

/// Groups that run once for each part, for agents.
extension MCPToolRegistry {
    func eachPart(_ step: [String: JSONValue], of node: GeometryNode, in graph: GeometryNodeGraph) throws -> GeometryEachPart? {
        guard let group = graph.group(of: node) else { throw graphProblem("“\(node.name)” is not a group. Only a group can run once for each part.") }
        let known = Set(["do", "node", "part", "name", "placed", "settings"])
        if let extra = step.keys.sorted().first(where: { !known.contains($0) }) { throw graphProblem("“forEach” has no “\(extra)”.") }
        guard let raw = step["part"] else { throw graphProblem("“forEach” needs “part”: \(GeometryEachPart.Part.allCases.map(\.rawValue).joined(separator: ", ")), or null.") }
        if case .null = raw { return nil }
        guard let part = raw.stringValue.flatMap(GeometryEachPart.Part.init(rawValue:)) else {
            throw graphProblem("A part is \(GeometryEachPart.Part.allCases.map(\.rawValue).joined(separator: ", ")), or null.")
        }
        var each = node.each?.part == part ? node.each! : GeometryEachPart(part)
        if let name = step["name"]?.stringValue { each.name = name }
        if let raw = step["placed"] {
            guard let placed = raw.boolValue else { throw graphProblem("“placed” is true or false.") }
            each.placed = placed
        }
        guard let raw = step["settings"] else { return each }
        guard let items = raw.objectValue else { throw graphProblem("“settings” maps settings of the group to sources.") }
        for (key, raw) in items.sorted(by: { $0.key < $1.key }) {
            let matches = group.inputs.filter { $0.id == key || $0.name == key }
            guard let input = matches.first(where: { $0.id == key }) ?? matches.first else {
                throw graphProblem("The group has no setting “\(key)”. Settings: \(group.inputs.map(\.id).joined(separator: ", ")).")
            }
            if case .null = raw { each.settings[input.id] = nil; continue }
            let kinds = GeometryEachPart.Source.choices(for: input.kind, part: part).map(\.rawValue)
            guard let source = raw.objectValue, let kind = source["from"]?.stringValue.flatMap(GeometryEachPart.Source.Kind.init(rawValue:)), kinds.contains(kind.rawValue) else {
                throw graphProblem("“\(input.name)” needs {from}: \(kinds.joined(separator: ", ")).")
            }
            if let extra = source.keys.sorted().first(where: { !["from", "name", "low", "high", "seed"].contains($0) }) { throw graphProblem("A source has no “\(extra)”.") }
            let seed = try source["seed"].map { raw in
                guard let seed = raw.doubleValue.flatMap(Int.init(exactly:)) else { throw graphProblem("“seed” is a whole number.") }
                return seed
            }
            each.settings[input.id] = .init(kind, name: source["name"]?.stringValue, low: source["low"]?.doubleValue, high: source["high"]?.doubleValue, seed: seed)
        }
        return each
    }

    func describeParts(_ each: GeometryEachPart) -> JSONValue {
        var result: [String: JSONValue] = ["part": .string(each.part.rawValue), "placed": .bool(each.placed)]
        if let name = each.name { result["name"] = .string(name) }
        result["settings"] = .object(each.settings.mapValues { source in
            var item: [String: JSONValue] = ["from": .string(source.kind.rawValue)]
            if let name = source.name { item["name"] = .string(name) }
            if let low = source.low { item["low"] = .double(low) }
            if let high = source.high { item["high"] = .double(high) }
            if let seed = source.seed { item["seed"] = .int(Int64(seed)) }
            return .object(item)
        })
        return .object(result)
    }
}
