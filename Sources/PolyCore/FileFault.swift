import Foundation
import os

/// A file call that the system refused, with its error number. People see a sentence about their file. This keeps the technical
/// reason behind it, in the system log (subsystem com.macpoly, category files) and for a short while in memory.
public struct FileFault: Sendable, Hashable, CustomStringConvertible {
    public let call: String
    public let path: String
    /// Nil when the framework gave no error number.
    public let code: Int32?
    /// The error of the framework, where there was one.
    public let detail: String

    public var description: String {
        let reason = code.map { "errno \($0) (\(String(cString: strerror($0))))" } ?? "no errno"
        return "\(call): \(reason)\(detail.isEmpty ? "" : ", " + detail) at \(path)"
    }

    private static let kept = OSAllocatedUnfairLock(initialState: [FileFault]())
    private static let log = Logger(subsystem: "com.macpoly", category: "files")

    /// The last 64, oldest first.
    public static var recent: [FileFault] { kept.withLock { $0 } }

    /// Pass `errno` as it was right after the call.
    public static func record(_ call: String, path: String, code: Int32?, detail: String = "") {
        let fault = FileFault(call: call, path: path, code: code, detail: detail)
        kept.withLock { list in
            if list.count >= 64 { list.removeFirst() }
            list.append(fault)
        }
        let reason = code.map { "errno \($0)" } ?? "no errno"
        // A missing file is an everyday answer.
        log.log(level: code == ENOENT ? .info : .error, "\(call, privacy: .public): \(reason, privacy: .public) \(detail, privacy: .public) at \(path, privacy: .private)")
    }

    /// Finds the error number in an error of Foundation, which wraps it.
    public static func record(_ call: String, path: String, error: NSError) {
        var code: Int32?, next: NSError? = error
        for _ in 0..<8 {
            guard let current = next else { break }
            if current.domain == NSPOSIXErrorDomain { code = Int32(exactly: current.code); break }
            next = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        record(call, path: path, code: code, detail: "\(error.domain) \(error.code)")
    }
}
