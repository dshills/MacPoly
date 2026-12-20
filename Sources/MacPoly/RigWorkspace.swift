import SwiftUI
import PolyCore
import PolyEvaluation
import simd

/// Commands operate on a copy. A rejected edit leaves the hierarchy and skin intact.
struct RigWorkspace: View {
    @Bindable var editor: DocumentEditorState
    let skeletonID: SkeletonID
    @Environment(\.dismiss) private var dismiss
    @State private var selected: JointID?
    @State private var group: UUID?
    @State private var search = ""
    @State private var message = ""
    @State private var label = ""
    @State private var parent: JointID?
    @State private var offset = SIMD3<Double>.zero
    @State private var rotation = SIMD3<Double>.zero
    @State private var length = 1.0
    @State private var collectionName = ""
    @State private var poseName = ""
    @State private var channel = BoneConstraint.Channel.location
    @State private var space = BoneSpace.world
    @State private var influence = 1.0
    @State private var pole = SIMD3<Double>(0,0,1)
    @State private var brush = WeightPaintBrushMode.add
    @State private var radius = 0.5
    @State private var strength = 0.75
    @State private var center = SIMD3<Double>.zero
    @State private var report: WeightReport?

    private var rig: SkeletonResource? { editor.snapshot.skeletons[skeletonID] }
    private var settings: RigAuthoring { rig?.rigAuthoring ?? RigAuthoring() }
    private var worlds: [ObjectID:simd_double4x4] { editor.currentPacket?.worldMatrices ?? [:] }
    private var current: JointNode? { rig?.joints.first(where: { $0.id == selected }) }
    private var bound: MeshObjectData? {
        guard let data = editor.activeObject?.kind.meshData, data.skinBinding?.skeletonID == skeletonID else { return nil }
        return data
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label(rig?.name ?? "Armature", systemImage: "figure.arms.open").font(.headline)
                Spacer()
                Picker("Mode", selection: Binding(get: { settings.mode }, set: { mode in
                    change { $0.mode = mode }
                    load()
                })) {
                    ForEach(RigMode.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                .pickerStyle(.segmented).frame(width: 250)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Divider()
            if let rig {
                HStack(alignment: .top) {
                    sidebar(rig)
                    Divider()
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if let bone = current {
                                Text(bone.name).font(.title2.bold())
                                switch settings.mode {
                                case .edit: edit(rig, bone)
                                case .pose: pose(rig, bone)
                                case .weight: weights(rig, bone)
                                }
                            } else {
                                Button("Add Root") {
                                    update { selected = try $0.addBone(name: "Root", parent: nil, rest: .identity, length: 1) }
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
                    }
                }
            }
            Divider()
            HStack {
                Text(message.isEmpty ? "Each applied change can be undone in the document." : message)
                    .foregroundStyle(message.isEmpty ? Color.secondary : Color.orange)
                Spacer()
                Text("Bind revision \(settings.bindRevision)").monospacedDigit().foregroundStyle(.secondary)
            }.font(.caption)
        }
        .frame(width: 790, height: 530).padding(20)
        .onAppear { selected = rig?.joints.first?.id; load() }
        .onChange(of: selected) { _,_ in load() }
    }

    private func sidebar(_ rig: SkeletonResource) -> some View {
        let members = settings.collections.first(where: { $0.id == group }).map { Set($0.joints) }
        let visible = rig.joints.filter {
            (members?.contains($0.id) ?? true) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search))
        }
        return VStack {
            TextField("Find bone", text: $search).textFieldStyle(.roundedBorder)
            Picker("Collection", selection: $group) {
                Text("All bones").tag(UUID?.none)
                ForEach(settings.collections) { Text($0.name).tag(Optional($0.id)) }
            }.labelsHidden()
            List(visible, selection: $selected) { bone in
                HStack {
                    Image(systemName: bone.parentJointID == nil ? "circle.circle" : "arrow.turn.down.right")
                    Text(bone.name)
                    Spacer()
                    if settings.lockedJoints.contains(bone.id) { Image(systemName: "lock.fill") }
                }.tag(bone.id)
            }
            Text("\(visible.count) of \(rig.joints.count) bones").font(.caption).foregroundStyle(.secondary)
        }.frame(width: 206)
    }

