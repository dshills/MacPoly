import Darwin
import Foundation
import Security

/// These restrictions are process-local and irreversible for this unprivileged
/// worker. The parent gives us only the request, response and /dev/null.
enum Isolation {
    static func restrict() -> Bool {
        var code: SecCode?
        var object: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &object) == errSecSuccess, let object,
              SecCodeCopySigningInformation(object, SecCSFlags(rawValue:kSecCSSigningInformation), &info) == errSecSuccess,
              let signing = info as NSDictionary?,
              signing[kSecCodeInfoIdentifier] as? String == "com.macpoly.ExtensionWorker",
              let entitlements = signing[kSecCodeInfoEntitlementsDict] as? [String: Any],
              entitlements.count == 1, entitlements["com.apple.security.app-sandbox"] as? Bool == true
        else { return false }
        for kind in [RLIMIT_CORE, RLIMIT_NPROC, RLIMIT_NOFILE] {
            var limit = rlimit(rlim_cur:0, rlim_max:0)
            var actual = rlimit()
            guard setrlimit(kind, &limit) == 0, getrlimit(kind, &actual) == 0,
                  actual.rlim_cur == 0, actual.rlim_max == 0 else { return false }
        }
        return true
    }

    /// Exercise the shipping binary. The caller provides a readable, external
    /// test fixture. Never read its contents. No request or script is evaluated.
    static func check(_ path: String) -> Bool {
        let file = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard file < 0, errno == EPERM || errno == EACCES else { return false }
        let sock = socket(AF_INET, SOCK_STREAM, 0)
        if sock >= 0 {
            defer { Darwin.close(sock) }
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            address.sin_port = UInt16(1).bigEndian
            let result = withUnsafePointer(to:&address) {
                $0.withMemoryRebound(to:sockaddr.self,capacity:1) {
                    connect(sock,$0,socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard result == -1, errno == EPERM || errno == EACCES else { return false }
        } else if errno != EPERM && errno != EACCES { return false }

        guard restrict(), open("/dev/null", O_RDONLY) == -1, errno == EMFILE,
              socket(AF_INET, SOCK_STREAM, 0) == -1, errno == EMFILE else { return false }
        var pid = pid_t(0)
        let program = "/usr/bin/true"
        var args: [UnsafeMutablePointer<CChar>?] = [strdup(program), nil]
        defer { free(args[0]) }
        var env: [UnsafeMutablePointer<CChar>?] = [nil]
        let status = posix_spawn(&pid, program, nil, nil, &args, &env)
        if status == 0 { _ = waitpid(pid, nil, 0) }
        return status == EAGAIN || status == EPERM
    }
}
