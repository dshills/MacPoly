import SwiftUI
import PolyEvaluation

/// Edit the coordinated layers of a fitted portrait without repainting the
/// darker roots or flattening its glints and grey strands into one material.
struct PortraitHairPanel: View {
    let portrait: StudioScenePortrait
    let hair: PortraitHair

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Fitted hair").font(.headline)
                    Spacer()
                    Button("Reset hair") {
                        guard let start = portrait.initialHair else { return }
                        portrait.updateHair { $0 = start }
                        portrait.setBreeze(0)
                    }
                    .disabled(hair == portrait.initialHair && portrait.breeze == 0)
                    .accessibilityIdentifier("studio.profile.groom.reset")
                }
                Text("Style all \(hair.hosts.count) layers together. The roots, combed guides and colors stay in place.")
                    .font(.caption).foregroundStyle(.secondary)
                Stepper("Children per guide   \(hair.children)", value: Binding(
                    get: { hair.children },
                    set: { amount in portrait.updateHair { $0.children = amount } }
                ), in: 0...4)
                .accessibilityIdentifier("studio.profile.groom.children")
                amount("Clumping", "clump", \.clump)
                amount("Frizz", "frizz", \.frizz)
                amount("Luster", "luster", \.luster)
                if portrait.offersActing {
                    Divider()
                    Text("Breeze").font(.headline)
                    Slider(value: Binding(get: { portrait.view.breeze }, set: { portrait.setBreeze($0) }),
                           in: -1...1, step: 0.025)
                        .accessibilityLabel("Breeze").accessibilityIdentifier("studio.profile.groom.breeze")
                    HStack {
                        Text("Left")
                        Spacer()
                        Text(portrait.view.breeze, format: .percent.precision(.fractionLength(1))).monospacedDigit()
                        Spacer()
                        Text("Right")
                    }
                    .font(.caption)
                    Text("A nonzero breeze makes a new take. Scrub the timeline to check the gust. At zero the original motion is kept.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.trailing, 8)
        }
        .disabled(portrait.comparing || portrait.loading || portrait.stale)
    }

    private func amount(_ title: String, _ id: String, _ key: WritableKeyPath<PortraitHair, Double>) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(hair[keyPath: key], format: .percent.precision(.fractionLength(1)))
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { hair[keyPath: key] }, set: { amount in
                portrait.updateHair { $0[keyPath: key] = amount }
            }), in: 0...1, step: 0.005)
                .accessibilityLabel(title).accessibilityIdentifier("studio.profile.groom." + id)
        }
    }
}
