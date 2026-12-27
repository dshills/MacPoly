import AppKit
import Foundation
import Observation
import PolyCore
import PolyAutomation

// MARK: - Persisted Editor Camera Snapshot (UI-01: separate from authored cameras)

public struct PersistedEditorCamera: Sendable, Codable, Equatable {
    public var targetX: Double
    public var targetY: Double
    public var targetZ: Double
    public var yaw: Double
    public var pitch: Double
    public var distance: Double
    public var isOrthographic: Bool
    public var focalLengthMM: Double
    public var orthoWidth: Double

    public static let `default` = PersistedEditorCamera(
        targetX: 0.0,
        targetY: 0.0,
        targetZ: 0.0,
        yaw: 0.62,
        pitch: 0.42,
        distance: 7.5,
        isOrthographic: false,
        focalLengthMM: 36.0,
        orthoWidth: 8.0
    )

    public init(
        targetX: Double,
        targetY: Double,
        targetZ: Double,
        yaw: Double,
        pitch: Double,
        distance: Double,
        isOrthographic: Bool,
        focalLengthMM: Double,
        orthoWidth: Double
    ) {
        self.targetX = targetX
        self.targetY = targetY
        self.targetZ = targetZ
        self.yaw = yaw
        self.pitch = pitch
        self.distance = distance
        self.isOrthographic = isOrthographic
        self.focalLengthMM = focalLengthMM
        self.orthoWidth = orthoWidth
    }
}

// MARK: - UserPreferences (PLAT-02 / UI-01 / UI-02)

/// Stores per-user workspace layout, last editor camera view, custom keymap, display unit,
/// and diagnostics/accessibility settings in `UserDefaults`, completely separate from authored scenes.
@MainActor
@Observable
public final class UserPreferences {
    public static let shared = UserPreferences()

    private enum Keys {
        static let appearance = "macpoly.workspace.appearance"
        static let leftSidebarWidth = "macpoly.layout.leftSidebarWidth"
        static let inspectorWidth = "macpoly.layout.inspectorWidth"
        static let timelineHeight = "macpoly.layout.timelineHeight"
        static let showLeftSidebar = "macpoly.layout.showLeftSidebar"
        static let showInspector = "macpoly.layout.showInspector"
        static let showTimeline = "macpoly.layout.showTimeline"
        static let showDiagnosticsPanel = "macpoly.diagnostics.showPanel"
        static let defaultDisplayUnit = "macpoly.general.defaultDisplayUnit"
        static let editorCamera = "macpoly.viewport.lastEditorCamera"
        static let keymapData = "macpoly.input.keymap"
        static let highContrastOverlays = "macpoly.accessibility.highContrastOverlays"
        static let reduceMotionOverride = "macpoly.accessibility.reduceMotionOverride"
        static let mcpBridgeEnabled = "macpoly.mcp.bridgeEnabled"
        static let agentScripts = "macpoly.mcp.scripts"
        static let snapping = "macpoly.viewport.snapping"
        static let openDocumentsInTabs = "macpoly.window.openDocumentsInTabs"
    }

    let defaults: UserDefaults
    @ObservationIgnored private var savedViewsByDocument: [DocumentID: SavedEditorViews] = [:]

    func savedViews(for documentID: DocumentID) -> SavedEditorViews {
        if let views = savedViewsByDocument[documentID] { return views }
        let views = SavedEditorViews(documentID: documentID, defaults: defaults)
        savedViewsByDocument[documentID] = views
        return views
    }

    @ObservationIgnored private var selectionSetsByDocument: [DocumentID: SavedSelectionSets] = [:]

    func selectionSets(for documentID: DocumentID) -> SavedSelectionSets {
        if let sets = selectionSetsByDocument[documentID] { return sets }
        let sets = SavedSelectionSets(documentID: documentID, defaults: defaults)
        selectionSetsByDocument[documentID] = sets
        return sets
    }

