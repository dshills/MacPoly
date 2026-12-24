import Foundation

/// Settings under one heading. The first part, without a heading, stays in view.
public struct GeometrySettingPanel<Item> {
    public let title: String?
    public var items: [Item]

    public init(title: String?, items: [Item]) { (self.title, self.items) = (title, items) }

    /// Headings in the order in which they first appear, after everything without one.
    public static func sorted(_ items: [Item], by heading: (Item) -> String?) -> [Self] {
        var result: [Self] = []
        for item in items {
            let title = heading(item)
            if let i = result.firstIndex(where: { $0.title == title }) { result[i].items.append(item) } else { result.append(.init(title: title, items: [item])) }
        }
        return result.filter { $0.title == nil } + result.filter { $0.title != nil }
    }
}

public extension GeometryNodeGraph {
    static let headingLimit = 64

    /// The heading a setting is shown under. A setting without its own takes the one inside the group it feeds,
    /// so a heading chosen once in the group shows on every object.
    func heading(of input: GeometryGraphInput) -> String? {
        if let own = input.panel { return own }
        let byID = Dictionary(nodes.filter { $0.kind == .group }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for target in input.targets where target.place == .setting {
            guard let node = byID[target.nodeID], let title = heading(of: target.key, on: node) else { continue }
            // Two groups with the same headings stay apart.
            let several = byID.values.contains { other in other.id != node.id && inputs.contains { $0.targets.contains { $0.nodeID == other.id } } }
            return several ? "\(node.name): \(title)" : title
        }
        return nil
    }

    /// The heading of a group's setting on the node that stands for the group.
    func heading(of key: String, on node: GeometryNode) -> String? {
        guard let group = group(of: node), let input = group.inputs.first(where: { $0.id == key }) else { return nil }
        return group.body(with: groups).heading(of: input)
    }

    func settingPanels() -> [GeometrySettingPanel<GeometryGraphInput>] { GeometrySettingPanel.sorted(inputs) { heading(of: $0) } }

    func settingPanels(of node: GeometryNode) -> [GeometrySettingPanel<GeometryNodeParameter>] {
        GeometrySettingPanel.sorted(parameters(of: node)) { heading(of: $0.key, on: node) }
    }

    /// Text for a heading without spaces around it. Empty text is no heading.
    static func cleanHeading(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
