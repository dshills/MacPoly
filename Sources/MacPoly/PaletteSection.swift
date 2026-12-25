import PolyCore
import SwiftUI
import simd

/// The colors that the whole project shares, and its looks. The Paint page paints with them, the Materials page puts them on shapes.
struct PaletteSection: View {
    enum Place { case paint, materials }

    @Environment(\.studioColors) private var colors
    let editor: DocumentEditorState
    let place: Place
    @State private var editing: Int?
    @State private var renaming: UUID?
    @State private var newName = ""
    @FocusState private var nameFocused: Bool

    private var palette: ProjectPalette? { editor.snapshot.palette }

    var body: some View {
        StudioSection("Palette", systemImage: "swatchpalette", count: palette?.colors.count, open: true, identifier: "macpoly.palette.\(place)") {
            if palette != nil { menu }
        } content: {
            if let palette {
                looks(palette)
                if palette.colors.isEmpty { StudioHint("The palette is empty. Choose + to add a color.") }
                grid(palette)
                StudioHint(place == .paint ? "Click a color to paint with it. Double-click to change it everywhere." : "Click a color to put it on the selected shapes. Double-click to change it everywhere.")
            } else {
                StudioHint("Share a few colors between everything in the project, then change the whole set at once, such as from summer to winter.")
                HStack {
                    Button("Collect from Project") { PaletteActions.collect(editor) }
                        .help("Makes a palette from the plain materials and painted colors that are here. Nothing changes its look.")
                        .accessibilityIdentifier("macpoly.palette.collect")
                    Button("Use Ready Colors") { PaletteActions.start(editor) }
                        .help("Starts the palette with twelve colors that go well together")
                        .accessibilityIdentifier("macpoly.palette.start")
                }
                .controlSize(.small).fixedSize()
            }
        }
    }