    public let isIsolated: Bool
    public let commandRegistry: CommandRegistry

    public var appearance: StudioAppearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: Keys.appearance)
            appearance.apply()
        }
    }

    public var leftSidebarWidth: Double {
        didSet { defaults.set(leftSidebarWidth, forKey: Keys.leftSidebarWidth) }
    }

    public var inspectorWidth: Double {
        didSet { defaults.set(inspectorWidth, forKey: Keys.inspectorWidth) }
    }

    public var timelineHeight: Double {
        didSet { defaults.set(timelineHeight, forKey: Keys.timelineHeight) }
    }

    public var showLeftSidebar: Bool {
        didSet { defaults.set(showLeftSidebar, forKey: Keys.showLeftSidebar) }
    }

    public var showInspector: Bool {
        didSet { defaults.set(showInspector, forKey: Keys.showInspector) }
    }

    public var showTimeline: Bool {
        didSet { defaults.set(showTimeline, forKey: Keys.showTimeline) }
    }

    public var showDiagnosticsPanel: Bool {
        didSet { defaults.set(showDiagnosticsPanel, forKey: Keys.showDiagnosticsPanel) }
    }

    public var defaultDisplayUnit: LengthUnit {
        didSet { defaults.set(defaultDisplayUnit.rawValue, forKey: Keys.defaultDisplayUnit) }
    }

    public var lastEditorCamera: PersistedEditorCamera {
        didSet {
            if let data = try? JSONEncoder().encode(lastEditorCamera) {
                defaults.set(data, forKey: Keys.editorCamera)
            }
        }
    }

    /// New windows start with the snapping that was used last, but never bound to one object.
    public var snapSettings: SnapSettings {
        didSet {
            var kept = snapSettings
            kept.targetObjectID = nil
            if let data = try? JSONEncoder().encode(kept) { defaults.set(data, forKey: Keys.snapping) }
        }
    }

    public var keymap: Keymap {
        didSet {
            if let data = try? JSONEncoder().encode(keymap) {
                defaults.set(data, forKey: Keys.keymapData)
            }
        }
    }

    public var highContrastOverlays: Bool {
        didSet { defaults.set(highContrastOverlays, forKey: Keys.highContrastOverlays) }
    }

    public var reduceMotionOverride: Bool {
        didSet { defaults.set(reduceMotionOverride, forKey: Keys.reduceMotionOverride) }
    }

    public var mcpBridgeEnabled: Bool {
        didSet { defaults.set(mcpBridgeEnabled, forKey: Keys.mcpBridgeEnabled) }
    }

    /// Whether agents may send scripts. Off until the person turns it on. A script still asks, unless the person allowed exactly that one.
    public var agentScripts: Bool {
        didSet { defaults.set(agentScripts, forKey: Keys.agentScripts) }
    }

    /// When true (default), new and opened documents join the active window as native macOS tabs.
    /// When false, each document opens in its own independent window.
    public var openDocumentsInTabs: Bool {
        didSet {
            defaults.set(openDocumentsInTabs, forKey: Keys.openDocumentsInTabs)
            let mode: NSWindow.TabbingMode = openDocumentsInTabs ? .preferred : .disallowed
            for win in NSApp?.windows ?? [] where win.windowController is StudioWindowController {
                win.tabbingMode = mode
            }
        }
    }

    public var effectiveHighContrast: Bool {
        highContrastOverlays
            || appearance == .highContrast
            || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            || NSWorkspace.shared.accessibilityDisplayShouldDifferentiateWithoutColor
    }

    public var effectiveReduceMotion: Bool {
        reduceMotionOverride || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    public init() {
        let env = ProcessInfo.processInfo.environment
        let args = ProcessInfo.processInfo.arguments
        let isolated = env["MACPOLY_ISOLATED_DEFAULTS"] == "1" || args.contains("--isolated-defaults")
        self.isIsolated = isolated

        if isolated {
            let suiteName = "com.macpoly.MacPoly.isolated.\(ProcessInfo.processInfo.processIdentifier)"
            let suite = UserDefaults(suiteName: suiteName) ?? .standard
            suite.removePersistentDomain(forName: suiteName)
            self.defaults = suite
        } else {
            self.defaults = .standard
        }

        let registry = CommandRegistry.makeStandard()
        self.commandRegistry = registry

        self.appearance = defaults.string(forKey: Keys.appearance).flatMap(StudioAppearance.init(rawValue:)) ?? .system

        let storedLeft = defaults.double(forKey: Keys.leftSidebarWidth)
        self.leftSidebarWidth = storedLeft > 120 ? storedLeft : 230.0

        let storedRight = defaults.double(forKey: Keys.inspectorWidth)
        self.inspectorWidth = storedRight > 180 ? storedRight : 280.0

        let storedTimeline = defaults.double(forKey: Keys.timelineHeight)
        self.timelineHeight = storedTimeline > 100 ? storedTimeline : 280.0

        if defaults.object(forKey: Keys.showLeftSidebar) != nil {
            self.showLeftSidebar = defaults.bool(forKey: Keys.showLeftSidebar)
        } else {
            self.showLeftSidebar = true
        }

        if defaults.object(forKey: Keys.showInspector) != nil {
            self.showInspector = defaults.bool(forKey: Keys.showInspector)
        } else {
            self.showInspector = true
        }

        if defaults.object(forKey: Keys.showTimeline) != nil {
            self.showTimeline = defaults.bool(forKey: Keys.showTimeline)
        } else {
            self.showTimeline = false
        }

        self.showDiagnosticsPanel = defaults.bool(forKey: Keys.showDiagnosticsPanel)

        if let unitStr = defaults.string(forKey: Keys.defaultDisplayUnit),
           let unit = LengthUnit(rawValue: unitStr) {
            self.defaultDisplayUnit = unit
        } else {
            self.defaultDisplayUnit = .meters
        }

        if let camData = defaults.data(forKey: Keys.editorCamera),
           let decoded = try? JSONDecoder().decode(PersistedEditorCamera.self, from: camData) {
            self.lastEditorCamera = decoded
        } else {
            self.lastEditorCamera = .default
        }

        self.snapSettings = defaults.data(forKey: Keys.snapping).flatMap { try? JSONDecoder().decode(SnapSettings.self, from: $0) } ?? SnapSettings()

        if let kmData = defaults.data(forKey: Keys.keymapData),
           let decoded = try? JSONDecoder().decode(Keymap.self, from: kmData) {
            var keymap = decoded
            keymap.addNewCommands(from: registry)
            self.keymap = keymap
        } else {
            self.keymap = Keymap.makeDefault(from: registry)
        }

        self.highContrastOverlays = defaults.bool(forKey: Keys.highContrastOverlays)
        self.reduceMotionOverride = defaults.bool(forKey: Keys.reduceMotionOverride)

        self.agentScripts = defaults.bool(forKey: Keys.agentScripts)
        if defaults.object(forKey: Keys.mcpBridgeEnabled) != nil {
            self.mcpBridgeEnabled = defaults.bool(forKey: Keys.mcpBridgeEnabled)
        } else {
            self.mcpBridgeEnabled = true
        }

        if defaults.object(forKey: Keys.openDocumentsInTabs) != nil {
            self.openDocumentsInTabs = defaults.bool(forKey: Keys.openDocumentsInTabs)
        } else {
            self.openDocumentsInTabs = true
        }
    }

    public func bindShortcut(commandID: String, shortcut: KeyShortcut?, scope: CommandScope) throws {
        var updated = keymap
        try updated.bind(commandID: commandID, shortcut: shortcut, in: scope)
        keymap = updated
    }

    public func resetKeymapToDefaults() {
        var updated = keymap
        updated.resetToDefaults(using: commandRegistry)
        keymap = updated
    }

    public func resetLayoutToDefaults() {
        leftSidebarWidth = 230.0
        inspectorWidth = 280.0
        timelineHeight = 280.0
        showLeftSidebar = true
        showInspector = true
        showTimeline = false
    }
}

