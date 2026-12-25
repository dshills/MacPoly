import Foundation
import Observation
import os
import PolyCore

/// A script an agent wrote. The person reads exactly this text before it runs.
public struct AgentScript: Sendable, Equatable {
    public let text: String
    public let language: ScriptLanguage
    public let label: String
    /// What the text asks for. The person sees this list, and a yes covers nothing else.
    public let needs: ScriptNeeds

    public static let areOff = MCPToolError(
        code: "SCRIPTS_ARE_OFF", message: "The person has not turned on scripts for agents. Nothing was run.",
        suggestedAction: "Go on with build_steps and the other tools. If a script would help a lot, the person can turn on scripts in MacPoly under Settings, Agents.")

    public init(text: String, language: ScriptLanguage, label: String) {
        self.text = text
        self.language = language
        self.label = label
        needs = ScriptNeeds(text: text, language: language)
    }

    /// Why the person cannot be asked about this script yet. Nil when the list they would see is all of it.
    var unclearNeeds: String? {
        guard needs.isCertain else {
            return "MacPoly cannot tell from the text what this script will ask for, so the person could not see it either. Open the project once, and write the permissions there as a plain list, as the examples in script_guide do."
        }
        // Others only look like ours by their name. The person may see the short list, and the script stops if it does need more.
        let missing = needs.surelyMissing
        guard missing.isEmpty else {
            return "The script would stop partway, because its list leaves out what its calls need: "
                + missing.map { "\($0.permission.rawValue) (line \($0.line)\($0.call.map { ", " + $0 } ?? ""))" }.joined(separator: ", ") + ". Add this to its list of permissions."
        }
        return nil
    }

    /// A person's yes to a script never covers these. The sandbox has none of them to offer.
    static let refusedPermissions: [ExtensionPermission] = [.file, .network, .image, .export]

    /// Longer than this, nobody reads it.
    static let longest = 64 << 10

    /// Letters that hide, or that show the text in another order than it runs.
    static func hidden(in text: String) -> Unicode.Scalar? {
        text.unicodeScalars.first {
            switch $0.properties.generalCategory {
            case .control: !["\n", "\r", "\t"].contains($0)
            case .format, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned: true
            // Some letters leave an empty space and still count as a name.
            default: $0.properties.isDefaultIgnorableCodePoint && $0 != "\u{FE0F}"
            }
        }
    }

    /// Letters written from right to left. The code beside them is drawn in another order than it runs, even without any mark.
    static func turning(in text: String) -> Unicode.Scalar? {
        text.unicodeScalars.first {
            switch $0.value {
            case 0x590...0x8FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: true
            default: false
            }
        }
    }
}

extension ScriptLanguage {
    /// How a text in quotes spells this letter in plain characters.
    func escape(_ letter: Unicode.Scalar) -> String {
        let digits = String(letter.value, radix: 16, uppercase: true)
        func padded(_ count: Int) -> String { String(repeating: "0", count: max(0, count - digits.count)) + digits }
        switch self {
        case .rust, .typescript: return "\\u{\(digits)}"
        case .python, .go, .c, .cpp:
            // C takes no \u for the first letters, where the control characters are.
            if letter.value < 0xA0 { return self == .c || self == .cpp ? "\\" + String(repeating: "0", count: 3 - String(letter.value, radix: 8).count) + String(letter.value, radix: 8) : "\\x" + padded(2) }
            return letter.value > 0xFFFF ? "\\U" + padded(8) : "\\u" + padded(4)
        }
    }
}

/// A name in a script with a letter from another alphabet that can pass for one of the usual ones. It is marked, not refused.
public struct LookAlike: Sendable, Equatable {
    /// In UTF-16, as text views count.
    public let range: NSRange
    public let line: Int
    public let name: String
    public let letter: String
    public let alphabet: String

    public static func all(in text: String) -> [LookAlike] {
        var found = [LookAlike](), word = String.UnicodeScalarView(), start = 0, place = 0, line = 1
        func end() {
            defer { word.removeAll() }
            let foreign = word.first { alphabet(of: $0) != nil }
            guard let foreign, let alphabet = alphabet(of: foreign) else { return }
            let mixes = word.contains { $0.properties.isAlphabetic && Self.alphabet(of: $0) != alphabet }
            // A whole word can be made of look-alikes too. Other words of another language are just words.
            guard mixes || word.allSatisfy({ Self.alphabet(of: $0) == nil || twins.contains($0) }) else { return }
            found.append(LookAlike(range: NSRange(location: start, length: place - start), line: line, name: String(word), letter: String(foreign), alphabet: alphabet))
        }
        for scalar in text.unicodeScalars {
            let isPart = scalar.properties.isAlphabetic || scalar == "_" || scalar.properties.numericType != nil || scalar.properties.generalCategory == .nonspacingMark
            if isPart { if word.isEmpty { start = place }; word.append(scalar) } else { end() }
            place += scalar.utf16.count
            if scalar == "\n" { line += 1 }
        }
        end()
        return found
    }

