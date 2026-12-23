import AppKit
import Observation
import PolyCore
import PolyEvaluation
import PolyMetal

/// Which stage the canvas shows. Kept with the app's preferences, never in a project.
/// Nothing is chosen yet, so every canvas keeps the plain view.
@MainActor
@Observable
final class BeautifulView {
    static let shared = BeautifulView(defaults: UserPreferences.shared.defaults)
    private static let key = "macpoly.viewport.stageLook"
    @ObservationIgnored private let defaults: UserDefaults

    var look: StageLook? {
        didSet { defaults.set(look?.rawValue, forKey: Self.key) }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        look = defaults.string(forKey: Self.key).flatMap(StageLook.init(rawValue:))
    }

    /// Sets the stage for one canvas and quiets the marks that would spoil it.
    func dress(_ renderer: MetalViewportRenderer, overlays: inout ViewportOverlayContext, packet: RenderPacket?, isDark: Bool) {
        guard let look, let packet else { renderer.stage = nil; return }
        renderer.stage = ViewStage(look: look, isDark: isDark, grid: overlays.options.showGrid ? 0.35 : 0)
        guard renderer.showsStage(for: packet) else { return }
        // The ground has its own grid.
        overlays.options.showGrid = false
        overlays.options.showAxes = false
        overlays.show3DCursor = false
        overlays.sceneIcons.removeAll { !$0.isSelected }
        // Selected copies of a procedural object still use the older outline.
        overlays.options.showOutlines = overlays.options.showOutlines && packet.instanceBatches.contains { $0.prototype.isActive || $0.prototype.isSelected }
    }
}