    private var menu: some View {
        Menu {
            Button("Collect New Colors from Project") { PaletteActions.collect(editor) }
            Button("Next Look") { PaletteActions.nextLook(editor) }.disabled((palette?.looks.count ?? 0) < 2)
            Divider()
            Button("Remove Palette", role: .destructive) { PaletteActions.run(editor) { try $0.paletteCommand(nil, label: "Remove Palette") } }
        } label: { Image(systemName: "ellipsis").accessibilityLabel("More for the palette").frame(width: 24, height: 24) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("More for the palette")
            .accessibilityIdentifier("macpoly.palette.more")
    }

    // MARK: Looks

    private func looks(_ palette: ProjectPalette) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(palette.looks) { look in
                let chosen = look.id == palette.activeLookID
                VStack(spacing: 0) {
                    Button { if !chosen { PaletteActions.edit(editor, "Use \(look.name) Look") { $0.choose(look: look.id) } } } label: {
                        HStack(spacing: 0) {
                            if look.paints.isEmpty { Rectangle().fill(Color.primary.opacity(0.08)) }
                            ForEach(Array(look.paints.enumerated()), id: \.offset) { Rectangle().fill(Color(linear: $0.element.color)) }
                        }
                        .frame(height: 26).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(chosen ? "This look shows now" : "Change the whole project to \(look.name)")
                    .accessibilityLabel("\(look.name) look").accessibilityAddTraits(chosen ? .isSelected : [])
                    .accessibilityIdentifier("macpoly.palette.look.\(look.name)")
                    if renaming == look.id {
                        TextField("Look name", text: $newName).textFieldStyle(.plain).font(.system(size: 11)).focused($nameFocused)
                            .multilineTextAlignment(.center).frame(height: 22)
                            .onSubmit { rename(look) }.onChange(of: nameFocused) { _, now in if !now { rename(look) } }
                    } else {
                        Text(look.name).font(.system(size: 11, weight: chosen ? .semibold : .medium)).lineLimit(1).padding(.horizontal, 5).frame(maxWidth: .infinity).frame(height: 22)
                    }
                }
                .background(chosen ? colors.accent.opacity(0.18) : Color.primary.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(chosen ? colors.accent : Color.primary.opacity(0.12), lineWidth: chosen ? 2 : 1).allowsHitTesting(false) }
                .contextMenu {
                    Button("Rename") { newName = look.name; renaming = look.id; nameFocused = true }
                    Button("Delete", role: .destructive) { PaletteActions.edit(editor, "Delete Look") { try $0.removeLook(look.id) } }.disabled(palette.looks.count < 2)
                }
            }
            if palette.looks.count < ProjectPalette.maximumLooks {
                Button {
                    PaletteActions.edit(editor, "Add Look") { palette in
                        let names = ["Summer", "Autumn", "Winter", "Night", "Look"], free = names.first { palette.look(named: $0) == nil } ?? "Look"
                        palette.choose(look: try palette.addLook(free))
                    }
                } label: {
                    VStack(spacing: 2) { Image(systemName: "plus").font(.system(size: 12, weight: .semibold)); Text("New Look").font(.system(size: 11, weight: .medium)) }
                        .frame(maxWidth: .infinity).frame(height: 48)
                        .background { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help("Starts as a copy of the look that shows. Then change its colors.")
                .accessibilityLabel("New look").accessibilityIdentifier("macpoly.palette.look.add")
            }
        }
    }

    private func rename(_ look: ProjectPalette.Look) {
        guard renaming == look.id else { return }
        renaming = nil
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name != look.name { PaletteActions.edit(editor, "Rename Look") { $0.renameLook(look.id, to: name) } }
    }

    // MARK: Colors

    private func grid(_ palette: ProjectPalette) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 7) {
            ForEach(palette.colors, id: \.slot) { swatch in
                if let paint = palette.paint(slot: swatch.slot) { tile(swatch, paint) }
            }
            if palette.colors.count < ProjectPalette.maximumColors {
                Button {
                    PaletteActions.edit(editor, "Add Palette Color") { palette in
                        let color = ColorPaintTool.linear(editor.colorPaint.color)
                        try palette.add(ProjectPalette.word(for: color), .init(color: color))
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 34)
                            .background { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
                        Text("Add").font(.system(size: 10.5))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help("Adds the color of the brush. Double-click it to change it.")
                .accessibilityLabel("Add a color").accessibilityIdentifier("macpoly.palette.color.add")
            }
        }
    }

    private func isChosen(_ slot: Int) -> Bool {
        switch place {
        case .paint: return editor.colorPaint.paletteSlot == slot
        case .materials:
            let used = editor.selection.selectedObjectIDs.compactMap { editor.snapshot.objects[$0]?.kind.meshData?.materialSlots.first.flatMap { $0 } }
            return !used.isEmpty && used.allSatisfy { palette?.slot(of: $0) == slot }
        }
    }

    private func tile(_ swatch: ProjectPalette.Swatch, _ paint: ProjectPalette.Paint) -> some View {
        let chosen = isChosen(swatch.slot)
        return Button {
            switch place {
            case .paint: editor.colorPaint.paint(with: swatch.slot)
            case .materials: PaletteActions.assign(swatch.slot, editor)
            }
        } label: {
            VStack(spacing: 3) {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(linear: paint.color)).frame(height: 34)
                    .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(chosen ? colors.accent : Color.primary.opacity(0.15), lineWidth: chosen ? 2.5 : 1) }
                Text(swatch.name).font(.system(size: 10.5, weight: chosen ? .semibold : .regular)).lineLimit(1).truncationMode(.tail)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture(count: 2).onEnded { editing = swatch.slot })
        .contextMenu {
            Button("Change Color") { editing = swatch.slot }
            Button("Delete", role: .destructive) { PaletteActions.edit(editor, "Delete Palette Color") { $0.remove(slot: swatch.slot) } }
        }
        .popover(isPresented: Binding(get: { editing == swatch.slot }, set: { if !$0, editing == swatch.slot { editing = nil } }), arrowEdge: .leading) {
            PaletteColorEditor(editor: editor, slot: swatch.slot, name: swatch.name, paint: paint)
        }
        .help(swatch.name).accessibilityLabel(swatch.name).accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityAction(named: "Change Color") { editing = swatch.slot }
        .accessibilityIdentifier("macpoly.palette.color.\(swatch.name)")
    }
}

/// Changes one color in the look that shows. A pause in the dragging makes one undo step.
struct PaletteColorEditor: View {
    let editor: DocumentEditorState
    let slot: Int
    @State var name: String
    @State var paint: ProjectPalette.Paint
    @State private var pending: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Name", text: $name).textFieldStyle(.roundedBorder).onSubmit { rename() }
                .accessibilityIdentifier("macpoly.palette.edit.name")
            ColorPicker("Color", selection: Binding(get: { Color(linear: paint.color) }, set: { color in
                change { $0.color = simd_clamp(color.linearRGB, .zero, .one) }
            }), supportsOpacity: false)
            .accessibilityIdentifier("macpoly.palette.edit.color")
            StudioSlider(title: "Roughness", value: paint.roughness, range: 0...1, format: { "\(Int(($0 * 100).rounded()))%" }) { value in change { $0.roughness = value } }
            StudioSlider(title: "Metal", value: paint.metallic, range: 0...1, format: { "\(Int(($0 * 100).rounded()))%" }) { value in change { $0.metallic = value } }
            if let look = editor.snapshot.palette?.activeLook.name { StudioHint("Changes ‘\(look)’ only. Roughness and metal are for materials.") }
        }
        .padding(14).frame(width: 270)
        .onDisappear { pending?.cancel(); commit(); rename() }
    }

    private func change(_ body: (inout ProjectPalette.Paint) -> Void) {
        body(&paint)
        pending?.cancel()
        pending = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { commit() }
        }
    }

    private func commit() {
        guard let now = editor.snapshot.palette?.paint(slot: slot), now != paint else { return }
        PaletteActions.edit(editor, "Change Palette Color") { $0.set(slot: slot, paint) }
    }

    private func rename() {
        let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let palette = editor.snapshot.palette, let old = palette.colors.first(where: { $0.slot == slot }), !text.isEmpty, text != old.name else { return }
        PaletteActions.edit(editor, "Rename Palette Color") { $0.rename(slot: slot, to: text) }
    }
}

