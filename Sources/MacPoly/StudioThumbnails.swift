import AppKit
import Observation
import SwiftUI
import PolyCore
import PolyMetal

/// Small pictures of shapes, materials and skies, drawn by the app's own renderer.
/// One is drawn at a time away from the main thread, and each is kept until the app quits.
@MainActor
@Observable
final class StudioThumbnails {
    static let shared = StudioThumbnails()

    typealias Subject = PictureSubject

    private var pictures: [String: NSImage] = [:]
    private var failed: Set<String> = []
    @ObservationIgnored private var requested: Set<String> = []
    /// The newest finished picture of something that keeps changing, such as a material being edited.
    @ObservationIgnored private var newest: [String: String] = [:]
    @ObservationIgnored private var waiting: [(key: String, group: String?, subject: Subject)] = []
    @ObservationIgnored private var isDrawing = false
    @ObservationIgnored private let artist = PictureArtist()

    /// False once a picture is ready or cannot be drawn.
    func isPending(_ key: String) -> Bool { pictures[key] == nil && !failed.contains(key) }

    func picture(_ key: String, group: String? = nil) -> NSImage? {
        pictures[key] ?? group.flatMap { newest[$0] }.flatMap { pictures[$0] }
    }

    /// Draws the picture unless it exists, is waiting or has failed before. What was asked for last is
    /// drawn first, so scrolling through a long list fills in the part on screen.
    ///
    /// Pictures in one `group` show the same thing at different times. Only the newest is drawn and kept.
    func request(_ key: String, group: String? = nil, _ subject: () -> Subject) {
        guard ProcessInfo.processInfo.environment["MACPOLY_SIMULATE_NO_METAL"] != "1" else { return }
        guard requested.insert(key).inserted else { return }
        if let group {
            for old in waiting where old.group == group { requested.remove(old.key) }
            waiting.removeAll { $0.group == group }
        }
        waiting.append((key, group, subject()))
        guard !isDrawing else { return }
        isDrawing = true
        Task {
            while let next = waiting.popLast() {
                do {
                    let image = try await artist.draw(next.subject)
                    if image == nil { failed.insert(next.key) }
                    if let image {
                        pictures[next.key] = NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2))
                        if let group = next.group {
                            if let old = newest.updateValue(next.key, forKey: group), old != next.key {
                                pictures[old] = nil
                                requested.remove(old)
                            }
                        }
                    }
                } catch {
                    failed.insert(next.key)
                    #if DEBUG
                    print("No picture for \(next.key): \(error)")
                    #endif
                }
            }
            isDrawing = false
        }
    }

    /// The picture an asset is kept with.
    func assetPicture(_ target: AssetTarget, in scene: DocumentSnapshot) async throws -> PolyCore.ImageResource {
        try await artist.assetPicture(target, in: scene)
    }
}

/// Shows a picture when it is ready, and the item's symbol until then.
struct StudioThumbnail: View {
    let key: String
    var group: String?
    let symbol: String
    var fills = false
    let subject: () -> StudioThumbnails.Subject

    var body: some View {
        ZStack {
            if let image = StudioThumbnails.shared.picture(key, group: group) {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: fills ? .fill : .fit)
            } else {
                Image(systemName: symbol).font(.system(size: 20, weight: .light)).foregroundStyle(.tertiary)
                    .symbolEffect(.pulse, isActive: StudioThumbnails.shared.isPending(key))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
        .onAppear { StudioThumbnails.shared.request(key, group: group, subject) }
        .onChange(of: key) { StudioThumbnails.shared.request(key, group: group, subject) }
    }
}

/// A picture with its name below it. Used wherever something can be picked by how it looks.
struct StudioTile: View {
    @Environment(\.studioColors) private var colors
    let title: String
    let key: String
    var group: String?
    let symbol: String
    var height: CGFloat = 68
    var fills = false
    var chosen = false
    var help = ""
    /// Narrow tiles give long names a second line.
    var lines = 1
    /// How dark the tile is behind the picture. Pale shapes need more of it on a light panel.
    var backdrop = 0.055
    let subject: () -> StudioThumbnails.Subject
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                StudioThumbnail(key: key, group: group, symbol: symbol, fills: fills, subject: subject)
                    .padding(fills ? 0 : 4)
                    .frame(height: height)
                    .background(Color.primary.opacity(backdrop + (hovering ? 0.055 : 0)))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(chosen ? colors.accent : Color.primary.opacity(hovering ? 0.22 : 0.07), lineWidth: chosen ? 2.5 : 1)
                    }
                Text(title).font(.system(size: 11, weight: chosen ? .semibold : .medium)).minimumScaleFactor(0.8)
                    .lineLimit(lines, reservesSpace: lines > 1).multilineTextAlignment(.center)
                    .foregroundStyle(chosen || hovering ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help.isEmpty ? title : help)
        .accessibilityLabel(title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
