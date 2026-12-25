import SwiftUI
import PolyCore

// MARK: - Quick Radial Pie Menu (V1.1 Native macOS Studio UX)

public struct PieMenuSlice: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let systemImage: String
    public let shortcutBadge: String
    public let isActive: Bool
    public let isDisabled: Bool

    public init(
        id: String,
        title: String,
        systemImage: String,
        shortcutBadge: String,
        isActive: Bool = false,
        isDisabled: Bool = false
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.shortcutBadge = shortcutBadge
        self.isActive = isActive
        self.isDisabled = isDisabled
    }
}

public struct RadialPieMenuView: View {
    @Bindable var editorState: DocumentEditorState
    let center: CGPoint
    let containerSize: CGSize

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredSliceID: String?
    @State private var appeared: Bool = false

    private let menuRadius: CGFloat = 114
    private let itemWidth: CGFloat = 94
    private let itemHeight: CGFloat = 46
    private let hubDiameter: CGFloat = 68

    public init(editorState: DocumentEditorState, center: CGPoint, containerSize: CGSize) {
        self.editorState = editorState
        self.center = center
        self.containerSize = containerSize
    }

    private var slices: [PieMenuSlice] {
        if editorState.selection.mode == .edit {
            return [
                PieMenuSlice(
                    id: "edit.vertex",
                    title: "Points",
                    systemImage: "circle.fill",
                    shortcutBadge: "1",
                    isActive: editorState.selection.domain == .vertex
                ),
                PieMenuSlice(
                    id: "edit.edge",
                    title: "Edges",
                    systemImage: "line.diagonal",
                    shortcutBadge: "2",
                    isActive: editorState.selection.domain == .edge
                ),
                PieMenuSlice(
                    id: "edit.face",
                    title: "Faces",
                    systemImage: "square.fill",
                    shortcutBadge: "3",
                    isActive: editorState.selection.domain == .face
                ),
                PieMenuSlice(
                    id: "edit.extrude",
                    title: "Extrude",
                    systemImage: "square.stack.3d.up",
                    shortcutBadge: "E",
                    isDisabled: editorState.selection.selectedFaceIDs.isEmpty
                ),
                PieMenuSlice(
                    id: "edit.inset",
                    title: "Inset",
                    systemImage: "square.dashed.inset.filled",
                    shortcutBadge: "I",
                    isDisabled: editorState.selection.selectedFaceIDs.isEmpty
                ),
                PieMenuSlice(
                    id: "edit.bevel",
                    title: "Bevel",
                    systemImage: "skew",
                    shortcutBadge: "⌘B",
                    isDisabled: editorState.selection.selectedEdgeIDs.isEmpty
                ),
                PieMenuSlice(
                    id: "edit.loopCut",
                    title: "Loop Cut",
                    systemImage: "scissors",
                    shortcutBadge: "⌘R",
                    isDisabled: editorState.selection.activeElementID == nil && editorState.selection.selectedEdgeIDs.isEmpty
                ),
                PieMenuSlice(
                    id: "edit.objectMode",
                    title: "Object Mode",
                    systemImage: "cube",
                    shortcutBadge: "Tab"
                )
            ]
        } else {
            return [
                PieMenuSlice(
                    id: "obj.wireframe",
                    title: "Wireframe",
                    systemImage: "cube.transparent",
                    shortcutBadge: "1",
                    isActive: editorState.shadingMode == .wireframe
                ),
                PieMenuSlice(
                    id: "obj.solid",
                    title: "Solid",
                    systemImage: "cube.fill",
                    shortcutBadge: "2",
                    isActive: editorState.shadingMode == .solid
                ),
                PieMenuSlice(
                    id: "obj.material",
                    title: "Material",
                    systemImage: "circle.lefthalf.filled",
                    shortcutBadge: "3",
                    isActive: editorState.shadingMode == .materialPreview
                ),
                PieMenuSlice(
                    id: "obj.sceneLit",
                    title: "Scene Light",
                    systemImage: "sun.max.fill",
                    shortcutBadge: "4",
                    isActive: editorState.shadingMode == .sceneLit
                ),
                PieMenuSlice(
                    id: "obj.pathTraced",
                    title: "Ray Traced",
                    systemImage: "rays",
                    shortcutBadge: "5",
                    isActive: editorState.shadingMode == .pathTraced
                ),
                PieMenuSlice(
                    id: "obj.addCube",
                    title: "Add Cube",
                    systemImage: "plus.square.on.square",
                    shortcutBadge: "A"
                ),
                PieMenuSlice(
                    id: "obj.frameSelection",
                    title: "Frame",
                    systemImage: "viewfinder",
                    shortcutBadge: "F"
                ),
                PieMenuSlice(
                    id: "obj.toggleEdit",
                    title: "Edit Mode",
                    systemImage: "pencil.and.outline",
                    shortcutBadge: "Tab",
                    isDisabled: editorState.activeMeshObjectData == nil
                ),
                PieMenuSlice(
                    id: "obj.turntable",
                    title: "Turntable",
                    systemImage: "rotate.3d",
                    shortcutBadge: "T",
                    isActive: editorState.isTurntableActive
                )
            ]
        }
    }

