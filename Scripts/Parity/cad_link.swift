import AppKit
@testable import MacPoly
import PolyCore

@main @MainActor
struct CADLinkProbe {
    struct Return: Decodable {
        struct Edit: Decodable {
            let id: UUID
            let finish: CADLink.Finish?
            let positions: [Double]?
        }
        let linkID, revision: UUID
        let edits: [Edit]
    }

    static func settle(_ desk: CADLinkDesk) async throws {
        for _ in 0..<1000 {
            if !desk.busy { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw PolyCoreError.invalidOperation("The link did not finish loading.")
    }

    static func main() async throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_ISOLATED_DEFAULTS"] == "1",
              CommandLine.arguments.count == 2 else { exit(2) }
        NSApplication.shared.setActivationPolicy(.prohibited)
        let menu = MainMenuBuilder.buildMainMenu(appDelegate: AppDelegate())
        precondition(menu.items.compactMap(\.submenu).first { $0.title == "File" }?.items.contains {
            $0.action == #selector(MacPolyDocumentController.openCADLink(_:))
        } == true)
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let file = root.appendingPathComponent("Control.cadlink")
        let output = root.appendingPathComponent("Control.cadreturn")
        let link = UUID(), first = UUID(), second = UUID(), shell = UUID(), pad = UUID()
        func publish(_ revision: UUID, height: Int) throws {
            let payload = """
            {"version":1,"linkID":"\(link)","revision":"\(revision)","units":"mm","up":"Z",
             "parts":[
               {"id":"\(shell)","name":"Shell","editable":false,"positions":[0,0,0,10,0,0,0,10,0,0,0,10],
                "indices":[0,2,1,0,1,3,0,3,2,1,2,3],
                "finish":{"color":[0.2,0.6,0.7],"metallic":0.1,"roughness":0.4,"opacity":1}},
               {"id":"\(pad)","name":"Pad","editable":true,"positions":[20,0,0,30,0,0,20,10,0,20,0,\(height)],
                "indices":[0,2,1,0,1,3,0,3,2,1,2,3],
                "finish":{"color":[0.1,0.5,0.6],"metallic":0.1,"roughness":0.4,"opacity":1},
                "sculpt":{"axis":[0,0,1],"weights":[0,0,0,1],"limitMM":1,"basis":[0,0,0,0,0,0,0,0,0,0,0,0,0.1,0.2,0.3,0.4]}}
             ],"frames":[{"time":0,"poses":[]},{"time":1,"poses":[
               {"id":"\(pad)","matrix":[1,0,0,0,0,1,0,0,0,0,1,0,10,0,0,1]}]}]}
            """
            try Data(payload.utf8).write(to: file, options: .atomic)
        }
        let editor = DocumentEditorState(initialSnapshot: .makeEmpty(name: "Test"))
        let desk = CADLinkDesk(editor: editor)
        defer { desk.close() }
        try publish(first, height: 10)
        desk.load(file)
        try await settle(desk)
        precondition(!desk.failed && editor.snapshot.cadLink?.revision == first, desk.message)
        precondition(editor.activeClip?.tracks.count == 2)
        let initialFrame = editor.currentFrame
        editor.togglePlayback()
        precondition(!desk.ready)
        for _ in 0..<100 {
            if editor.currentFrame != initialFrame { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        editor.stopPlayback()
        precondition(editor.currentFrame != initialFrame && desk.ready)
        let finish = CADLink.Finish(color: [0.8,0.5,0.1], metallic: 0.8, roughness: 0.5, opacity: 1)
        let controls = [-1.0,0.5,1.0,-0.5]
        desk.preview { try editor.committedSnapshot.cadSculptCommand(id: pad, controlsMM: controls) }
        let visible = try editor.snapshot.cadSculptControls(id: pad)
        let saved = try editor.committedSnapshot.cadSculptControls(id: pad)
        precondition(desk.previewing && visible == controls && saved == nil && editor.history.undoCount == 1)
        desk.cancelPreview()
        let reverted = try editor.snapshot.cadSculptControls(id: pad)
        precondition(!editor.hasActivePreview && reverted == nil)
        desk.preview { try editor.committedSnapshot.cadFinishCommand(id: shell, finish: finish) }
        let appearance = try editor.snapshot.cadFinish(id: shell)
        precondition(appearance.metallic == 0.8 && desk.previewing)
        desk.commit({ try editor.committedSnapshot.cadFinishCommand(id: shell, finish: finish) }, success: "Finish")
        precondition(!desk.failed, desk.message)
        desk.commit({ try editor.committedSnapshot.cadSculptCommand(id: shell, amountMM: 0.5) }, success: "Sculpt")
        precondition(desk.failed && editor.history.undoCount == 2)
        desk.commit({ try editor.committedSnapshot.cadSculptCommand(id: pad, amountMM: 0.5) }, success: "Sculpt")
        precondition(!desk.failed, desk.message)
        try publish(second, height: 14)
        await desk.checkSource()
        precondition(!desk.busy && editor.snapshot.cadLink?.revision == first)
        desk.watching = true
        await desk.checkSource()
        try await settle(desk)
        precondition(!desk.failed && editor.snapshot.cadLink?.revision == second, desk.message)
        await desk.checkSource()
        precondition(!desk.busy && editor.history.undoCount == 4)
        do {
            try desk.writeReturn(to: file)
            preconditionFailure("Source overwrite")
        } catch {}
        try desk.writeReturn(to: output)
        let result = try JSONDecoder().decode(Return.self, from: Data(contentsOf: output))
        precondition(result.linkID == link && result.revision == second && result.edits.count == 2)
        let fixed = result.edits.first { $0.id == shell }
        precondition(fixed?.finish?.metallic == 0.8 && fixed?.positions == nil)
        precondition(result.edits.first { $0.id == pad }?.positions?.last == 14.5)
        editor.performUndo()
        await desk.checkSource()
        precondition(editor.snapshot.cadLink?.revision == first && !desk.busy)
        desk.watching = false
        var opened = false
        desk.openPreview = { opened = true }
        let review = try editor.snapshot.cadReturnData()
        precondition(!desk.hasExistingLights)
        desk.studio(.hero)
        try await settle(desk)
        precondition(opened && !desk.failed && editor.snapshot.hasCADStudio, desk.message)
        precondition(desk.hasExistingLights)
        let staged = try editor.snapshot.cadReturnData()
        precondition(staged == review)
        editor.performUndo()
        precondition(!editor.snapshot.hasCADStudio && !desk.hasExistingLights)
        print("Verified File menu, studio setup and preview request, motion playback, finish and four-corner previews, local watch, scoped refresh, undo, part protection and reviewed return data.")
    }
}
