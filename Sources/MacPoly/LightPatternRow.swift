import AppKit
import PolyCore
import PolyStorage
import SwiftUI
import UniformTypeIdentifiers

/// How a lamp spreads its light: evenly, like a real lamp, or with a picture.
struct LightPatternRow: View {
    let editor: DocumentEditorState
    let object: SceneObject
    let light: LightData
    @State private var isChoosing = false

    private var takesPicture: Bool { switch light.kind { case .spot, .area: true; default: false } }

    var body: some View {
        HStack(spacing: 8) {
            Text("Pattern").font(.system(size: 12)).frame(width: 84, alignment: .leading)
            Button { isChoosing = true } label: {
                HStack(spacing: 6) {
                    if case .profile(let profile) = light.shaping.pattern { LampThrow(profile: profile).frame(width: 18, height: 18).clipShape(RoundedRectangle(cornerRadius: 4)) }
                    Text(title).lineLimit(1).truncationMode(.middle)
                }
            }
            .controlSize(.small)
            .popover(isPresented: $isChoosing, arrowEdge: .leading) { chooser }
            .accessibilityIdentifier("macpoly.light.pattern")
            Spacer(minLength: 0)
        }
        .help(takesPicture ? "Shine like a real lamp, or with a picture" : "Shine like a real lamp")
    }

    private var title: String {
        switch light.shaping.pattern {
        case nil: "Even"
        case .profile(let profile): profile.name
        case .picture(let id): editor.snapshot.images[id]?.name ?? "Missing Picture"
        }
    }

    var chooser: some View {
        StudioPanelFrame("Pattern", width: 316) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                tile("Even", chosen: light.shaping.pattern == nil, pattern: nil) { Color(white: 0.8) }
                ForEach(LightProfile.builtIn, id: \.name) { profile in
                    tile(profile.name, chosen: light.shaping.pattern == .profile(profile), pattern: .profile(profile)) { LampThrow(profile: profile) }
                }
            }
            HStack {
                Button("Lamp File…") { open(.lamp) }.help("Open an .ies file from the maker of a lamp")
                if takesPicture { Button("Picture…") { open(.picture) }.help("Leaves, blinds, a stained window or anything else") }
            }
            .controlSize(.small)
            StudioHint(takesPicture ? "Lamp makers offer .ies files for their lamps. Pictures work too." : "Lamp makers offer .ies files for their lamps.")
        }
    }

    private func tile(_ title: String, chosen: Bool, pattern: LightPattern?, @ViewBuilder picture: () -> some View) -> some View {
        Button { set(pattern) } label: {
            VStack(spacing: 4) {
                picture().frame(height: 62).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(chosen ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: chosen ? 2 : 1))
                Text(title).font(.system(size: 10.5)).foregroundStyle(chosen ? .primary : .secondary).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func set(_ pattern: LightPattern?, adding image: PolyCore.ImageResource? = nil) {
        guard var next = editor.snapshot.objects[object.id]?.kind.lightData else { return }
        next.shaping.pattern = pattern
        let update = DocumentCommand.updateLight(objectID: object.id, light: next)
        _ = editor.commit(image.map { .batch(commands: [.addImage(image: $0), update], label: "Change Light Pattern") } ?? update)
    }

    private enum File { case lamp, picture }
    private func open(_ file: File) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = file == .lamp ? [UTType(filenameExtension: "ies") ?? .data] : [.png, .jpeg, .heic, .tiff]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            switch file {
            case .lamp: set(.profile(try LightProfile(contentsOf: url)))
            case .picture:
                let image = try ReferenceImageFile.load(from: url)
                let known = editor.snapshot.images.values.first { $0.sha256 == image.sha256 && !$0.isMissingOrCorrupt }
                set(.picture((known ?? image).id), adding: known == nil ? image : nil)
            }
        } catch {
            editor.reportTransientError("Couldn’t use “\(url.lastPathComponent)”. \(error.localizedDescription)")
        }
    }
}

/// The light of a lamp next to a wall, as it would fall from the ceiling.
struct LampThrow: View {
    let profile: LightProfile

    var body: some View {
        Canvas { context, size in
            let lamp = CGPoint(x: size.width / 2, y: size.height * 0.36), step = 2.0
            for y in stride(from: 0.0, to: size.height, by: step) {
                for x in stride(from: 0.0, to: size.width, by: step) {
                    let dx = (x + step / 2 - lamp.x) / size.height, dy = (y + step / 2 - lamp.y) / size.height, wall = 0.16
                    let distance = (dx * dx + dy * dy + wall * wall).squareRoot()
                    let ahead = acos(min(1, max(-1, dy / distance))) * 180 / .pi, around = atan2(dx, wall) * 180 / .pi
                    let light = profile.strength(ahead: ahead, around: around) * wall / (distance * distance * distance) * 0.05
                    let level = pow(1 - exp(-light), 1 / 2.2)
                    context.fill(Path(CGRect(x: x, y: y, width: step + 0.3, height: step + 0.3)), with: .color(Color(red: 0.07 + level * 0.93, green: 0.07 + level * 0.80, blue: 0.08 + level * 0.56)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