    private func load() {
        report = nil
        guard let bone = current else { return }
        label = bone.name
        length = bone.boneLength
        parent = bone.parentJointID
        let local = settings.mode == .pose ? rig?.poseOverrides[bone.id] ?? bone.restLocalTransform : bone.restLocalTransform
        offset = local.translation
        rotation = local.rotation.toEulerXYZDegrees()
        if let mat = rig?.restWorldMatrices()[bone.id] { center = mat.transformPoint(.zero) }
        if let constraint = rig?.ikConstraints.first(where: { $0.endEffectorJointID == bone.id }) {
            pole = constraint.poleTargetPosition ?? [0,0,1]
        }
    }

    private func apply(_ command: DocumentCommand) {
        if editor.commit(command) {
            message = ""
            report = nil
        } else { message = editor.statusBannerMessage ?? "Could not apply rig edit." }
    }

    private func update(_ edit: (inout SkeletonResource) throws -> Void) {
        guard var rig else { return }
        do {
            try edit(&rig)
            try rig.validateRig()
            apply(.updateSkeleton(skeleton: rig))
            load()
        } catch { message = error.localizedDescription }
    }

    private func change(_ edit: (inout RigAuthoring) -> Void) {
        update { rig in
            var authoring = rig.rigAuthoring ?? RigAuthoring()
            edit(&authoring)
            rig.rigAuthoring = authoring
        }
    }

    private func vector(_ title: String, _ value: Binding<SIMD3<Double>>) -> some View {
        HStack {
            Text(title).frame(width: 106, alignment: .leading)
            ForEach(0..<3, id: \.self) { i in
                let axis = ["X","Y","Z"][i]
                Text(axis).font(.caption).foregroundStyle(.secondary)
                TextField(axis, value: Binding(
                    get: { value.wrappedValue[i] },
                    set: { value.wrappedValue[i] = $0 }), format: .number.precision(.fractionLength(0...6)))
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("\(title) \(axis)")
            }
        }
    }

    private func transform(_ bone: JointNode) -> Transform {
        Transform(translation: offset, rotation: .fromEulerXYZDegrees(rotation), scale: bone.restLocalTransform.scale)
    }

    @ViewBuilder private func edit(_ rig: SkeletonResource, _ bone: JointNode) -> some View {
        HStack {
            TextField("Name", text: $label)
            Text("Length (m)")
            TextField("Length", value: $length, format: .number).frame(width: 80)
        }.textFieldStyle(.roundedBorder)
        HStack {
            Picker("Parent", selection: $parent) {
                Text("Root").tag(JointID?.none)
                ForEach(rig.joints.filter { $0.id != bone.id }) { Text($0.name).tag(Optional($0.id)) }
            }
            Button("Keep World Pose") { update { try $0.reparentBone(bone.id, to: parent) } }
        }
        vector("Rest offset (m)", $offset)
        vector("Rotation (°)", $rotation)
        HStack {
            Button("Apply Rest") {
                update { try $0.editBone(bone.id, name: label, parent: parent, rest: transform(bone), length: length) }
            }.buttonStyle(.borderedProminent)
            Button("Add Child") {
                var name = "Bone"
                var i = 1
                while rig.joints.contains(where: { $0.name == name }) { name = "Bone.\(i)"; i += 1 }
                update {
                    selected = try $0.addBone(name: name, parent: bone.id,
                        rest: Transform(translation: [0,bone.boneLength,0]), length: bone.boneLength)
                }
            }
            Button("Mirror Branch X") { update { _ = try $0.mirrorBranch(bone.id) } }
            Button("Repair Bind") { update { try $0.repairBindMatrices() } }
        }
        Divider()
        Text("Bone collections").font(.headline)
        ForEach(settings.collections) { c in
            Toggle(c.name, isOn: Binding(get: { c.joints.contains(bone.id) }, set: { enabled in
                change { authoring in
                    guard let i = authoring.collections.firstIndex(where: { $0.id == c.id }) else { return }
                    authoring.collections[i].joints.removeAll { $0 == bone.id }
                    if enabled { authoring.collections[i].joints.append(bone.id) }
                }
            }))
        }
        HStack {
            TextField("Collection name", text: $collectionName).textFieldStyle(.roundedBorder)
            Button("Create with Bone") {
                change { $0.collections.append(BoneCollection(name: collectionName, joints: [bone.id])) }
                collectionName = ""
            }.disabled(collectionName.isEmpty)
        }
    }