/// What buttons, menus and command search do with the palette. Every action is one undo step.
@MainActor
enum PaletteActions {
    static func run(_ editor: DocumentEditorState, _ make: (DocumentSnapshot) throws -> DocumentCommand) {
        guard !editor.hasActivePreview else { editor.reportTransientError("Apply or cancel the active preview first."); return }
        do { _ = editor.commit(try make(editor.committedSnapshot)) } catch { editor.reportTransientError(error.localizedDescription) }
        editor.colorPaint.followPalette(editor)
    }

    static func edit(_ editor: DocumentEditorState, _ label: String, _ change: (inout ProjectPalette) throws -> Void) {
        run(editor) { scene in
            var palette = scene.palette ?? ProjectPalette()
            try change(&palette)
            return try scene.paletteCommand(palette, label: label)
        }
    }

    static func collect(_ editor: DocumentEditorState) {
        run(editor) { scene in
            let made = try scene.collectingPalette()
            editor.statusBannerMessage = made.left.isEmpty ? "The palette holds \(made.palette.colors.count) colors. Everything looks as before."
                : "The palette is full. \(made.left.count) material\(made.left.count == 1 ? "" : "s") did not fit."
            return made.command
        }
    }

    static func start(_ editor: DocumentEditorState) {
        edit(editor, "Make Palette") { palette in
            for item in ColorPaintPanel.ready { try palette.add(item.name, .init(color: ColorPaintTool.linear(item.color))) }
        }
    }

    static func nextLook(_ editor: DocumentEditorState) {
        guard let palette = editor.committedSnapshot.palette, palette.looks.count > 1, let i = palette.looks.firstIndex(where: { $0.id == palette.activeLookID }) else {
            editor.reportTransientError("The palette has no other look yet. Add one in Paint or Materials.")
            return
        }
        let next = palette.looks[(i + 1) % palette.looks.count]
        edit(editor, "Use \(next.name) Look") { $0.choose(look: next.id) }
    }

    static func assign(_ slot: Int, _ editor: DocumentEditorState) {
        run(editor) { try $0.assigningPaletteColor(slot, to: editor.selection.selectedObjectIDs.sorted()) }
    }

    static func command(_ name: String, _ editor: DocumentEditorState) {
        switch name {
        case "collect": collect(editor)
        case "nextLook": nextLook(editor)
        default: break
        }
    }
}