    private static let twins = Set("\u{430}\u{435}\u{43E}\u{440}\u{441}\u{443}\u{445}\u{456}\u{458}\u{455}\u{501}\u{4BB}\u{51B}\u{51D}\u{410}\u{412}\u{415}\u{41A}\u{41C}\u{41D}\u{41E}\u{420}\u{421}\u{422}\u{423}\u{425}\u{406}\u{408}\u{405}\u{3BF}\u{3BD}\u{3C1}\u{391}\u{392}\u{395}\u{396}\u{397}\u{399}\u{39A}\u{39C}\u{39D}\u{39F}\u{3A1}\u{3A4}\u{3A5}\u{3A7}".unicodeScalars)

    private static func alphabet(of letter: Unicode.Scalar) -> String? {
        switch letter.value {
        case 0x370...0x3FF, 0x1F00...0x1FFF: "Greek"
        case 0x400...0x52F, 0x1C80...0x1C8F, 0xA640...0xA69F: "Cyrillic"
        case 0x530...0x58F: "Armenian"
        case 0x13A0...0x13FF, 0xAB70...0xABBF: "Cherokee"
        case 0xA4D0...0xA4FF: "Lisu"
        case 0xFF21...0xFF3A, 0xFF41...0xFF5A: "full-width"
        case 0x2100...0x214F, 0x1D400...0x1D7FF: letter.properties.isAlphabetic ? "mathematical" : nil
        default: nil
        }
    }
}

/// What an agent hears about its script.
public struct AgentScriptReport: Sendable, Equatable {
    public enum State: String, Sendable { case asking, running, held, done, unchanged, failed, stopped, declined }
    public var state: State
    public var message: String
    /// The end of what the script printed.
    public var output = ""
    public var isCut = false
    public var line: Int?
    public var personChanged: [String] = []

    public init(_ state: State, _ message: String) {
        self.state = state
        self.message = message
    }

    public var isOver: Bool { ![.asking, .running, .held].contains(state) }
}

/// One script from the question to its result. It works on a copy of the project, which `draft` shows as it grows.
@MainActor
@Observable
public final class AgentScriptRun: Identifiable {
    public enum Stage: Equatable { case asking, running, over(AgentScriptReport) }

    public let script: AgentScript
    /// The person allowed exactly this script before, so nobody is asked.
    public let isApproved: Bool
    /// All that a yes gives the script: the list the person saw.
    public let granted: Set<ExtensionPermission>
    public private(set) var stage = Stage.asking
    /// The copy as the script last left it. Nil before its first change and after the end.
    @ObservationIgnored public private(set) var draft: DocumentSnapshot?
    /// Called for every new draft, and once when it is gone.
    @ObservationIgnored public var draftChanged: () -> Void = {}
    @ObservationIgnored public var ended: (AgentScriptReport) -> Void = { _ in }
    private let signals = Signals()

    /// `approved` is the list of an earlier yes that still holds. Without one, the person is asked about the script's own list.
    public init(_ script: AgentScript, approved: [ExtensionPermission]? = nil) {
        self.script = script
        isApproved = approved != nil
        granted = Set(approved ?? script.needs.permissions).subtracting(AgentScript.refusedPermissions)
    }

    /// Flags and news that cross between the script's thread and the app.
    private final class Signals: Sendable {
        struct State { var isHeld = false, isStopped = false, draft: DocumentSnapshot? }
        let state = OSAllocatedUnfairLock(uncheckedState: State())
        var isHeld: Bool { state.withLockUnchecked { $0.isHeld } }
        var isStopped: Bool { state.withLockUnchecked { $0.isStopped } }
    }

    public var isHeld: Bool {
        get { signals.isHeld }
        set { signals.state.withLockUnchecked { $0.isHeld = newValue } }
    }

