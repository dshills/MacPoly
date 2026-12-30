import AppKit
import PolyExchange
import PolyStorage
import UniformTypeIdentifiers

extension StudioWindowController {
    @objc public func saveBlenderSceneCopy(_ sender: Any?) {
        do {
            try saveBlenderCopy(review: { $0.runModal() }, choose: { name in
                let panel = NSSavePanel()
                panel.title = "Save Blender Scene Copy"
                panel.allowedContentTypes = [UTType(filenameExtension:"blend") ?? .data]
                panel.nameFieldStringValue = name
                return panel.runModal() == .OK ? panel.url : nil
            })
        } catch { NSApp.presentError(error) }
    }

    func saveBlenderCopy(review: (NSAlert) -> NSApplication.ModalResponse, choose: (String) -> URL?) throws {
        let doc = macPolyDocument.editorState.snapshot
        var editable = false
        if doc.skeletons.values.contains(where: { !$0.ikConstraints.isEmpty }) ||
            doc.clips.values.contains(where: { $0.action?.layers.isEmpty == false }) {
            let mode = NSAlert()
            mode.messageText = "How will you use this motion in Blender?"
            mode.informativeText = "For rendering, keep the solved poses. For editing, keep two-bone IK controls and compatible animation strips live. Blender may bend joints differently."
            mode.addButton(withTitle:"Keep Poses")
            mode.addButton(withTitle:"Edit Motion")
            mode.addButton(withTitle:"Cancel")
            switch review(mode) {
            case .alertFirstButtonReturn: break
            case .alertSecondButtonReturn: editable = true
            default: return
            }
        }
        let report = BlendSave.preflight(snapshot:doc,editableMotion:editable)
        let notice = NSAlert()
        notice.messageText = report.isBlocked ? "Cannot save this Blender scene" : "Review Blender scene copy"
        notice.informativeText = "\(report.objects) objects · \(report.meshes) meshes · \(report.polygons) polygons"
        let scroll = NSScrollView(frame:NSRect(x:0,y:0,width:490,height:250))
        scroll.hasVerticalScroller = true
        let view = NSTextView(frame:scroll.bounds)
        view.isEditable = false
        view.isVerticallyResizable = true
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.containerSize = .init(width:scroll.bounds.width,height:CGFloat.greatestFiniteMagnitude)
        let messages = report.isBlocked ? report.errors : report.notes + report.losses
        view.string = messages.joined(separator:"\n\n")
        scroll.documentView = view
        notice.accessoryView = scroll
        notice.addButton(withTitle:report.isBlocked ? "OK" : "Accept Losses and Save…")
        if !report.isBlocked { notice.addButton(withTitle:"Cancel") }
        guard review(notice) == .alertFirstButtonReturn, !report.isBlocked,
              let destination = choose(doc.name + ".blend") else { return }
        try BlendSave.write(snapshot:doc,to:destination,acceptLosses:true,editableMotion:editable)
        macPolyDocument.editorState.statusBannerMessage = "Saved \(destination.lastPathComponent)"
    }

