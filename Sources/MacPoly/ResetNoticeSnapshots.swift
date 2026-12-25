#if DEBUG
import AppKit
import PolyCore
import PolyEvaluation
import PolyJobs
import PolyMetal
import SwiftUI

/// Pictures and checks of what a person reads after a reset of the graphics chip. All losses are staged and nothing is traced.
@MainActor
extension InterfacePicture {
    static var resetNotices: [InterfacePicture] {[
        InterfacePicture("reset-model", size: NSSize(width: 1024, height: 700)) { _ in try await checkModel() },
        window("reset-photo", staged: .waiting, light: false) { state in photo(state) },
        window("reset-photo-light", staged: .waiting, light: true) { state in photo(state) },
        window("reset-photo-failed", staged: .givenUp, light: true) { state in photo(state) },
        window("reset-compare", staged: .waiting, light: false) { state in AnyView(RenderCompareSheetView(editorState: state)) },
        window("reset-compare-failed", staged: .givenUp, light: true) { state in AnyView(RenderCompareSheetView(editorState: state)) },
        window("reset-compositing", staged: .waiting, light: false, size: NSSize(width: 1200, height: 800)) { state in canvas(state, light: false) },
        window("reset-compositing-light", staged: .waiting, light: true, size: NSSize(width: 1200, height: 800)) { state in canvas(state, light: true) },
        window("reset-preview", staged: .waiting, light: true, size: NSSize(width: 500, height: 320)) { state in
            state.renderEngine = .raster // The quick picture, so that nothing is traced here.
            let session = QuickRenderSession(editor: state)
            Task {
                for _ in 0..<100 where session.result == nil { try? await Task.sleep(for: .milliseconds(100)) }
                session.resetNotice.hear(.repeating)
            }
            return AnyView(QuickRenderPreview(editor: state, session: session))
        },
        InterfacePicture("reset-job", size: NSSize(width: 1440, height: 900), appearance: .dark, stage: .render) { try await job($0) },
        InterfacePicture("reset-job-small", size: NSSize(width: 1024, height: 700), appearance: .light, stage: .render) { try await job($0) },
        InterfacePicture("reset-live", size: NSSize(width: 1440, height: 900), appearance: .light) { try await live($0) },
        InterfacePicture("reset-live-small", size: NSSize(width: 1024, height: 700), appearance: .dark) { try await live($0) },
        InterfacePicture("reset-live-render", size: NSSize(width: 1024, height: 700), appearance: .light, stage: .render) { try await live($0) },
    ]}

    /// The canvas on the quick picture, so that nothing is traced here.
    @MainActor private static func canvas(_ state: DocumentEditorState, light: Bool) -> AnyView {
        state.renderEngine = .raster
        let session = state.compositing
        Task {
            for _ in 0..<100 where session.picture == nil || session.isWorking { try? await Task.sleep(for: .milliseconds(100)) }
            session.resetNotice.hear(.repeating)
        }
        return AnyView(CompositeEditor(editor: state) {}.environment(\.studioColors, state.preferences.appearance.palette(scheme: light ? .light : .dark)))
    }

    @MainActor private static func photo(_ state: DocumentEditorState) -> AnyView {
        let desk = StudioPhotoDesk(editor: state)
        desk.takePhoto(copyToClipboard: true)
        return AnyView(PhotoPanel(desk: desk).environment(\.studioColors, state.preferences.appearance.palette(scheme: state.preferences.appearance == .light ? .light : .dark)))
    }

