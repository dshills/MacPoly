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
            VStack(alignment: .leading, spacing: 12) {
                SculptLevelsView(editor: editorState)
                Text("Sculpt Brushes")
                    .font(.headline)

                // Non-triangulated mesh requirement + one-click undoable Triangulate offer (GEO-04)
                if editorState.activeMeshNeedsTriangulationForSculpt {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Triangulated Base Required", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.orange)
                            Text("Fixed-resolution sculpting preserves connectivity on triangles. Convert this base mesh to triangles in one undoable step.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Button("Triangulate Base Mesh") {
                                editorState.triangulateActiveForSculpt()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .accessibilityIdentifier("macpoly.sculpt.triangulateButton")
                        }
                    }
                }

                // Shared instance warning (GEO-04)
                if editorState.activeMeshSharedCount > 1, let activeObj = editorState.activeObject {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Shared Mesh (\(editorState.activeMeshSharedCount) instances)", systemImage: "link")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.orange)
                            Text("Sculpting edits the shared base mesh across all linked instances.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Button("Make Unique Before Sculpting") {
                                _ = editorState.commit(.makeMeshUnique(objectID: activeObj.id))
                            }
                            .controlSize(.small)
                        }
                    }
                }

                // Brush shelf
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(SculptBrushKind.allCases, id: \.self) { brush in
                        let selected = editorState.sculptSettings.brush == brush
                        Button {
                            editorState.sculptSettings.brush = brush
                            if editorState.selection.mode != .sculpt {
                                editorState.setInteractionMode(.sculpt)
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: icon(for: brush))
                                Text(brush.displayName)
                                    .font(.caption.weight(selected ? .semibold : .regular))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.bordered)
                        .tint(selected ? .accentColor : .secondary)
                        .accessibilityIdentifier("macpoly.sculpt.brush.\(brush.rawValue)")
                    }
                }

                GroupBox("Brush Controls") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Radius").font(.caption)
                            Slider(value: $editorState.sculptSettings.radiusMeters, in: 0.02...2.0)
                            Text(editorState.snapshot.displayUnit.format(editorState.sculptSettings.radiusMeters))
                                .font(.caption.monospacedDigit())
                        }
                        HStack {
                            Text("Strength").font(.caption)
                            Slider(value: $editorState.sculptSettings.strength, in: 0.05...1.0)
                            Text(String(format: "%.0f%%", editorState.sculptSettings.strength * 100))
                                .font(.caption.monospacedDigit())
                        }
                        Text("Falloff: Smooth Soft (Arc-Length Resampled ≤ r/4)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        Toggle("X Symmetry", isOn: $editorState.sculptSettings.symmetryX)
                            .font(.caption)
                            .accessibilityIdentifier("macpoly.sculpt.symmetryX")

                        HStack(spacing: 6) {
                            Stepper(
                                "Radial: \(editorState.sculptSettings.radialSymmetryCount)×",
                                value: $editorState.sculptSettings.radialSymmetryCount,
                                in: 1...16
                            )
                            .font(.caption.monospacedDigit())
                            Picker("Axis", selection: $editorState.sculptSettings.radialSymmetryAxis) {
                                Text("X").tag(Axis3D.x)
                                Text("Y").tag(Axis3D.y)
                                Text("Z").tag(Axis3D.z)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 78)
                            .controlSize(.mini)
                        }

                        Toggle("Front Faces Only (Back-Face Exclusion)", isOn: $editorState.sculptSettings.frontFaceOnly)
                            .font(.caption)
                            .accessibilityIdentifier("macpoly.sculpt.frontFaceOnly")
                        Toggle("Invert Brush Direction", isOn: $editorState.sculptSettings.invert)
                            .font(.caption)
                        Toggle("Tablet Pressure Mapping", isOn: $editorState.sculptSettings.pressureSensitivity)
                            .font(.caption)
                    }
                }

                GroupBox("Global Mesh Filters") {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        Button("Smooth") { editorState.applySculptMeshFilter(.smooth, strength: 0.45, iterations: 3) }
                        Button("Inflate +") { editorState.applySculptMeshFilter(.inflate, strength: 0.06, iterations: 1) }
                        Button("Sharpen") { editorState.applySculptMeshFilter(.sharpen, strength: 0.35, iterations: 2) }
                        Button("Relax") { editorState.applySculptMeshFilter(.relax, strength: 0.5, iterations: 3) }
                        Button("Surface Noise") { editorState.applySculptMeshFilter(.surfaceNoise, strength: 0.04, iterations: 1) }
                        Button("Deflate −") { editorState.applySculptMeshFilter(.inflate, strength: -0.06, iterations: 1) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                GroupBox("Sculpt Voxel Remesh") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Voxel Size").font(.caption)
                            Slider(value: $editorState.sculptSettings.voxelRemeshSize, in: 0.03...0.25)
                            Text(String(format: "%.2fm", editorState.sculptSettings.voxelRemeshSize))
                                .font(.caption.monospacedDigit())
                        }
                        Button {
                            editorState.voxelRemeshActiveForSculpt()
                        } label: {
                            Label("Voxel Remesh Now", systemImage: "cube.transparent")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .accessibilityIdentifier("macpoly.sculpt.voxelRemeshButton")
                    }
                }
                .disabled(editorState.activeMeshObjectData.flatMap { editorState.snapshot.sculpts[$0.meshID] } != nil)

                GroupBox("Vertex Mask") {
                    HStack(spacing: 8) {
                        Button("Invert Mask") {
                            guard let obj = editorState.activeObject, case .mesh(let mData) = obj.kind,
                                  let mesh = editorState.snapshot.sculpts[mData.meshID]?.activeMesh ?? editorState.snapshot.meshes[mData.meshID] else { return }
                            if case .success(let updated) = mesh.invertMask() {
                                editorState.commitSculptSurface(updated, id: mData.meshID, label: "Invert Sculpt Mask")
                            }
                        }
                        .controlSize(.small)
                        .accessibilityIdentifier("macpoly.sculpt.invertMask")

                        Button("Clear Mask") {
                            guard let obj = editorState.activeObject, case .mesh(let mData) = obj.kind,
                                  let mesh = editorState.snapshot.sculpts[mData.meshID]?.activeMesh ?? editorState.snapshot.meshes[mData.meshID] else { return }
                            if case .success(let updated) = mesh.clearMask() {
                                editorState.commitSculptSurface(updated, id: mData.meshID, label: "Clear Sculpt Mask")
                            }
                        }
                        .controlSize(.small)
                        .accessibilityIdentifier("macpoly.sculpt.clearMask")
                    }
                }
            }
            .padding(10)
        }
        .groupBoxStyle(AppleStudioGroupBoxStyle())
        .background(colors.sidebar)
        .accessibilityIdentifier("macpoly.sculpt.panel")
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
        }
    }
}