    public var report: AgentScriptReport {
        switch stage {
        case .asking: AgentScriptReport(.asking, "MacPoly shows the script to the person and waits for their answer.")
        case .running: isHeld ? AgentScriptReport(.held, "The person paused the script.") : AgentScriptReport(.running, "The script is running.")
        case .over(let report): report
        }
    }

    /// The person said no.
    public func decline() {
        guard stage == .asking else { return }
        stage = .over(AgentScriptReport(.declined, "The person chose not to run this script. Nothing was changed."))
    }

    /// Ends the script, or takes back the question.
    public func stop() {
        guard stage != .asking else {
            stage = .over(AgentScriptReport(.stopped, "The script was not run. Nothing was changed."))
            return
        }
        signals.state.withLockUnchecked { $0.isStopped = true }
    }

    /// The person said yes. `apply` puts the finished work in the project, sums it up and says what the person changed since the agent last looked.
    public func start(on snapshot: DocumentSnapshot, selection: SelectionState, services: AutomationServices, libraries: URL,
                      limits: ScriptLimits = .init(), environment: [String: String] = ProcessInfo.processInfo.environment,
                      apply: @escaping @MainActor (ScriptOutcome) throws -> (summary: String, personChanged: [String])) {
        guard stage == .asking else { return }
        stage = .running
        let signals = signals, script = script, granted = granted
        let ending = OSAllocatedUnfairLock<Result<ConfinedRun, any Error>?>(uncheckedState: nil)
        let thread = Thread {
            let result = Result {
                try ScriptRunner.runConfined(
                    text: script.text, language: script.language, label: script.label, snapshot: snapshot, selection: selection, services: services,
                    tools: MCPScriptTools(folder: nil, isConfined: true), limits: limits, libraries: libraries, environment: environment,
                    // The person agreed to this list. Whatever else the script asks for while it runs, it does not get.
                    approve: { if case .permissions(let wanted) = $0 { granted.isSuperset(of: wanted) } else { false } },
                    progress: { copy, _ in signals.state.withLockUnchecked { $0.draft = copy } },
                    isHeld: { signals.isHeld }, cancelled: { signals.isStopped })
            }
            ending.withLockUnchecked { $0 = result }
        }
        thread.name = "MacPoly agent script"
        // Commands such as remeshing need more than the usual 512 KB.
        thread.stackSize = 8 << 20
        thread.start()

        Task {
            var pause = Duration.milliseconds(60)
            while true {
                try? await Task.sleep(for: pause)
                let result = ending.withLockUnchecked { $0 }
                if let result, !isHeld || signals.isStopped { return finish(result, apply) }
                guard let next = signals.state.withLockUnchecked({ state in defer { state.draft = nil }; return state.isStopped ? nil : state.draft }) else { continue }
                draft = next
                // A heavy scene is shown less often, so the app stays free.
                pause = max(.milliseconds(60), ContinuousClock().measure { draftChanged() } * 2)
            }
        }
    }

    private func finish(_ result: Result<ConfinedRun, any Error>, _ apply: @MainActor (ScriptOutcome) throws -> (summary: String, personChanged: [String])) {
        if draft != nil {
            draft = nil
            draftChanged()
        }
        var report: AgentScriptReport
        do {
            let run = try result.get()
            // A Stop that came just after the script's last line still counts.
            switch signals.isStopped ? .stopped : run.result {
            case .finished(let outcome):
                let made = try apply(outcome)
                report = AgentScriptReport(outcome.changesProject ? .done : .unchanged, made.summary)
                report.personChanged = made.personChanged
            case .nothing:
                report = AgentScriptReport(.unchanged, "The script ended without changing the project.")
            case .failed(let status):
                report = AgentScriptReport(.failed, "The script stopped with an error\(run.line.map { " at line \($0)" } ?? " (code \(status))"). Nothing was changed.")
            case .stopped: report = AgentScriptReport(.stopped, "The person stopped the script. Nothing was changed.")
            case .outOfTime: report = AgentScriptReport(.failed, "The script took too long and was stopped. Nothing was changed. Do less in one script.")
            case .outOfMemory: report = AgentScriptReport(.failed, "The script used too much memory and was stopped. Nothing was changed.")
            case .outOfSpace: report = AgentScriptReport(.failed, "The script wrote too much to its folder and was stopped. Nothing was changed.")
            }
            (report.output, report.isCut, report.line) = (run.output, run.isCut, run.line)
        } catch {
            let known = error as? MCPToolError
            report = AgentScriptReport(.failed, (known?.message ?? error.localizedDescription) + (known == nil ? " Nothing was changed." : ""))
        }
        stage = .over(report)
        ended(report)
    }
}

