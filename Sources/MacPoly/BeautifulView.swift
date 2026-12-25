import AppKit
import Observation
import PolyCore
import PolyEvaluation
import PolyMetal

/// Which stage the canvas shows. Kept with the app's preferences, never in a project.
/// Golden Hour is the default. Isolated sessions, such as tests, start plain unless they ask for a look.
@MainActor
@Observable
final class BeautifulView {
    static let shared = BeautifulView(defaults: UserPreferences.shared.defaults, isPlain: UserPreferences.shared.isIsolated)
    private static let key = "macpoly.viewport.stageLook"
    @ObservationIgnored private let defaults: UserDefaults

    var look: StageLook? {
        didSet { defaults.set(look?.rawValue, forKey: Self.key) }
    }

    /// Brightness of the light canvas behind shapes that are not on the stage, as a share of the usual one.
    @ObservationIgnored var plainCanvas: Float = 0.42

    init(defaults: UserDefaults, isPlain: Bool) {
        self.defaults = defaults
        look = defaults.string(forKey: Self.key).flatMap(StageLook.init(rawValue:)) ?? (isPlain ? nil : .goldenHour)
    }

    /// Sets the stage for one canvas and quiets the marks that would spoil it.
    func dress(_ renderer: MetalViewportRenderer, overlays: inout ViewportOverlayContext, packet: RenderPacket?, isDark: Bool, showsSkeletons: Bool) {
        guard let look, let packet else { renderer.stage = nil; return }
        renderer.stage = ViewStage(look: look, isDark: isDark, grid: overlays.options.showGrid ? 0.35 : 0)
        guard renderer.showsStage(for: packet) else {
            // Plain shapes are nearly white, and so is the light canvas behind them. Views in the scene's own light share the
            // darker one, so that switching does not jump. Wireframe keeps the bright one, because its thin lines are dark.
            if !isDark, renderer.shadingMode != .wireframe { overlays.backdrop = overlays.backdrop?.dimmed(to: plainCanvas) }
            return
        }
        // The ground has its own grid.
        overlays.options.showGrid = false
        overlays.options.showAxes = false
        overlays.show3DCursor = false
        overlays.showsSkeletons = showsSkeletons
        overlays.sceneIcons.removeAll { !$0.isSelected }
        // Selected copies of a procedural object still use the older outline.
        overlays.options.showOutlines = overlays.options.showOutlines && packet.instanceBatches.contains { $0.prototype.isActive || $0.prototype.isSelected }
    }
}

extension DocumentEditorState {
    private var view: ViewSwitch.View {
        get { .init(shading: shadingMode, xRay: xRayEnabled) }
        set { shadingMode = newValue.shading; xRayEnabled = newValue.xRay }
    }
    /// Whether the canvas shows the stage under a sky, which a project remembers.
    var showsStage: Bool { standsOnStage && view == ViewSwitch.first(staged: true) }
    private var standsOnStage: Bool { currentPacket.map(ViewStage.suits) ?? true }

    /// Bones show while animating, or when the shape they move is selected.
    var worksOnSkeleton: Bool {
        workspace == .animate || selection.selectedObjectIDs.contains { snapshot.objects[$0]?.kind.meshData?.skinBinding != nil }
    }

    /// What the button beside the shading modes says and shows. A scene with its own light never claims to be on the stage.
    var beautifulButton: (symbol: String, label: String, isOn: Bool) {
        let staged = standsOnStage, isOff = view.isWorking || view.missesItsLight(staged: staged)
        let symbol = staged ? "sparkles" : "sun.max"
        if isOff { return (symbol, staged ? "Show the Beautiful View" : "Show the Scene in Its Own Light", false) }
        return (symbol, "Show the Plain View for Working", true)
    }

    /// While a bone is chosen, the tool draws them itself. In a scene with held objects, only the bone that holds the selected one shows.
    var hidesSkeletons: Bool {
        guard !snapshot.skeletons.isEmpty else { return false }
        return boneAttach.owns(self) || (!worksOnSkeleton && snapshot.usesBoneAttachments)
    }

    func toggleBeautifulView() {
        view = viewSwitch.turn(view, staged: standsOnStage)
        reevaluateScene()
    }

    /// A new shape as large as its neighbors, once a look is chosen. Until then, and in an empty scene, it keeps its usual size.
    func fitting(_ kind: PrimitiveKind) -> PrimitiveKind {
        guard BeautifulView.shared.look != nil, let shape = try? kind.makeMesh(id: MeshID()) else { return kind }
        // Something to stand on, such as a ground of 12 m, is large on purpose.
        guard (shape.bounds.max - shape.bounds.min).max() < 4 else { return kind }
        return kind.scaled(by: RestingPlace.scale(for: shape.bounds, among: currentPacket?.instances.filter(\.viewportVisible).map(\.worldBounds) ?? []))
    }

    /// When the light somebody makes takes the scene off the stage, the canvas shows it in that light. The Material view
    /// would fall back to plain white lamps. Coming back to the stage brings the view back too.
    func followLight() {
        let staged = standsOnStage
        defer { stoodOnStage = staged }
        guard BeautifulView.shared.look != nil, !xRayEnabled, stoodOnStage != staged else { return }
        if !staged, stoodOnStage == true, shadingMode == .materialPreview {
            shadingMode = .sceneLit
            leftStage = true
        } else if staged, leftStage {
            if shadingMode == .sceneLit { shadingMode = .materialPreview }
            leftStage = false
        }
    }

    /// A project opens in its best light, with nothing selected, once a look is chosen. Until then it opens as it always has.
    func startBeautiful() {
        guard BeautifulView.shared.look != nil else { return }
        // A project saved with a sky opens in its own light, as it always has, unless it was left on the stage.
        let remembered = LastViews.wasOnStage(snapshot.documentID) && standsOnStage
        view = ViewSwitch.first(staged: remembered || (currentPacket.map(ViewStage.opensOnStage) ?? true))
        setSelectionDirectly(SelectionState())
    }

    func restingPlace(for shape: BoundingBox3d) -> SIMD3<Double> {
        RestingPlace.offset(for: shape, among: currentPacket?.instances.filter(\.viewportVisible).map(\.worldBounds) ?? [])
    }

    /// Stands a new shape on the ground, beside what is already there. Its finish comes from the look, so it gets no material.
    /// Until a look is chosen the command stays as it is, and scripts always say themselves where a shape goes.
    /// What hangs on something that is deleted lets go in the same step.
    func settled(_ command: DocumentCommand) -> DocumentCommand {
        let command = HairMotion.settling(releasing(command), in: committedSnapshot)
        guard BeautifulView.shared.look != nil,
              case .addPrimitive(let name, let kind, let transform, let collection, _, let object, let mesh) = command, transform == .identity,
              let shape = try? kind.makeMesh(id: mesh) else { return command }
        var place = transform
        place.translation = restingPlace(for: shape.bounds)
        return .addPrimitive(name: name, kind: kind, transform: place, collectionID: collection, materialID: nil, objectID: object, meshID: mesh)
    }
}
