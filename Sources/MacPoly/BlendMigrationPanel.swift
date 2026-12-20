import AppKit
import PolyExchange
import PolyStorage
import UniformTypeIdentifiers

extension StudioWindowController {
    @objc public func migrateBlendAction(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.title = "Inspect Blender Project"
        panel.allowedContentTypes = [UTType(filenameExtension:"blend") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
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
            if !info.controls.isEmpty { summary.addButton(withTitle:"Edit Blender Copy…") }
            switch summary.runModal() {
            case .alertFirstButtonReturn:
                let target = NSSavePanel()
                target.title = "Save Native Conversion"
                target.nameFieldStringValue = url.deletingPathExtension().lastPathComponent+".macpoly"
                target.allowedContentTypes = [UTType(filenameExtension:"macpoly") ?? .package]
                guard target.runModal() == .OK, let destination = target.url else { return }
                let doc = try project.convert(acceptLosses:true)
                try PackageMigration.saveMigratedCopy(snapshot:doc,from:url,to:destination)
                NSDocumentController.shared.openDocument(withContentsOf:destination,display:true) { _,_,error in
                    if let error { NSApp.presentError(error) }
                }
            case .alertThirdButtonReturn:
                let editor = NSAlert()
                editor.messageText = "Edit a control in a sibling copy"
                editor.informativeText = "Values use Blender axes and units. Choose a new filename next to the original. Embedded scripts remain in the copy."
                let choice = NSPopUpButton(frame:.init(x:0,y:0,width:480,height:26))
                choice.addItems(withTitles:info.controls.prefix(2000).map { "\($0.path)  =  \($0.value)" })
                let number = NSTextField(string:"")
                number.placeholderString = "New numeric value"
                let controls = NSStackView(views:[choice,number])
                controls.orientation = .vertical
                controls.alignment = .leading
                number.widthAnchor.constraint(equalToConstant:480).isActive = true
                controls.frame = NSRect(x:0,y:0,width:480,height:62)
                editor.accessoryView = controls
                editor.addButton(withTitle:"Choose Destination…")
                editor.addButton(withTitle:"Cancel")
                guard editor.runModal() == .alertFirstButtonReturn else { return }
                guard let value = Double(number.stringValue), info.controls.indices.contains(choice.indexOfSelectedItem) else {
                    throw ExchangeError.invalidInput("Select a control and enter its new value.")
                }
                let control = info.controls[choice.indexOfSelectedItem]
                let target = NSSavePanel()
                target.directoryURL = url.deletingLastPathComponent()
                target.nameFieldStringValue = url.deletingPathExtension().lastPathComponent+"-edited.blend"
                target.allowedContentTypes = panel.allowedContentTypes
                guard target.runModal() == .OK, let destination = target.url else { return }
                try project.writeCopy(.init(sourceSHA256:info.sourceSHA256,values:[control.path:value]),to:destination)
                macPolyDocument.editorState.statusBannerMessage = "Wrote \(destination.lastPathComponent)"
            default: break
            }
        } catch { NSApp.presentError(error) }
    }
}
