import Foundation
import SwiftUI
import PolyCore
import PolyAutomation
import PolyEvaluation
import PolyMetal

@MainActor
extension DocumentEditorState {
    @discardableResult
    func applyAutomation(_ plan: AutomationPlan) throws -> Data {
        guard !hasActivePreview, plan.documentID == committedSnapshot.documentID,
              plan.revision == committedSnapshot.revision else {
            throw AutomationError("The document changed. Finish any active preview and review the request again.")
        }
        if let command = plan.command {
            _ = try executeCommand(command)
        } else if selection != plan.selection {
            setSelectionDirectly(plan.selection)
        }
        return plan.reply
    }
}

struct AutomationConsoleView: View {
    let editor: DocumentEditorState
    let close: () -> Void
    @State private var python = false
    @State private var prompt = PythonConsolePane.Session()
    @State private var request = #"{"version":1,"commands":[{"op":"capabilities"},{"op":"objects.list"}]}"#

    var body: some View {
        VStack(spacing: 0) {
            Picker("Console language", selection: $python) {
                Text("JSON API").tag(false)
                Text("Python subset").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(width: 320).padding(.top, 14)
            .accessibilityIdentifier("automation.language")
            if python {
                PythonConsolePane(editor: editor, session: $prompt, close: close)
            } else {
                JSONConsolePane(editor: editor, close: close, request: $request)
            }
        }
    }
}

private struct JSONConsolePane: View {
    let editor: DocumentEditorState
    let close: () -> Void
    @Binding var request: String
    @State private var plan: AutomationPlan?
    @State private var response = ""
    @State private var failure: String?
    @State private var task: Task<AutomationPlan, Error>?
    @State private var serial = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Automation Console").font(.title2.bold())
                Spacer()
                Text("API v1").foregroundStyle(.secondary)
            }
            Text("Review a JSON request against the committed scene. Apply all edits as one undo step.")
            TextEditor(text: $request)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 180)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(.quaternary))
                .accessibilityIdentifier("automation.request")
                .onChange(of: request) { _,_ in invalidate() }
            HStack {
                Button("Insert Example") { example() }
                Button("Review", action: review).disabled(task != nil)
                if task != nil {
                    Button("Cancel", action: invalidate)
                    ProgressView().controlSize(.small)
                }
            }
            ScrollView {
                Text(failure ?? response)
                    .foregroundStyle(failure == nil ? Color.primary : Color.red)
                    .font(.system(.callout,design:.monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 152)
            Divider()
            HStack {
                Button("Close") { invalidate(); close() }.keyboardShortcut(.cancelAction)
                Spacer()
                if let label = plan?.command?.undoLabel { Text(label).foregroundStyle(.secondary) }
                Button("Apply") {
                    guard let plan else { return }
                    do { try editor.applyAutomation(plan); close() }
                    catch { failure = error.localizedDescription; self.plan = nil }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(plan == nil || (plan?.command == nil && plan?.selection == editor.selection))
                .accessibilityIdentifier("automation.apply")
            }
        }
        .padding(20)
        .frame(width: 650, height: 560)
        .onDisappear { invalidate() }
    }

    private func invalidate() {
        task?.cancel()
        task = nil
        serial &+= 1
        plan = nil
        response = ""
        failure = nil
    }

    private func example() {
        let object = ObjectID().uuidString
        request = """
        {"version":1,"label":"Build panel","commands":[
          {"op":"object.add","id":"\(object)","meshID":"\(MeshID().uuidString)","primitive":"cube","name":"Panel"},
          {"op":"object.transform","id":"\(object)","translation":[1,2,3],"scale":[1,1,0.2]},
          {"op":"selection.set","ids":["\(object)"]}
        ]}
        """
    }

    private func review() {
        invalidate()
        let nonce = serial
        let snapshot = editor.committedSnapshot, selection = editor.selection
        let data = Data(request.utf8)
        let work = Task.detached {
            try AutomationRegistry.prepare(data, snapshot: snapshot, selection: selection, services: .traced(), cancelled: { Task.isCancelled })
        }
        task = work
        Task {
            let result = await work.result
            guard nonce == serial else { return }
            task = nil
            do {
                let preview = try result.get()
                plan = preview
                response = String(decoding: preview.reply.prefix(16384), as: UTF8.self)
                if preview.reply.count > 16384 { response += "\nOutput truncated for display. Use the CLI to save the complete reply." }
            } catch { failure = error.localizedDescription }
        }
    }
}
