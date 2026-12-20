import AppKit
import PolyCore
import SwiftUI

struct InfoReportsView: View {
    let editor: DocumentEditorState
    let showDiagnostic: () -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var searchFocused: Bool
    @State private var query = ""
    @State private var scope = SessionReportFilter.all
    @State private var selected: UUID?
    @State private var review: SessionReplayReview?
    @State private var status = ""
    @State private var clearing = false

    private var log: SessionReportLog { editor.sessionReports }
    private var rows: [SessionReport] { log.search(query,filter:scope) }

    var body: some View {
        let matches = rows
        let current = matches.first { $0.id == selected }
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("Info & Reports").font(.title2.bold())
                Text("\(matches.count) of \(log.entries.count)").foregroundStyle(.secondary)
                Spacer()
                Button("Copy Results") { copy(matches) }.disabled(matches.isEmpty)
                    .accessibilityIdentifier("macpoly.info.copyResults")
                Button("Clear…") { clearing = true }.disabled(log.entries.isEmpty || review != nil)
                    .accessibilityIdentifier("macpoly.info.clear")
            }
            HStack {
                TextField("Search operations, codes or object IDs",text:$query)
                    .accessibilityLabel("Search reports")
                    .accessibilityIdentifier("macpoly.info.search")
                    .focused($searchFocused)
                    .onSubmit { searchFocused = false }
                Picker("Show",selection:$scope) {
                    ForEach(SessionReportFilter.allCases,id:\.self) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }.frame(width:185)
                .accessibilityIdentifier("macpoly.info.filter")
            }
            ScrollViewReader { proxy in
                List(matches,selection:$selected) { entry in
                    InfoReportRow(entry:entry).tag(entry.id).id(entry.id)
                }
                .accessibilityLabel("Chronological session reports")
                .accessibilityIdentifier("macpoly.info.list")
                .overlay {
                    if matches.isEmpty {
                        Text(log.entries.isEmpty ? "Edits and scene diagnostics will appear here." : "No matching reports.")
                            .foregroundStyle(.secondary)
                    }
                }
                .onAppear {
                    if let last = matches.last {
                        selected = last.id
                        proxy.scrollTo(last.id,anchor:.bottom)
                    }
                    searchFocused = true
                }
                .onChange(of:matches.last?.id) { _,id in
                    if !matches.contains(where: { $0.id == selected }) {
                        selected = id
                        if let id { proxy.scrollTo(id,anchor:.bottom) }
                    }
                }
            }
            .frame(minHeight:150)
            .onChange(of:selected) { _,_ in review = nil; status = "" }
            .onChange(of:query) { _,_ in review = nil; selected = matches.first?.id }
            .onChange(of:scope) { _,_ in review = nil; selected = matches.first?.id }

