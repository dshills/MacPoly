import SwiftUI
import PolyStorage

// MARK: - Startup Recovery Dialog (DOC-04)

public struct RecoveryDialogView: View {
    @State var recoverableItems: [RecoverableDocumentInfo]
    public let onOpenRecoveredCopy: (RecoverableDocumentInfo) -> Void
    public let onDiscard: (RecoverableDocumentInfo) -> Void
    public let onDismiss: () -> Void

    public init(
        recoverableItems: [RecoverableDocumentInfo],
        onOpenRecoveredCopy: @escaping (RecoverableDocumentInfo) -> Void,
        onDiscard: @escaping (RecoverableDocumentInfo) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self._recoverableItems = State(initialValue: recoverableItems)
        self.onOpenRecoveredCopy = onOpenRecoveredCopy
        self.onDiscard = onDiscard
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.counterclockwise.circle.fill")
                    .font(.title)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Recover Unsaved Work")
                        .font(.headline)
                    Text("MacPoly found verified recovery checkpoints from an earlier session. Recovered documents always open as new unsaved copies without overwriting originals.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            List(recoverableItems, id: \.checkpointURL) { item in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(item.documentName)
                                .font(.body.weight(.semibold))
                            if item.isUntitled {
                                Text("Untitled")
                                    .font(.caption2)
                                    .padding(.horizontal, 5)
                                    .background(Color.secondary.opacity(0.2), in: Capsule())
                            }
                        }
                        Text("Revision \(item.revision) · Checkpoint #\(item.checkpointSequence) · \(item.timestamp.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if let reason = item.newerCheckpointUnavailable {
                            Label("A newer checkpoint could not be read. This copy is older.", systemImage: "exclamationmark.triangle")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .help(reason)
                        } else if item.fellBackFromCorruptCheckpoint {
                            Label("The newest checkpoint was damaged. This copy is older.", systemImage: "checkmark.shield")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    }

                    Spacer()

                    Button("Discard", role: .destructive) {
                        onDiscard(item)
                        recoverableItems.removeAll { $0.documentID == item.documentID }
                        if recoverableItems.isEmpty { onDismiss() }
                    }
                    .controlSize(.small)
                    // Discard retires the entire document, including any unreadable newer copy.
                    .disabled(item.newerCheckpointUnavailable != nil)
                    .accessibilityIdentifier("macpoly.recovery.discard.\(item.documentName)")

                    Button("Open Recovered Copy") {
                        onOpenRecoveredCopy(item)
                        recoverableItems.removeAll { $0.documentID == item.documentID }
                        if recoverableItems.isEmpty { onDismiss() }
                    }
                    .buttonStyle(.studioPrimary)
                    .controlSize(.small)
                    .accessibilityIdentifier("macpoly.recovery.open.\(item.documentName)")
                }
                .padding(.vertical, 4)
            }
            .listStyle(.bordered)
            .frame(minHeight: 180)

            HStack {
                Spacer()
                Button("Close") { onDismiss() }
            }
        }
        .padding(16)
        .frame(width: 620, height: 360)
        .accessibilityIdentifier("macpoly.recovery.dialog")
    }
}
