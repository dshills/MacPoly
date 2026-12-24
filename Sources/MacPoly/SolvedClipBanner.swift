import SwiftUI
import PolyCore

/// Says why the keys or strips on show cannot be changed, with the ways to go on.
struct KeyRefusalBanner: View {
    let editor: DocumentEditorState

    private var clip: AnimationClip? {
        editor.timeline.tab == .strips ? editor.activeClip : TimelineSource.keys(editor)?.clip
    }

    var body: some View {
        if let clip, let reason = editor.snapshot.keyEditRefusal(clipID: clip.id) {
            HStack(spacing: 8) {
                Image(systemName: "lock.fill").font(.system(size: 11.5)).foregroundStyle(.orange).accessibilityHidden(true)
                Text(reason).font(.system(size: 12)).lineLimit(2).fixedSize(horizontal: false, vertical: true).help(reason)
                    .accessibilityIdentifier("macpoly.solved.reason")
                Spacer(minLength: 8)
                if editor.snapshot.isSolvedClip(clip.id) {
                    HStack(spacing: 8) {
                        let source = editor.snapshot.sourceClip(ofSolved: clip.id)
                        if let source {
                            Button("Edit Source Animation") { editor.editSourceAnimation(of: clip.id) }
                                .buttonStyle(.studioPrimary)
                                .help("Opens ‘\(source.name)’. Simulate again to see your changes with physics.")
                                .accessibilityIdentifier("macpoly.solved.editSource")
                        }
                        Button("Make Editable Copy") { editor.makeEditableCopy(of: clip.id) }
                            .help(["Keeps this motion as keys that no run replaces.", editor.snapshot.editableCopyNote(of: clip.id)].compactMap { $0 }.joined(separator: " "))
                            .accessibilityIdentifier("macpoly.solved.makeCopy")
                    }
                    .fixedSize()
                }
            }
            .controlSize(.small)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.14))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("macpoly.solved")
        }
    }
}

@MainActor
extension DocumentEditorState {
    func editSourceAnimation(of clipID: ClipID) {
        guard let source = snapshot.sourceClip(ofSolved: clipID) else {
            return reportTransientError("Physics started without an animation here. Make an editable copy instead.")
        }
        var settings = snapshot.renderSettings
        settings.activeClipID = source.id
        stopPlayback()
        _ = commit(.updateRenderSettings(settings))
    }

    func makeEditableCopy(of clipID: ClipID) {
        do {
            let note = snapshot.editableCopyNote(of: clipID)
            let next = try snapshot.editableCopyCommand(of: clipID)
            stopPlayback()
            guard commit(next.command) else { return }
            statusBannerMessage = ["You are now editing ‘\(next.clip.name)’.", note].compactMap { $0 }.joined(separator: " ")
        } catch { reportTransientError(error.localizedDescription) }
    }
}
