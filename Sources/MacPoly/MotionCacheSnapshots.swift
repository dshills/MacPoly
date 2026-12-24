#if DEBUG
import AppKit
import PolyCore
import PolyEvaluation
import PolyExchange
import SwiftUI

/// Pictures of the Recorded Motion section: nothing yet, a motion that plays, a file that does not fit, and one in the real window.
@MainActor
extension InterfacePicture {
    private static var motionDocuments: [MacPolyDocument] = []

    private static func imported() throws -> (DocumentEditorState, ObjectID) {
        let file = URL(fileURLWithPath: "Fixtures/Parity/usd/motion.usda"), document = MacPolyDocument(imported: try SceneImportSettings().read(file).snapshot)
        motionDocuments.append(document)
        let state = document.editorState
        guard let body = state.snapshot.objects.values.first(where: { $0.kind.meshData?.skinBinding != nil }) else { throw CocoaError(.featureUnsupported) }
        select(body.id, in: state)
        return (state, body.id)
    }

    private static func select(_ id: ObjectID, in state: DocumentEditorState) {
        var chosen = SelectionState()
        (chosen.selectedObjectIDs, chosen.activeObjectID) = ([id], id)
        state.setSelectionDirectly(chosen)
    }

    static var recordedMotion: [InterfacePicture] {
        [false, true].map { light in
            InterfacePicture("motion-cache" + (light ? "-light" : ""), size: NSSize(width: 1100, height: 460), appearance: light ? .light : .dark, settle: 3000) { controller in
                UserPreferences.shared.defaults.set(true, forKey: "macpoly.section.open.macpoly.inspector.motionCache")
                motionDocuments = []
                let palette = UserPreferences.shared.appearance.palette(scheme: light ? .light : .dark)
                let plain = try imported(), playing = try imported(), wrong = try imported()
                let motion = try MotionRecording(playing.0.committedSnapshot, objectID: playing.1).motion()
                playing.0.commit(MeshCache(motion: motion, name: "Recorded from Body").command(for: playing.1, in: playing.0.committedSnapshot))
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("Walk.pc2")
                defer { try? FileManager.default.removeItem(at: file) }
                // A file with one point fits no shape.
                var bytes = Data("POINTCACHE2\0".utf8)
                for value in [Int32(1), 1] { withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) } }
                for value in [Float(0), 1] { withUnsafeBytes(of: value.bitPattern.littleEndian) { bytes.append(contentsOf: $0) } }
                withUnsafeBytes(of: Int32(1).littleEndian) { bytes.append(contentsOf: $0) }
                bytes.append(Data(count: 12))
                try bytes.write(to: file)
                wrong.0.openMotionFile(file, for: wrong.1)
                try await Task.sleep(for: .milliseconds(500))
                let states = [plain, playing, wrong]
                let host = NSHostingController(rootView: HStack(alignment: .top, spacing: 10) {
                    ForEach(states.indices, id: \.self) { index in
                        if let object = states[index].0.snapshot.objects[states[index].1] {
                            MotionCacheSection(editor: states[index].0, object: object).font(.system(size: 12)).frame(width: 320).padding(10)
                        }
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                .environment(\.studioColors, palette).tint(palette.accent).background(palette.sidebar))
                let window = NSWindow(contentViewController: host)
                window.styleMask = [.borderless]
                window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
                window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 20, y: InterfaceSnapshots.origin.y + 10, width: 1050, height: 400), display: true)
                window.isReleasedWhenClosed = false
                window.orderFront(nil)
            }
        }
    }
}
#endif
