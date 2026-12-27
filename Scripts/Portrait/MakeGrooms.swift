import Foundation
import PolyCore

@main enum MakeGrooms {
    static func main() throws {
        guard (4...5).contains(CommandLine.arguments.count) else {
            throw PolyCoreError.invalidOperation("Expected Optical.macpoly Mira.macpoly output-directory")
        }
        let options =
            try CommandLine.arguments.count == 5
            ? JSONDecoder().decode(
                Options.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[4])))
            : Options()
        let output = URL(fileURLWithPath: CommandLine.arguments[3])
        for (i, name) in ["Lee", "Mira"].enumerated() {
            var study = try Study(
                URL(fileURLWithPath: CommandLine.arguments[i + 1]), mira: i == 1, seed: UInt64(215 + i),
                options: options)
            try study.facial()
            try study.fuzz()
            try study.hair()
            try study.hairline()
            try study.parting()
            try study.temples()
            try study.save(output.appending(path: name + ".macpoly"))
        }
    }
}
