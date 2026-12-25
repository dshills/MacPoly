import Observation
import SwiftUI
import PolyCore

/// The panels that open from the toolbar and the canvas. Only one is open at a time.
enum StudioPanel: String, CaseIterable {
    case add, library, views, lighting, materials, effects, lens, photo, export
    case softSelect, meshTools, snapping, viewOptions, problems, history
}

/// What one document window shows around its canvas.
@MainActor
@Observable
final class StudioChrome {
    var panel: StudioPanel?
    var hidesRenderControls = false
    var isComparing = false
    /// The Render workspace shows the compositing canvas instead of the shot.
    var showsCompositing = false
    /// The Render panel shows movie settings instead of image settings.
    var rendersMovie = false
    var surfaceTask = SurfaceTask.materials
    /// Width of the document window, which decides how much text the toolbar shows.
    var width: CGFloat = 1440
    @ObservationIgnored let photo: StudioPhotoDesk
    /// Files are over the window and a drop would be accepted.
    var isDropTarget = false
    /// Takes files dropped anywhere but on the canvas. The window controller sets it.
    @ObservationIgnored var receive: @MainActor ([URL]) -> Bool = { _ in false }

    init(editor: DocumentEditorState) {
        photo = StudioPhotoDesk(editor: editor)
        editor.onBrowseAssets = { [weak self] in DispatchQueue.main.async { self?.openLibrary(.assets) } }
        editor.onShowCompositing = { [weak self] in self?.showsCompositing = true }
    }

    /// The page the Library shows, remembered while the window is open.
    var libraryPage = AssetLibraryView.LibraryTab.examples

    func openLibrary(_ page: AssetLibraryView.LibraryTab) {
        libraryPage = page
        panel = .library
    }

    func toggle(_ panel: StudioPanel) { self.panel = self.panel == panel ? nil : panel }

    func isOpen(_ panel: StudioPanel) -> Binding<Bool> {
        Binding(get: { self.panel == panel }, set: { open in
            if open { self.panel = panel } else if self.panel == panel { self.panel = nil }
        })
    }
}

/// The content of any panel, used by its popover and by the interface pictures.
struct StudioPanelContent: View {
    let panel: StudioPanel
    let editor: DocumentEditorState
    let chrome: StudioChrome
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            switch panel {
            case .add: AddPanel(editor: editor, close: close)
            case .library: AssetLibraryView(editorState: editor, chrome: chrome)
            case .views: SavedViewsPopover(editor: editor).id(editor.snapshot.documentID)
            case .lighting: LightingPanel(editor: editor)
            case .materials: QuickMaterialsPanel(editor: editor, chrome: chrome)
            case .effects: EffectsPanel(editor: editor)
            case .lens: LensPanel(editor: editor)
            case .photo: PhotoPanel(desk: chrome.photo)
            case .export: ExportPanel(editor: editor, chrome: chrome)
            case .softSelect: SoftSelectPanel(editor: editor)
            case .meshTools: MeshToolsPanel(editor: editor, close: close)
            case .snapping: SnappingPanel(editor: editor)
            case .viewOptions: ViewOptionsPanel(editor: editor)
            case .problems: ProblemsPanel(editor: editor, close: close)
            case .history: HistoryPanel(editor: editor)
            }
        }
        .environment(\.studioColors, editor.preferences.appearance.palette(scheme: scheme))
        .tint(editor.preferences.appearance.palette(scheme: scheme).accent)
    }

    private func close() { chrome.panel = nil }
}

extension View {
    func studioPanel(_ panel: StudioPanel, editor: DocumentEditorState, chrome: StudioChrome, edge: Edge = .bottom) -> some View {
        popover(isPresented: chrome.isOpen(panel), arrowEdge: edge) {
            StudioPanelContent(panel: panel, editor: editor, chrome: chrome)
        }
    }
}

/// The frame every panel shares: a title, one line that says what the panel is for, and its content.
struct StudioPanelFrame<Trailing: View, Content: View>: View {
    let title: String
    var subtitle: String?
    var width: CGFloat
    let trailing: Trailing
    let content: Content

    init(_ title: String, subtitle: String? = nil, width: CGFloat = 320, @ViewBuilder trailing: () -> Trailing = { EmptyView() },
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.width = width
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    if let subtitle {
                        Text(subtitle).font(.system(size: 11.5)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                trailing
            }
            content
        }
        .padding(16)
        .frame(width: width)
    }
}

struct StudioCaption: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary) }
}

/// One plain sentence that says what a section is for.
struct StudioHint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// A named slider with its value, aligned with the ones above and below it.
struct StudioSlider: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    var labelWidth: CGFloat = 84
    var dragging: @MainActor (Bool) -> Void = { _ in }
    let format: (Double) -> String
    let change: @MainActor (Double) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12)).frame(width: labelWidth, alignment: .leading).lineLimit(1)
            Slider(value: Binding(get: { value }, set: { change($0) }), in: range, onEditingChanged: { dragging($0) }).controlSize(.small).accessibilityLabel(title)
            Text(format(value)).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 46, alignment: .trailing)
        }
    }
}
