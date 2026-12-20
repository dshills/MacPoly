import Foundation
import PolyCore
import PolyExchange
import PolyStorage

enum SplatCommand {
    static func run(_ args: [String]) -> CLIExitCode {
        let usage = """
        macpoly exchange import scan.spz --output scan.macpoly
        macpoly splats <scan.spz|scan.macpoly> image.png [--object UUID]
            [--width 768 --height 512 --yaw 0 --pitch 15 --zoom 1]
        macpoly splats scan.macpoly original.spz [--object UUID]
        Preview one Gaussian source in its local space or extract original bytes. New files only.
        """
        if args == ["--help"] { CLIIO.writeStdout(usage+"\n"); return .ok }
        guard args.count >= 2 else { CLIIO.writeStderr(usage+"\n"); return .usage }
        let input = URL(fileURLWithPath: args[0])
        let output = URL(fileURLWithPath: args[1])
        let package = input.pathExtension.lowercased() == "macpoly"
        let extract = output.pathExtension.lowercased() == "spz"
        var values = [String: String]()
        var options = args.dropFirst(2).makeIterator()
        while let key = options.next() {
            guard values[key] == nil, let value = options.next(),
                  (package && key == "--object") || (!extract && ["--width", "--height", "--yaw", "--pitch", "--zoom"].contains(key)) else {
                CLIIO.writeStderr(usage+"\n")
                return .usage
            }
            values[key] = value
        }
        guard package || input.pathExtension.lowercased() == "spz", package && extract || output.pathExtension.lowercased() == "png",
              let width = Int(values["--width"] ?? "768"), let height = Int(values["--height"] ?? "512"),
              let yaw = Float(values["--yaw"] ?? "0"), let pitch = Float(values["--pitch"] ?? "15"),
              let zoom = Float(values["--zoom"] ?? "1") else {
            CLIIO.writeStderr(usage+"\n")
            return .usage
        }
        do {
            let source: SPZSource
            if package {
                let result = try PackageReader().read(at: input)
                guard !result.requiresRepair else { throw ExchangeError.invalidInput("Repair the package first.") }
                let doc = result.snapshot
                let matches = doc.objectOrder.compactMap { id -> SPZSource? in
                    if let ref = values["--object"], ObjectID(uuidString: ref) != id { return nil }
                    guard let mesh = doc.objects[id]?.kind.meshData?.meshID,
                          case .splats(let cloud) = doc.geometrySources[mesh] else { return nil }
                    return cloud
                }
                guard matches.count == 1 else {
                    throw ExchangeError.invalidInput("Choose exactly one Gaussian object with --object UUID.")
                }
                source = matches[0]
            } else {
                source = try SplatImport.source(input)
            }
            let info = source.info
            if extract {
                try source.packed.write(to: output, options: .withoutOverwriting)
            } else {
                let image = try SplatPreview(cloud: source.cloud(), width: width, height: height,
                                             yaw: yaw, pitch: pitch, zoom: zoom)
                try image.writePNG(to: output)
            }
            CLIIO.writeStdout("SPZ v\(info.version) · \(info.count) Gaussians · SH degree \(info.degree) · \(output.path)\n")
            return .ok
        } catch {
            CLIIO.writeStderr(error.localizedDescription+"\n")
            switch error {
            case ExchangeError.ioFailure, is CocoaError, is POSIXError: return .ioOrPermission
            default: return .invalidInput
            }
        }
    }
}
