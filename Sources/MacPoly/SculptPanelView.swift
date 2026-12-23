import SwiftUI
import PolyCore

// MARK: - Sculpt Workspace Panel (GEO-04)

public struct SculptPanelView: View {
    @Environment(\.studioColors) private var colors
    @Bindable var editorState: DocumentEditorState

    public init(editorState: DocumentEditorState) {
        self.editorState = editorState
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                notices
                brushShelf
                brushSettings
                StudioSection("Detail", systemImage: "square.grid.4x3.fill", open: true, identifier: "macpoly.sculpt.detail") {
                    SculptLevelsView(editor: editorState)
                }
                StudioSection("Mirror and Repeat", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right", open: true) {
                    Toggle("Mirror left and right", isOn: $editorState.sculptSettings.symmetryX)
                        .accessibilityIdentifier("macpoly.sculpt.symmetryX")
                    HStack(spacing: 8) {
                        Stepper(editorState.sculptSettings.radialSymmetryCount == 1 ? "Repeat around: off"
                                    : "Repeat around: \(editorState.sculptSettings.radialSymmetryCount) times",
                                value: $editorState.sculptSettings.radialSymmetryCount, in: 1...16)
                            .monospacedDigit()
                        Spacer(minLength: 0)
                        Picker("Repeat around axis", selection: $editorState.sculptSettings.radialSymmetryAxis) {
                            Text("X").tag(Axis3D.x)
                            Text("Y").tag(Axis3D.y)
                            Text("Z").tag(Axis3D.z)
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 90)
                        .disabled(editorState.sculptSettings.radialSymmetryCount == 1)
                    }
                }
                SculptStampSection(editor: editorState)
                SculptFaceSetsSection(editor: editorState)
                SculptProtectSection(editor: editorState) {
                    HStack {
                        Button("Swap Protected Area") { changeMask("Invert Sculpt Mask") { $0.invertMask() } }
                            .accessibilityIdentifier("macpoly.sculpt.invertMask")
                        Button("Clear") { changeMask("Clear Sculpt Mask") { $0.clearMask() } }
                            .accessibilityIdentifier("macpoly.sculpt.clearMask")
                    }
                }
                SculptTrimSection(editor: editorState)
                StudioSection("Change the Whole Surface", systemImage: "circle.dashed") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                        filter("Smooth", .smooth, 0.45, 3)
                        filter("Sharpen", .sharpen, 0.35, 2)
                        filter("Even Out", .relax, 0.5, 3)
                        filter("Puff Up", .inflate, 0.06, 1)
                        filter("Shrink", .inflate, -0.06, 1)
                        filter("Roughen", .surfaceNoise, 0.04, 1)
                    }
                }
                StudioSection("Rebuild the Surface", systemImage: "cube.transparent") {
                    StudioHint("Replaces the surface with even, connected pieces. Useful after stretching it a lot or joining shapes.")
                    StudioSlider(title: "Piece size", value: editorState.sculptSettings.voxelRemeshSize, range: 0.03...0.25,
                                 format: { editorState.snapshot.displayUnit.format($0) }) { editorState.sculptSettings.voxelRemeshSize = $0 }
                    Button("Rebuild Surface") { editorState.voxelRemeshActiveForSculpt() }
                        .disabled(hasLevels)
                        .accessibilityIdentifier("macpoly.sculpt.voxelRemeshButton")
                    if hasLevels { StudioHint("Not available while the object has detail levels.") }
                }
            }
            .font(.system(size: 12))
            .padding(10)
        }
        .background(colors.sidebar)
        .accessibilityIdentifier("macpoly.sculpt.panel")
    }

    private var hasLevels: Bool {
        editorState.activeMeshObjectData.flatMap { editorState.snapshot.sculpts[$0.meshID] } != nil
    }

    private func filter(_ title: String, _ kind: SculptMeshFilterKind, _ strength: Double, _ passes: Int) -> some View {
        Button { editorState.applySculptMeshFilter(kind, strength: strength, iterations: passes) } label: {
            Text(title).frame(maxWidth: .infinity)
        }
    }

    private func changeMask(_ label: String, _ change: (MeshHandle) -> Result<MeshHandle, PolyCoreError>) {
        guard let id = editorState.activeMeshObjectData?.meshID,
              let mesh = editorState.snapshot.sculpts[id]?.activeMesh ?? editorState.snapshot.meshes[id] else { return }
        if case .success(let updated) = change(mesh) {
            editorState.commitSculptSurface(updated, id: id, label: label)
        }
    }

    // MARK: - Notices

    @ViewBuilder
    private var notices: some View {
        if editorState.activeMeshObjectData == nil {
            notice("Pick something to sculpt", "Click a shape in the canvas or in the Scene list.", symbol: "cursorarrow.click") { EmptyView() }
        }
        if editorState.activeMeshNeedsTriangulationForSculpt, let mesh = editorState.activeMeshHandle,
           mesh.faceCount <= 15_000, mesh.faces.allSatisfy({ $0.cornerCount == 4 }) {
            notice("Give this shape some detail first", "Brushes need many small faces to work on. The simple shape is kept underneath.",
                   symbol: "square.grid.3x3") {
                Button("Add Detail and Sculpt") {
                    // Each level makes four times as many faces. Stop where brushes stay quick.
                    var levels = 1
                    while levels < 5, mesh.faceCount << (2 * (levels + 1)) <= 60_000 { levels += 1 }
                    editorState.changeSculpt { _, cage in try MultiresSculpt(cage: cage, levels: levels) }
                }
                .buttonStyle(.studioPrimary)
                .accessibilityIdentifier("macpoly.sculpt.addDetail")
                Button("Use Triangles Instead") { editorState.triangulateActiveForSculpt() }
                    .buttonStyle(.link)
                    .accessibilityIdentifier("macpoly.sculpt.triangulateButton")
            }
        } else if editorState.activeMeshNeedsTriangulationForSculpt {
            notice("Prepare this shape first", "Brushes need a surface made of triangles. This is one step that you can undo.",
                   symbol: "triangle") {
                Button("Prepare for Sculpting") { editorState.triangulateActiveForSculpt() }
                    .buttonStyle(.studioPrimary)
                    .accessibilityIdentifier("macpoly.sculpt.triangulateButton")
            }
        }
        if editorState.activeMeshSharedCount > 1, let object = editorState.activeObject {
            notice("\(editorState.activeMeshSharedCount) objects share this shape", "Sculpting changes all of them.", symbol: "link") {
                Button("Change Only This One") { _ = editorState.commit(.makeMeshUnique(objectID: object.id)) }
            }
        }
    }

    private func notice<Actions: View>(_ title: String, _ detail: String, symbol: String,
                                       @ViewBuilder actions: () -> Actions) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(colors.accent).frame(width: 20)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                StudioHint(detail)
                actions()
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(colors.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Brushes

    private var brushShelf: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Brushes").font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(SculptBrushKind.allCases, id: \.self) { brush in
                    let chosen = editorState.sculptSettings.brush == brush
                    Button {
                        editorState.sculptSettings.brush = brush
                        editorState.sculptTool.stop(editor: editorState)
                        if editorState.selection.mode != .sculpt { editorState.setInteractionMode(.sculpt) }
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: icon(for: brush)).font(.system(size: 16, weight: .medium)).frame(height: 20)
                            Text(brush.displayName).font(.system(size: 10.5, weight: chosen ? .semibold : .medium))
                                .lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.center)
                        }
                        .foregroundStyle(chosen ? colors.onAccent : Color.primary.opacity(0.85))
                        .frame(maxWidth: .infinity).frame(height: 54)
                        .background(chosen ? colors.accent : Color.primary.opacity(0.055),
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(purpose(of: brush))
                    .accessibilityLabel(brush.displayName)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                    .accessibilityIdentifier("macpoly.sculpt.brush.\(brush.rawValue)")
                }
            }
            StudioHint(purpose(of: editorState.sculptSettings.brush))
        }
        .padding(.horizontal, 2).padding(.bottom, 4)
    }

    private var brushSettings: some View {
        StudioSection("Brush Settings", systemImage: "slider.horizontal.3", open: true) {
            StudioSlider(title: "Size", value: editorState.sculptSettings.radiusMeters, range: 0.02...2,
                         format: { editorState.snapshot.displayUnit.format($0) }) { editorState.sculptSettings.radiusMeters = $0 }
            StudioSlider(title: "Strength", value: editorState.sculptSettings.strength, range: 0.05...1,
                         format: { "\(Int(($0 * 100).rounded()))%" }) { editorState.sculptSettings.strength = $0 }
            if editorState.sculptSettings.brush == .layer {
                StudioSlider(title: "Height", value: editorState.sculptSettings.options.layerHeight, range: 0...0.5,
                             format: { $0 == 0 ? "Auto" : editorState.snapshot.displayUnit.format($0) }) { editorState.sculptSettings.options.layerHeight = $0 }
                    .help("How far the layer rises. Auto follows the brush size")
            }
            if editorState.sculptSettings.brush == .multiplaneScrape {
                StudioSlider(title: "Ridge angle", value: editorState.sculptSettings.options.planeAngle, range: 10...150,
                             format: { "\(Int($0.rounded()))°" }) { editorState.sculptSettings.options.planeAngle = $0 }
                    .help("Angle between the two planes")
            }
            Toggle(editorState.sculptSettings.brush == .faceSet ? "Remove sets instead of painting them" : "Push in instead of out",
                   isOn: $editorState.sculptSettings.invert)
            Toggle("Only the side facing me", isOn: $editorState.sculptSettings.frontFaceOnly)
                .accessibilityIdentifier("macpoly.sculpt.frontFaceOnly")
            Toggle("Press harder for a stronger stroke", isOn: $editorState.sculptSettings.pressureSensitivity)
                .help("Works with a drawing tablet")
        }
    }

    private func purpose(of brush: SculptBrushKind) -> String {
        switch brush {
        case .draw: "Builds the surface up where you drag."
        case .smooth: "Softens bumps and hard edges."
        case .grab: "Pulls a whole area along with the pointer."
        case .inflate: "Swells the surface outward, like air."
        case .mask: "Protects the area you paint from other brushes."
        case .crease: "Cuts a sharp groove."
        case .pinch: "Draws the surface together into a tight ridge."
        case .clayStrips: "Lays down flat strips of clay."
        case .flatten: "Presses the surface toward a flat plane."
        case .snakeHook: "Pulls out long shapes such as horns and tails."
        case .twist: "Turns the surface around the pointer."
        case .elasticGrab: "Pulls the surface as if it were rubber."
        case .scrape: "Shaves off high spots."
        case .clothFold: "Pushes the surface into folds like cloth."
        case .layer: "Raises the surface by one even height, however often you cross it."
        case .blob: "Swells the surface into a round ball."
        case .fill: "Raises hollows and leaves high spots alone."
        case .nudge: "Pushes the surface along itself."
        case .slideRelax: "Moves crowded points along the surface without changing the shape."
        case .multiplaneScrape: "Shaves two planes that meet in a sharp ridge along the stroke."
        case .pose: "Bends a limb around its joint. The brush size reaches from the pointer to the joint."
        case .faceSet: "Paints a face set: a colored part that you can hide or keep brushes inside."
        }
    }

    private func icon(for brush: SculptBrushKind) -> String {
        switch brush {
        case .draw: return "pencil.tip"
        case .smooth: return "drop"
        case .grab: return "hand.draw"
        case .inflate: return "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left"
        case .mask: return "theatermask.and.paintbrush"
        case .crease: return "chevron.down.2"
        case .pinch: return "arrow.down.right.and.arrow.up.left"
        case .clayStrips: return "rectangle.stack.fill"
        case .flatten: return "line.3.horizontal.decrease"
        case .snakeHook: return "lasso.badge.sparkles"
        case .twist: return "tornado"
        case .elasticGrab: return "hand.raised.fingers.spread"
        case .scrape: return "hammer.fill"
        case .clothFold: return "wind"
        case .layer: return "square.3.layers.3d"
        case .blob: return "circle.fill"
        case .fill: return "drop.halffull"
        case .nudge: return "hand.point.right"
        case .slideRelax: return "circle.grid.3x3"
        case .multiplaneScrape: return "triangle"
        case .pose: return "figure.arms.open"
        case .faceSet: return "paintpalette"
        }
    }
}
