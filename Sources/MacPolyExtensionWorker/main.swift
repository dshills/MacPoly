import Darwin
import Foundation
import JavaScriptCore

/// Child-process entry point only. Nothing in the host evaluates JavaScript.
/// A fresh, standalone JavaScriptCore context has no DOM, shell, native
/// callbacks or Objective-C objects. Its only inputs and outputs are strings.
private enum ExtensionWorkerMain {
    static func run() -> Int32 {
        guard geteuid() != 0 else { return 68 }
        if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--check-isolation" {
            return Isolation.check(CommandLine.arguments[2]) ? 0 : 68
        }
        guard CommandLine.arguments.dropFirst() == ["--macpoly-extension-worker"] else { return 64 }
        do {
            guard let data = try FileHandle.standardInput.read(upToCount:ExtensionRequest.inputLimit+1),
                  data.count <= ExtensionRequest.inputLimit else { return 65 }
            let request = try JSONDecoder().decode(ExtensionRequest.self,from:data)
            guard (100...10_000).contains(request.timeoutMS),
                  request.script.utf8.count <= 65_536 else { return 65 }
            let cpu = rlim_t((request.timeoutMS + 999)/1000 + 1)
            var cpuLimit = rlimit(rlim_cur:cpu,rlim_max:cpu)
            var outputLimit = rlimit(rlim_cur:rlim_t(ExtensionRequest.outputLimit),rlim_max:rlim_t(ExtensionRequest.outputLimit))
            guard setrlimit(RLIMIT_CPU,&cpuLimit) == 0, setrlimit(RLIMIT_FSIZE,&outputLimit) == 0 else { return 68 }
            // String literals are encoded independently. A script cannot close
            // the wrapper to access anything outside its own JS realm.
            let script = String(decoding:try JSONEncoder().encode(request.script),as:UTF8.self)
            let input = String(decoding:try JSONEncoder().encode(request.input),as:UTF8.self)
            let code = """
            (() => {
              "use strict";
              const data = JSON.parse(\(input));
              const text = data.file;
              delete data.file;
              const api = Object.freeze({
                readFile: () => {
                  if (text === undefined) throw Error("file.read denied");
                  return text;
                },
                network: () => { throw Error("network denied"); }
              });
              const fn = Function("input", "api", '"use strict";\\n' + \(script));
              return JSON.stringify(fn(data,api));
            })()
            """
            guard let context = JSContext() else { return 66 }
            // Load the system runtime first. Do not evaluate any script unless
            // both the signed App Sandbox and resource restrictions are present.
            guard Isolation.restrict() else { return 68 }
            guard let result = context.evaluateScript(code),
                  context.exception == nil, result.isString, let value = result.toString() else { return 66 }
            guard value.utf8.count <= ExtensionRequest.outputLimit else { return 67 }
            try FileHandle.standardOutput.write(contentsOf:Data(value.utf8))
            return 0
        } catch { return 65 }
    }
}

exit(ExtensionWorkerMain.run())