    @ViewBuilder private func pose(_ rig: SkeletonResource, _ bone: JointNode) -> some View {
        vector("Offset (m)", $offset)
        vector("Rotation (°)", $rotation)
        HStack {
            Button("Set Pose") { update { $0.poseOverrides[bone.id] = transform(bone) } }
                .buttonStyle(.borderedProminent)
            Button("Clear Pose") { update { $0.poseOverrides[bone.id] = nil } }
            Menu("Retarget From") {
                ForEach(editor.snapshot.skeletons.values.filter { $0.id != rig.id }.sorted { $0.name < $1.name }) { source in
                    Button(source.name) { update { try $0.retargetPose(from: source) } }
                }
            }.disabled(editor.snapshot.skeletons.count < 2)
        }
        Divider()
        Text("Constraint target").font(.headline)
        HStack {
            Picker("Channel", selection: $channel) {
                ForEach(BoneConstraint.Channel.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }
            Picker("Space", selection: $space) {
                ForEach(BoneSpace.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }
            Button("Use Values Above") {
                change { $0.constraints.append(BoneConstraint(jointID: bone.id, channel: channel,
                    space: space, target: transform(bone), influence: influence)) }
            }
        }
        HStack {
            Text("Influence")
            Slider(value: $influence, in: 0...1)
            Text(influence, format: .percent.precision(.fractionLength(0)))
        }
        ForEach(settings.constraints.filter { $0.jointID == bone.id }) { c in
            HStack {
                Text("\(c.channel.rawValue.capitalized) · \(c.space.rawValue) · \(c.influence.formatted(.percent))")
                Spacer()
                Button("Remove") { change { $0.constraints.removeAll { $0.id == c.id } } }
            }
        }
        Divider()
        Text("IK / FK handoff").font(.headline)
        vector("Pole (m)", $pole)
        ForEach(rig.ikConstraints) { ik in
            HStack {
                Text(ik.name).lineLimit(1)
                Spacer()
                Button("Use Pole") {
                    update { armature in
                        guard let i = armature.ikConstraints.firstIndex(where: { $0.id == ik.id }) else { return }
                        armature.ikConstraints[i].poleTargetPosition = pole
                    }
                }
                Button("Match to FK") {
                    update { $0 = try SkinningEvaluator.matchIK($0, constraintID: ik.id,
                                                                 weight: 0, objectWorldMatrices: worlds) }
                }
                Button("Match to IK") {
                    update { $0 = try SkinningEvaluator.matchIK($0, constraintID: ik.id,
                                                                 weight: 1, objectWorldMatrices: worlds) }
                }
            }
        }
        Button("Add Two-Bone IK Ending Here") {
            update { armature in
                let solved = SkinningEvaluator.evaluateSkeleton(armature, objectWorldMatrices: worlds)
                guard let parent = bone.parentJointID,
                      armature.joints.first(where: { $0.id == parent })?.parentJointID != nil,
                      let point = solved.jointWorldMatrices[bone.id]?.transformPoint(.zero) else {
                    throw PolyCoreError.invalidOperation("Select a joint with two ancestors.")
                }
                armature.ikConstraints.append(.init(name: "\(bone.name) IK", endEffectorJointID: bone.id,
                    targetWorldPosition: point, poleTargetPosition: pole))
            }
        }
        Divider()
        Text("Pose library").font(.headline)
        HStack {
            TextField("Pose name", text: $poseName).textFieldStyle(.roundedBorder)
            Button("Capture") { update { _ = try $0.capturePose(name: poseName) }; poseName = "" }
                .disabled(poseName.isEmpty)
        }
        ForEach(settings.poses) { saved in
            HStack {
                Text(saved.name)
                Spacer()
                Button("Apply") { update { try $0.applyPose(saved.id) } }
                Button("Delete") { change { $0.poses.removeAll { $0.id == saved.id } } }
            }
        }
        if let data = bound, !data.shapeKeys.isEmpty {
            Divider()
            Text("Corrective shapes").font(.headline)
            ForEach(data.shapeKeys) { shape in
                HStack {
                    Text(shape.name)
                    Spacer()
                    if let driver = settings.correctives.first(where: { $0.shapeKeyID == shape.id }) {
                        Text(rig.joints.first(where: { $0.id == driver.jointID })?.name ?? "Missing bone")
                        Button("Remove") { change { $0.correctives.removeAll { $0.id == shape.id } } }
                    } else {
                        Button("Drive from Current Rotation") {
                            let solved = SkinningEvaluator.evaluateSkeleton(rig,
                                pose: editor.currentPacket?.evaluatedPose ?? .init(), objectWorldMatrices: worlds)
                            let parent = bone.parentJointID.flatMap { solved.jointWorldMatrices[$0] } ?? matrix_identity_double4x4
                            guard let world = solved.jointWorldMatrices[bone.id],
                                  let local = try? Transform.decompose(matrix: parent.inverse * world) else {
                                message = "Cannot capture an invalid bone rotation."
                                return
                            }
                            change { $0.correctives.append(.init(shapeKeyID: shape.id, jointID: bone.id, rotation: local.rotation)) }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func weights(_ rig: SkeletonResource, _ bone: JointNode) -> some View {
        let locked = settings.lockedJoints.contains(bone.id)
        Toggle("Lock joint weights", isOn: Binding(get: { locked }, set: { enabled in
            change { settings in
                settings.lockedJoints.removeAll { $0 == bone.id }
                if enabled { settings.lockedJoints.append(bone.id) }
            }
        }))
        if let data = bound, let object = editor.activeObject, let mesh = editor.snapshot.meshes[data.meshID],
           let binding = data.skinBinding, let world = worlds[object.id],
           let i = rig.joints.firstIndex(where: { $0.id == bone.id }) {
            Text(object.name).font(.headline)
            HStack {
                Button("Inspect") { report = binding.weightReport(mesh: mesh, skeleton: rig) }
                Button("Normalize") {
                    do {
                        let result = try binding.normalized(mesh: mesh, skeleton: rig)
                        apply(.bindMeshToSkeleton(objectID: object.id, binding: result))
                    } catch { message = error.localizedDescription }
                }
                Menu("Transfer From") {
                    ForEach(editor.snapshot.objectOrder, id: \.self) { id in
                        if let source = editor.snapshot.objects[id], id != object.id,
                           let data = source.kind.meshData, let skin = data.skinBinding, skin.skeletonID == rig.id,
                           let sourceMesh = editor.snapshot.meshes[data.meshID], let sourceWorld = worlds[id] {
                            Button(source.name) {
                                do {
                                    let transferred = try binding.transferringWeights(from: skin,
                                        sourceMesh: sourceMesh, sourceWorld: sourceWorld, to: mesh,
                                        world: world, skeleton: rig)
                                    apply(.bindMeshToSkeleton(objectID: object.id, binding: transferred))
                                } catch { message = error.localizedDescription }
                            }
                        }
                    }
                }
            }
            if let report {
                Text("Unbound \(report.unbound)   ·   Invalid \(report.invalid)   ·   Stale \(report.stale)")
                Text("Maximum weight sum error \(String(format: "%.3g", report.maxNormalizationError))")
                    .foregroundStyle(report.isValid ? Color.secondary : Color.orange)
            }
            Divider()
            Text("Weight brush").font(.headline)
            Picker("Operation", selection: $brush) {
                ForEach(WeightPaintBrushMode.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }.pickerStyle(.segmented)
            vector("Center (m)", $center)
            HStack {
                TextField("Radius (m)", value: $radius, format: .number).frame(width: 84)
                Slider(value: $strength, in: 0...1) { Text("Strength") }
                Text(strength, format: .percent.precision(.fractionLength(0)))
                Button("Apply Dab") {
                    let result = binding.paintingWeights(mesh: mesh, worldMatrix: world, jointIndex: i,
                        jointCount: rig.joints.count, centerWorld: center, radiusMeters: radius,
                        strength: strength, mode: brush, lockedIndices: rig.lockedWeightIndices)
                    guard result.result.affectedVertexCount > 0 else { message = "Brush hit no editable vertices."; return }
                    apply(.bindMeshToSkeleton(objectID: object.id, binding: result.binding))
                }.disabled(locked || radius <= 0).buttonStyle(.borderedProminent)
            }
        } else {
            Text("Select a mesh bound to this armature to inspect, paint or transfer weights.")
        }
    }
}