    /// A view in a window of its own, as sheets and panels need a place that nothing off screen has.
    private static func window(_ name: String, staged: GraphicsResetNotice.Staged, light: Bool, size: NSSize? = nil,
                               _ content: @escaping @MainActor (DocumentEditorState) -> AnyView) -> InterfacePicture {
        InterfacePicture(name, size: NSSize(width: 1240, height: 860), appearance: light ? .light : .dark, settle: 2500) { controller in
            let state = controller.macPolyDocument.editorState
            GraphicsResetNotice.staged = staged
            let colors = state.preferences.appearance.palette(scheme: light ? .light : .dark)
            let host = NSHostingController(rootView: content(state).background(colors.sidebar))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
            try await Task.sleep(for: .milliseconds(1200))
            let fits = size ?? host.sizeThatFits(in: NSSize(width: 1200, height: 800))
            window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 20, y: InterfaceSnapshots.origin.y + 20,
                                   width: min(1200, fits.width), height: min(800, fits.height)), display: true)
        }
    }

    private struct Repeating: FrameRenderBackend {
        let rendererBuild = RenderJobRequest.defaultRendererBuild
        func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int, transparentBackground: Bool) throws -> Data {
            GraphicsResetReport.stage(.repeating)
            for _ in 0..<150 where !Task.isCancelled { Thread.sleep(forTimeInterval: 0.1) }
            throw RenderJobError.cancelled
        }
    }

    @MainActor private static func job(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState, manager = RenderJobManager.shared
        manager.cancelAll()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let request = RenderJobRequest(snapshot: state.committedSnapshot, target: .singleFrame(frame: 0, outputURL: folder.appendingPathComponent("Reset.png")),
                                       documentName: "Reset")
        let id = try await manager.queue.submit(request, backend: Repeating())
        for _ in 0..<50 where manager.resetNotices[id]?.isShown != true { try await Task.sleep(for: .milliseconds(100)) }
        try check(manager.resetNotices[id]?.isShown == true, "a job shows that it repeats lost work")
    }

    /// The first attempts are lost. The picture is taken in the pause before the last ones.
    @MainActor private static func live(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState
        func canvases(_ view: NSView) -> [ViewportMTKView] { ((view as? ViewportMTKView).map { [$0] } ?? []) + view.subviews.flatMap(canvases) }
        guard let canvas = controller.window?.contentView.map(canvases)?.first else { throw CheckFailure(description: "no canvas") }
        canvas.renderer.loseEveryTrace()
        if state.workspace == .render { state.renderEngine = .pathTracer } else { state.shadingMode = .pathTraced }
        state.reevaluateScene()
        for _ in 0..<100 where !state.tracingReset.isShown { try await Task.sleep(for: .milliseconds(50)) }
        try check(state.tracingReset.isShown && !state.tracingStopped, "the view says that it goes on")
        for _ in 0..<150 where !state.tracingStopped { try await Task.sleep(for: .milliseconds(100)) }
        try check(state.tracingStoppedByResets && !state.tracingReset.isShown, "after the last attempt only the advice is left")
        if state.workspace == .render { state.renderEngine = .pathTracer } else { state.shadingMode = .pathTraced }
        try await Task.sleep(for: .milliseconds(600))
        try check(!state.tracingStopped && state.tracingReset.isShown, "choosing Ray Traced again tries again")
    }

    /// What the line says, when, and for how long.
    @MainActor private static func checkModel() async throws {
        let speak = GraphicsResetNotice.say
        defer { GraphicsResetNotice.say = speak }
        var said: [String] = []
        GraphicsResetNotice.say = { said.append($0) }
        let notice = GraphicsResetNotice(readingTime: .milliseconds(300))
        let first = notice.begin()
        first(.repeating)
        first(.repeating)
        first(.caughtUp)
        try await Task.sleep(for: .milliseconds(100))
        try check(notice.isShown, "the line stays long enough to be read")
        try await Task.sleep(for: .milliseconds(500))
        try check(!notice.isShown, "it goes away by itself")
        first(.repeating)
        try await Task.sleep(for: .milliseconds(50))
        try check(notice.isShown && said == [GraphicsResetNotice.picture], "VoiceOver says it once for each picture")
        let second = notice.begin()
        first(.repeating)
        try await Task.sleep(for: .milliseconds(50))
        try check(!notice.isShown, "an earlier picture no longer counts")
        second(.repeating)
        try await Task.sleep(for: .milliseconds(50))
        try check(notice.isShown && said.count == 2, "the next picture may say it again")
        notice.end()
        try check(!notice.isShown, "it goes when the picture is done")
        let live = GraphicsResetNotice(GraphicsResetNotice.liveView, isLive: true, readingTime: .zero)
        for _ in 0..<2 { live.hear(.repeating); live.hear(.caughtUp) }
        try check(said.count == 4, "in the live view each reset is news")
    }
}
#endif
