#if DEBUG
import AppKit
import PolyCore
import SwiftUI
import simd

/// Interface pictures of the project palette. "palette-check" also drives the real canvas and the undo steps.
@MainActor
extension InterfacePicture {
    /// The painted pine with a palette of its own and three looks. The stone keeps a plain material that follows ‘Stone’.
    private static func planted(_ controller: StudioWindowController, look: String = "Summer") async throws -> (state: DocumentEditorState, ids: [String: ObjectID]) {
        let (state, ids) = try await pine(controller)
        var palette = ProjectPalette(lookName: "Summer")
        func hex(_ v: Int) -> SIMD3<Double> { ColorPaintTool.linear(SIMD3(Double(v >> 16 & 255), Double(v >> 8 & 255), Double(v & 255)) / 255) }
        let looks: [(String, [Int])] = [("Summer", [0x7FA650, 0x2F6B4F, 0x7A4E33, 0x8C97A3, 0xF2B84B]), ("Autumn", [0xB9A25A, 0xC8652F, 0x5F3F2E, 0x8B8A88, 0x9E2F2A]),
                                        ("Winter", [0xE9F0F5, 0x5C8C93, 0x5B4A48, 0xAEB9C7, 0xD9F0FF])]
        for (name, color) in zip(["Grass", "Leaves", "Bark", "Stone", "Accent"], looks[0].1) { try palette.add(name, .init(color: hex(color))) }
        for (name, colors) in looks.dropFirst() {
            let id = try palette.addLook(name)
            for (slot, color) in colors.enumerated() { palette.set(slot: slot, .init(color: hex(color)), look: id) }
        }
        PaletteActions.run(state) { try $0.paletteCommand(palette, label: "Make Palette") }
        for (name, slot) in [("Ground", 0), ("Trunk", 2), ("Lower", 1), ("Middle", 1), ("Top", 1)] {
            guard let id = ids[name], let color = palette.paint(slot: slot)?.color else { continue }
            _ = state.commit(try ColorPainting.fill([id], color: color, paletteSlot: slot, in: state.committedSnapshot))
        }
        if let stone = ids["Stone"] { PaletteActions.run(state) { try $0.assigningPaletteColor(3, to: [stone]) } }
        let paint = state.colorPaint
        await paint.settle(state)
        paint.paint(with: 4)
        paint.wholeFaces = true
        paint.radius = 0.12
        for p in [SIMD2(0.46, 0.36), [0.545, 0.47], [0.47, 0.57]] { try await brush([p], controller) }
        if look != "Summer" { PaletteActions.edit(state, "Look") { palette in palette.choose(look: palette.look(named: look)!.id) } }
        await paint.settle(state)
        try await Task.sleep(for: .seconds(1))
        return (state, ids)
    }

    private static func checks(_ controller: StudioWindowController) async throws {
        let (state, ids) = try await planted(controller), paint = state.colorPaint
        func corners(_ name: String) -> [SIMD4<Float>] { ids[name].flatMap { state.snapshot.objects[$0]?.kind.meshData?.meshID }.flatMap { state.snapshot.meshes[$0]?.cornerColors() } ?? [] }
        func ink(_ name: String) -> SIMD4<Float> { SIMD4(SIMD4(state.snapshot.paletteColor(named: name) ?? .zero, 1)) }
        func stone() -> SIMD4<Double>? { ids["Stone"].flatMap { state.snapshot.objects[$0]?.kind.meshData?.materialSlots.first }.flatMap { $0 }.flatMap { state.snapshot.materials[$0]?.baseColorFactor } }
        try colorCheck(["Top", "Middle", "Lower"].contains { corners($0).contains(ink("Accent")) } && corners("Ground").allSatisfy { $0 == ink("Grass") }, "the brush paints with palette colors")
        let summer = state.snapshot, steps = state.history.undoCount, brushColor = paint.color
        PaletteActions.nextLook(state)
        try await colorPause()
        try colorCheck(state.history.undoCount == steps + 1 && state.snapshot.palette?.activeLook.name == "Autumn", "a look is one undo step")
        try colorCheck(Set(corners("Ground")) == [ink("Grass")] && ink("Grass") != SIMD4(SIMD4(summer.paletteColor(named: "Grass") ?? .zero, 1)), "the paint follows")
        try colorCheck(stone().map { SIMD3($0.x, $0.y, $0.z) } == state.snapshot.paletteColor(named: "Stone"), "the material follows")
        try colorCheck(paint.paletteSlot == 4 && paint.color != brushColor, "the brush keeps its palette color")
        PaletteActions.nextLook(state); try await colorPause()
        PaletteActions.nextLook(state); try await colorPause()
        try colorCheck(state.snapshot.palette?.activeLook.name == "Summer" && state.snapshot.materials == summer.materials, "back in summer")
        for name in ["Ground", "Top", "Lower"] {
            let id = ids[name].flatMap { summer.objects[$0]?.kind.meshData?.meshID }
            try colorCheck(id.flatMap { summer.meshes[$0]?.cornerColors() } == corners(name), "\(name) has exactly the colors it had")
        }
        state.performUndo(); try await colorPause()
        try colorCheck(state.snapshot.palette?.activeLook.name == "Winter", "undo goes back one look")
        paint.color = [1, 0, 0]
        try colorCheck(paint.paletteSlot == nil, "another color lets go of the palette")
        print("PALETTE CHECKS PASSED")
    }

    private static func editor(_ controller: StudioWindowController, light: Bool) async throws {
        let (state, _) = try await planted(controller)
        guard let paint = state.snapshot.palette?.paint(slot: 1) else { return }
        let colors = state.preferences.appearance.palette(scheme: light ? .light : .dark)
        let host = NSHostingController(rootView: PaletteColorEditor(editor: state, slot: 1, name: "Leaves", paint: paint).environment(\.studioColors, colors).tint(colors.accent).background(colors.sidebar))
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.borderless]
        window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        let size = host.sizeThatFits(in: NSSize(width: 400, height: 500))
        window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 700, y: InterfaceSnapshots.origin.y + 400, width: size.width, height: size.height), display: true)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        try await Task.sleep(for: .milliseconds(500))
    }

    static var projectPalettes: [InterfacePicture] {
        func shot(_ name: String, _ size: NSSize = NSSize(width: 1500, height: 1100), light: Bool = false, on surface: SurfaceTask = .paint,
                  _ make: @escaping @MainActor (StudioWindowController) async throws -> Void) -> InterfacePicture {
            InterfacePicture(name, size: size, appearance: light ? .light : .dark, settle: 1500, stage: .uvMaterials, surface: surface, prepare: make)
        }
        func calm(_ controller: StudioWindowController, _ look: String) async throws {
            let (state, _) = try await planted(controller, look: look)
            state.setTexturePaintMode(false)
            controller.chrome.surfaceTask = .materials
            _ = state.commit(.selectObjects(ids: []))
        }
        return [
            shot("palette-empty") { _ = try await pine($0) },
            shot("palette-paint") { _ = try await planted($0) }, shot("palette-paint-light", light: true) { _ = try await planted($0) },
            shot("palette-small", NSSize(width: 1024, height: 700)) { _ = try await planted($0) },
            shot("palette-materials", on: .materials) { try await calm($0, "Summer") }, shot("palette-materials-light", light: true, on: .materials) { try await calm($0, "Autumn") },
            shot("palette-winter") { _ = try await planted($0, look: "Winter") },
            shot("palette-editor") { try await editor($0, light: false) }, shot("palette-editor-light", light: true) { try await editor($0, light: true) },
            shot("palette-check") { try await checks($0) }
        ]
    }
}
#endif
