import PolyCore
import PolyAutomation
import SwiftUI

/// Which headings are closed, for as long as the app runs.
@MainActor @Observable final class GeometryClosedPanels {
    static let shared = GeometryClosedPanels()
    var titles: Set<String> = []
}

/// Settings under headings that open and close.
struct GeometryPanelList<Item: Identifiable, Row: View>: View {
    let panels: [GeometrySettingPanel<Item>]
    /// Tells the headings of one graph or group from those of another.
    let owner: UUID
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        ForEach(panels, id: \.title) { panel in
            if let title = panel.title {
                let key = owner.uuidString + title, isOpen = !GeometryClosedPanels.shared.titles.contains(key)
                Button {
                    if isOpen { GeometryClosedPanels.shared.titles.insert(key) } else { GeometryClosedPanels.shared.titles.remove(key) }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).rotationEffect(.degrees(isOpen ? 90 : 0))
                            .foregroundStyle(.secondary)
                        Text(title).fontWeight(.semibold).lineLimit(1)
                        if !isOpen { Text("\(panel.items.count)").foregroundStyle(.secondary) }
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 3).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(isOpen ? "Close \(title)" : "Open \(title)")
                .accessibilityLabel(title).accessibilityValue(isOpen ? "Open" : "Closed")
                .accessibilityIdentifier("macpoly.settingPanel.\(title)")
                if isOpen { ForEach(panel.items) { row($0) } }
            } else {
                ForEach(panel.items) { row($0) }
            }
        }
    }
}

// MARK: - Command search

extension DocumentEditorState {
    private static let groupCommand = "geometry.group.use.", makeGroupCommand = "geometry.group.make"
    private static let starterCommand = "geometry.group.starter.", eachPartCommand = "geometry.group.forEachPart"

    /// Node groups in command search. A project's own groups come and go, so they are not in the fixed list.
    func geometryGroupCommands(matching query: String) -> [CommandDescriptor] {
        let make = CommandDescriptor(id: Self.makeGroupCommand, title: "Make a Node Group", category: "Geometry Nodes",
                                     tooltip: "Open the node editor. Shift-click the nodes there and choose Make Group.", scope: .global)
        let parts = CommandDescriptor(id: Self.eachPartCommand, title: "Add For Each Part", category: "Geometry Nodes",
                                      tooltip: "Runs nodes once for every copy, face or piece, so each can be different.", scope: .global)
        let starters = GeometryStarter.allCases.map {
            CommandDescriptor(id: Self.starterCommand + $0.rawValue, title: "Start with \($0.title)", category: "Geometry Nodes", tooltip: $0.summary, scope: .global)
        }
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        return (GeometryGroupRows.items(snapshot, matching: "").map {
            CommandDescriptor(id: Self.groupCommand + $0.id.uuidString, title: "Add \($0.name)", category: "Geometry Nodes", tooltip: $0.about, scope: .global)
        } + starters + [parts, make]).filter { command in
            let text = "\(command.title) \(command.category) \(command.tooltip) group".lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }

    /// Nil for every other command.
    func geometryGroupAvailability(_ id: String) -> CommandAvailability? {
        guard id == Self.makeGroupCommand || id == Self.eachPartCommand || id.hasPrefix(Self.groupCommand) || id.hasPrefix(Self.starterCommand) else { return nil }
        if snapshot.isReadOnly { return .disabled(reason: "Save an editable copy first.") }
        if hasActivePreview { return .disabled(reason: "Apply or cancel the active preview first.") }
        if id == Self.starterCommand + GeometryStarter.building.rawValue { return .enabled }
        return objectsForGeometryGroup.isEmpty ? .disabled(reason: "Select an object with geometry first.") : .enabled
    }

    /// True when the command was one of these.
    func runGeometryGroupCommand(_ id: String) -> Bool {
        guard geometryGroupAvailability(id) != nil else { return false }
        if id == Self.makeGroupCommand { openNodeEditor(mode: .geometry) }
        else if id == Self.eachPartCommand { addForEachPart() }
        else if id.hasPrefix(Self.starterCommand) {
            if let starter = GeometryStarter(rawValue: String(id.dropFirst(Self.starterCommand.count))) { applyGeometryStarter(starter) }
        }
        else if let group = GeometryGroupRows.items(snapshot, matching: "").first(where: { Self.groupCommand + $0.id.uuidString == id }) {
            useGeometryGroup(group.id, named: group.name, on: objectsForGeometryGroup)
        }
        return true
    }
}
