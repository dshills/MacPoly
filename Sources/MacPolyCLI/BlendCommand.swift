import Foundation
import PolyExchange
import PolyStorage

/// Native Blender project migration. Inspection and edits emit the same
/// versioned inventory so a batch can pin the next operation to a digest.
enum BlendCommand {
    static func run(_ arguments: [String]) -> CLIExitCode {
        let usage = """
        macpoly blend preflight source.macpoly [--editable-motion]
        macpoly blend save source.macpoly new.blend [--accept-losses] [--editable-motion]
        macpoly blend inspect source.blend
        macpoly blend convert source.blend copy.macpoly [--accept-losses] [--library-root directory]
        macpoly blend edit source.blend changes.json copy.blend [--relative-remap project-root]
        """
        if arguments == ["--help"] { CLIIO.writeStdout(usage+"\n"); return .ok }
        guard arguments.count >= 2 else { CLIIO.writeStderr(usage+"\n"); return .usage }
        let source = URL(fileURLWithPath:arguments[1])
        do {
            if arguments[0] == "preflight" || arguments[0] == "save" {
                let write = arguments[0] == "save"
                let tail = arguments.dropFirst(write ? 3 : 2)
                let accept = tail.contains("--accept-losses"), editable = tail.contains("--editable-motion")
                guard arguments.count >= (write ? 3 : 2), !accept || write,
                      tail.count == (accept ? 1 : 0) + (editable ? 1 : 0) else {
                    CLIIO.writeStderr(usage+"\n")
                    return .usage
                }
                let snapshot = try PackageReader().read(at:source).snapshot
                let report = BlendSave.preflight(snapshot:snapshot,editableMotion:editable)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]
                CLIIO.writeStdout(String(decoding:try encoder.encode(report),as:UTF8.self)+"\n")
                if report.isBlocked { return .unsupportedOrUnapprovedLoss }
                if write {
                    _ = try BlendSave.write(snapshot:snapshot,to:URL(fileURLWithPath:arguments[2]),acceptLosses:accept,editableMotion:editable)
                }
                return .ok
            }
            let project = try BlendProject(from:source)
            let inventory: BlendInventory
            switch arguments[0] {
            case "inspect" where arguments.count == 2:
                inventory = project.inventory
            case "convert" where arguments.count >= 3:
                var tail = arguments.dropFirst(3)
                let approved = tail.first == "--accept-losses"
                if approved { tail = tail.dropFirst() }
                var library: URL?
                if !tail.isEmpty {
                    guard tail.count == 2, tail.first == "--library-root", let path = tail.last else {
                        CLIIO.writeStderr(usage+"\n")
                        return .usage
                    }
                    library = URL(fileURLWithPath:path,isDirectory:true)
                }
                let destination = URL(fileURLWithPath:arguments[2])
                guard destination.pathExtension.lowercased() == "macpoly" else {
                    throw ExchangeError.invalidInput("Choose a new .macpoly destination.")
                }
                let doc = try project.convert(acceptLosses:approved,libraryRoot:library)
                try PackageMigration.saveMigratedCopy(snapshot:doc,from:source,to:destination)
                inventory = project.inventory
            case "edit" where arguments.count == 4 || (arguments.count == 6 && arguments[4] == "--relative-remap"):
                let remap = arguments.count == 6 ? URL(fileURLWithPath:arguments[5],isDirectory:true) : nil
                let plan = URL(fileURLWithPath:arguments[2])
                let root = try ExchangeRoot(plan.deletingLastPathComponent().resolvingSymlinksInPath())
                let name = plan.lastPathComponent.addingPercentEncoding(withAllowedCharacters:.alphanumerics) ?? ""
                let data = try root.read(name,relativeTo:plan,maximumBytes:4 << 20)
                let changes = try JSONDecoder().decode(BlendChanges.self,from:data)
                inventory = try project.writeCopy(changes,to:URL(fileURLWithPath:arguments[3]),relativeRemapRoot:remap)
            default:
                CLIIO.writeStderr(usage+"\n")
                return .usage
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]
            CLIIO.writeStdout(String(decoding:try encoder.encode(inventory),as:UTF8.self)+"\n")
            return .ok
        } catch {
            CLIIO.writeStderr(error.localizedDescription+"\n")
            switch error {
            case ExchangeError.unsupportedFeature: return .unsupportedOrUnapprovedLoss
            case ExchangeError.ioFailure, is CocoaError, is StorageError: return .ioOrPermission
            default: return .invalidInput
            }
        }
    }
}
