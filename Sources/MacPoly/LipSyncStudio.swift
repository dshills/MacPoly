import AppKit
import PolyExchange
import PolyCore
import SwiftUI
import UniformTypeIdentifiers

extension StudioWindowController {
    @objc public func lipSyncAction(_ sender: Any?) {
        guard let window, window.attachedSheet == nil, state.personMayEdit() else { return }
        guard let body = state.activeObject,
              body.kind.meshData?.shapeKeys.contains(where: { $0.name == "jawOpen" }) == true else {
            state.reportTransientError("Select the character’s body with an editable jawOpen shape.")
            return
        }
        let sheet = NSWindow()
        sheet.title = "Lip Sync"
        sheet.styleMask = [.titled]
        sheet.contentViewController = NSHostingController(rootView: LipSyncStudio(editor: state, object: body) { [weak window, weak sheet] in
            if let sheet { window?.endSheet(sheet) }
        })
        window.beginSheet(sheet)
    }
}

private struct LipSyncStudio: View {
    let editor: DocumentEditorState
    let object: SceneObject
    let close: () -> Void
    @State private var rows = SpeechCues.example
    @State private var separate = true
    @State private var busy = false
    @State private var problem: String?
    @State private var voice: String?

    private var target: AnimationClip? { separate ? nil : editor.activeClip }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Lip Sync · " + object.name, systemImage: "waveform").font(.title2.bold())
            if let clip = editor.activeClip {
                Picker("Add to", selection: $separate) {
                    Text("New clip · 24 fps").tag(true)
                    Text("\(clip.name) · frames \(clip.startFrame)…\(clip.endFrame)").tag(false)
                }
                .disabled(busy || voice != nil)
            } else { Text("New dialogue clip · 24 fps") }
            HStack {
                Button("Read recording…", systemImage: "waveform") { chooseAudio() }
                Button("Example") {
                    voice = nil
                    rows = SpeechCues.example
                    problem = nil
                }
                if busy { ProgressView().controlSize(.small) }
            }.disabled(busy)
            Text(voice.map { "Jaw timing from \($0). Audio stays outside the project. Add sounds below for lip shape." }
                 ?? "Type or paste one frame and sound per line. Add an optional strength from 0 to 1.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $rows).font(.system(.body, design: .monospaced)).frame(height: 176)
                .border(.secondary.opacity(0.25)).disabled(busy)
                .accessibilityLabel("Speech cues").accessibilityIdentifier("macpoly.speech.cues")
                .onChange(of: rows) { problem = nil }
            Text("AA opens the jaw, IY spreads the lips, UW rounds them and M closes them. REST holds silence. Frame numbers are absolute.")
                .fixedSize(horizontal: false, vertical: true)
            if let cues = try? SpeechCues(rows) {
                chart(cues)
                Text("\(cues.cues.count) cues").font(.caption).foregroundStyle(.secondary)
            }
            if let problem { Text(problem).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Add Mouth Keys") { add() }.buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("macpoly.speech.apply")
            }.disabled(busy)
        }
        .onChange(of: separate) { problem = nil }
        .padding(22).frame(width: 458)
    }

    private func chart(_ sheet: SpeechCues) -> some View {
        VStack(alignment: .leading) {
            Canvas { context, size in
                guard let first = sheet.cues.first, let last = sheet.cues.last else { return }
                let span = Double(max(1, last.frame - first.frame))
                for (i, color) in [Color.teal, .orange, .purple].enumerated() {
                    var path = Path()
                    for cue in sheet.cues {
                        let x = size.width * Double(cue.frame - first.frame) / span
                        let y = size.height * (1 - cue.weights[i])
                        if path.isEmpty { path.move(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    context.stroke(path, with: .color(color), lineWidth: 2)
                }
            }.frame(height: 44)
            HStack {
                Text("Jaw").foregroundStyle(.teal)
                Text("Spread").foregroundStyle(.orange)
                Text("Round").foregroundStyle(.purple)
            }.font(.caption.bold())
        }
    }

    private func chooseAudio() {
        let panel = NSOpenPanel()
        panel.title = "Choose a voice recording up to one minute"
        panel.allowedContentTypes = [.audio]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let start = target?.startFrame ?? 0, fps = target?.preciseFPS ?? 24
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                rows = try await Task.detached(priority: .userInitiated) {
                    try DialogueRecording.cues(from: url, start: start, fps: fps)
                }.value
                voice = url.lastPathComponent
            } catch { problem = error.localizedDescription }
        }
    }

    private func add() {
        do {
            let sheet = try SpeechCues(rows)
            let action = try editor.snapshot.lipSyncCommand(sheet, on: object.id, clipID: target?.id)
            if editor.isPlaying { editor.stopPlayback() }
            guard editor.commit(action) else { problem = "No changes were made. Check the active character and animation."; return }
            if let peak = sheet.cues.max(by: { $0.weights.x < $1.weights.x }) { editor.currentFrame = peak.frame }
            close()
        } catch { problem = error.localizedDescription }
    }
}
