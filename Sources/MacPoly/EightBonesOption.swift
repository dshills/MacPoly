import SwiftUI

/// The switch of both export windows for meshes with points that follow more than four bones.
struct EightBonesOption: View {
    @Binding var isOn: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle("Keep up to eight bones for each point", isOn: $isOn)
                .help("Turn this on if your game engine reads eight. Only the file changes, not your project.")
                .accessibilityIdentifier("macpoly.exchange.eightBones")
            Text(isOn ? "Faces bend as they do here. An engine that reads only four bends them differently."
                      : "The file keeps the four strongest bones, which every engine reads. Faces can bend a little less smoothly.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 21) // Below the switch's text.
        }
    }
}