            if let current {
                Divider()
                if let review, review.reportID == current.id {
                    Text("Review replay · one undo step").font(.headline)
                    details(review.explanation)
                    HStack {
                        Button("Cancel Replay") { self.review = nil; status = "" }
                            .accessibilityIdentifier("macpoly.info.cancelReplay")
                        Spacer()
                        Button("Apply Replay") { apply(review) }
                            .accessibilityIdentifier("macpoly.info.applyReplay")
                    }
                } else {
                    details(current.copyText)
                    HStack {
                        Button("Copy Selected") { copy([current]) }
                            .accessibilityIdentifier("macpoly.info.copySelected")
                        Button("Reveal") { reveal(current) }
                            .help("Show the affected object or active diagnostic in the editor.")
                            .disabled(current.objectID == nil && current.diagnosticID == nil)
                            .accessibilityIdentifier("macpoly.info.reveal")
                        Spacer()
                        if !current.supportsReplay { Text("Report only").foregroundStyle(.secondary) }
                        Button("Review Replay…") { prepare(current) }
                            .disabled(!current.supportsReplay)
                            .help("Check targets and parameters before committing a new edit.")
                            .accessibilityIdentifier("macpoly.info.reviewReplay")
                    }
                }
            }
            if !status.isEmpty {
                Text(status).foregroundStyle(.primary).textSelection(.enabled)
                    .accessibilityIdentifier("macpoly.info.status")
            }
            Divider()
            HStack {
                Text("This document session only · last \(log.capacity) entries · raw messages and names omitted")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Close") { dismiss() }
                    .accessibilityIdentifier("macpoly.info.close")
            }
        }
        .padding(20)
        .frame(width:760,height:580)
        .accessibilityIdentifier("macpoly.info")
        .onExitCommand {
            if review != nil { review = nil; status = "" }
            else { dismiss() }
        }
        .confirmationDialog("Clear all reports in this session?",isPresented:$clearing) {
            Button("Clear Reports",role:.destructive) {
                log.clear()
                selected = nil
                status = ""
            }
            Button("Cancel",role:.cancel) {}
        } message: {
            Text("The document and undo history will be preserved.")
        }
    }

    private func details(_ text: String) -> some View {
        ScrollView {
            Text(text).font(.system(.callout,design:.monospaced))
                .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
        }.frame(height:105)
        .accessibilityIdentifier("macpoly.info.details")
    }

    private func copy(_ reports: [SessionReport]) {
        guard !reports.isEmpty else { return }
        let clipboard = NSPasteboard.general
        clipboard.clearContents()
        let ok = clipboard.setString(reports.map(\.copyText).joined(separator:"\n\n"),forType:.string)
        status = ok ? "Copied \(reports.count) selected reports." : "Could not write to the clipboard."
    }

    private func prepare(_ row: SessionReport) {
        guard !editor.hasActivePreview else { status = "Apply or cancel the active preview first."; return }
        do {
            review = try editor.history.reviewReplay(row.id)
            status = ""
        } catch { status = error.localizedDescription }
    }

    private func apply(_ pending: SessionReplayReview) {
        review = nil
        do {
            let operation = try editor.history.commandForReplay(pending)
            _ = try editor.executeCommand(operation)
            status = "Replay committed. Use Undo to revert it."
        } catch {
            // A command can fail during evaluation. Its unsanitized details
            // belong to the editor, never the public log or clipboard.
            status = "Replay unavailable. Check the current selection, revision and undo budget, then review again."
        }
    }

    private func reveal(_ row: SessionReport) {
        guard !editor.hasActivePreview else { status = "Apply or cancel the active preview first."; return }
        if let diagnostic = log.resolveDiagnostic(row.id,in:editor.diagnostics) {
            editor.showInspector = true
            editor.revealDiagnostic(diagnostic)
            showDiagnostic()
        } else if let id = row.objectID, editor.snapshot.objects[id] != nil {
            editor.setWorkspace(.model)
            editor.showInspector = true
            editor.updateSelection {
                $0.mode = .object
                $0.selectSingleObject(id)
            }
            editor.frameSelection()
        } else {
            status = "The target or diagnostic is no longer available."
            return
        }
        dismiss()
    }
}

private struct InfoReportRow: View {
    let entry: SessionReport

    private var icon: String {
        switch entry.kind {
        case .operation: "slider.horizontal.3"
        case .undo: "arrow.uturn.backward"
        case .redo: "arrow.uturn.forward"
        case .information: "info.circle"
        case .warning: "exclamationmark.triangle"
        case .error: "xmark.octagon"
        }
    }

    var body: some View {
        HStack(spacing:10) {
            Text("#\(entry.number)").frame(width:55,alignment:.trailing)
            Text(entry.timestamp,format:.dateTime.hour().minute().second()).frame(width:104,alignment:.leading)
            Label(entry.kind.rawValue,systemImage:icon).frame(width:112,alignment:.leading)
            Text(entry.title).lineLimit(1)
            Spacer()
            if entry.supportsReplay {
                Image(systemName:"repeat").accessibilityLabel("Supports replay")
            }
            Text("r\(entry.revision)").accessibilityLabel("Revision \(entry.revision)")
        }.monospacedDigit()
        .accessibilityElement(children:.combine)
    }
}