    private var clampedCenter: CGPoint {
        let padX = menuRadius + itemWidth * 0.5 + 14
        let padY = menuRadius + itemHeight * 0.5 + 14
        let minX = min(padX, containerSize.width * 0.5)
        let maxX = max(containerSize.width - padX, containerSize.width * 0.5)
        let minY = min(padY, containerSize.height * 0.5)
        let maxY = max(containerSize.height - padY, containerSize.height * 0.5)
        return CGPoint(
            x: min(max(center.x, minX), maxX),
            y: min(max(center.y, minY), maxY)
        )
    }

    public var body: some View {
        let anchor = clampedCenter
        let items = slices

        ZStack {
            // Subtle backdrop scrim that dismisses on click outside
            Color.black.opacity(0.14)
                .contentShape(Rectangle())
                .onTapGesture {
                    editorState.closePieMenu()
                }
                .accessibilityHidden(true)

            ZStack {
                // Soft glass guide ring connecting slices
                Circle()
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                    .background(
                        Circle()
                            .fill(.ultraThinMaterial.opacity(0.35))
                    )
                    .frame(width: menuRadius * 2.0, height: menuRadius * 2.0)
                    .allowsHitTesting(false)

                // Spoke highlight line toward currently hovered slice
                if let hoveredID = hoveredSliceID,
                   let idx = items.firstIndex(where: { $0.id == hoveredID }) {
                    let angle = angleForIndex(idx, total: items.count)
                    Path { path in
                        path.move(to: CGPoint(x: menuRadius, y: menuRadius))
                        path.addLine(to: CGPoint(
                            x: menuRadius + cos(angle) * (menuRadius - 22),
                            y: menuRadius + sin(angle) * (menuRadius - 22)
                        ))
                    }
                    .stroke(Color.accentColor.opacity(0.65), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .frame(width: menuRadius * 2.0, height: menuRadius * 2.0)
                    .allowsHitTesting(false)
                }

                // 8 radial slice pills
                ForEach(Array(items.enumerated()), id: \.element.id) { index, slice in
                    let angle = angleForIndex(index, total: items.count)
                    let dx = cos(angle) * menuRadius
                    let dy = sin(angle) * menuRadius
                    sliceButton(slice)
                        .offset(x: dx, y: dy)
                }

                // Center hub
                Button {
                    editorState.closePieMenu()
                } label: {
                    VStack(spacing: 2) {
                        Text(editorState.selection.mode == .edit ? "Edit" : "Object")
                            .font(.caption.weight(.semibold))
                        Text("Esc / Q")
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: hubDiameter, height: hubDiameter)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(Color.primary.opacity(0.18), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
                }
                .buttonStyle(.plain)
                .help("Close Quick Pie Menu (Esc or Q)")
                .accessibilityLabel("Close Quick Pie Menu")
                .accessibilityIdentifier("macpoly.pieMenu.close")
            }
            .scaleEffect(appeared || reduceMotion ? 1.0 : 0.88)
            .opacity(appeared || reduceMotion ? 1.0 : 0.0)
            .position(anchor)
        }
        .frame(width: containerSize.width, height: containerSize.height)
        .onAppear {
            if reduceMotion {
                appeared = true
            } else {
                withAnimation(.snappy(duration: 0.14, extraBounce: 0.06)) {
                    appeared = true
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick Radial Pie Menu")
        .accessibilityIdentifier("macpoly.pieMenu.root")
    }

    private func angleForIndex(_ index: Int, total: Int) -> CGFloat {
        let step = (2.0 * CGFloat.pi) / CGFloat(max(total, 1))
        return -CGFloat.pi * 0.5 + CGFloat(index) * step
    }

    private func sliceButton(_ slice: PieMenuSlice) -> some View {
        let isHovered = hoveredSliceID == slice.id
        return Button {
            executeSlice(slice.id)
        } label: {
            VStack(spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: slice.systemImage)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isHovered ? .white : (slice.isActive ? Color.accentColor : .primary))
                    Spacer(minLength: 2)
                    Text(slice.shortcutBadge)
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(isHovered ? Color.white.opacity(0.22) : Color.primary.opacity(0.08))
                        )
                        .foregroundStyle(isHovered ? .white : .secondary)
                }
                Text(slice.title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(isHovered ? .white : .primary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(width: itemWidth, height: itemHeight)
            .background {
                if isHovered {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor)
                } else {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(.ultraThinMaterial)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isHovered
                            ? Color.white.opacity(0.45)
                            : (slice.isActive ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.16)),
                        lineWidth: (slice.isActive || isHovered) ? 1.5 : 0.75
                    )
            )
            .shadow(color: .black.opacity(isHovered ? 0.28 : 0.14), radius: isHovered ? 10 : 5, y: 2)
        }
        .buttonStyle(.plain)
        .disabled(slice.isDisabled)
        .opacity(slice.isDisabled ? 0.45 : 1.0)
        .onHover { hovering in
            if hovering {
                hoveredSliceID = slice.id
            } else if hoveredSliceID == slice.id {
                hoveredSliceID = nil
            }
        }
        .accessibilityLabel("\(slice.title) (\(slice.shortcutBadge))")
        .accessibilityIdentifier("macpoly.pieMenu.slice.\(slice.id)")
    }

    private func executeSlice(_ id: String) {
        editorState.closePieMenu()
        switch id {
        // Object Mode actions
        case "obj.wireframe":
            editorState.shadingMode = .wireframe
            editorState.reevaluateScene()
        case "obj.solid":
            editorState.shadingMode = .solid
            editorState.reevaluateScene()
        case "obj.material":
            editorState.shadingMode = .materialPreview
            editorState.reevaluateScene()
        case "obj.sceneLit":
            editorState.shadingMode = .sceneLit
            editorState.reevaluateScene()
        case "obj.pathTraced":
            editorState.shadingMode = .pathTraced
            editorState.reevaluateScene()
        case "obj.addCube":
            let defaultMat = editorState.snapshot.materials.keys.sorted().first
            _ = editorState.commit(.addPrimitive(kind: editorState.fitting(.cube()), materialID: defaultMat))
        case "obj.frameSelection":
            editorState.frameSelection()
        case "obj.toggleEdit":
            editorState.toggleEditMode()
        case "obj.turntable":
            editorState.toggleTurntable()

        // Edit Mode actions
        case "edit.vertex":
            editorState.setComponentDomain(.vertex)
        case "edit.edge":
            editorState.setComponentDomain(.edge)
        case "edit.face":
            editorState.setComponentDomain(.face)
        case "edit.extrude":
            editorState.beginExtrudePreview()
        case "edit.inset":
            editorState.beginInsetPreview()
        case "edit.bevel":
            editorState.beginBevelPreview()
        case "edit.loopCut":
            editorState.beginLoopCutPreview()
        case "edit.objectMode":
            editorState.toggleEditMode()

        default:
            break
        }
    }
}
