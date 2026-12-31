import Foundation
import PolyJobs
import PolyMetal

enum DistributedCommand {
    static let help = """
    Usage: macpoly distributed inspect <scene.json>
           macpoly distributed export <job.json> <shot> <frame> <new-directory>
           macpoly distributed replay <scene-directory> <new-film.rgba>
           macpoly distributed resolve <scene-directory> <film.rgba> <new-film.exr>
    """

    private struct Inventory: Encodable {
        let blobs: [String: Int]
        let filmBytes: Int
        let scene: String
    }

    static func emit<T: Encodable>(_ result: T) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        CLIIO.writeStdout(String(decoding: try encoder.encode(result), as: UTF8.self) + "\n")
    }

    static func run(_ args: [String]) -> CLIExitCode {
        func url(_ index: Int) -> URL { URL(fileURLWithPath: args[index]).standardizedFileURL }
        do {
            switch (args.first, args.count) {
            case ("inspect", 2):
                let file = url(1)
                guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    throw DistributedError("Expected a local scene manifest.")
                }
                let input = try FileHandle(forReadingFrom: file)
                defer { try? input.close() }
                let bytes = try input.read(upToCount: (8 << 20) + 1) ?? Data()
                let scene = try DistributedPackage.decode(bytes)
                try emit(Inventory(blobs: DistributedPackage.inventory(scene), filmBytes: 16 * scene.width * scene.height,
                                   scene: DistributedPackage.digest(bytes)))
            case ("export", 5):
                guard let frame = Int(args[3]) else { throw DistributedError("Expected an integer frame.") }
                let package = try DistributedExport.frame(plan: DeliveryPlan.load(url(1)), root: url(1).deletingLastPathComponent(),
                                                          shot: args[2], frame: frame)
                try package.write(to: url(4))
                try emit(["scene": DistributedPackage.digest(try DistributedPackage.manifest(package.scene))])
            case ("replay", 3):
                let package = try DistributedPackage.load(url(1))
                let token = RenderCancellationToken()
                let signals = RenderCommand.SignalController(token: token)
                defer { signals.stop() }
                // A recovered replay may be byte-perfect. Keep the receipt stable
                // and signal each lost command to the local benchmark on stderr.
                let bytes = try GraphicsResetReport.listening({ event in
                    if let line = GraphicsResetReport.line(for: event) {
                        CLIIO.writeStderr("RENDER_GRAPHICS_RESET " + line + "\n")
                    }
                }) {
                    try DistributedMetal.render(package, isCancelled: { token.isCancelled })
                }
                let receipt = try DistributedFilmReceipt(package: package, data: bytes)
                guard !token.isCancelled else { return .interrupted }
                try bytes.write(to: url(2), options: .withoutOverwriting)
                try emit(receipt)
            case ("resolve", 4):
                let package = try DistributedPackage.load(url(1))
                let file = try FileHandle(forReadingFrom: url(2))
                defer { try? file.close() }
                let bytes = try file.read(upToCount: package.scene.width * package.scene.height * 16 + 1) ?? Data()
                let receipt = try DistributedFilmReceipt(package: package, data: bytes)
                try DistributedFilm.writeEXR(bytes, package: package, to: url(3))
                try emit(receipt)
            default:
                CLIIO.writeStderr(help + "\n" + DistributedHost.help + "\n")
                return .usage
            }
            return .ok
        } catch {
            CLIIO.writeStderr("distributed: \(error.localizedDescription)\n")
            return error is CancellationError ? .interrupted : .invalidInput
        }
    }
}
