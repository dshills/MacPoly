import AppKit
import Observation
import PolyCore
import PolyAutomation

// MARK: - Native macOS Menu Bar Builder (UI-02 / PLAT-02)

@MainActor
public enum MainMenuBuilder {
    public static func buildMainMenu(appDelegate: AppDelegate) -> NSMenu {
        let mainMenu = NSMenu(title: "MainMenu")

        mainMenu.addItem(buildAppMenu(appDelegate: appDelegate))
        mainMenu.addItem(buildFileMenu(appDelegate: appDelegate))
        mainMenu.addItem(buildEditMenu())
        mainMenu.addItem(buildAddMenu())
        mainMenu.addItem(buildObjectMeshMenu())
        mainMenu.addItem(buildCurveMenu())
        mainMenu.addItem(buildViewMenu())
        mainMenu.addItem(buildWindowMenu(appDelegate: appDelegate))
        mainMenu.addItem(buildHelpMenu(appDelegate: appDelegate))

        return mainMenu
    }

    // MARK: - App Menu

    private static func buildAppMenu(appDelegate: AppDelegate) -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "MacPoly")
        menu.addItem(withTitle: "About MacPoly", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        menu.addItem(.separator())

        let settings = NSMenuItem(title: "Settings…", action: #selector(AppDelegate.openSettingsWindow(_:)), keyEquivalent: ",")
        settings.target = appDelegate
        menu.addItem(settings)

        menu.addItem(.separator())
        let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: "Services")
        services.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        menu.addItem(services)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Hide MacPoly", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(hideOthers)
        menu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit MacPoly", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        item.submenu = menu
        return item
    }

    // MARK: - File Menu

    private static func buildFileMenu(appDelegate: AppDelegate) -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "File")

        let docController = NSDocumentController.shared

        let newTab = NSMenuItem(title: "New Tab", action: #selector(MacPolyDocumentController.newTabAction(_:)), keyEquivalent: "t")
        newTab.target = docController
        menu.addItem(newTab)

        let newDefault = NSMenuItem(title: "New Default Scene", action: #selector(MacPolyDocumentController.newDefaultDocumentAction(_:)), keyEquivalent: "n")
        newDefault.target = docController
        menu.addItem(newDefault)

        let newWindow = NSMenuItem(title: "New Window", action: #selector(MacPolyDocumentController.newWindowAction(_:)), keyEquivalent: "n")
        newWindow.keyEquivalentModifierMask = [.command, .option]
        newWindow.target = docController
        menu.addItem(newWindow)

        let newEmpty = NSMenuItem(title: "New Empty Scene", action: #selector(MacPolyDocumentController.newEmptyDocumentAction(_:)), keyEquivalent: "N")
        newEmpty.keyEquivalentModifierMask = [.command, .shift]
        newEmpty.target = docController
        menu.addItem(newEmpty)

        menu.addItem(.separator())

        let openItem = NSMenuItem(title: "Open…", action: #selector(MacPolyDocumentController.openDocumentAction(_:)), keyEquivalent: "o")
        openItem.target = docController
        menu.addItem(openItem)

        let openWindowItem = NSMenuItem(title: "Open in New Window…", action: #selector(MacPolyDocumentController.openDocumentInNewWindowAction(_:)), keyEquivalent: "o")
        openWindowItem.keyEquivalentModifierMask = [.command, .option]
        openWindowItem.target = docController
        menu.addItem(openWindowItem)

        let openRecent = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        let recentMenu = NSMenu(title: "Open Recent")
        if let controller = docController as? MacPolyDocumentController {
            recentMenu.autoenablesItems = false
            recentMenu.delegate = controller
            controller.menuNeedsUpdate(recentMenu)
        }
        openRecent.submenu = recentMenu
        menu.addItem(openRecent)

        menu.addItem(.separator())
        menu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        menu.addItem(withTitle: "Save", action: #selector(NSDocument.save(_:)), keyEquivalent: "s")

        let saveAs = NSMenuItem(title: "Save As…", action: #selector(NSDocument.saveAs(_:)), keyEquivalent: "S")
        saveAs.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(saveAs)

        let saveCopy = NSMenuItem(title: "Save Copy…", action: #selector(StudioWindowController.saveCopyAction(_:)), keyEquivalent: "S")
        saveCopy.keyEquivalentModifierMask = [.command, .shift, .option]
        menu.addItem(saveCopy)

        menu.addItem(withTitle: "Duplicate", action: #selector(NSDocument.duplicate(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Project Settings…", action: #selector(StudioWindowController.projectSettingsAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Manage Image Links…", action: #selector(StudioWindowController.manageImageLinksAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Revert to Saved", action: #selector(NSDocument.revertToSaved(_:)), keyEquivalent: "")

        menu.addItem(.separator())
        let liveLink = NSMenuItem(title: "MacCad Live Link…", action: #selector(MacPolyDocumentController.openCADLink(_:)), keyEquivalent: "")
        liveLink.target = docController
        menu.addItem(liveLink)
        let characters = NSMenuItem(title: "Character Studio…", action: #selector(MacPolyDocumentController.openCharacterStudio(_:)), keyEquivalent: "")
        characters.target = docController
        menu.addItem(characters)
        menu.addItem(withTitle: "Import…", action: #selector(StudioWindowController.importSceneAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Save Blender Scene Copy…", action: #selector(StudioWindowController.saveBlenderSceneCopy(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Blender Geometry Nodes…", action: #selector(StudioWindowController.exchangeGeometryNodes(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Inspect Blender Project…", action: #selector(StudioWindowController.migrateBlendAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Match Video…", action: #selector(StudioWindowController.matchVideoAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Bring a Move…", action: #selector(StudioWindowController.bringMoveAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Lip Sync…", action: #selector(StudioWindowController.lipSyncAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Motion Capture (BVH)…", action: #selector(StudioWindowController.motionCaptureAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Exchange Profiles…", action: #selector(StudioWindowController.exchangeProfilesAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Import GLB (glTF 2.0)…", action: #selector(StudioWindowController.importGLBAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Import FBX…", action: #selector(StudioWindowController.importFBXAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Import Wavefront OBJ…", action: #selector(StudioWindowController.importOBJAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Import USD / USDZ…", action: #selector(StudioWindowController.importUSDZAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Import STL (3D Print)…", action: #selector(StudioWindowController.importSTLAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Add Reference Pictures…", action: #selector(StudioWindowController.addReferencePicturesAction(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Export Character for Blender or Games…", action: #selector(StudioWindowController.exportCharacterAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Export GLB (glTF 2.0)…", action: #selector(StudioWindowController.exportGLBAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Export Current Pose GLB…", action: #selector(StudioWindowController.exportCurrentPoseGLBAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Export Wavefront OBJ…", action: #selector(StudioWindowController.exportOBJAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Export USDZ (Quick Look / RealityKit)…", action: #selector(StudioWindowController.exportUSDZAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Export Current Pose USDZ…", action: #selector(StudioWindowController.exportCurrentPoseUSDZAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Export STL (3D Print, mm)…", action: #selector(StudioWindowController.exportSTLAction(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Deliver Asset Package (GLB + USDZ + OBJ)…", action: #selector(StudioWindowController.deliverAssetPackageAction(_:)), keyEquivalent: "")

        let _ = appDelegate
        item.submenu = menu
        return item
    }

    // MARK: - Edit Menu

    private static func buildEditMenu() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Edit")

        menu.addItem(withTitle: "Undo", action: #selector(StudioWindowController.performStudioUndo(_:)), keyEquivalent: "z")
        let redo = NSMenuItem(title: "Redo", action: #selector(StudioWindowController.performStudioRedo(_:)), keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(redo)
        addLastActionItems(to: menu)
        menu.addItem(.separator())
        addPrecisionItems(to: menu)

        menu.addItem(.separator())
        menu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let inPlace = menu.addItem(withTitle: "Paste in Place", action: #selector(StudioWindowController.pasteInPlaceAction(_:)), keyEquivalent: "V")
        inPlace.keyEquivalentModifierMask = [.command, .shift]

        menu.addItem(.separator())
        menu.addItem(withTitle: "Move to Collection…", action: #selector(StudioWindowController.moveToCollectionAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Align & Distribute…", action: #selector(StudioWindowController.arrangeObjectsAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Batch Rename…", action: #selector(StudioWindowController.batchRenameAction(_:)), keyEquivalent: "")
        for (title, id) in [("Add to Library…", "asset.add"), ("Add Pose to Library…", "asset.addPose"),
                            ("Add Geometry Nodes to Library…", "asset.addNodes"), ("Add Node Group to Library…", "asset.addGroup"), ("Browse My Assets", "asset.browse")] {
            menu.addItem(withTitle: title, action: #selector(StudioWindowController.assetCommand(_:)), keyEquivalent: "").representedObject = id
        }
        let dup = NSMenuItem(title: "Duplicate", action: #selector(StudioWindowController.duplicateObjectsAction(_:)), keyEquivalent: "D")
        dup.keyEquivalentModifierMask = [.shift]
        menu.addItem(dup)

        let dupLinked = NSMenuItem(title: "Duplicate Linked", action: #selector(StudioWindowController.duplicateLinkedObjectsAction(_:)), keyEquivalent: "d")
        dupLinked.keyEquivalentModifierMask = [.option]
        menu.addItem(dupLinked)

        menu.addItem(withTitle: "Delete", action: #selector(StudioWindowController.deleteSelectionAction(_:)), keyEquivalent: "\u{08}")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Select All", action: #selector(StudioWindowController.selectAllAction(_:)), keyEquivalent: "a")
        addSelectShapeItems(to: menu)
        let topology = NSMenu(title: "Mesh Selection")
        let topologyItem = NSMenuItem(title: topology.title, action: nil, keyEquivalent: "")
        topologyItem.submenu = topology
        menu.addItem(topologyItem)
        for (tag, title) in ["Non-Manifold", "Loose Geometry", "Faces by Sides…", "Sharp Edges…",
                             "Edge Ring", "Select Linked", "Grow Selection", "Shrink Selection",
                             "Shortest Path…", "Select Similar…", "Region to Boundary Loop",
                             "Loop to Region (Smaller)", "Loop to Region (Larger)", "Checker Deselect…",
                             "Linked Flat Faces…", "Select Mirror…", "Side of Active…"].enumerated() {
            if tag == 4 { topology.addItem(.separator()) }
            let entry = topology.addItem(withTitle: title,
                action: #selector(StudioWindowController.selectMeshTopology(_:)), keyEquivalent: "")
            entry.tag = tag
        }
        menu.addItem(withTitle: "Invert Selection", action: #selector(StudioWindowController.invertSelectionAction(_:)), keyEquivalent: "i")

        menu.addItem(.separator())
        let action = #selector(StudioWindowController.openCommandPaletteAction(_:))
        let palette = menu.addItem(withTitle: "Command Palette…", action: action, keyEquivalent: "")
        let quickFind = menu.addItem(withTitle: "Find Command…", action: action, keyEquivalent: "")
        quickFind.isHidden = true
        quickFind.allowsKeyEquivalentWhenHidden = true
        observePaletteShortcuts(palette, quickFind)
        menu.addItem(withTitle: "Extensions…", action: #selector(StudioWindowController.extensionManagerAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Scripts…", action: #selector(StudioWindowController.scriptsAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Text Editor…", action: #selector(StudioWindowController.textStudioAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Automation Console…", action: #selector(StudioWindowController.automationConsoleAction(_:)), keyEquivalent: "")

        item.submenu = menu
        return item
    }

    /// Menu equivalents remain available when the scene sidebar is collapsed.
    private static func observePaletteShortcuts(_ palette: NSMenuItem, _ quickFind: NSMenuItem) {
        let refresh: @MainActor () -> Void = { [weak palette, weak quickFind] in
            guard let palette, let quickFind else { return }
            observePaletteShortcuts(palette, quickFind)
        }
        let shortcuts = withObservationTracking {
            UserPreferences.shared.keymap.commandPaletteShortcuts
        } onChange: {
            Task { @MainActor in refresh() }
        }
        let specialKeys = ["tab": "\t", "return": "\r", "escape": "\u{1b}", "delete": "\u{08}", "backspace": "\u{08}"]
        for (item, shortcut) in [(palette, shortcuts.last), (quickFind, shortcuts.dropLast().first)] {
            guard let shortcut else {
                item.keyEquivalent = ""
                continue
            }
            let key = specialKeys[shortcut.key] ?? shortcut.key
            var mask: NSEvent.ModifierFlags = []
            if shortcut.modifiers.contains(.command) { mask.insert(.command) }
            if shortcut.modifiers.contains(.shift) { mask.insert(.shift) }
            if shortcut.modifiers.contains(.option) { mask.insert(.option) }
            if shortcut.modifiers.contains(.control) { mask.insert(.control) }
            item.keyEquivalent = key.count == 1 ? key : ""
            item.keyEquivalentModifierMask = mask
        }
    }

    // MARK: - Add Menu

    private static func buildAddMenu() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Add")

        menu.addItem(withTitle: "Game Set…", action: #selector(StudioWindowController.assetCommand(_:)), keyEquivalent: "").representedObject = "add.gameSet"
        menu.addItem(.separator())
        menu.addItem(withTitle: "Cube", action: #selector(StudioWindowController.addCubeAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Plane", action: #selector(StudioWindowController.addPlaneAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Sphere", action: #selector(StudioWindowController.addUVSphereAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Cylinder", action: #selector(StudioWindowController.addCylinderAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Cone", action: #selector(StudioWindowController.addConeAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Circle", action: #selector(StudioWindowController.addCircleAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Geo Sphere", action: #selector(StudioWindowController.addGeoSphereAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Torus", action: #selector(StudioWindowController.addTorusAction(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "3D Text…", action: #selector(StudioWindowController.add3DTextAction(_:)), keyEquivalent: "")
        curveItem(.draw, in: menu)
        menu.addItem(withTitle: "Curved Pipe", action: #selector(StudioWindowController.addCurveSweepAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Bézier Circle", action: #selector(StudioWindowController.addCurveCircleAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Metaballs", action: #selector(StudioWindowController.addMetaballsAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Round Cloud", action: #selector(StudioWindowController.addVolumeAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Vase", action: #selector(StudioWindowController.addLatheVaseAction(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Rounded Box", action: #selector(StudioWindowController.addRoundedBoxAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Gear", action: #selector(StudioWindowController.addGearAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Spring", action: #selector(StudioWindowController.addHelixAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Fluted Column", action: #selector(StudioWindowController.addFlutedColumnAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Spiral Staircase", action: #selector(StudioWindowController.addSpiralStaircaseAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Tree", action: #selector(StudioWindowController.addProceduralTreeAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Mountains", action: #selector(StudioWindowController.addAlpineTerrainAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Robot with Bones", action: #selector(StudioWindowController.addArticulatedRobotAction(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Bright Photo Studio", action: #selector(StudioWindowController.applyStudioStageBrightAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Dark Photo Studio", action: #selector(StudioWindowController.applyStudioStageDarkAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Turn the Camera Around the Scene", action: #selector(StudioWindowController.createTurntableOrbitAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Spin the Selected Object", action: #selector(StudioWindowController.createTurntableSpinAction(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Two Bones", action: #selector(StudioWindowController.addTwoBoneArmatureAction(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        for kind in SceneVolume.Kind.allCases {
            menu.addItem(withTitle: kind.title, action: #selector(StudioWindowController.addSmokeAction(_:)), keyEquivalent: "").representedObject = kind.rawValue
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Empty", action: #selector(StudioWindowController.addEmptyAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Camera from This View", action: #selector(StudioWindowController.addCameraAction(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Sun", action: #selector(StudioWindowController.addDirectionalLightAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Bulb", action: #selector(StudioWindowController.addPointLightAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Spotlight", action: #selector(StudioWindowController.addSpotLightAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Soft Light", action: #selector(StudioWindowController.addAreaLightAction(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Collection", action: #selector(StudioWindowController.addCollectionAction(_:)), keyEquivalent: "")

        item.submenu = menu
        return item
    }

    // MARK: - Object / Mesh Menu

    /// Tools with a live preview, beside the older tools that do similar work.
    private static func addTools(_ tools: [MeshTool], to menu: NSMenu) {
        for tool in tools {
            let entry = menu.addItem(withTitle: tool.title, action: #selector(StudioWindowController.meshToolAction(_:)), keyEquivalent: "")
            entry.representedObject = tool.commandID
            entry.toolTip = tool.summary
        }
    }

    private static func buildObjectMeshMenu() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Mesh")

        menu.addItem(withTitle: "Toggle Edit Mode (Tab)", action: #selector(StudioWindowController.toggleEditModeAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Points (1)", action: #selector(StudioWindowController.domainVertex(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Edges (2)", action: #selector(StudioWindowController.domainEdge(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Faces (3)", action: #selector(StudioWindowController.domainFace(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Extrude Region (E)", action: #selector(StudioWindowController.meshExtrude(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Extrude Boundary Edges and Move (E)", action: #selector(StudioWindowController.meshExtrudeEdges(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Extrude Individual Faces", action: #selector(StudioWindowController.meshExtrudeIndividual(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Inset Faces (I)", action: #selector(StudioWindowController.meshInset(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Bevel Edges", action: #selector(StudioWindowController.meshBevel(_:)), keyEquivalent: "b")
        addTools([.bevelVertices, .pushPull, .shear, .solidifyFaces, .wireframeFaces], to: menu)
        menu.addItem(withTitle: "Loop Cut & Slide", action: #selector(StudioWindowController.meshLoopCut(_:)), keyEquivalent: "r")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Toggle Proportional Editing (O)", action: #selector(StudioWindowController.toggleProportionalEditingAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Poke Faces", action: #selector(StudioWindowController.meshPokeFaces(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Shrink / Fatten (⌥S)", action: #selector(StudioWindowController.meshShrinkFatten(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Smooth Vertices", action: #selector(StudioWindowController.meshSmoothVertices(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "To Sphere / Circularize", action: #selector(StudioWindowController.meshToSphere(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Subdivide Selected Faces", action: #selector(StudioWindowController.meshSubdivideFaces(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Symmetrize (+X → −X)", action: #selector(StudioWindowController.meshSymmetrize(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Spin Profile…", action: #selector(StudioWindowController.meshSpinProfile(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Spin Faces 360°", action: #selector(StudioWindowController.meshSpinFaces(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        for route in MeshEdgeRoute.allCases {
            let entry = menu.addItem(withTitle: route.title, action: #selector(StudioWindowController.meshEdgeRoute(_:)), keyEquivalent: "")
            entry.representedObject = route.rawValue
        }
        menu.addItem(withTitle: "Connect Vertices", action: #selector(StudioWindowController.meshConnect(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Knife", action: #selector(StudioWindowController.meshKnifePath(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Knife Between Edges", action: #selector(StudioWindowController.meshKnife(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Vertex Slide", action: #selector(StudioWindowController.meshVertexSlide(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Edge Slide", action: #selector(StudioWindowController.meshSlide(_:)), keyEquivalent: "")
        addTools([.offsetEdgeLoops, .rip, .intersect], to: menu)
        menu.addItem(withTitle: "Bridge Edge Loops", action: #selector(StudioWindowController.meshBridgeLoops(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Fill Boundary Loop", action: #selector(StudioWindowController.meshFillLoop(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Grid Fill…", action: #selector(StudioWindowController.meshGridFill(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Merge Vertices to Center (M)", action: #selector(StudioWindowController.meshMergeCenter(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Merge Vertices to Active", action: #selector(StudioWindowController.meshMergeActive(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Weld Vertices by Distance", action: #selector(StudioWindowController.meshWeldByDistance(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Delete Loose Selected", action: #selector(StudioWindowController.meshDeleteLoose(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Split Selected Edges", action: #selector(StudioWindowController.meshSplitEdges(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Dissolve Vertices", action: #selector(StudioWindowController.meshDissolveVertices(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Dissolve Edges", action: #selector(StudioWindowController.meshDissolveEdges(_:)), keyEquivalent: "")
        addTools([.deleteLoop, .collapse, .dissolveFlat, .reduceSubdivision], to: menu)
        menu.addItem(withTitle: "Separate Selected Faces", action: #selector(StudioWindowController.meshSeparateFaces(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Join Selected Meshes", action: #selector(StudioWindowController.objectJoinAction(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        for mode in FaceMergeMode.allCases {
            let entry = menu.addItem(withTitle: mode == .trianglesToQuads ? mode.title : mode.title + "…", action: #selector(StudioWindowController.meshMergeFaces(_:)), keyEquivalent: "")
            entry.representedObject = mode.rawValue
        }
        for action in MeshShadingAction.allCases {
            let item = menu.addItem(withTitle: action.title, action: #selector(StudioWindowController.meshShading(_:)), keyEquivalent: "")
            item.representedObject = action.rawValue
        }
        menu.addItem(withTitle: "Flip Normals", action: #selector(StudioWindowController.meshFlipNormals(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Recalculate Normals Outward", action: #selector(StudioWindowController.meshRecalculateNormals(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Triangulate Mesh", action: #selector(StudioWindowController.meshTriangulate(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quad Remesh…", action: #selector(StudioWindowController.meshQuadRemesh(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Quad Draw", action: #selector(StudioWindowController.meshQuadDraw(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Set Origin to Geometry", action: #selector(StudioWindowController.objectSetOriginGeometry(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Apply Scale", action: #selector(StudioWindowController.objectApplyScale(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Apply Rotation", action: #selector(StudioWindowController.objectApplyRotation(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Make Mesh Unique", action: #selector(StudioWindowController.objectMakeUnique(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        for (title, id) in [("Attach to Bone…", "object.attachToBone"), ("Pick Up at This Frame…", "object.pickUpHere"),
                            ("Let Go at This Frame", "object.letGoHere"), ("Detach from Bone", "object.detachFromBone"),
                            ("Turn Motion into Keys…", "object.motionToKeys")] {
            let entry = menu.addItem(withTitle: title, action: #selector(StudioWindowController.assetCommand(_:)), keyEquivalent: "")
            entry.representedObject = id
        }

        item.submenu = menu
        return item
    }

    // MARK: - Curve Menu

    private static func buildCurveMenu() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Curve")
        for group: [CurveCommand] in [[.draw], [.extend, .insert, .delete, .split], [.join, .close, .reverse], [.smooth, .aligned, .free, .straight],
                                      [.radius, .tilt], [.useAsProfile, .textOnCurve]] {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            for command in group { curveItem(command, in: menu) }
        }
        item.submenu = menu
        return item
    }

    private static func curveItem(_ command: CurveCommand, in menu: NSMenu) {
        let item = menu.addItem(withTitle: command.title, action: #selector(StudioWindowController.curveCommandAction(_:)), keyEquivalent: "")
        item.representedObject = command.rawValue
        item.toolTip = command.tooltip
        // The same command can stand in two menus. Without this, both carry the name of their shared action.
        item.setAccessibilityIdentifier("macpoly.menu.\(menu.title.lowercased()).\(command.rawValue)")
    }

    // MARK: - View Menu

    private static func buildViewMenu() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "View")

        menu.addItem(withTitle: "Frame Selection (F)", action: #selector(StudioWindowController.frameSelectionAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Frame Visible Scene (⇧F)", action: #selector(StudioWindowController.frameSceneAction(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        addVisibilityItems(to: menu)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Front (+Z)", action: #selector(StudioWindowController.viewFrontAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Back (-Z)", action: #selector(StudioWindowController.viewBackAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Left (-X)", action: #selector(StudioWindowController.viewLeftAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Right (+X)", action: #selector(StudioWindowController.viewRightAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Top (+Y)", action: #selector(StudioWindowController.viewTopAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Bottom (-Y)", action: #selector(StudioWindowController.viewBottomAction(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Switch Perspective / Parallel", action: #selector(StudioWindowController.toggleProjectionAction(_:)), keyEquivalent: "")
        let preview = menu.addItem(withTitle: "Render Preview", action: #selector(StudioWindowController.quickRenderPreview(_:)), keyEquivalent: "r")
        preview.keyEquivalentModifierMask = [.command, .shift]
        let compositing = menu.addItem(withTitle: "Compositing", action: #selector(StudioWindowController.compositingAction(_:)), keyEquivalent: "")
        compositing.representedObject = "render.compositing"
        menu.addItem(withTitle: "Shot View", action: #selector(StudioWindowController.toggleActiveCameraAction(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Wireframe", action: #selector(StudioWindowController.shadingWireframeAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Solid", action: #selector(StudioWindowController.shadingSolidAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Material", action: #selector(StudioWindowController.shadingMaterialAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Scene Light", action: #selector(StudioWindowController.shadingLitAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Ray Traced", action: #selector(StudioWindowController.shadingPathTracedAction(_:)), keyEquivalent: "")
        menu.addItem(.separator())

        let xray = NSMenuItem(title: "Toggle X-Ray", action: #selector(StudioWindowController.toggleXRayAction(_:)), keyEquivalent: "z")
        xray.keyEquivalentModifierMask = [.option]
        menu.addItem(xray)

        let vpOnly = NSMenuItem(title: "Show Only the View", action: #selector(StudioWindowController.toggleViewportOnlyAction(_:)), keyEquivalent: "f")
        vpOnly.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(vpOnly)

        let diag = NSMenuItem(title: "Show or Hide Speed and Memory", action: #selector(StudioWindowController.toggleDiagnosticsPanelAction(_:)), keyEquivalent: "d")
        diag.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(diag)
        menu.addItem(withTitle: "Split Area Right", action: #selector(StudioWindowController.splitRightAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Split Area Below", action: #selector(StudioWindowController.splitBelowAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Join Area", action: #selector(StudioWindowController.joinAreaAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Info & Reports…", action: #selector(StudioWindowController.infoReportsAction(_:)), keyEquivalent: "")

        menu.addItem(.separator())
        let fullScreen = NSMenuItem(title: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]
        menu.addItem(fullScreen)

        item.submenu = menu
        return item
    }

    // MARK: - Window Menu

    private static func buildWindowMenu(appDelegate: AppDelegate) -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Window")
        menu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        menu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        menu.addItem(.separator())

        menu.addItem(withTitle: "Show Tab Bar", action: #selector(NSWindow.toggleTabBar(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Show All Tabs", action: #selector(NSWindow.toggleTabOverview(_:)), keyEquivalent: "\\")
        let nextTab = NSMenuItem(title: "Select Next Tab", action: #selector(NSWindow.selectNextTab(_:)), keyEquivalent: "\t")
        nextTab.keyEquivalentModifierMask = [.control]
        menu.addItem(nextTab)
        let prevTab = NSMenuItem(title: "Select Previous Tab", action: #selector(NSWindow.selectPreviousTab(_:)), keyEquivalent: "\t")
        prevTab.keyEquivalentModifierMask = [.control, .shift]
        menu.addItem(prevTab)
        menu.addItem(withTitle: "Move Tab to New Window", action: #selector(NSWindow.moveTabToNewWindow(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Merge All Windows", action: #selector(NSWindow.mergeAllWindows(_:)), keyEquivalent: "")
        menu.addItem(.separator())

        let preferTabs = NSMenuItem(title: "Prefer Tabs for Documents", action: #selector(AppDelegate.togglePreferTabsAction(_:)), keyEquivalent: "")
        preferTabs.target = appDelegate
        menu.addItem(preferTabs)

        menu.addItem(.separator())
        menu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        NSApp.windowsMenu = menu
        item.submenu = menu
        return item
    }

    // MARK: - Help Menu (UI-04 / SHIP-01)

    private static func buildHelpMenu(appDelegate: AppDelegate) -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Help")

        let help = NSMenuItem(title: "MacPoly Help", action: #selector(AppDelegate.openHelpTutorialWindow(_:)), keyEquivalent: "?")
        help.target = appDelegate
        menu.addItem(help)
        let tool = NSMenuItem(title: "Help for Current Tool", action: #selector(AppDelegate.openToolGuide(_:)), keyEquivalent: "")
        tool.target = appDelegate
        menu.addItem(tool)

        let shortcuts = NSMenuItem(title: "Keyboard Shortcuts", action: #selector(AppDelegate.openShortcutOverlayWindow(_:)), keyEquivalent: "/")
        shortcuts.keyEquivalentModifierMask = [.command]
        shortcuts.target = appDelegate
        menu.addItem(shortcuts)

        let example = NSMenuItem(title: "Open Windmill Example", action: #selector(AppDelegate.openWindmillExampleAction(_:)), keyEquivalent: "")
        example.target = appDelegate
        menu.addItem(example)

        let recovery = NSMenuItem(title: "Keeping Your Work Safe", action: #selector(AppDelegate.openRecoveryGuideWindow(_:)), keyEquivalent: "")
        recovery.target = appDelegate
        menu.addItem(recovery)

        NSApp.helpMenu = menu
        item.submenu = menu
        return item
    }
}
