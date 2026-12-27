import CryptoKit
import Foundation
import Observation
import PolyCore
import PolyAutomation

/// A script the person allowed for good. It runs without a question for as long as nothing about it changes.
public struct ApprovedScript: Codable, Sendable, Identifiable, Equatable {
    /// The fingerprint of everything that decides what the script does.
    public let id: String
    /// The words the person saw when they allowed it. An agent cannot rename it later.
    public let label: String
    public let language: ScriptLanguage
    public let text: String
    /// Who sent it.
    public let agent: String
    public let allowed: Date
    public var lastRun: Date
    /// The list the person saw. Nil for a yes from before MacPoly showed one, which no longer counts.
    public let permissions: [ExtensionPermission]?
}

/// The scripts the person allowed, in MacPoly's own settings on this Mac. No project holds one, and no tool reads or changes them.
@MainActor
@Observable
public final class ApprovedScripts {
    public private(set) var all: [ApprovedScript]
    @ObservationIgnored private let defaults: UserDefaults
    /// Scripts the person ended early. They ask again, until the person allows them once more.
    @ObservationIgnored private var ended: Set<String> = []
    private nonisolated static let key = "macpoly.mcp.approvedScripts"
    /// Settings are read at every start, so they stay small. The scripts that ran longest ago go first, and then ask again.
    private nonisolated static let most = 100, mostBytes = 1 << 20

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        all = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([ApprovedScript].self, from: $0) } ?? []
    }

    /// Changes with one byte of the text, with the language, the limits, or what the sandbox lets a script do.
    public nonisolated static func fingerprint(of script: AgentScript, limits: ScriptLimits = .init()) -> String {
        var hash = SHA256()
        let parts = ["macpoly-script-1", ScriptRunner.confinedReach(limits), AgentScript.refusedPermissions.map(\.rawValue).sorted().joined(separator: " "),
                     script.language.rawValue, script.text]
        for part in parts {
            // With its length in front, no part can borrow from the next.
            withUnsafeBytes(of: UInt64(part.utf8.count).littleEndian) { hash.update(bufferPointer: $0) }
            hash.update(data: Data(part.utf8))
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public func approval(for script: AgentScript, limits: ScriptLimits = .init()) -> ApprovedScript? {
        let id = Self.fingerprint(of: script, limits: limits)
        guard !ended.contains(id) else { return nil }
        return all.first {
            $0.id == id && $0.language == script.language && $0.text.utf8.elementsEqual(script.text.utf8)
                // A later version of MacPoly may find more in the same text.
                && $0.permissions.map { Set($0).isSuperset(of: script.needs.permissions) } ?? false
        }
    }

    /// Only the button under a script leads here.
    public func allow(_ script: AgentScript, from agent: String, limits: ScriptLimits = .init(), now: Date = .now) {
        let id = Self.fingerprint(of: script, limits: limits)
        ended.remove(id)
        all.removeAll { $0.id == id }
        all.insert(ApprovedScript(id: id, label: script.label, language: script.language, text: script.text, agent: agent, allowed: now, lastRun: now, permissions: script.needs.permissions), at: 0)
        save()
    }

    public func askAgain(about script: AgentScript, limits: ScriptLimits = .init()) {
        ended.insert(Self.fingerprint(of: script, limits: limits))
    }

    public func didRun(_ id: String, now: Date = .now) {
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        all[index].lastRun = now
        save()
    }

    public func remove(_ id: String) {
        all.removeAll { $0.id == id }
        save()
    }

    public func removeAll() {
        all = []
        save()
    }

    private func save() {
        var kept = all.sorted { $0.lastRun > $1.lastRun }.prefix(Self.most)
        while kept.reduce(0, { $0 + $1.text.utf8.count }) > Self.mostBytes { kept.removeLast() }
        let ids = Set(kept.map(\.id))
        all.removeAll { !ids.contains($0.id) }
        if all.isEmpty { defaults.removeObject(forKey: Self.key) } else { defaults.set(try? JSONEncoder().encode(all), forKey: Self.key) }
    }

    // MARK: What changed

    /// The allowed script that this one grew out of, and the lines that differ. This only explains the question. Whether to ask is up to `approval`.
    /// When returns came or went at the end of several lines, `endings` says so in place of every one of them.
    public func earlier(than script: AgentScript) -> (approval: ApprovedScript, changes: [LineChange], endings: Bool)? {
        let lines = Self.withoutReturns(Self.lines(script.text)), counted = NSCountedSet(array: lines)
        let near = all.filter { $0.language == script.language }.compactMap { known -> (ApprovedScript, Double)? in
            let old = Self.withoutReturns(Self.lines(known.text)), left = NSCountedSet(set: counted)
            var shared = 0
            for line in old where left.count(for: line) > 0 { left.remove(line); shared += 1 }
            let share = Double(shared) / Double(max(old.count, lines.count))
            // In a script of a few lines, one changed line is a large part.
            return share >= 0.5 || (known.label == script.label && share > 0) || abs(old.count - lines.count) <= 1 && lines.count <= 3 ? (known, share) : nil
        }
        guard let best = near.max(by: { $0.1 < $1.1 })?.0 else { return nil }
        func returns(_ text: String) -> Int { Self.lines(text).count { $0.last == Self.carriageReturn } }
        let endings = abs(returns(best.text) - returns(script.text)) > 1
        guard let changes = Self.changes(from: best.text, to: script.text, ignoringReturns: endings) else { return nil }
        return (best, changes, endings)
    }

    public struct LineChange: Sendable, Equatable, Identifiable {
        public let id: Int
        public let isAdded: Bool
        /// Counted from 1, in the old script for a removed line and in the new one for an added line.
        public let line: Int
        public let text: String
        /// What differs from the line it stands against, as places in `shown`. Nil when the whole line is new or gone.
        public fileprivate(set) var part: Range<Int>?

        /// `shown` as the part before the difference, the difference and the rest.
        public var pieces: (before: String, changed: String, after: String) {
            let letters = Array(shown.unicodeScalars), part = part ?? 0..<letters.count
            func words(_ range: Range<Int>) -> String { String(String.UnicodeScalarView(letters[range])) }
            return (words(0..<part.lowerBound), words(part), words(part.upperBound..<letters.count))
        }

        /// The line with everything in it that would look like nothing: spaces at the end, tabs, unusual spaces and a return.
        public var shown: String {
            let end = text.unicodeScalars.reversed().prefix { $0 == " " || $0 == "\r" }.count, length = text.unicodeScalars.count
            return text.unicodeScalars.enumerated().map { index, letter in
                switch letter {
                case "\r": "\u{240D}"
                case "\t": "\u{21E5}   "
                case " ": index >= length - end ? "\u{B7}" : " "
                default: letter.properties.generalCategory == .spaceSeparator ? "\u{237D}" : String(letter)
                }
            }.joined()
        }
    }

    /// Lines as bytes, because Swift takes two spellings of the same letter for equal.
    private nonisolated static func lines(_ text: String) -> [Data] {
        Data(text.utf8).split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).map { Data($0) }
    }

    private nonisolated static let carriageReturn = UInt8(ascii: "\r")

    private nonisolated static func withoutReturns(_ lines: [Data]) -> [Data] { lines.map { $0.last == carriageReturn ? Data($0.dropLast()) : $0 } }

    /// Nil when so much differs that a list would not help.
    nonisolated static func changes(from old: String, to new: String, ignoringReturns: Bool = false) -> [LineChange]? {
        var before = lines(old)[...], after = lines(new)[...]
        if ignoringReturns { (before, after) = (withoutReturns(Array(before))[...], withoutReturns(Array(after))[...]) }
        while let a = before.first, let b = after.first, a == b { before.removeFirst(); after.removeFirst() }
        while let a = before.last, let b = after.last, a == b { before.removeLast(); after.removeLast() }
        guard before.count + after.count <= 2000 else { return nil }
        let start = before.startIndex, difference = Array(after).difference(from: Array(before))
        var removed: [Int: Data] = [:], added: [Int: Data] = [:]
        for change in difference {
            switch change {
            case .remove(let offset, let line, _): removed[offset] = line
            case .insert(let offset, let line, _): added[offset] = line
            }
        }
        // Side by side, in the order of the scripts: what went, then what came in its place.
        var found: [LineChange] = [], a = 0, b = 0
        func note(_ isAdded: Bool, _ line: Int, _ data: Data) {
            found.append(LineChange(id: found.count, isAdded: isAdded, line: start + line + 1, text: String(decoding: data, as: UTF8.self)))
        }
        while a < before.count || b < after.count {
            if let line = removed[a] { note(false, a, line); a += 1 } else if let line = added[b] { note(true, b, line); b += 1 } else { a += 1; b += 1 }
        }
        return compared(found)
    }

    /// Sets each new line against the old one that it replaced.
    private nonisolated static func compared(_ changes: [LineChange]) -> [LineChange] {
        var changes = changes, index = 0
        while index < changes.count {
            let old = changes[index...].prefix { !$0.isAdded }.indices, new = changes[old.upperBound...].prefix { $0.isAdded }.indices
            for (a, b) in zip(old, new) {
                let before = Array(changes[a].shown.unicodeScalars), after = Array(changes[b].shown.unicodeScalars)
                let start = zip(before, after).prefix { $0 == $1 }.count
                let end = zip(before.dropFirst(start).reversed(), after.dropFirst(start).reversed()).prefix { $0 == $1 }.count
                // Lines with little in common are easier to read whole.
                guard (start + end) * 2 >= min(before.count, after.count) else { continue }
                changes[a].part = start..<(before.count - end)
                changes[b].part = start..<(after.count - end)
            }
            index = max(new.upperBound, index + 1)
        }
        return changes
    }
}
