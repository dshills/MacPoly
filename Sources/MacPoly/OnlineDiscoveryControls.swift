import AppKit
import PolyCore
import PolyJobs
import SwiftUI

struct ModelCreditsPanel: View {
    let snapshot: DocumentSnapshot
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let lines = ModelCredits.inScene(snapshot)
        VStack(alignment: .leading, spacing: 12) {
            Text("Model Credits").font(.title2.bold())
            Text("Include the required credits when sharing your work. Model exports with credits also have a .credits.txt file.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if lines.isEmpty {
                ContentUnavailableView("No imported model credits", systemImage: "person.text.rectangle")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(lines, id: \.self) { line in
                            Text(line).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            Divider()
                        }
                    }.padding(8)
                }
            }
            HStack {
                Button("Copy All Credits") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(lines.joined(separator: "\n\n"), forType: .string)
                }.disabled(lines.isEmpty)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 490, height: 365)
    }
}

@MainActor @Observable final class SketchfabBrowser {
    var page: SketchfabProvider?
    var error: String?
    var busy = false
    var connected = false
    var showingAccount = false
    @ObservationIgnored private var task: Task<Void, Never>?

    func reset() {
        task?.cancel()
        task = nil
        busy = false
        error = nil
        page = nil
    }

    func find(_ query: String, category: String?, cursor: String? = nil) {
        task?.cancel()
        error = nil
        busy = true
        task = Task {
            defer { if !Task.isCancelled { busy = false; task = nil } }
            do {
                let results = try await SketchfabProvider.search(query: query, category: category, cursor: cursor)
                try Task.checkCancellation()
                page = results
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}

struct SketchfabToolbar: View {
    @Bindable var browser: SketchfabBrowser
    let query: String
    let category: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Button("Search Sketchfab", systemImage: "globe") { browser.find(query, category: category) }
                    .disabled(browser.busy).help("Send this search to Sketchfab for downloadable CC0 and CC BY models.")
                if browser.busy {
                    ProgressView().controlSize(.small)
                    Button("Cancel") { browser.reset() }
                } else if let page = browser.page {
                    if let cursor = page.nextCursor {
                        Button("Next Page") { browser.find(query, category: category, cursor: cursor) }
                    }
                    Button("Show Local") { browser.reset() }
                } else {
                    Text("Local results").foregroundStyle(.secondary)
                }
                Spacer()
                Button(browser.connected ? "Sketchfab Account" : "Connect Sketchfab") { browser.showingAccount = true }
            }
            if let error = browser.error {
                Text(error).lineLimit(2).foregroundStyle(.secondary).help(error)
            }
            Text("Models provided by Sketchfab. Keep license and author credits with shared work.")
                .font(.caption).foregroundStyle(.secondary)
        }.controlSize(.small)
        .task { browser.connected = await SketchfabAccount.isConnected() }
        .sheet(isPresented: $browser.showingAccount) { SketchfabConnection(browser: browser) }
    }
}

private struct SketchfabConnection: View {
    @Bindable var browser: SketchfabBrowser
    @State private var token = ""
    @State private var note: String?
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sketchfab Account").font(.title2.bold())
            if browser.connected {
                Text("Disconnecting removes your token from this Mac’s Keychain. Downloaded models remain available.")
            } else {
                Text("Sign in on Sketchfab to get your personal API token. MacPoly verifies it with Sketchfab and stores it in your Mac’s Keychain for downloads.")
                Link("Get My API Token", destination: SketchfabAccount.tokenURL)
                SecureField("Personal API token", text: $token).textFieldStyle(.roundedBorder)
            }
            if let note { Text(note).foregroundStyle(.secondary).textSelection(.enabled) }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(browser.connected ? "Disconnect" : "Connect") { update() }
                    .disabled(!browser.connected && token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.disabled(busy)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20).frame(width: 410).interactiveDismissDisabled(busy)
    }

    private func update() {
        busy = true
        note = nil
        Task {
            defer { busy = false; token = "" }
            do {
                if browser.connected {
                    try await SketchfabAccount.disconnect()
                    browser.connected = false
                    dismiss()
                } else {
                    let name = try await SketchfabAccount.connect(token: token.trimmingCharacters(in: .whitespacesAndNewlines))
                    browser.connected = true
                    note = "Connected as \(name)."
                }
            } catch { note = error.localizedDescription }
        }
    }
}