    @objc public func migrateBlendAction(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.title = "Inspect Blender Project"
        panel.allowedContentTypes = [UTType(filenameExtension:"blend") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        inspectBlend(url)
    }

    /// Convert the reviewed archive. Ask for library access only after the
    /// user has chosen conversion, and keep cancellation distinct from omission.
    func saveBlendConversion(_ project: BlendProject, from source: URL,
                             review: (NSAlert) -> NSApplication.ModalResponse,
                             chooseLibrary: () -> URL?, chooseDestination: (String) -> URL?) throws -> URL? {
        var library: URL?
        if project.inventory.resources.contains(where: { $0.type == "Library" }) {
            let notice = NSAlert()
            notice.messageText = "Use linked Blender libraries?"
            notice.informativeText = "Without library access, linked material slots become empty and linked armatures stay in Blender. Choose a folder to copy supported static material values and armature rest data. The copy will not update when the library changes."
            notice.addButton(withTitle:"Continue Without Libraries")
            notice.addButton(withTitle:"Cancel")
            notice.addButton(withTitle:"Choose Library Folder…")
            switch review(notice) {
            case .alertFirstButtonReturn: break
            case .alertThirdButtonReturn:
                guard let folder = chooseLibrary() else { return nil }
                library = folder
            default: return nil
            }
        }
        let name = source.deletingPathExtension().lastPathComponent + ".macpoly"
        guard let destination = chooseDestination(name) else { return nil }
        guard destination.pathExtension.lowercased() == "macpoly" else {
            throw ExchangeError.invalidInput("Choose a new .macpoly destination.")
        }
        let doc = try project.convert(acceptLosses:true,libraryRoot:library)
        try PackageMigration.saveMigratedCopy(snapshot:doc,from:source,to:destination)
        return destination
    }

    func inspectBlend(_ url: URL) {
        do {
            let project = try BlendProject(from:url)
            let info = project.inventory
            let summary = NSAlert()
            summary.messageText = url.lastPathComponent
            summary.informativeText = """
            \(info.format) · \(info.resources.count) resources · \(info.controls.count) editable controls
            Inspection does not run project code or load external libraries. Native conversion omits unsupported resources. A Blender copy retains embedded content.
            """
            let scroll = NSScrollView(frame:NSRect(x:0,y:0,width:490,height:238))
            scroll.hasVerticalScroller = true
            let view = NSTextView(frame:scroll.bounds)
            view.isEditable = false
            view.isVerticallyResizable = true
            view.textContainer?.widthTracksTextView = true
            view.textContainer?.containerSize = .init(width:scroll.bounds.width,height:CGFloat.greatestFiniteMagnitude)
            let names = info.resources.prefix(1000).map {
                "\($0.id)  ·  \($0.type)"+($0.linked ? "  (linked)" : "")+($0.overrides ? "  (override)" : "")
            }
            view.string = (info.conversionLosses+[""]+names).joined(separator:"\n")
            scroll.documentView = view
            summary.accessoryView = scroll
            summary.addButton(withTitle:"Convert to MacPoly…")
            summary.addButton(withTitle:"Cancel")
            summary.addButton(withTitle:"Save Blender Copy…")
            switch summary.runModal() {
            case .alertFirstButtonReturn:
                guard let destination = try saveBlendConversion(project,from:url,review:{ $0.runModal() },chooseLibrary:{
                    let panel = NSOpenPanel()
                    panel.title = "Choose Blender Library Folder"
                    panel.message = "Choose a folder containing the project and its linked Blender files. MacPoly reads direct relative links inside this folder for this conversion only."
                    panel.prompt = "Allow Access"
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.resolvesAliases = false
                    panel.directoryURL = url.deletingLastPathComponent()
                    return panel.runModal() == .OK ? panel.url : nil
                },chooseDestination:{ name in
                    let target = NSSavePanel()
                    target.title = "Save Native Conversion"
                    if !info.conversionLosses.isEmpty { target.prompt = "Accept Losses and Save" }
                    target.nameFieldStringValue = name
                    target.allowedContentTypes = [UTType(filenameExtension:"macpoly") ?? .package]
                    return target.runModal() == .OK ? target.url : nil
                }) else { return }
                NSDocumentController.shared.openDocument(withContentsOf:destination,display:true) { _,_,error in
                    if let error { NSApp.presentError(error) }
                }
            case .alertThirdButtonReturn:
                let editor = NSAlert()
                editor.messageText = "Save a new Blender copy"
                editor.informativeText = "Default copies need a control edit and a sibling filename. For another folder, enable remapping and choose a common directory for both files and the original images and libraries. Embedded scripts remain in the copy."
                let choice = NSPopUpButton(frame:.init(x:0,y:0,width:480,height:26))
                choice.addItems(withTitles:info.controls.prefix(2000).map { "\($0.path)  =  \($0.value)" })
                let number = NSTextField(string:"")
                number.placeholderString = "New value in Blender units · optional with remapping"
                number.isEnabled = !info.controls.isEmpty
                choice.isEnabled = !info.controls.isEmpty
                let remap = NSButton(checkboxWithTitle:"Remap relative links in a project directory…",target:nil,action:nil)
                if info.controls.isEmpty { remap.state = .on }
                let controls = NSStackView(views:[choice,number,remap])
                controls.orientation = .vertical
                controls.alignment = .leading
                number.widthAnchor.constraint(equalToConstant:480).isActive = true
                controls.frame = NSRect(x:0,y:0,width:480,height:94)
                editor.accessoryView = controls
                editor.addButton(withTitle:"Choose Destination…")
                editor.addButton(withTitle:"Cancel")
                guard editor.runModal() == .alertFirstButtonReturn else { return }
                var values = [String:Double]()
                if !number.stringValue.isEmpty || remap.state != .on {
                    guard let value = Double(number.stringValue), info.controls.indices.contains(choice.indexOfSelectedItem) else {
                        throw ExchangeError.invalidInput("Select a control and enter a value, or enable relative remapping.")
                    }
                    values[info.controls[choice.indexOfSelectedItem].path] = value
                }
                var root: URL?
                if remap.state == .on {
                    let folder = NSOpenPanel()
                    folder.title = "Authorize Blender Project Directory"
                    folder.message = "MacPoly checks that relative image and library links resolve to ordinary files under this directory. It does not copy these files or run embedded code."
                    folder.canChooseDirectories = true
                    folder.canChooseFiles = false
                    folder.resolvesAliases = false
                    folder.directoryURL = url.deletingLastPathComponent()
                    guard folder.runModal() == .OK, let directory = folder.url else { return }
                    root = directory
                }
                let target = NSSavePanel()
                target.directoryURL = root ?? url.deletingLastPathComponent()
                target.nameFieldStringValue = url.deletingPathExtension().lastPathComponent+"-edited.blend"
                target.allowedContentTypes = [UTType(filenameExtension:"blend") ?? .data]
                guard target.runModal() == .OK, let destination = target.url else { return }
                let result = try project.writeCopy(.init(sourceSHA256:info.sourceSHA256,values:values),
                                                   to:destination,relativeRemapRoot:root)
                let detail = result.remappedPaths.map { " · \($0.count) links verified" } ?? ""
                macPolyDocument.editorState.statusBannerMessage = "Wrote \(destination.lastPathComponent)"+detail
            default: break
            }
        } catch { NSApp.presentError(error) }
    }
}
