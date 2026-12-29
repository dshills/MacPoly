// Keep the scene and camera IDs stable. Save the changed shot only to a new package.
import Foundation
import PolyCore
import PolyStorage

enum LensError: Error { case unexpectedShot, changedOnReopen }

let source = URL(fileURLWithPath: CommandLine.arguments[1])
let target = URL(fileURLWithPath: CommandLine.arguments[2])
let scene = try PackageReader().read(at: source).snapshot
guard !FileManager.default.fileExists(atPath: target.path),
      let id = scene.shotCamera(clipID: scene.renderSettings.activeClipID, frame: 0),
      var camera = scene.objects[id]?.kind.cameraData, camera.projection == .perspective(focalLengthMM: 56)
else { throw LensError.unexpectedShot }
camera.projection = .perspective(focalLengthMM: 70)
let changed = try DocumentReducer.apply(command: .updateCamera(objectID: id, camera: camera),
                                        to: scene, selection: .init()).get().snapshot
_ = try PackageWriter().write(snapshot: changed, to: target)
let saved = try PackageReader().read(at: target).snapshot
guard saved.documentID == scene.documentID, saved.objects[id]?.kind.cameraData == camera,
      saved.semanticHash() == changed.semanticHash(), saved.semanticHash() != scene.semanticHash()
else { throw LensError.changedOnReopen }
