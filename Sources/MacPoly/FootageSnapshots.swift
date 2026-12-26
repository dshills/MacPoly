#if DEBUG
import AppKit
import PolyCore
import PolyEvaluation
import SwiftUI

/// The window "Match Video" with a clip that MACPOLY_FOOTAGE names. Without one there are only the empty pictures.
@MainActor
extension InterfacePicture {
    private static func expect(_ condition: Bool, _ what: String) throws {
        guard condition else { throw CheckFailure(description: "Check failed: \(what)") }
        print("CHECKED \(what)")
    }

    /// The window of the picture before, which would stay in front.
    private static var last: NSWindow?

    private static func show(_ model: FootageMatchModel, light: Bool) {
        let host = NSHostingController(rootView: FootageMatchView(model: model) {}), window = NSWindow(contentViewController: host)
        window.styleMask = [.borderless]
        window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        let size = host.sizeThatFits(in: NSSize(width: 760, height: 900))
        window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 10, width: size.width, height: size.height), display: true)
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        last = window
    }

    private static func footage(_ name: String, light: Bool, _ prepare: @escaping @MainActor (FootageMatchModel, DocumentEditorState) async throws -> Bool) -> InterfacePicture {
        InterfacePicture("footage-\(name)" + (light ? "-light" : ""), size: NSSize(width: 1024, height: 700), appearance: light ? .light : .dark, settle: 1200) { controller in
            let state = controller.macPolyDocument.editorState, model = FootageMatchModel(state)
            last?.orderOut(nil)
            if try await prepare(model, state) { show(model, light: light) }
        }
    }

    /// The clip, read to its end. Nil when none was named.
    private static func matched(_ model: FootageMatchModel) async throws -> Bool {
        guard let path = ProcessInfo.processInfo.environment["MACPOLY_FOOTAGE"] else { return false }
        model.read(URL(fileURLWithPath: path))
        // A checked build follows points much more slowly than the app that people use.
        for _ in 0..<20 where model.watching != nil { try? await wait("the match") { model.watching == nil } }
        try expect(model.match != nil && model.placed != nil, "a clip with a floor: \(model.problem ?? "")")
        try await wait("a picture of the clip") { model.picture != nil }
        // Moving quickly through the clip ends with the picture that was asked for last.
        let first = model.picture
        for frame in model.frames.prefix(12) { model.frame = frame }
        try await wait("a newer picture") { model.picture !== first }
        model.frame = model.frames.lowerBound + model.frames.count / 2
        try await wait("the middle picture") { !model.isShowingOlder }
        return true
    }

    /// The way of a video that was dropped on the window.
    private static func dropped(_ controller: StudioWindowController) async throws {
        controller.presentMatchVideo(source: ProcessInfo.processInfo.environment["MACPOLY_FOOTAGE"].map { URL(fileURLWithPath: $0) })
        try await wait("the sheet") { controller.window?.attachedSheet != nil }
        try await Task.sleep(for: .seconds(12))
    }

    static let footage: [InterfacePicture] = [false, true].flatMap { light in
        [
            footage("empty", light: light) { _, _ in true },
            footage("following", light: light) { model, _ in
                guard let path = ProcessInfo.processInfo.environment["MACPOLY_FOOTAGE"] else { return false }
                model.read(URL(fileURLWithPath: path))
                try await wait("the first points") { (model.watching?.places.count ?? 0) > 20 && model.watching?.picture != nil }
                return true
            },
            footage("floor", light: light) { model, _ in try await matched(model) },
            footage("size", light: light) { model, state in
                guard try await matched(model), let match = model.match else { return false }
                let w = Double(match.width), h = Double(match.height)
                model.tool = .size
                model.measure(from: [w * 0.4, h * 0.8], to: [w * 0.62, h * 0.8], isDone: true)
                try expect(model.line != nil && model.isMeasured, "a measured line: \(model.problem ?? "")")
                model.size(1.6)
                guard let line = model.line, let now = model.measured(line.0, frame: line.frame) else { throw CheckFailure(description: "No length") }
                try expect(abs(now - 1.6) < 1e-6, "the length that was typed")
                let before = state.committedSnapshot
                try expect(model.setUp(), "a scene: \(model.problem ?? "")")
                try expect(state.committedSnapshot.objects.count == before.objects.count + 1 && state.editorCamera.activeSceneCameraID != nil, "a camera to look through")
                state.performUndo()
                try expect(state.committedSnapshot.objects.count == before.objects.count, "one undo step")
                return true
            }
        ]
    } + [
        InterfacePicture("footage-sheet", size: NSSize(width: 1024, height: 700), appearance: .dark, settle: 900) { controller in
            last?.orderOut(nil)
            try await dropped(controller)
        },
        // The scene after one click, with a box that stands on the floor of the video.
        InterfacePicture("footage-scene", size: NSSize(width: 1440, height: 900), appearance: .dark, settle: 2500) { controller in
            let state = controller.macPolyDocument.editorState, model = FootageMatchModel(state)
            last?.orderOut(nil)
            guard try await matched(model) else { return }
            try expect(model.setUp(), "a scene: \(model.problem ?? "")")
        }
    ]
}
#endif
