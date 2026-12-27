import Darwin
import Foundation
import Security

struct ExtensionInput: Encodable, Sendable {
    struct Item: Encodable, Sendable {
        let id: String
        let name: String
        let translation: SIMD3<Double>
        let scale: SIMD3<Double>
        let selected: Bool
    }
    let version = 1
    let operations: [String]
    let controls: [String:Double]
    let objects: [Item]?
    let file: String?
    let ids: [String]
}

enum ExtensionWorker {
    private static let residentLimit: UInt64 = 192 << 20

    /// Unlinked private regular files avoid blocking pipes during cancellation
    /// and prevent a child that stops reading from blocking the host.
    private static func stream() throws -> FileHandle {
        let name = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString).path
        let fd = Darwin.open(name,O_CREAT | O_EXCL | O_CLOEXEC | O_RDWR,0o600)
        guard fd >= 0 else { throw ExtensionFailure.storage }
        guard unlink(name) == 0 else {
            Darwin.close(fd)
            throw ExtensionFailure.storage
        }
        return FileHandle(fileDescriptor:fd,closeOnDealloc:true)
    }

    private static func memory(of pid: Int32) -> UInt64? {
        var info = proc_taskinfo()
        let bytes = Int32(MemoryLayout<proc_taskinfo>.stride)
        guard proc_pidinfo(pid,PROC_PIDTASKINFO,0,&info,bytes) == bytes else { return nil }
        return info.pti_resident_size
    }

    static func run(executable: URL, request: ExtensionRequest) async throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let body = try encoder.encode(request)
        guard body.count <= request.inputLimit else { throw ExtensionFailure.invalid }
        let input = try stream()
        let output = try stream()
        defer { try? input.close(); try? output.close() }
        guard !Task.isCancelled else { throw ExtensionFailure.cancelled }
        let deadline = ContinuousClock.now + .milliseconds(request.timeoutMS)
        let pid = try spawn(executable,input.fileDescriptor,output.fileDescriptor)
        var reaped = false
        defer {
            if !reaped {
                Darwin.kill(pid,SIGKILL)
                while waitpid(pid,nil,0) == -1 && errno == EINTR {}
            }
        }
        // Keep the request stream empty until checking the suspended process.
        guard verifyWorker(pid) else { throw ExtensionFailure.isolation }
        guard !Task.isCancelled else { throw ExtensionFailure.cancelled }
        guard ContinuousClock.now < deadline else { throw ExtensionFailure.time }
        try input.write(contentsOf:body)
        try input.seek(toOffset:0)
        guard Darwin.kill(pid,SIGCONT) == 0 else { throw ExtensionFailure.isolation }
        var unreadable = 0
        var status: Int32 = 0
        while true {
            let state = waitpid(pid,&status,WNOHANG)
            if state == pid { reaped = true; break }
            if state == -1 {
                if errno == EINTR { continue }
                reaped = true
                throw ExtensionFailure.failed
            }
            guard !Task.isCancelled else { throw ExtensionFailure.cancelled }
            guard ContinuousClock.now < deadline else { throw ExtensionFailure.time }
            if let bytes = memory(of:pid) {
                guard bytes <= residentLimit else { throw ExtensionFailure.memory }
                unreadable = 0
            } else {
                unreadable += 1
                if unreadable >= 4 { throw ExtensionFailure.failed }
            }
            try? await Task.sleep(for:.milliseconds(8))
        }
        guard !Task.isCancelled else { throw ExtensionFailure.cancelled }
        guard ContinuousClock.now <= deadline else { throw ExtensionFailure.time }
        guard status == 0 else {
            if status == (68 << 8) { throw ExtensionFailure.isolation }
            if status == (67 << 8) { throw ExtensionFailure.invalidReply }
            throw ExtensionFailure.failed
        }
        try output.seek(toOffset:0)
        guard let result = try output.read(upToCount:request.outputLimit+1),
              result.count <= request.outputLimit else { throw ExtensionFailure.invalidReply }
        return result
    }

    private static func verifyWorker(_ pid: pid_t) -> Bool {
        let none = SecCSFlags(rawValue: 0)
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
        var guest: SecCode?
        var host: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attributes, none, &guest) == errSecSuccess,
              let guest, SecCodeCheckValidity(guest, none, nil) == errSecSuccess,
              SecCodeCopySelf(none, &host) == errSecSuccess, let host,
              let child = signingInfo(guest), let parent = signingInfo(host),
              child[kSecCodeInfoIdentifier] as? String == "com.macpoly.ExtensionWorker",
              let metadata = child[kSecCodeInfoPList] as? [String:Any],
              metadata["CFBundleIdentifier"] as? String == "com.macpoly.ExtensionWorker",
              child[kSecCodeInfoRuntimeVersion] != nil,
              let entitlements = child[kSecCodeInfoEntitlementsDict] as? [String: Any],
              entitlements.count == 1, entitlements["com.apple.security.app-sandbox"] as? Bool == true
        else { return false }
        // Developer ID builds require the same Apple-anchored team. Local
        // ad-hoc builds cannot establish a distribution identity.
        if let team = parent[kSecCodeInfoTeamIdentifier] as? String {
            var requirement: SecRequirement?
            guard child[kSecCodeInfoTeamIdentifier] as? String == team,
                  SecRequirementCreateWithString("anchor apple generic" as CFString, none, &requirement) == errSecSuccess,
                  let requirement, SecCodeCheckValidity(guest, none, requirement) == errSecSuccess else { return false }
        }
        return true
    }

    private static func signingInfo(_ code: SecCode) -> NSDictionary? {
        var object: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopyStaticCode(code, [], &object) == errSecSuccess, let object,
              SecCodeCopySigningInformation(object, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
        else { return nil }
        return info as NSDictionary?
    }

    // POSIX_SPAWN_CLOEXEC_DEFAULT closes even unmarked document descriptors.
    // Child exit is collected by waitpid instead of a thread-bound run loop.
    private static func spawn(_ executable: URL,_ input: Int32,_ output: Int32) throws -> pid_t {
        var actions: posix_spawn_file_actions_t?
        var attrs: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw ExtensionFailure.failed }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attrs) == 0 else { throw ExtensionFailure.failed }
        defer { posix_spawnattr_destroy(&attrs) }
        guard posix_spawnattr_setflags(&attrs,Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_START_SUSPENDED)) == 0,
              posix_spawn_file_actions_adddup2(&actions,input,STDIN_FILENO) == 0,
              posix_spawn_file_actions_adddup2(&actions,output,STDOUT_FILENO) == 0,
              posix_spawn_file_actions_addopen(&actions,STDERR_FILENO,"/dev/null",O_WRONLY,0) == 0,
              posix_spawn_file_actions_addchdir_np(&actions,"/") == 0 else { throw ExtensionFailure.failed }
        let path = executable.path
        var pid = pid_t(0)
        var args = [strdup(path),strdup("--macpoly-extension-worker"),nil]
        defer { for arg in args { free(arg) } }
        var env: [UnsafeMutablePointer<CChar>?] = [nil]
        guard args[0] != nil, args[1] != nil,
              posix_spawn(&pid,path,&actions,&attrs,&args,&env) == 0, pid > 0 else { throw ExtensionFailure.failed }
        return pid
    }
}
