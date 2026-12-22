import AppKit
import SwiftUI
import PolyCore

/// The window's toolbar: place things on the left, the stage of work in the middle, deliver on the right.
struct StudioToolbar: ToolbarContent {
    @Bindable var editor: DocumentEditorState
    @Bindable var chrome: StudioChrome
    let colors: StudioColors
    let reduceMotion: Bool

    private var isRender: Bool { editor.workspace == .render }
    /// Names disappear in this order as the window gets narrower. The stage picker always keeps its names.
    private func shows(_ minimum: CGFloat) -> Bool { chrome.width >= minimum }

    var body: some ToolbarContent {
        if !isRender {
            ToolbarItem(placement: .navigation) {
                item {
                    StudioDockIconButton(systemImage: "sidebar.left", label: editor.showLeftSidebar ? "Hide Scene Panel" : "Show Scene Panel") {
                        animate {
                            editor.showLeftSidebar.toggle()
                            editor.preferences.showLeftSidebar = editor.showLeftSidebar
                        }
                    }
                }
            }
            ToolbarItem(placement: .navigation) {
                item {
                    HStack(spacing: 2) {
                        StudioDirectorPillButton(shows(1180) ? "Add" : "", systemImage: "plus", isActive: chrome.panel == .add) { chrome.toggle(.add) }
                            .help("Add shapes, lights, cameras and models")
                            .accessibilityLabel("Add")
                            .accessibilityIdentifier("macpoly.toolbar.quickAddButton")
                            .studioPanel(.add, editor: editor, chrome: chrome)
                        StudioDirectorPillButton(shows(1280) ? "Library" : "", systemImage: "square.grid.2x2", isActive: chrome.panel == .library) { chrome.toggle(.library) }
                            .help("Browse examples, models, materials and light sets")
                            .accessibilityLabel("Library")
                            .accessibilityIdentifier("macpoly.toolbar.assetLibraryButton")
                            .studioPanel(.library, editor: editor, chrome: chrome)
                    }
                }
            }
        }
        ToolbarItem(placement: .principal) {
            item {
                StudioSegments(items: WorkspaceKind.allCases.map { stage in
                    .init(value: stage, title: stage.displayName, systemImage: shows(1240) ? stage.symbol : nil, help: stage.purpose,
                          identifier: "macpoly.workspace.\(stage.rawValue)")
                }, selection: editor.workspace) { stage in animate { editor.setWorkspace(stage) } }
                .fixedSize()
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Stage of Work")
                .accessibilityIdentifier("macpoly.toolbar.workspacePicker")
            }
        }
        ToolbarItem(placement: .primaryAction) {
            item {
                StudioDirectorPillButton(shows(1560) ? "Find a Command" : "", systemImage: "magnifyingglass") {
                    editor.isCommandPalettePresented = true
                }
                .help(tip("Find any command by name", editor.preferences.keymap.commandPaletteShortcuts.last?.displayString))
                .accessibilityLabel("Find a Command")
                .accessibilityIdentifier("macpoly.toolbar.findCommand")
            }
        }
        ToolbarItem(placement: .primaryAction) {
            item {
                StudioDirectorPillButton(shows(1120) ? "Preview" : "", systemImage: "eye") {
                    NSApp.sendAction(#selector(StudioWindowController.quickRenderPreview(_:)), to: nil, from: nil)
                }
                .disabled(!editor.isMetalAvailable)
                .help("See the finished picture while you work (⇧⌘R)")
                .accessibilityLabel("Preview")
                .accessibilityIdentifier("macpoly.toolbar.renderPreview")
            }
        }
        ToolbarItem(placement: .primaryAction) {
            item {
                StudioDirectorPillButton(shows(1060) ? "Export" : "", systemImage: "square.and.arrow.up",
                                         isActive: chrome.panel == .export, prominent: true) { chrome.toggle(.export) }
                    .help("Send your work to a game, another app, a printer, a picture or a movie")
                    .accessibilityLabel("Export")
                    .accessibilityIdentifier("macpoly.toolbar.export")
                    .studioPanel(.export, editor: editor, chrome: chrome)
            }
        }
        ToolbarItem(placement: .primaryAction) {
            item {
                if isRender {
                    StudioDockIconButton(systemImage: "sidebar.right", label: chrome.hidesRenderControls ? "Show Render Settings" : "Hide Render Settings") {
                        animate { chrome.hidesRenderControls.toggle() }
                    }
                    .accessibilityIdentifier("macpoly.render.toggleControls")
                } else {
                    StudioDockIconButton(systemImage: "sidebar.right", label: editor.showInspector ? "Hide Inspector" : "Show Inspector") {
                        animate {
                            editor.showInspector.toggle()
                            editor.preferences.showInspector = editor.showInspector
                        }
                    }
                    .accessibilityIdentifier("macpoly.toolbar.toggleInspector")
                }
            }
        }
    }

    /// Toolbar items are hosted apart from the window content, so each one needs the colors.
    private func item(@ViewBuilder _ content: () -> some View) -> some View {
        content().fixedSize().environment(\.studioColors, colors).tint(colors.accent)
    }

    private func animate(_ change: () -> Void) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18), change)
    }
}

func tip(_ text: String, _ shortcut: String?) -> String { shortcut.map { "\(text) (\($0))" } ?? text }

extension WorkspaceKind {
    var symbol: String {
        switch self {
        case .model: "cube"
        case .sculpt: "hand.draw"
        case .uvMaterials: "paintpalette"
        case .animate: "figure.run"
        case .render: "camera"
        }
    }

    var purpose: String {
        switch self {
        case .model: "Build the shape"
        case .sculpt: "Push and pull the surface with brushes"
        case .uvMaterials: "Give it color, texture and finish"
        case .animate: "Make it move"
        case .render: "Make the final image or movie"
        }
    }
}
