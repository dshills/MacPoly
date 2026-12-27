import Foundation
import PolyCore

// MARK: - Keymap & Command Registry (UI-02)

public enum CommandScope: String, CaseIterable, Codable, Sendable, Hashable {
    case global
    case viewport
    case objectMode
    case editMode
    case sculptMode
    case uvEditor
    case timeline
    case outliner
}

public struct KeyModifiers: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let command = KeyModifiers(rawValue: 1 << 0)
    public static let shift = KeyModifiers(rawValue: 1 << 1)
    public static let option = KeyModifiers(rawValue: 1 << 2)
    public static let control = KeyModifiers(rawValue: 1 << 3)
}

public struct KeyShortcut: Sendable, Hashable, Codable, CustomStringConvertible {
    public let key: String
    public let modifiers: KeyModifiers

    public init(key: String, modifiers: KeyModifiers = []) {
        self.key = key.lowercased()
        self.modifiers = modifiers
    }

    public var displayString: String {
        var parts: [String] = []
        if modifiers.contains(.control) { parts.append("⌃") }
        if modifiers.contains(.option) { parts.append("⌥") }
        if modifiers.contains(.shift) { parts.append("⇧") }
        if modifiers.contains(.command) { parts.append("⌘") }
        let keyLabel: String
        switch key {
        case " ": keyLabel = "Space"
        case "tab": keyLabel = "Tab"
        case "return": keyLabel = "↩"
        case "escape": keyLabel = "⎋"
        case "delete", "backspace": keyLabel = "⌫"
        default: keyLabel = key.uppercased()
        }
        parts.append(keyLabel)
        return parts.joined()
    }

    public var description: String { displayString }
}

public struct CommandDescriptor: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let title: String
    public let category: String
    public let tooltip: String
    public let scope: CommandScope
    public let defaultShortcut: KeyShortcut?
    public let menuPath: String?
    /// Other words that find the command, such as an earlier name.
    public let searchWords: String?

    public init(
        id: String,
        title: String,
        category: String,
        tooltip: String,
        scope: CommandScope,
        defaultShortcut: KeyShortcut? = nil,
        menuPath: String? = nil,
        searchWords: String? = nil
    ) {
        self.id = id
        self.title = title
        self.category = category
        self.tooltip = tooltip
        self.scope = scope
        self.defaultShortcut = defaultShortcut
        self.menuPath = menuPath
        self.searchWords = searchWords
    }
}

public struct CommandContext: Sendable, Hashable {
    public var workspace: WorkspaceKind
    public var mode: InteractionMode
    public var domain: ComponentDomain
    public var selection: SelectionState
    public var hasActivePreview: Bool
    public var isReadOnly: Bool
    public var canUndo: Bool
    public var canRedo: Bool
    public var hasMetalDevice: Bool
    public var isTextFieldFocused: Bool
    public var curve: CurveSituation
    /// The picked key set names its values itself, so Insert Keyframe needs no selection.
    public var keysWithoutSelection = false

    public init(
        workspace: WorkspaceKind = .model,
        mode: InteractionMode = .object,
        domain: ComponentDomain = .face,
        selection: SelectionState = SelectionState(),
        hasActivePreview: Bool = false,
        isReadOnly: Bool = false,
        canUndo: Bool = false,
        canRedo: Bool = false,
        hasMetalDevice: Bool = true,
        isTextFieldFocused: Bool = false,
        curve: CurveSituation = CurveSituation()
    ) {
        self.workspace = workspace
        self.mode = mode
        self.domain = domain
        self.selection = selection
        self.hasActivePreview = hasActivePreview
        self.isReadOnly = isReadOnly
        self.canUndo = canUndo
        self.canRedo = canRedo
        self.hasMetalDevice = hasMetalDevice
        self.isTextFieldFocused = isTextFieldFocused
        self.curve = curve
    }
}

public enum CommandAvailability: Sendable, Equatable {
    case enabled
    case disabled(reason: String)

    public var isEnabled: Bool {
        if case .enabled = self { return true }
        return false
    }

    public var disabledReason: String? {
        if case .disabled(let reason) = self { return reason }
        return nil
    }
}

/// User-customizable, resettable keymap enforcing unique shortcuts per scope (`UI-02`).
public struct Keymap: Sendable, Codable, Equatable {
    public struct BindingKey: Sendable, Hashable, Codable {
        public let scope: CommandScope
        public let shortcut: KeyShortcut

        public init(scope: CommandScope, shortcut: KeyShortcut) {
            self.scope = scope
            self.shortcut = shortcut
        }
    }

    /// Maps commandID -> bound shortcut (nil means explicitly unbound).
    public private(set) var bindings: [String: KeyShortcut]
    /// Tracks each command's scope for duplicate rejection.
    public private(set) var commandScopes: [String: CommandScope]

    public init(bindings: [String: KeyShortcut] = [:], commandScopes: [String: CommandScope] = [:]) {
        self.bindings = bindings
        self.commandScopes = commandScopes
    }

    public static func makeDefault(from registry: CommandRegistry) -> Keymap {
        var map = Keymap()
        for cmd in registry.allCommands {
            map.commandScopes[cmd.id] = cmd.scope
            if let sc = cmd.defaultShortcut {
                map.bindings[cmd.id] = sc
            }
        }
        return map
    }

    /// Binds `shortcut` to `commandID` in `scope`, rejecting duplicate bindings in the same scope (`UI-02`).
    public mutating func bind(commandID: String, shortcut: KeyShortcut?, in scope: CommandScope) throws {
        if let shortcut {
            for (otherID, otherShortcut) in bindings where otherID != commandID {
                let otherScope = commandScopes[otherID] ?? .global
                if otherScope == scope && otherShortcut == shortcut {
                    throw PolyCoreError.duplicateShortcut(
                        shortcut: shortcut.displayString,
                        scope: scope.rawValue,
                        existingCommandID: otherID
                    )
                }
            }
            commandScopes[commandID] = scope
            bindings[commandID] = shortcut
        } else {
            commandScopes[commandID] = scope
            bindings.removeValue(forKey: commandID)
        }
    }

