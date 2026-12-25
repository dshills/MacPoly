import PolyCore
import PolyMetal
import SwiftUI

/// Finished looks, each drawn on the artist's own shot.
struct CompositeLookGrid: View {
    let session: CompositeSession
    var minimum: CGFloat = 132
    let choose: (CompositeLook) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum), spacing: 10)], spacing: 12) {
            ForEach(CompositeLook.allCases) { look in CompositeLookTile(look: look, result: session.looks[look]) { choose(look) } }
        }
    }
}

private struct CompositeLookTile: View {
    let look: CompositeLook
    let result: Result<CompositeMade, any Error>?
    let choose: () -> Void
    @State private var hovering = false

    var body: some View {
        let made: CompositeMade? = if case .success(let made)? = result { made } else { nil }
        let trouble: String? = if case .failure(let error)? = result { error.localizedDescription } else { nil }
        Button(action: choose) {
            VStack(spacing: 5) {
                CompositeThumbnail(made: made, symbol: trouble == nil ? look.symbol : "exclamationmark.triangle", corner: 9)
                    .aspectRatio(made.map { CGFloat($0.canvas.width) / CGFloat($0.canvas.height) } ?? 16 / 9, contentMode: .fit)
                    .overlay { if made == nil, trouble == nil { ProgressView().controlSize(.small) } }
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(hovering ? 0.4 : 0), lineWidth: 1.5))
                Text(look.title).font(.system(size: 11.5, weight: .medium)).lineLimit(1).foregroundStyle(hovering ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .help(trouble.map { "\(look.help) No picture yet: \($0)" } ?? look.help)
        .accessibilityLabel(look.title).accessibilityHint(look.help)
        .accessibilityIdentifier("macpoly.compositing.look.\(look.rawValue)")
    }
}

extension CompositeLook {
    var symbol: String {
        switch self {
        case .studio: "camera.filters"
        case .softGlow: "sun.max"
        case .cinema: "film"
        case .crisp: "triangle"
        case .noir: "circle.lefthalf.filled"
        case .dreamy: "moon.stars"
        case .depthHaze: "cloud.fog"
        case .shallowFocus: "camera.aperture"
        case .objectInColor: "cube"
        }
    }
}

struct CompositeLookMenu: View {
    let session: CompositeSession
    let choose: (CompositeLook) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Looks").font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
                StudioHint("Shown on your own shot. A look takes the place of the present cards, and you can change every part of it. Undo brings the old ones back.")
            }
            ScrollView { CompositeLookGrid(session: session, choose: choose).padding(.bottom, 4) }
        }
        .padding(14).frame(width: 760, height: 330)
    }
}

/// Every operation by purpose, with a search over names and descriptions.
struct CompositeAddMenu: View {
    let canvas: CompositeCanvas
    /// A wire that waits for its other end needs a card that fits.
    var accepts: (CompositeOperation) -> Bool = { _ in true }
    let add: (CompositeOperation) -> Void
    @State private var search = ""
    @State private var picked: String?
    @FocusState private var searching: Bool

    private var operations: [CompositeOperation] {
        CompositeOperation.menu(canvas: canvas).filter(accepts).matching(search).flatMap(\.operations)
    }
    /// Asked for when a key is pressed. The text field keeps its first onSubmit.
    private var current: CompositeOperation? {
        let all = operations
        return all.first { $0.typeName == picked } ?? (search.trimmingCharacters(in: .whitespaces).isEmpty ? nil : all.first)
    }

    private func step(_ by: Int) {
        let all = operations.map(\.typeName)
        guard !all.isEmpty else { return }
        let at = current.flatMap { all.firstIndex(of: $0.typeName) }
        picked = all[at.map { min(all.count - 1, max(0, $0 + by)) } ?? (by > 0 ? 0 : all.count - 1)]
    }

    var body: some View {
        let groups = CompositeOperation.menu(canvas: canvas).filter(accepts).matching(search), current = current?.typeName
        VStack(alignment: .leading, spacing: 8) {
            StudioSearchField(prompt: "Find a step", text: $search)
                .focused($searching)
                .onKeyPress(keys: [.upArrow, .downArrow]) { step($0.key == .upArrow ? -1 : 1); return .handled }
                .onChange(of: search) { picked = nil }
                .onSubmit { if let row = self.current { add(row) } }
                .accessibilityIdentifier("macpoly.compositing.search")
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(groups, id: \.category) { group in
                            StudioCaption(group.category.rawValue).padding(.top, 8).padding(.leading, 8).accessibilityAddTraits(.isHeader)
                            ForEach(group.operations, id: \.typeName) { item in
                                CompositeAddRow(operation: item, isPicked: item.typeName == current) { add(item) }.id(item.typeName)
                            }
                        }
                        if groups.isEmpty { StudioHint("Nothing matches “\(search)”.").padding(8) }
                    }
                }
                .onChange(of: current) { _, row in if let row { reader.scrollTo(row) } }
            }
        }
        .padding(12).frame(width: 340, height: 440)
        .onAppear { searching = true }
    }
}

private struct CompositeAddRow: View {
    @Environment(\.studioColors) private var colors
    let operation: CompositeOperation
    let isPicked: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let info = operation.info
        Button(action: action) {
            HStack(alignment: .top, spacing: 9) {
                NodeBadge(symbol: operation.symbol, tint: info.category.tint, size: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(info.title).font(.system(size: 12.5, weight: .medium))
                    Text(info.help).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 8).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading)
            .background(isPicked ? colors.accent.opacity(0.28) : Color.primary.opacity(hovering ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityLabel(info.title).accessibilityHint(info.help).accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityIdentifier("macpoly.compositing.add.\(operation.typeName)")
    }
}