// MARK: - Tools

extension MCPToolRegistry {
    static let scriptSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let language: JSONValue = .object(["type": .string("string"), "enum": .array(ScriptLanguage.allCases.map { .string($0.rawValue) }),
                                           "description": .string("py, ts, go, rs, cpp or c. Python needs no building, so it starts fastest.")])
        return [
            MCPToolSchema(
                name: "script_run",
                description: "Run a script you wrote, for work with loops, math or many parts. Read script_guide first. MacPoly shows the whole script to the person and asks them first, so keep it short and clear. "
                    + "The script works on a copy without files or network, for up to two minutes, and becomes one undo step when it finishes. An error changes nothing. "
                    + "If the reply says asking, running or held, call script_wait.",
                inputSchema: S.object(properties: [
                    "script": S.string("The whole text of the script."), "language": language,
                    "label": S.string("What it does in a few words, for the person, such as Build a spiral staircase.")
                ], required: ["script", "language", "label"])),
            MCPToolSchema(
                name: "script_wait",
                description: "Wait for the script you started with script_run and get its result: what changed, what it printed and any error. Call it again while the reply says asking, running or held.",
                inputSchema: S.object(properties: ["seconds": S.number("Longest wait (1-50, default 45).")])),
            MCPToolSchema(
                name: "script_guide",
                description: "Learn to write scripts for script_run: which languages this Mac can run, whether the person allows scripts, and complete examples in one language.",
                inputSchema: S.object(properties: ["language": language]))
        ]
    }()

    func handleScript(_ tool: String, _ settings: [String: JSONValue]) async throws -> MCPToolCallResult {
        guard let live = host as? any AgentAwareHost, let scripts = live.scripts else {
            throw MCPToolError(code: "NO_WINDOW", message: "Scripts run only where a person can see them, in the MacPoly app.",
                               suggestedAction: "Use build_steps for many steps at once.")
        }
        var language: ScriptLanguage?
        if let given = settings["language"]?.stringValue {
            language = ScriptLanguage(rawValue: given)
            guard language != nil else {
                throw MCPToolError(code: "INVALID_SCRIPT", message: "There is no language '\(given.prefix(24))'. Use \(ScriptLanguage.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
        }
        switch tool {
        case "script_guide": return await Self.scriptGuide(language, isAllowed: live.allowsScripts(), scripts)
        case "script_wait":
            guard let report = await live.scriptReport(within: min(50, max(1, settings["seconds"]?.doubleValue ?? 45))) else {
                throw MCPToolError(code: "NO_SCRIPT", message: "You have not started a script in this session.", suggestedAction: "Start one with script_run.")
            }
            return Self.describe(report)
        default:
            func refuse(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_SCRIPT", message: message + " The person was not asked.") }
            guard let language else { throw refuse("Say which language the script is in.") }
            let text = try requireString("script", in: settings)
            guard !text.allSatisfy(\.isWhitespace) else { throw refuse("The script is empty.") }
            guard text.utf8.count <= AgentScript.longest else { throw refuse("The script is longer than \(AgentScript.longest >> 10) KB, which is too much to read. Do less in one script.") }
            if let letter = AgentScript.hidden(in: text) {
                throw refuse("The script holds a character that people cannot see. Inside a text in quotes, write \(language.escape(letter)) instead of it. It means the same when the script runs. Anywhere else, leave it out.")
            }
            if let letter = AgentScript.turning(in: text) {
                throw refuse("Letters written from right to left, such as Hebrew and Arabic, make the code beside them look as if it ran in another order. Names and texts in these languages still work: write each such letter as an escape inside the quotes, \(language.escape(letter)) for the first one here. Objects in the project keep their names. You can also find an object by its id or go through all of them.")
            }
            let label = try requireString("label", in: settings).unicodeScalars.filter { AgentScript.hidden(in: String($0)) == nil && !["\n", "\r", "\t"].contains($0) }
            let title = String(String.UnicodeScalarView(label)).trimmingCharacters(in: .whitespaces)
            guard await live.allowsScripts() else { throw AgentScript.areOff }
            if let status = await scripts.languages().first(where: { $0.language == language }), !status.isReady {
                throw refuse("This Mac cannot run \(language.title) yet. \(status.note ?? "")")
            }
            let script = AgentScript(text: text, language: language, label: title.isEmpty ? "Run a script" : String(title.prefix(80)))
            if let unclear = script.unclearNeeds { throw refuse(unclear) }
            try await live.runScript(script)
            return Self.describe(await live.scriptReport(within: 45) ?? AgentScriptReport(.asking, ""))
        }
    }

    private static func describe(_ report: AgentScriptReport) -> MCPToolCallResult {
        var reply: [String: JSONValue] = ["state": .string(report.state.rawValue), "message": .string(report.message)]
        if !report.output.isEmpty { reply["output"] = .string(report.output) }
        if report.isCut { reply["outputIsCut"] = .bool(true) }
        if let line = report.line { reply["line"] = .int(Int64(line)) }
        if !report.personChanged.isEmpty { reply["personChanged"] = .array(report.personChanged.map { .string($0) }) }
        switch report.state {
        case .asking, .running, .held: reply["next"] = .string("Call script_wait.")
        case .declined: reply["next"] = .string("Ask what they would like instead, or go on with other tools. Do not send the same script again unless they ask for it.")
        case .stopped: reply["next"] = .string("Ask before you run it again.")
        default: break
        }
        let result = MCPToolCallResult.json(.object(reply))
        return MCPToolCallResult(content: result.content, isError: report.state == .failed)
    }

    private static func scriptGuide(_ language: ScriptLanguage?, isAllowed: Bool, _ scripts: AgentScripts) async -> MCPToolCallResult {
        var reply: [String: JSONValue] = [
            "allowed": .bool(isAllowed),
            "languages": .array(await scripts.languages().map { status in
                var item: [String: JSONValue] = ["language": .string(status.language.rawValue), "title": .string(status.language.title), "ready": .bool(status.isReady)]
                if let note = status.note { item["note"] = .string(note) }
                return .object(item)
            }),
            "rules": .array([
                "Ask for tools.run plus the permissions your commands need, as the examples do.",
                "Write these permissions as a plain list where you open the project. MacPoly shows the list to the person, and the script gets nothing else. A list that is put together while the script runs is refused.",
                "Every tool that tools_find returns is a typed function with the same settings, except tools that open, save or step through projects or touch files.",
                "Distances are in meters, Y points up and Z points toward the viewer.",
                "The person can allow a script for good. It then runs without a question until its text changes, so send the same text again when you need the same work.",
                "Print what you want to know afterwards. The reply holds the last 64 KB.",
                "There are no files, network or other programs. Everything has to be in the one script."
            ].map { .string($0) })
        ]
        if !isAllowed { reply["note"] = .string("\(AgentScript.areOff.message) \(AgentScript.areOff.suggestedAction ?? "")") }
        if let language {
            let examples = ["light", "stool"].compactMap { try? String(contentsOf: scripts.examples.appending(path: "\($0).\(language.rawValue)"), encoding: .utf8) }
            reply["examples"] = .array(examples.map { .string($0) })
            if language == .python { reply["methods"] = .string(pythonMethods(scripts.libraries)) }
        } else {
            reply["next"] = .string("Call script_guide again with a language to see complete examples.")
        }
        return .json(.object(reply))
    }

    /// What a Python script can call, without the bodies.
    private static func pythonMethods(_ libraries: URL) -> String {
        ["script.py", "_commands.py"].compactMap { try? String(contentsOf: libraries.appending(path: "Python/macpoly/\($0)"), encoding: .utf8) }
            .joined(separator: "\n").split(separator: "\n").filter { line in
                (line.hasPrefix("class ") || line.hasPrefix("    def ") || line.hasPrefix("def ")) && !line.contains("def _") && !line.hasPrefix("class _")
            }.joined(separator: "\n")
    }
}

/// Where scripts find their libraries and examples, and which languages this Mac has.
public actor AgentScripts {
    public nonisolated let libraries: URL, examples: URL
    private var found: (all: [ScriptLanguageStatus], at: ContinuousClock.Instant)?

    public init(libraries: URL, examples: URL) {
        self.libraries = libraries
        self.examples = examples
    }

    /// Looking starts the compilers, so the answer is kept for a while.
    public func languages() async -> [ScriptLanguageStatus] {
        if let found, found.at > .now - .seconds(120) { return found.all }
        let all = await Task.detached { ScriptRunner.languages() }.value
        found = (all, .now)
        return all
    }
}