    public func shortcut(for commandID: String) -> KeyShortcut? {
        bindings[commandID]
    }

    /// Gives commands that are newer than a saved keymap their usual keys, unless the user took those for something else.
    public mutating func addNewCommands(from registry: CommandRegistry) {
        for command in registry.allCommands where commandScopes[command.id] == nil && bindings[command.id] == nil {
            commandScopes[command.id] = command.scope
            guard let key = command.defaultShortcut,
                  !bindings.contains(where: { $0.value == key && commandScopes[$0.key] == command.scope }) else { continue }
            bindings[command.id] = key
        }
    }

    public enum ChangedKey: Equatable, Sendable {
        case runs(String)
        /// Its usual command moved to another key.
        case isFree
    }

    /// What the user made of a key on the canvas, or nil when it does what it always does.
    public func changedKey(_ key: KeyShortcut, in scopes: Set<CommandScope> = [.viewport], from registry: CommandRegistry) -> ChangedKey? {
        let commands = registry.allCommands.filter { scopes.contains($0.scope) }
        if let command = commands.first(where: { bindings[$0.id] == key && $0.defaultShortcut != key }) { return .runs(command.id) }
        let usual = commands.filter { $0.defaultShortcut == key }
        return !usual.isEmpty && usual.allSatisfy { bindings[$0.id] != key && commandScopes[$0.id] != nil } ? .isFree : nil
    }

    /// Offer ⌘K alongside the original shortcut only on the default binding.
    /// A saved rebinding, removal, or use of ⌘K in any editor takes precedence.
    public var commandPaletteShortcuts: [KeyShortcut] {
        guard let bound = shortcut(for: "app.commandPalette") else { return [] }
        let quickFind = KeyShortcut(key: "k", modifiers: .command)
        if bound == KeyShortcut(key: "p", modifiers: [.command, .shift]),
           !bindings.values.contains(quickFind) {
            return [quickFind, bound]
        }
        return [bound]
    }

    public func commandID(for shortcut: KeyShortcut, activeScopes: [CommandScope]) -> String? {
        for scope in activeScopes {
            if let match = bindings.first(where: { (id, sc) in
                sc == shortcut && (commandScopes[id] ?? .global) == scope
            }) {
                return match.key
            }
        }
        if activeScopes.contains(.global), commandPaletteShortcuts.contains(shortcut) {
            return "app.commandPalette"
        }
        return nil
    }

    public mutating func resetToDefaults(using registry: CommandRegistry) {
        self = Keymap.makeDefault(from: registry)
    }
}

/// Central searchable command palette and menu availability registry (`UI-02`).
public final class CommandRegistry: @unchecked Sendable {
    public typealias AvailabilityEvaluator = @Sendable (CommandContext) -> CommandAvailability

    private var orderedIDs: [String] = []
    private var descriptors: [String: CommandDescriptor] = [:]
    private var evaluators: [String: AvailabilityEvaluator] = [:]

    public init() {}

    public func register(_ descriptor: CommandDescriptor, availability: AvailabilityEvaluator? = nil) {
        if descriptors[descriptor.id] == nil {
            orderedIDs.append(descriptor.id)
        }
        descriptors[descriptor.id] = descriptor
        if let availability {
            evaluators[descriptor.id] = availability
        }
    }

    public var allCommands: [CommandDescriptor] {
        orderedIDs.compactMap { descriptors[$0] }
    }

    public func descriptor(for id: String) -> CommandDescriptor? {
        descriptors[id]
    }

    public func search(query: String) -> [CommandDescriptor] {
        search(query: query, keymap: nil)
    }

    /// Settings can find the palette itself. Running it from inside the sheet would reopen it.
    public func paletteResults(query: String, keymap: Keymap) -> [CommandDescriptor] {
        search(query: query, keymap: keymap).filter { $0.id != "app.commandPalette" }
    }

