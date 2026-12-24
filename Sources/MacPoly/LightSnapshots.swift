#if DEBUG
import AppKit
import PolyCore
import SwiftUI

/// Pictures of the light settings for each kind of light, at the width of the inspector.
@MainActor
extension InterfacePicture {
    private static var lightDocuments: [MacPolyDocument] = []

    static let lights: [InterfacePicture] = [false, true].map { light in
        InterfacePicture("lights" + (light ? "-light" : ""), size: NSSize(width: 1400, height: 800),
                         appearance: light ? .light : .dark, settle: 1500) { _ in
            lightDocuments = []
            let palette = UserPreferences.shared.appearance.palette(scheme: light ? .light : .dark)
            let kinds: [LightData] = [
                LightData(kind: .directional, intensity: 5),
                LightData(kind: .point, intensity: 40, shaping: .init(sourceRadius: 0.2, temperatureKelvin: 2700, exposureStops: 1, group: "Lanterns")),
                LightData(kind: .spot(innerConeDegrees: 20, outerConeDegrees: 35), intensity: 60, shaping: .init(sourceRadius: 0.03, temperatureKelvin: 8000)),
                LightData(kind: .area(width: 2.4, height: 1.6), color: SIMD3(1, 0.4, 0.7), intensity: 18, shaping: .init(outline: .ellipse))
            ]
            let columns = kinds.enumerated().map { index, data in
                let document = MacPolyDocument(template: .defaultScene), state = document.editorState
                lightDocuments.append(document)
                var data = data
                if index == 1 { data.shaping.reach = .except(state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }) }
                let object = SceneObject(name: "Light", collectionID: state.snapshot.rootCollectionID, kind: .light(data))
                _ = state.commit(.addObject(object: object))
                return LightSection(editor: state, object: object, light: data).font(.system(size: 12)).frame(width: 300).padding(10)
            }
            let host = NSHostingController(rootView: HStack(alignment: .top, spacing: 0) { ForEach(columns.indices, id: \.self) { columns[$0] } }
                .frame(maxHeight: .infinity, alignment: .top)
                .environment(\.studioColors, palette).tint(palette.accent).background(palette.sidebar))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 20, y: InterfaceSnapshots.origin.y + 10, width: 1280, height: 720), display: true)
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
        }
    }
}
#endif
