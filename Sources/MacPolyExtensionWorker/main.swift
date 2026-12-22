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
            guard let data = try FileHandle.standardInput.read(upToCount:ExtensionRequest.maxInput+1),
                  data.count <= ExtensionRequest.maxInput else { return 65 }
            let request = try JSONDecoder().decode(ExtensionRequest.self,from:data)
            guard data.count <= request.inputLimit, (100...10_000).contains(request.timeoutMS),
                  request.script.utf8.count <= 65_536 else { return 65 }
            let cpu = rlim_t((request.timeoutMS + 999)/1000 + 1)
            var cpuLimit = rlimit(rlim_cur:cpu,rlim_max:cpu)
            var outputLimit = rlimit(rlim_cur:rlim_t(request.outputLimit),rlim_max:rlim_t(request.outputLimit))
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
                network: () => { throw Error("network denied"); }\(request.version == 2 ? BufferAPI.source : "")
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
            guard value.utf8.count <= request.outputLimit else { return 67 }
            try FileHandle.standardOutput.write(contentsOf:Data(value.utf8))
            return 0
        } catch { return 65 }
    }
}

private enum BufferAPI {
    /// Pure JavaScript conversion between number arrays and the little-endian
    /// base64 buffers of the mesh commands. Every supported Mac is little-endian.
    static let source = """
    ,
                encode: (values, type) => {
                  const Kind = ({f64: Float64Array, f32: Float32Array, u32: Uint32Array})[type];
                  if (!Kind) throw Error("type is f64, f32 or u32");
                  const bytes = new Uint8Array(Kind.from(values).buffer), size = bytes.length;
                  const letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/", parts = [];
                  let text = "";
                  for (let i = 0; i < size; i += 3) {
                    const word = bytes[i] << 16 | (bytes[i+1] ?? 0) << 8 | (bytes[i+2] ?? 0);
                    text += letters[word >> 18] + letters[word >> 12 & 63] +
                      (i + 1 < size ? letters[word >> 6 & 63] : "=") + (i + 2 < size ? letters[word & 63] : "=");
                    if (text.length > 8192) { parts.push(text); text = ""; }
                  }
                  parts.push(text);
                  return parts.join("");
                },
                decode: (text, type) => {
                  const Kind = ({f64: Float64Array, f32: Float32Array, u32: Uint32Array})[type];
                  if (!Kind) throw Error("type is f64, f32 or u32");
                  const letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
                  const table = new Uint8Array(128).fill(255);
                  for (let i = 0; i < 64; i++) table[letters.charCodeAt(i)] = i;
                  if (typeof text !== "string" || text.length % 4) throw Error("invalid base64");
                  const pad = text.endsWith("==") ? 2 : text.endsWith("=") ? 1 : 0;
                  const bytes = new Uint8Array(text.length / 4 * 3 - pad);
                  for (let i = 0; i < text.length - pad; i++)
                    if (!(table[text.charCodeAt(i)] < 64)) throw Error("invalid base64");
                  if (pad) table[61] = 0;
                  for (let i = 0, o = 0; i < text.length; i += 4) {
                    const word = table[text.charCodeAt(i)] << 18 | table[text.charCodeAt(i+1)] << 12 |
                      table[text.charCodeAt(i+2)] << 6 | table[text.charCodeAt(i+3)];
                    bytes[o++] = word >> 16;
                    bytes[o++] = word >> 8;
                    bytes[o++] = word;
                  }
                  return new Kind(bytes.buffer);
                }
    """
}

exit(ExtensionWorkerMain.run())