    private func search(query: String, keymap: Keymap?) -> [CommandDescriptor] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return allCommands }
        let terms = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        return allCommands.filter { cmd in
            let shortcut = if let keymap { keymap.shortcut(for: cmd.id) } else { cmd.defaultShortcut }
            let haystack = "\(cmd.title) \(cmd.category) \(cmd.id) \(cmd.tooltip) \(cmd.searchWords ?? "") \(shortcut?.displayString ?? "")".lowercased()
            return terms.allSatisfy { haystack.contains($0) }
        }
    }

    public func evaluateAvailability(commandID: String, context: CommandContext) -> CommandAvailability {
        guard let desc = descriptors[commandID] else {
            return .disabled(reason: "Unknown command '\(commandID)'.")
        }
        // Focused text fields take priority over bare viewport shortcuts (`UI-02`)
        if context.isTextFieldFocused && desc.scope != .global {
            return .disabled(reason: "Text field is focused.")
        }
        if let reason = Self.curveObstacle(desc, context) { return .disabled(reason: reason) }
        if let evaluator = evaluators[commandID] {
            return evaluator(context)
        }
        return .enabled
    }

    /// Creates the standard MacPoly 1.0 command registry matching `UI-02`.
    public static func makeStandard() -> CommandRegistry {
        let reg = CommandRegistry()

        let requireEditable: AvailabilityEvaluator = { ctx in
            if ctx.isReadOnly { return .disabled(reason: "Document is read-only. Save a copy to edit.") }
            if !ctx.hasMetalDevice { return .disabled(reason: "Geometry editing is disabled until a Metal device is available.") }
            if ctx.hasActivePreview { return .disabled(reason: "Apply or cancel the active preview first.") }
            return .enabled
        }

        // Global commands
        reg.register(CommandDescriptor(
            id: "app.commandPalette",
            title: "Command Palette",
            category: "View",
            tooltip: "Search and run any MacPoly command.",
            scope: .global,
            defaultShortcut: KeyShortcut(key: "p", modifiers: [.command, .shift]),
            menuPath: "Edit > Command Palette"
        ))

        for action in PrecisionAction.allCases {
            let key: KeyShortcut? = action == .toggleSnapping ? KeyShortcut(key: "tab", modifiers: [.shift]) : nil
            reg.register(CommandDescriptor(id: action.rawValue, title: action.title, category: "Edit", tooltip: action.tooltip,
                                           scope: .viewport, defaultShortcut: key, menuPath: "Edit > Snapping and Directions > \(action.title)")) { ctx in
                if action != .toggleSnapping, ctx.hasActivePreview { return .disabled(reason: "Apply or cancel the active preview first.") }
                if action == .selectionToAnchor, ctx.isReadOnly { return .disabled(reason: "This project is read-only.") }
                if [.keepDirections, .anchorToSelection, .selectionToAnchor].contains(action),
                   ctx.mode == .edit ? ctx.selection.totalComponentCount == 0 : ctx.selection.selectedObjectIDs.isEmpty {
                    return .disabled(reason: "Select something first.")
                }
                return .enabled
            }
        }

        let visibilityKeys: [VisibilityAction: KeyShortcut] = [
            .hide: KeyShortcut(key: "h"), .hideOthers: KeyShortcut(key: "h", modifiers: [.shift]),
            .reveal: KeyShortcut(key: "h", modifiers: [.option]), .isolate: KeyShortcut(key: "/")
        ]
        for action in VisibilityAction.allCases {
            reg.register(CommandDescriptor(id: action.rawValue, title: action.title, category: "View", tooltip: action.tooltip,
                                           scope: .viewport, defaultShortcut: visibilityKeys[action], menuPath: "View > \(action.title)")) { ctx in
                if ctx.isReadOnly { return .disabled(reason: "This project is read-only.") }
                if ctx.hasActivePreview { return .disabled(reason: "Apply or cancel the active preview first.") }
                if action != .isolate, ctx.mode == .sculpt { return .disabled(reason: "Hide and show face sets in the Sculpt panel.") }
                if action == .hide || action == .hideOthers {
                    if ctx.mode == .edit ? ctx.selection.totalComponentCount == 0 : ctx.selection.selectedObjectIDs.isEmpty {
                        return .disabled(reason: ctx.mode == .edit ? "Select vertices, edges or faces first." : "Select objects first.")
                    }
                }
                return .enabled
            }
        }

        for (id, title, shortcut, path, tip) in [
            ("edit.copyObjects", "Copy Objects", KeyShortcut(key: "c", modifiers: [.command]), "Copy", "Copy the selected objects with their children, materials, modifiers and rigs."),
            ("edit.cutObjects", "Cut Objects", KeyShortcut(key: "x", modifiers: [.command]), "Cut", "Copy the selected objects and remove them from the project."),
            ("edit.pasteObjects", "Paste Objects", KeyShortcut(key: "v", modifiers: [.command]), "Paste", "Add the copied objects to this project."),
            ("edit.pasteObjectsInPlace", "Paste Objects in Place", KeyShortcut(key: "v", modifiers: [.command, .shift]), "Paste in Place", "Add the copied objects exactly where they were.")
        ] {
            reg.register(CommandDescriptor(id: id, title: title, category: "Edit", tooltip: tip, scope: .global,
                                           defaultShortcut: shortcut, menuPath: "Edit > " + path)) { ctx in
                if ctx.hasActivePreview { return .disabled(reason: "Apply or cancel the active preview first.") }
                if id != "edit.copyObjects", ctx.isReadOnly { return .disabled(reason: "This project is read-only.") }
                if id.hasPrefix("edit.paste") { return .enabled }
                if ctx.mode != .object { return .disabled(reason: "Go back to Object mode to copy whole objects.") }
                return ctx.selection.selectedObjectIDs.isEmpty ? .disabled(reason: "Select objects first.") : .enabled
            }
        }

        for (id, title, shortcut, tip) in [
            ("edit.repeatLast", "Repeat Last", KeyShortcut(key: "."), "Do the last mesh tool, Add or Duplicate again."),
            ("edit.adjustLast", "Adjust Last Action", KeyShortcut(key: ","), "Show or hide the values of what you just did."),
            ("edit.history", "History", KeyShortcut(key: "z", modifiers: [.command, .option]), "Go back to any earlier step.")
        ] {
            reg.register(CommandDescriptor(id: id, title: title, category: "Edit", tooltip: tip, scope: id == "edit.history" ? .global : .viewport,
                                           defaultShortcut: shortcut, menuPath: "Edit > " + title)) { ctx in
                if ctx.hasActivePreview { return .disabled(reason: "Apply or cancel the active preview first.") }
                return id != "edit.history" && ctx.isReadOnly ? .disabled(reason: "This project is read-only.") : .enabled
            }
        }

        for (id, title, key, tip) in [
            ("select.tool.box", "Box Select", "v", "Drag a box around what you want to select."),
            ("select.tool.lasso", "Lasso Select", "l", "Draw around what you want to select."),
            ("select.tool.brush", "Brush Select", "b", "Paint over what you want to select.")
        ] {
            reg.register(CommandDescriptor(id: id, title: title, category: "Selection", tooltip: tip + " Shift adds and Command takes away.",
                                           scope: .viewport, defaultShortcut: KeyShortcut(key: key), menuPath: "Edit > " + title)) { ctx in
                if ctx.hasActivePreview { return .disabled(reason: "Apply or cancel the active preview first.") }
                return ctx.mode == .sculpt ? .disabled(reason: "Leave Sculpt mode to select.") : .enabled
            }
        }

        for (id, title, tip) in [
            ("view.splitRight", "Split Area Right", "Open an editor beside the viewport."),
            ("view.splitBelow", "Split Area Below", "Open an editor below the workspace."),
            ("view.joinArea", "Join Area", "Close the auxiliary editor and focus the viewport.")
        ] {
            reg.register(CommandDescriptor(id: id, title: title, category: "View", tooltip: tip,
                                           scope: .global, defaultShortcut: nil, menuPath: "View > " + title))
        }

        reg.register(CommandDescriptor(
            id: "view.infoReports",
            title: "Info & Reports",
            category: "View",
            tooltip: "Search this session’s operator log and diagnostics. Review eligible edits for replay.",
            scope: .global,
            defaultShortcut: nil,
            menuPath: "View > Info & Reports"
        ))

        reg.register(CommandDescriptor(
            id: "edit.undo",
            title: "Undo",
            category: "Edit",
            tooltip: "Undo the last named edit in the active document.",
            scope: .global,
            defaultShortcut: KeyShortcut(key: "z", modifiers: [.command]),
            menuPath: "Edit > Undo"
        )) { ctx in
            if ctx.hasActivePreview { return .disabled(reason: "Apply or cancel the active preview before undoing.") }
            return ctx.canUndo ? .enabled : .disabled(reason: "Nothing to undo.")
        }

        reg.register(CommandDescriptor(
            id: "edit.redo",
            title: "Redo",
            category: "Edit",
            tooltip: "Redo the previously undone edit.",
            scope: .global,
            defaultShortcut: KeyShortcut(key: "z", modifiers: [.command, .shift]),
            menuPath: "Edit > Redo"
        )) { ctx in
            if ctx.hasActivePreview { return .disabled(reason: "Apply or cancel the active preview before redoing.") }
            return ctx.canRedo ? .enabled : .disabled(reason: "Nothing to redo.")
        }

        reg.register(CommandDescriptor(
            id: "edit.batchRename",
            title: "Batch Rename",
            category: "Edit",
            tooltip: "Number selected objects, add a prefix or suffix, or find and replace text.",
            scope: .global,
            menuPath: "Edit > Batch Rename"
        )) { ctx in
            if ctx.isReadOnly { return .disabled(reason: "Save an editable copy first.") }
            if ctx.hasActivePreview { return .disabled(reason: "Apply or cancel the active preview first.") }
            guard ctx.mode == .object, ctx.selection.selectedObjectIDs.count >= 2 else {
                return .disabled(reason: "Select two or more objects in Object mode.")
            }
            return .enabled
        }

        reg.register(CommandDescriptor(
            id: "asset.add",
            title: "Add to Library",
            category: "Library",
            tooltip: "Keep the selected object with its picture, so you can use it in all your projects.",
            scope: .global,
            menuPath: "Edit > Add to Library"
        )) { ctx in
            if ctx.isReadOnly { return .disabled(reason: "Save an editable copy first.") }
            if ctx.hasActivePreview { return .disabled(reason: "Apply or cancel the active preview first.") }
            return ctx.selection.activeObjectID == nil && ctx.selection.selectedObjectIDs.isEmpty
                ? .disabled(reason: "Select the object you want to keep.") : .enabled
        }

        for (id, title, tooltip) in [
            ("asset.addPose", "Add Pose to Library", "Keep the pose of the armature you are posing, so you can use it on other characters."),
            ("asset.addGroup", "Add Node Group to Library", "Keep a group of geometry nodes of the selected object, so you can add it to other objects."),
            ("asset.addNodes", "Add Geometry Nodes to Library", "Keep the geometry nodes of the selected object, so you can use them on other objects.")
        ] {
            reg.register(CommandDescriptor(id: id, title: title, category: "Library", tooltip: tooltip, scope: .global, menuPath: "Edit > \(title)")) { ctx in
                if ctx.isReadOnly { return .disabled(reason: "Save an editable copy first.") }
                return ctx.hasActivePreview ? .disabled(reason: "Apply or cancel the active preview first.") : .enabled
            }
        }

        reg.register(CommandDescriptor(
            id: "asset.browse",
            title: "Browse My Assets",
            category: "Library",
            tooltip: "Open the Library with your own models, materials, worlds, poses and geometry nodes from all your projects.",
            scope: .global,
            menuPath: "Edit > Browse My Assets"
        )) { $0.workspace == .render ? .disabled(reason: "Leave the Render stage first.") : .enabled }

        reg.register(CommandDescriptor(
            id: "edit.moveToCollection",
            title: "Move to Collection",
            category: "Edit",
            tooltip: "Move selected objects to an existing or new collection.",
            scope: .global,
            menuPath: "Edit > Move to Collection"
        )) { ctx in
            if ctx.isReadOnly { return .disabled(reason: "Save an editable copy first.") }
            if ctx.hasActivePreview { return .disabled(reason: "Apply or cancel the active preview first.") }
            guard ctx.mode == .object, ctx.selection.activePlacementID == nil, ctx.selection.selectedObjectIDs.count >= 1 else {
                return .disabled(reason: "Select objects in Object mode.")
            }
            return .enabled
        }

        reg.register(CommandDescriptor(
            id: "edit.arrangeObjects",
            title: "Align & Distribute",
            category: "Edit",
            tooltip: "Align mesh bounds or distribute centers and gaps in world space.",
            scope: .global,
            menuPath: "Edit > Align & Distribute"
        )) { ctx in
            if ctx.isReadOnly { return .disabled(reason: "Save an editable copy first.") }
            if ctx.hasActivePreview { return .disabled(reason: "Apply or cancel the active preview first.") }
            guard ctx.mode == .object, ctx.selection.activePlacementID == nil, ctx.selection.selectedObjectIDs.count >= 2 else {
                return .disabled(reason: "Select two or more mesh objects in Object mode.")
            }
            return .enabled
        }

        // Viewport navigation & framing
        reg.register(CommandDescriptor(
            id: "viewport.frameSelection",
            title: "Frame Selection",
            category: "Viewport",
            tooltip: "Fit the current selection in the viewport with a 10% margin.",
            scope: .viewport,
            defaultShortcut: KeyShortcut(key: "f"),
            menuPath: "View > Frame Selection"
        ))

        reg.register(CommandDescriptor(
            id: "viewport.frameScene",
            title: "Frame Visible Scene",
            category: "Viewport",
            tooltip: "Fit all visible scene objects in the viewport.",
            scope: .viewport,
            defaultShortcut: KeyShortcut(key: "f", modifiers: [.shift]),
            menuPath: "View > Frame Visible Scene"
        ))

        reg.register(CommandDescriptor(
            id: "mode.toggleEdit",
            title: "Toggle Object / Edit Mode",
            category: "Mode",
            tooltip: "Switch between Object mode and Edit mode for the active mesh.",
            scope: .viewport,
            defaultShortcut: KeyShortcut(key: "tab"),
            menuPath: "Mode > Toggle Edit Mode"
        )) { ctx in
            if case .disabled(let r) = requireEditable(ctx) { return .disabled(reason: r) }
            if ctx.selection.activeObjectID == nil {
                return .disabled(reason: "Select a mesh object before entering Edit mode.")
            }
            return .enabled
        }

        reg.register(CommandDescriptor(
            id: "edit.selectAll",
            title: "Select Everything in Edit Mode",
            category: "Edit Mode",
            tooltip: "Select every point, edge or face of the edited shapes.",
            scope: .editMode,
            defaultShortcut: KeyShortcut(key: "a")
        )) { ctx in
            ctx.mode == .edit ? .enabled : .disabled(reason: "Enter Edit mode first.")
        }

        // Component domains (1, 2, 3)
        reg.register(CommandDescriptor(
            id: "edit.domain.vertex",
            title: "Choose Points",
            category: "Edit Mode",
            tooltip: "Click points (vertices) of the shape.",
            scope: .editMode,
            defaultShortcut: KeyShortcut(key: "1")
        )) { ctx in
            ctx.mode == .edit ? .enabled : .disabled(reason: "Enter Edit mode to select vertices.")
        }

        reg.register(CommandDescriptor(
            id: "edit.domain.edge",
            title: "Choose Edges",
            category: "Edit Mode",
            tooltip: "Click edges of the shape.",
            scope: .editMode,
            defaultShortcut: KeyShortcut(key: "2")
        )) { ctx in
            ctx.mode == .edit ? .enabled : .disabled(reason: "Enter Edit mode to select edges.")
        }

        reg.register(CommandDescriptor(
            id: "edit.domain.face",
            title: "Choose Faces",
            category: "Edit Mode",
            tooltip: "Click faces of the shape.",
            scope: .editMode,
            defaultShortcut: KeyShortcut(key: "3")
        )) { ctx in
            ctx.mode == .edit ? .enabled : .disabled(reason: "Enter Edit mode to select faces.")
        }

        // Transforms (G, R, S)
        reg.register(CommandDescriptor(
            id: "transform.move",
            title: "Move (Grab)",
            category: "Transform",
            tooltip: "Translate selected objects or components. Press X, Y, or Z to constrain axis.",
            scope: .viewport,
            defaultShortcut: KeyShortcut(key: "g")
        )) { ctx in
            if case .disabled(let r) = requireEditable(ctx) { return .disabled(reason: r) }
            if ctx.mode == .object && ctx.selection.selectedObjectIDs.isEmpty {
                return .disabled(reason: "Select an object to move.")
            }
            if ctx.mode == .edit && (ctx.curve.isEditing ? ctx.curve.chosen.isEmpty : ctx.selection.activeComponentCount == 0) {
                return .disabled(reason: ctx.curve.isEditing ? "Click a point of the curve first." : "Select at least one component to move.")
            }
            return .enabled
        }

        reg.register(CommandDescriptor(
            id: "transform.rotate",
            title: "Rotate",
            category: "Transform",
            tooltip: "Rotate selected objects or components.",
            scope: .viewport,
            defaultShortcut: KeyShortcut(key: "r")
        )) { ctx in
            if case .disabled(let r) = requireEditable(ctx) { return .disabled(reason: r) }
            if ctx.mode == .object && ctx.selection.selectedObjectIDs.isEmpty {
                return .disabled(reason: "Select an object to rotate.")
            }
            return .enabled
        }

        reg.register(CommandDescriptor(
            id: "transform.scale",
            title: "Scale",
            category: "Transform",
            tooltip: "Scale selected objects or components.",
            scope: .viewport,
            defaultShortcut: KeyShortcut(key: "s")
        )) { ctx in
            if case .disabled(let r) = requireEditable(ctx) { return .disabled(reason: r) }
            if ctx.mode == .object && ctx.selection.selectedObjectIDs.isEmpty {
                return .disabled(reason: "Select an object to scale.")
            }
            return .enabled
        }

        // Modeling tools (E, I, Cmd-B)
        reg.register(CommandDescriptor(
            id: "model.extrude",
            title: "Extrude Region",
            category: "Modeling",
            tooltip: "Extrude selected faces outward along their average normal.",
            scope: .editMode,
            defaultShortcut: KeyShortcut(key: "e")
        )) { ctx in
            if case .disabled(let r) = requireEditable(ctx) { return .disabled(reason: r) }
            if ctx.curve.isEditing { return CurveCommand.extend.obstacle(ctx.curve).map { .disabled(reason: $0) } ?? .enabled }
            guard ctx.mode == .edit else { return .disabled(reason: "Enter Edit mode to extrude.") }
            guard ctx.selection.componentCount(in: .face) > 0 else {
                return .disabled(reason: "Select at least one face to extrude.")
            }
            return .enabled
        }

        reg.register(CommandDescriptor(
            id: "model.extrudeEdges",
            title: "Extrude Boundary Edges and Move",
            category: "Modeling",
            tooltip: "Extend open boundaries with a connected strip. Move freely, constrain an axis or enter a distance.",
            scope: .editMode,
            menuPath: "Mesh > Extrude Boundary Edges and Move"
        )) { ctx in
            if case .disabled(let reason) = requireEditable(ctx) { return .disabled(reason: reason) }
            guard ctx.mode == .edit, ctx.selection.domain == .edge, ctx.selection.componentCount(in: .edge) > 0 else {
                return .disabled(reason: "Select boundary edges in Edit mode.")
            }
            return .enabled
        }

        reg.register(CommandDescriptor(
            id: "model.extrudeIndividual",
            title: "Extrude Individual Faces",
            category: "Modeling",
            tooltip: "Move each face along its own normal, with separate side walls for adjacent faces.",
            scope: .editMode,
            menuPath: "Mesh > Extrude Individual Faces"
        )) { ctx in
            if case .disabled(let reason) = requireEditable(ctx) { return .disabled(reason: reason) }
            guard ctx.mode == .edit, ctx.selection.componentCount(in: .face) > 0 else {
                return .disabled(reason: "Enter Edit mode and select faces.")
            }
            return .enabled
        }

        reg.register(CommandDescriptor(
            id: "model.inset",
            title: "Inset Faces",
            category: "Modeling",
            tooltip: "Make smaller faces inside the selected ones, with one shared border or one for each face.",
            scope: .editMode,
            defaultShortcut: KeyShortcut(key: "i")
        )) { ctx in
            if case .disabled(let r) = requireEditable(ctx) { return .disabled(reason: r) }
            guard ctx.mode == .edit else { return .disabled(reason: "Enter Edit mode to inset faces.") }
            guard ctx.selection.componentCount(in: .face) > 0 else {
                return .disabled(reason: "Select at least one face to inset.")
            }
            return .enabled
        }

        reg.register(CommandDescriptor(
            id: "model.bevel",
            title: "Bevel Edges",
            category: "Modeling",
            tooltip: "Round or cut off the selected edges.",
            scope: .editMode,
            defaultShortcut: KeyShortcut(key: "b", modifiers: [.command])
        )) { ctx in
            if case .disabled(let r) = requireEditable(ctx) { return .disabled(reason: r) }
            guard ctx.mode == .edit else { return .disabled(reason: "Enter Edit mode to bevel edges.") }
            guard ctx.selection.componentCount(in: .edge) > 0 else {
                return .disabled(reason: "Select at least one edge to bevel.")
            }
            return .enabled
        }

        reg.register(CommandDescriptor(id: "model.knifePath", title: "Knife", category: "Modeling",
            tooltip: "Click a line across the edited mesh to cut it. Return applies and Escape cancels.",
            scope: .editMode, menuPath: "Mesh > Knife")) { ctx in
            if case .disabled(let r) = requireEditable(ctx) { return .disabled(reason: r) }
            guard ctx.mode == .edit else { return .disabled(reason: "Enter Edit mode first.") }
            return .enabled
        }

        for (id, title, tooltip) in [
            ("model.quadRemesh", "Quad Remesh", "Rebuild the active mesh with quads that follow its shape."),
            ("model.triangleBudget", "Triangle Budget", "Choose how many triangles the active mesh may have, protect parts such as a face, and watch the result."),
            ("model.quadDraw", "Quad Draw", "Draw a quad cage by hand on the surface of the selected mesh. Run again to stop."),
        ] {
            reg.register(CommandDescriptor(id: id, title: title, category: "Modeling", tooltip: tooltip,
                scope: .viewport, menuPath: "Mesh > \(title)")) { ctx in
                if case .disabled(let r) = requireEditable(ctx) { return .disabled(reason: r) }
                guard ctx.selection.activeObjectID != nil else { return .disabled(reason: "Select a mesh object.") }
                return .enabled
            }
        }

        for (id, title, tooltip) in [
            ("rig.pose", "Pose Bones", "Click and turn bones in the canvas, or give them rules: Aim At (Damped Track), Match Rotation (Copy Rotation), Limit Rotation, Stretch To, Follow a Curve (Spline IK). Run again to stop."),
            ("rig.paintWeights", "Paint Weights", "Paint how strongly the selected mesh follows each bone. Run again to stop."),
            ("rig.human", "Add Human Rig", "Place a ready skeleton inside the selected body."),
            ("rig.copyPose", "Copy Pose", "Copy the pose of the selected bones, or of all bones."),
            ("rig.pastePose", "Paste Pose", "Paste the copied pose."),
            ("rig.pasteMirroredPose", "Paste Mirrored Pose", "Paste the copied pose with left and right swapped."),
            ("rig.relaxPose", "Relax Pose", "Settle the keyed pose a quarter of the way toward the keys around it."),
            ("rig.pushPose", "Push Pose", "Make the keyed pose a quarter stronger."),
            ("rig.carryForward", "Carry Pose Forward", "Give the next key the pose of this frame."),
            ("rig.resetPose", "Reset Pose", "Put the selected bones, or all bones, back to rest."),
            ("animate.motionTrails", "Motion Trails", "Show or hide the path of the selection.")
        ] {
            reg.register(CommandDescriptor(id: id, title: title, category: "Animation", tooltip: tooltip, scope: .viewport)) { ctx in
                if id == "animate.motionTrails" { return .enabled }
                if case .disabled(let r) = requireEditable(ctx) { return .disabled(reason: r) }
                return .enabled
            }
        }

        for (id, title, tooltip) in [
            ("shapes.new", "New Shape Key", "Add a shape to the selected mesh and start moving its points."),
            ("shapes.edit", "Edit Shape Key", "Move points or sculpt into the chosen shape key. Run again when done."),
            ("shapes.mirror", "Mirror Shape Key", "Make the chosen shape key again for the other side."),
            ("shapes.limit", "Limit Shape Key to an Area", "Let the chosen shape key work only on the selected points, or paint where it works."),
            ("shapes.sliders", "Add Face Sliders", "Put sliders for the shape keys beside the face."),
            ("shapes.blink", "Blink by Itself", "Let the face blink about every four seconds, or stop it.")
        ] {
            reg.register(CommandDescriptor(id: id, title: title, category: "Animation", tooltip: tooltip, scope: .viewport)) { ctx in
                if case .disabled(let r) = requireEditable(ctx) { return .disabled(reason: r) }
                return ctx.selection.activeObjectID == nil ? .disabled(reason: "Select a mesh object.") : .enabled
            }
        }

        for (id, title, tooltip) in [
            ("object.attachToBone", "Attach to Bone", "Put the selected object in a hand, on a head or on a belt. Then click the bone."),
            ("object.pickUpHere", "Pick Up at This Frame", "From this frame on, a bone holds the selected object. Then click the bone."),
            ("object.letGoHere", "Let Go at This Frame", "From this frame on, the selected object stays where its bone lets it go."),
            ("object.detachFromBone", "Detach from Bone", "Take the selected object off its bone for good. It stays where it is."),
            ("object.motionToKeys", "Turn Motion into Keys", "Bake constraints, attachments, drivers, goals and physics into keys that look the same.")
        ] {
            reg.register(CommandDescriptor(id: id, title: title, category: "Animation", tooltip: tooltip, scope: .viewport, menuPath: "Mesh > \(title)")) { ctx in
                if case .disabled(let r) = requireEditable(ctx) { return .disabled(reason: r) }
                guard !ctx.selection.selectedObjectIDs.isEmpty else { return .disabled(reason: "Select an object first.") }
                return .enabled
            }
        }

        reg.register(CommandDescriptor(id: "add.gameSet", title: "Game Set", category: "Add", tooltip: "Describe a game and get matching pieces in the look you pick.", scope: .viewport, menuPath: "Add > Game Set")) { ctx in
            if case .disabled(let r) = requireEditable(ctx) { return .disabled(reason: r) }
            return .enabled
        }

        for choice in ObjectRuleChoice.allCases {
            reg.register(CommandDescriptor(id: choice.commandID, title: choice.title, category: "Animation",
                                           tooltip: "\(choice.help) Also known as: \(choice.otherNames).", scope: .viewport)) { ctx in
                if case .disabled(let r) = requireEditable(ctx) { return .disabled(reason: r) }
                return ctx.selection.activeObjectID == nil ? .disabled(reason: "Select an object first.") : .enabled
            }
        }

        for (id, title, tooltip) in [
            ("modifier.add", "Add Modifier", "Choose a modifier from pictures of what they do."),
            ("modifier.copyToSelected", "Copy Modifiers to Selected", "Put the modifiers of the active object on the other selected objects."),
            ("group.add", "Add Vertex Group", "Make a group from the selected points, or paint a new one on the mesh."),
            ("group.paint", "Paint Vertex Group", "Paint the first group of the selected mesh. Run again to stop.")
        ] {
            reg.register(CommandDescriptor(id: id, title: title, category: "Modeling", tooltip: tooltip, scope: .viewport)) { ctx in
                if case .disabled(let r) = requireEditable(ctx) { return .disabled(reason: r) }
                return ctx.selection.activeObjectID == nil ? .disabled(reason: "Select a mesh object.") : .enabled
            }
        }

        for mode in FaceMergeMode.allCases {
            reg.register(CommandDescriptor(id: mode.rawValue, title: mode.title, category: "Modeling",
                tooltip: mode == .dissolveFaces ? "Remove selected interior edges." : "Pair adjoining triangles into convex quads.",
                scope: .editMode)) { ctx in
                if case .disabled(let r) = requireEditable(ctx) { return .disabled(reason: r) }
                guard ctx.mode == .edit, ctx.domain == .face,
                      ctx.selection.selectedObjectIDs.contains(where: { ctx.selection.components(for: $0).faces.count >= 2 }) else {
                    return .disabled(reason: "Select adjacent faces in Edit mode.")
                }
                return .enabled
            }
        }

        // Triangles to Quads is registered with Dissolve Faces above.
        for tool in MeshTool.allCases where FaceMergeMode(rawValue: tool.commandID) == nil {
            reg.register(CommandDescriptor(id: tool.commandID, title: tool.title, category: "Modeling", tooltip: tool.summary,
                scope: .editMode)) { ctx in
                if case .disabled(let r) = requireEditable(ctx) { return .disabled(reason: r) }
                return tool.refusal(ctx.selection).map { .disabled(reason: $0) } ?? .enabled
            }
        }

        for action in MeshShadingAction.allCases {
            let edges = action.domain == .edge
            reg.register(CommandDescriptor(id: action.rawValue, title: action.title, category: "Modeling",
                tooltip: action.title + (edges ? " on selected edges." : " on selected faces."),
                scope: .editMode)) { ctx in
                if case .disabled(let r) = requireEditable(ctx) { return .disabled(reason: r) }
                guard ctx.mode == .edit else { return .disabled(reason: "Enter Edit mode first.") }
                guard ctx.domain == action.domain, ctx.selection.componentCount(in: action.domain) > 0 else {
                    return .disabled(reason: edges ? "Select edges first." : "Select faces first.")
                }
                return .enabled
            }
        }

        for route in MeshEdgeRoute.allCases {
            reg.register(CommandDescriptor(id: route.rawValue, title: route.title, category: "Modeling",
                tooltip: route.prompt, scope: .editMode)) { ctx in
                if case .disabled(let r) = requireEditable(ctx) { return .disabled(reason: r) }
                guard ctx.mode == .edit, ctx.domain == route.domain, ctx.selection.componentCount(in: route.domain) > 0 else {
                    return .disabled(reason: route.prompt)
                }
                if route == .connectPath, ctx.selection.selectedObjectIDs.contains(where: {
                    ctx.selection.components(for: $0).vertices.count == 1
                }) { return .disabled(reason: route.prompt) }
                return .enabled
            }
        }

        let edits: [(String, String, ComponentDomain)] = [
            ("model.loopCut", "Loop Cut", .edge),
            ("model.knife", "Knife Between Edges", .edge),
            ("model.slide", "Edge Slide", .edge),
            ("model.vertexSlide", "Vertex Slide", .vertex),
            ("model.connect", "Connect Vertices", .vertex),
            ("model.fill", "Fill Boundary Loop", .edge),
            ("model.gridFill", "Grid Fill", .edge),
            ("model.bridge", "Bridge Edge Loops", .edge),
            ("model.mergeCenter", "Merge Vertices to Center", .vertex),
            ("model.mergeActive", "Merge Vertices to Active", .vertex),
            ("model.weld", "Weld by Distance", .vertex),
            ("model.split", "Split Edges", .edge),
            ("model.dissolve", "Dissolve Edges", .edge),
        ]
        for (id, title, domain) in edits {
            reg.register(CommandDescriptor(id: id, title: title, category: "Modeling",
                tooltip: title + " on each selected object.", scope: .editMode)) { ctx in
                if case .disabled(let r) = requireEditable(ctx) { return .disabled(reason: r) }
                guard ctx.mode == .edit else { return .disabled(reason: "Enter Edit mode first.") }
                if id == "model.bridge", ctx.domain != .edge {
                    return .disabled(reason: "Switch to edge selection first.")
                }
                if id == "model.weld", ctx.selection.domain != .vertex {
                    return .disabled(reason: "Switch to vertex selection first.")
                }
                guard id == "model.weld" || ctx.selection.componentCount(in: domain) > 0 else {
                    return .disabled(reason: domain == .edge ? "Select edges first." : "Select vertices first.")
                }
                return .enabled
            }
        }

        for (id, title, domain) in [("select.boundary", "Region to Boundary Loop", ComponentDomain.face),
                                    ("select.smallerRegion", "Loop to Region (Smaller)", .edge),
                                    ("select.largerRegion", "Loop to Region (Larger)", .edge)] {
            reg.register(CommandDescriptor(id: id, title: title, category: "Selection", tooltip: title,
                                           scope: .editMode)) { ctx in
                guard ctx.mode == .edit, ctx.domain == domain, ctx.selection.componentCount(in: domain) > 0 else {
                    return .disabled(reason: domain == .face ? "Select faces in Edit mode." : "Select closed edge loops in Edit mode.")
                }
                return .enabled
            }
        }

        reg.register(CommandDescriptor(id: "select.mirror", title: "Select Mirror", category: "Selection",
            tooltip: "Find matching vertices, edges or faces across a local axis.", scope: .editMode)) { ctx in
            guard ctx.mode == .edit, ctx.selection.componentCount(in: ctx.domain) > 0 else {
                return .disabled(reason: "Select mesh components in Edit mode.")
            }
            return .enabled
        }

        reg.register(CommandDescriptor(id: "select.sideOfActive", title: "Side of Active", category: "Selection",
            tooltip: "Select vertices on one side of the active vertex or aligned with it.", scope: .editMode)) { ctx in
            guard ctx.mode == .edit, ctx.domain == .vertex, ctx.selection.componentCount(in: .vertex) > 0 else {
                return .disabled(reason: "Select a vertex in Edit mode.")
            }
            return .enabled
        }

        reg.register(CommandDescriptor(id: "select.linkedFlat", title: "Select Linked Flat Faces", category: "Selection",
            tooltip: "Extend a face selection across adjoining faces up to an angle limit.", scope: .editMode)) { ctx in
            guard ctx.mode == .edit, ctx.domain == .face, ctx.selection.componentCount(in: .face) > 0 else {
                return .disabled(reason: "Select faces in Edit mode.")
            }
            return .enabled
        }

        reg.register(CommandDescriptor(id: "select.checkerDeselect", title: "Checker Deselect", category: "Selection",
            tooltip: "Keep a repeating pattern on selected vertices, edges or faces.", scope: .editMode)) { ctx in
            guard ctx.mode == .edit, ctx.selection.componentCount(in: ctx.domain) > 0 else {
                return .disabled(reason: "Select mesh components in Edit mode.")
            }
            return .enabled
        }

        reg.register(CommandDescriptor(id: "select.similar", title: "Select Similar", category: "Selection",
            tooltip: "Extend the selection by matching properties on each mesh.", scope: .editMode)) { ctx in
            guard ctx.mode == .edit, ctx.selection.totalComponentCount > 0 else {
                return .disabled(reason: "Select reference components in Edit mode.")
            }
            return .enabled
        }

        reg.register(CommandDescriptor(id: "model.dissolveVertices", title: "Dissolve Vertices", category: "Modeling",
            tooltip: "Remove selected vertices, preserving adjoining faces where possible. Protects seams, pins and layer boundaries.",
            scope: .editMode)) { ctx in
            if case .disabled(let reason) = requireEditable(ctx) { return .disabled(reason: reason) }
            guard ctx.mode == .edit, ctx.domain == .vertex, ctx.selection.componentCount(in: .vertex) > 0 else {
                return .disabled(reason: "Select vertices in Vertex mode.")
            }
            return .enabled
        }

        // Animation (Space, K)
        reg.register(CommandDescriptor(
            id: "animate.playPause",
            title: "Play / Pause Animation",
            category: "Animation",
            tooltip: "Toggle timeline playback.",
            scope: .viewport,
            defaultShortcut: KeyShortcut(key: " ")
        ))

        reg.register(CommandDescriptor(
            id: "animate.insertKey",
            title: "Insert Keyframe",
            category: "Animation",
            tooltip: "Insert keyframes for selected channels at the current frame.",
            scope: .viewport,
            defaultShortcut: KeyShortcut(key: "k")
        )) { ctx in
            if case .disabled(let r) = requireEditable(ctx) { return .disabled(reason: r) }
            if ctx.selection.selectedObjectIDs.isEmpty, !ctx.keysWithoutSelection {
                return .disabled(reason: "Select an object to insert a keyframe.")
            }
            return .enabled
        }

        for (id, title, choice) in [("position", "Key Position", KeyChoice.position), ("rotation", "Key Rotation", .rotation), ("scale", "Key Scale", .scale),
                                    ("wholePose", "Key Whole Pose", .wholePose), ("face", "Key Face", .face), ("onlyKeyed", "Key Only What Has Keys", .onlyKeyed)] {
            reg.register(CommandDescriptor(id: "animate.key.\(id)", title: title, category: "Animation", tooltip: choice.explanation, scope: .viewport), availability: requireEditable)
        }

        reg.registerCurveCommands(requireEditable: requireEditable)
        reg.registerSceneFiles()
        reg.registerPhysics()
        reg.registerEffects()
        reg.registerVolumes()
        reg.registerCameras()
        reg.registerColors()

        // Render
        reg.register(CommandDescriptor(
            id: "render.currentFrame",
            title: "Render Frame",
            category: "Render",
            tooltip: "Render the active camera at the current frame.",
            scope: .global,
            defaultShortcut: KeyShortcut(key: "r", modifiers: [.command]),
            menuPath: "Render > Render Frame"
        )) { ctx in
            ctx.hasMetalDevice ? .enabled : .disabled(reason: "Rendering is disabled until a valid Metal device exists.")
        }
        reg.register(CommandDescriptor(
            id: "render.compositing",
            title: "Compositing",
            category: "Render",
            tooltip: "Give the render a finished look with color, glow, blur, masks and blending.",
            scope: .global,
            menuPath: "View > Compositing",
            searchWords: "compositor combine render layers aov passes grade look post"
        )) { ctx in
            if ctx.hasActivePreview { return .disabled(reason: "Apply or cancel the active preview first.") }
            return ctx.hasMetalDevice ? .enabled : .disabled(reason: "Rendering is disabled until a valid Metal device exists.")
        }

        return reg
    }
}