// MARK: - Local saved views

/// Editor bookmarks belong to a document UUID on this Mac. They never enter
/// the scene, its undo history or the authored camera list.
@MainActor
@Observable
final class SavedEditorViews {
    struct Entry: Codable, Identifiable, Equatable {
        let id: UUID
        var name: String
        var camera: PersistedEditorCamera
        let slot: Int?
    }

    struct InvalidView: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static let limit = 32
    static let slots = 1...4
    let defaults: UserDefaults
    private let key: String
    private(set) var entries: [Entry] = []

    init(documentID: DocumentID, defaults: UserDefaults) {
        self.defaults = defaults
        self.key = "macpoly.viewport.savedViews.v1.\(documentID.rawValue.uuidString)"
        guard let data = defaults.data(forKey: key), data.count <= 65536,
              let stored = try? JSONDecoder().decode([Entry].self, from: data),
              (try? Self.validate(stored)) != nil else { return }
        entries = stored
    }

    private static func validate(_ views: [Entry]) throws {
        guard views.count <= limit else {
            throw InvalidView("This document has \(limit) saved views. Delete a view to add another.")
        }
        var ids = Set<UUID>(), names = Set<String>(), usedSlots = Set<Int>()
        for view in views {
            guard !view.name.isEmpty, view.name.count <= 64, view.name.utf8.count <= 256,
                  view.name == view.name.trimmingCharacters(in: .whitespacesAndNewlines),
                  view.name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else {
                throw InvalidView("Use a single line of 1–64 characters for the view name.")
            }
            guard names.insert(view.name.lowercased()).inserted else {
                throw InvalidView("A view with this name already exists.")
            }
            guard ids.insert(view.id).inserted, view.camera.isValidSavedView else {
                throw InvalidView("This camera is outside the supported viewport range.")
            }
            if let slot = view.slot {
                guard slots.contains(slot), usedSlots.insert(slot).inserted else {
                    throw InvalidView("This quick slot is unavailable.")
                }
            }
        }
    }

