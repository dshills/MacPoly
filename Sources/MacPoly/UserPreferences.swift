import AppKit
import Foundation
import Observation
import PolyCore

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
        static let openDocumentsInTabs = "macpoly.window.openDocumentsInTabs"
    }

    private let defaults: UserDefaults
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
        self.timelineHeight = storedTimeline > 100 ? storedTimeline : 180.0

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

        if let kmData = defaults.data(forKey: Keys.keymapData),
           let decoded = try? JSONDecoder().decode(Keymap.self, from: kmData) {
            self.keymap = decoded
        } else {
            self.keymap = Keymap.makeDefault(from: registry)
        }

        self.highContrastOverlays = defaults.bool(forKey: Keys.highContrastOverlays)
        self.reduceMotionOverride = defaults.bool(forKey: Keys.reduceMotionOverride)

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
        timelineHeight = 180.0
        showLeftSidebar = true
        showInspector = true
        showTimeline = false
    }
}
