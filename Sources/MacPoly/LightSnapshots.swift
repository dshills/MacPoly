#if DEBUG
import AppKit
import PolyCore
import PolyMetal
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

    /// Each kind of light with its handles, on the real canvas.
    static let lightHandles: [InterfacePicture] = {
        let lamps: [(String, LightData, SIMD3<Double>, Double)] = [
            ("spot", LightData(kind: .spot(innerConeDegrees: 20, outerConeDegrees: 34), intensity: 60, range: 3.4, shaping: .init(sourceRadius: 0.12)), [-1.2, 3, 0.8], -1.2),
            ("point", LightData(kind: .point, intensity: 40, range: 1.6, shaping: .init(sourceRadius: 0.3)), [1.3, 1.6, 0.8], 0),
            ("area", LightData(kind: .area(width: 1.6, height: 1), intensity: 18, shaping: .init(outline: .ellipse)), [-1.2, 2.4, 1.2], -0.9),
            ("sun", LightData(kind: .directional, intensity: 5, shaping: .init(sunAngleDegrees: 6)), [1.4, 2.6, 0.6], -0.8)
        ]
        return lamps.flatMap { name, light, place, tilt in
            [StudioAppearance.dark, .light].map { look in
                InterfacePicture("light-handles-\(name)" + (look == .light ? "-light" : ""), size: name == "spot" ? NSSize(width: 1024, height: 728) : NSSize(width: 1728, height: 1080),
                                 appearance: look, settle: 1500) { controller in
                    let state = controller.macPolyDocument.editorState
                    let lamp = SceneObject(name: "Lamp", collectionID: state.snapshot.rootCollectionID,
                                           transform: Transform(translation: place, rotation: Quatd(axis: [1, 0, 0], angleRadians: tilt)), kind: .light(light))
                    guard state.commit(.addObject(object: lamp)) else { throw CocoaError(.coderInvalidValue) }
                    state.updateSelection { $0.selectSingleObject(lamp.id) }
                    state.activeGizmoTool = .select
                }
            }
        }
    }()

    /// Off, set by angle at sunset, set by place at dusk, and the pattern chooser.
    static let sunSky: [InterfacePicture] = [false, true].map { light in
        InterfacePicture("sun-sky" + (light ? "-light" : ""), size: NSSize(width: 1400, height: 800),
                         appearance: light ? .light : .dark, settle: 1500) { _ in
            lightDocuments = []
            let palette = UserPreferences.shared.appearance.palette(scheme: light ? .light : .dark)
            let paris = SunMoment(latitude: 48.86, longitude: 2.35, utcOffsetHours: 2, year: 2026, month: 6, day: 21, hour: 22.25)
            let skies: [SunSky?] = [nil, SunSky(placement: .angles(elevation: 3, azimuth: 200), haze: 0.35), SunSky(placement: .moment(paris))]
            let states = skies.map { sky in
                let document = MacPolyDocument(template: .defaultScene), state = document.editorState
                lightDocuments.append(document)
                if let sky { _ = state.commit(state.snapshot.commandToUse(sky)) }
                return state
            }
            let data = LightData(kind: .spot(innerConeDegrees: 20, outerConeDegrees: 35), shaping: .init(pattern: .profile(LightProfile.builtIn[2])))
            let lamp = SceneObject(name: "Lamp", collectionID: states[0].snapshot.rootCollectionID, kind: .light(data))
            let host = NSHostingController(rootView: HStack(alignment: .top, spacing: 0) {
                ForEach(states.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 10) { SunSkyControls(editor: states[index]) }.frame(width: 300).padding(10)
                }
                LightPatternRow(editor: states[0], object: lamp, light: data).chooser.padding(10)
            }
            .font(.system(size: 12)).frame(maxHeight: .infinity, alignment: .top)
            .environment(\.studioColors, palette).tint(palette.accent).background(palette.sidebar))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 20, y: InterfaceSnapshots.origin.y + 10, width: 1320, height: 720), display: true)
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
        }
    }

    /// The Mix Lights window with a rendered picture, and before any light has a group.
    static let lightMix: [InterfacePicture] = [
        lightMix("start", light: false), lightMix("start", light: true), lightMix("mixed", light: false), lightMix("mixed", light: true), lightMix("small", light: false)
    ]

    private static func lightMix(_ step: String, light: Bool) -> InterfacePicture {
        let isSmall = step == "small", look: StudioAppearance = light ? .light : .dark
        return InterfacePicture("light-mix-\(step)" + (light ? "-light" : ""), size: isSmall ? NSSize(width: 1024, height: 700) : NSSize(width: 1240, height: 800),
                                appearance: look, settle: 1500) { _ in
            let document = MacPolyDocument(template: .defaultScene), state = document.editorState
            lightDocuments = [document]
            let palette = UserPreferences.shared.appearance.palette(scheme: light ? .light : .dark)
            let session = LightMixSession()
            if step != "start" {
                let root = state.snapshot.rootCollectionID
                let lamps: [(String, LightData, SIMD3<Double>)] = [
                    ("Lantern", LightData(kind: .point, color: [1, 0.62, 0.3], intensity: 26, shaping: .init(sourceRadius: 0.15, group: "Lanterns")), [-2, 1.6, 1.6]),
                    ("Lantern 2", LightData(kind: .point, color: [1, 0.62, 0.3], intensity: 18, shaping: .init(sourceRadius: 0.15, group: "Lanterns")), [1.4, 0.9, 2.2]),
                    ("Moon", LightData(kind: .point, color: [0.45, 0.6, 1], intensity: 60, shaping: .init(sourceRadius: 0.4, group: "Moonlight")), [2.4, 3.4, -1.6])
                ]
                var commands = [DocumentCommand]()
                for (name, data, place) in lamps {
                    let object = SceneObject(name: name, collectionID: root, transform: Transform(translation: place), kind: .light(data))
                    commands.append(.addObject(object: object))
                }
                guard state.commit(.batch(commands: commands, label: "Lamps")) else { throw CocoaError(.coderInvalidValue) }
                session.render(QuickRenderRequest(editor: state, useCamera: true, supportsTracing: true), scale: 0.4)
                for _ in 0..<1200 where session.names.isEmpty && session.message == nil { try await Task.sleep(for: .milliseconds(100)) }
                guard !session.names.isEmpty else { throw CocoaError(.coderInvalidValue) }
                session.mixes = ["Lanterns": LightMix(stops: 1.3), "Moonlight": LightMix(stops: -0.7, tint: [0.7, 0.85, 1])]
            }
            let host = NSHostingController(rootView: LightMixSheet(editor: state, session: session)
                .environment(\.studioColors, palette).tint(palette.accent))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 20, y: InterfaceSnapshots.origin.y + 10, width: isSmall ? 940 : 1120, height: isSmall ? 600 : 700), display: true)
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
        }
    }

    /// The Light Layers window: the whole picture, one layer, and a small window.
    static let lightLayers: [InterfacePicture] = [
        lightLayers("picture", shown: nil, light: false), lightLayers("reflections", shown: .reflections, light: false),
        lightLayers("glass", shown: .throughGlass, light: true), lightLayers("small", shown: .shadow, light: false)
    ]

    private static func lightLayers(_ name: String, shown: LightLayer?, light: Bool) -> InterfacePicture {
        let isSmall = name == "small"
        return InterfacePicture("light-layers-\(name)", example: "PerfumeBottle", size: isSmall ? NSSize(width: 1024, height: 700) : NSSize(width: 1300, height: 860),
                                appearance: light ? .light : .dark, settle: 1500) { controller in
            let state = controller.macPolyDocument.editorState, palette = UserPreferences.shared.appearance.palette(scheme: light ? .light : .dark)
            let session = LightLayersSession()
            session.render(QuickRenderRequest(editor: state, useCamera: true, supportsTracing: true), scale: 0.3)
            for _ in 0..<1800 where session.images.isEmpty && session.message == nil { try await Task.sleep(for: .milliseconds(100)) }
            guard !session.images.isEmpty else { throw CocoaError(.coderInvalidValue, userInfo: [NSLocalizedDescriptionKey: session.message ?? "The layers were not rendered."]) }
            session.shown = shown
            let host = NSHostingController(rootView: LightLayersSheet(editor: state, session: session)
                .environment(\.studioColors, palette).tint(palette.accent))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 20, y: InterfaceSnapshots.origin.y + 10, width: isSmall ? 940 : 1180, height: isSmall ? 600 : 760), display: true)
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
        }
    }
}
#endif