    private func change(_ edit: (inout [Entry]) throws -> Void) throws {
        var next = entries
        try edit(&next)
        try Self.validate(next)
        if next.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(try JSONEncoder().encode(next), forKey: key)
        }
        entries = next
    }

    private func index(of id: UUID) throws -> Int {
        guard let i = entries.firstIndex(where: { $0.id == id }) else {
            throw InvalidView("This view no longer exists.")
        }
        return i
    }

    func camera(for id: UUID) throws -> EditorCameraState {
        EditorCameraState(persisted: entries[try index(of: id)].camera)
    }

    func suggestedName(for slot: Int? = nil) -> String {
        let names = Set(entries.map { $0.name.lowercased() })
        if let slot, !names.contains("camera \(slot)") { return "Camera \(slot)" }
        var number = 1
        while names.contains("view \(number)") { number += 1 }
        return "View \(number)"
    }

    @discardableResult
    func save(_ camera: EditorCameraState, named name: String, slot: Int? = nil) throws -> UUID {
        let entry = Entry(id: UUID(), name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                         camera: try camera.savedView(), slot: slot)
        try change { $0.append(entry) }
        return entry.id
    }

    func update(_ id: UUID, from camera: EditorCameraState) throws {
        let i = try index(of: id)
        try change { $0[i].camera = try camera.savedView() }
    }

    func rename(_ id: UUID, to name: String) throws {
        let i = try index(of: id)
        try change { $0[i].name = name.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    func delete(_ id: UUID) throws {
        let i = try index(of: id)
        try change { $0.remove(at: i) }
    }
}
