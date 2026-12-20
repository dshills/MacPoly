import AppKit
import PolyMetal

/// An isolated test launch can acknowledge the first usable empty viewport
/// over stdout. Regular app launches do not install an observer or change focus.
extension ViewportMTKView {
    static var measuresLaunch: Bool {
        let process = ProcessInfo.processInfo
        return process.arguments.contains("--measure-empty-launch") &&
               process.arguments.contains("--empty") && process.environment["MACPOLY_ISOLATED_DEFAULTS"] == "1"
    }

    func installLaunchMeasurement() {
        guard Self.measuresLaunch else { return }
        renderer.onPresentation = { [weak self] sample in
            guard let self, sample.isCurrent, sample.presentedTime > 0 else { return }
            DispatchQueue.main.async {
                guard let window = self.window, window.isVisible, window.attachedSheet == nil,
                      let packet = self.renderer.currentPacket, packet.packetIdentity == sample.packetIdentity,
                      packet.instances.isEmpty, !packet.hasBlockingErrors,
                      !self.editorState.committedSnapshot.isReadOnly,
                      window.makeFirstResponder(self), window.firstResponder === self else {
                    self.renderer.requestRedraw()
                    return
                }
                self.renderer.onPresentation = nil
                let timing = "MACPOLY_EMPTY_READY \(sample.frameSerial) \(sample.presentedTime)\n"
                FileHandle.standardOutput.write(Data(timing.utf8))
                NSApp.terminate(nil)
            }
        }
        // Retry if WindowServer drops the first drawable during activation.
        Task { @MainActor [weak self] in
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(150))
                guard let self, self.renderer.onPresentation != nil else { return }
                self.renderer.requestRedraw()
            }
        }
    }
}
