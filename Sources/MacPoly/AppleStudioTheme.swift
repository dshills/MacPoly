import AppKit
import SwiftUI

extension EnvironmentValues {
    @Entry var studioColors = StudioAppearance.dark.palette(scheme: .dark)
}

public enum AppleStudioMetrics {
    public static let headerHeight: CGFloat = 38
    /// Space between the canvas card and what surrounds it.
    public static let gutter: CGFloat = 8
    public static let canvasRadius: CGFloat = 14
    public static let statusHeight: CGFloat = 36
    public static let cardCornerRadius: CGFloat = 7
    public static let pillCornerRadius: CGFloat = 9
    public static let panelInset: CGFloat = 10
    public static let trafficLightClearance: CGFloat = 78
}

public enum AppleStudioPalette {
    public static let axisX = Color(red: 1.0, green: 0.27, blue: 0.23)   // Apple System Red
    public static let axisY = Color(red: 0.19, green: 0.82, blue: 0.35)  // Apple System Green
    public static let axisZ = Color(red: 0.04, green: 0.52, blue: 1.0)   // Apple System Blue

    public static let meshTint = Color(red: 0.20, green: 0.68, blue: 1.0)
    public static let lightTint = Color(red: 1.0, green: 0.72, blue: 0.22)
    public static let cameraTint = Color(red: 0.75, green: 0.45, blue: 1.0)
    public static let emptyTint = Color(red: 0.35, green: 0.85, blue: 0.72)
}

/// The one background for controls that float over the canvas.
public struct StudioFloatModifier<S: InsettableShape>: ViewModifier {
    @Environment(\.studioColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    let shape: S
    var elevated = true

    public func body(content: Content) -> some View {
        let solid = reduceTransparency || contrast == .increased
        content
            .background(colors.sidebar.opacity(solid ? 1 : 0.80), in: shape)
            .background(.ultraThinMaterial, in: shape)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors: colors.isLight ? [.white.opacity(0.9), .black.opacity(0.10)]
                                                          : [.white.opacity(solid ? 0.6 : 0.20), .white.opacity(solid ? 0.6 : 0.05)],
                                   startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
            }
            .shadow(color: .black.opacity(elevated ? (colors.isLight ? 0.12 : 0.30) : 0), radius: elevated ? 14 : 0, y: elevated ? 5 : 0)
    }
}

public extension View {
    func studioGlassCapsule(elevated: Bool = true) -> some View {
        modifier(StudioFloatModifier(shape: Capsule(), elevated: elevated))
    }

    func studioGlassPanel(cornerRadius: CGFloat = 14, elevated: Bool = true) -> some View {
        modifier(StudioFloatModifier(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), elevated: elevated))
    }
}

/// A titled group in a side panel. Every section opens and closes the same way and remembers its state.
struct StudioSection<Trailing: View, Content: View>: View {
    @Environment(\.studioColors) private var colors
    @Environment(\.isOnlyActive) private var isOnlyActive
    @AppStorage private var isOpen: Bool
    let title: String
    let systemImage: String
    var count: Int?
    let identifier: String
    /// Whether the title stays whole beside something wide.
    let keepsTitle: Bool
    let trailing: Trailing
    let content: Content

    init(_ title: String, systemImage: String, count: Int? = nil, open: Bool = false, identifier: String? = nil, keepsTitle: Bool = false,
         @ViewBuilder trailing: () -> Trailing = { EmptyView() }, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.count = count
        self.identifier = identifier ?? "macpoly.section.\(title)"
        self.keepsTitle = keepsTitle
        self.trailing = trailing()
        self.content = content()
        _isOpen = AppStorage(wrappedValue: open, "macpoly.section.open.\(identifier ?? title)", store: StudioSectionStore.defaults)
    }

    private var name: some View { Text(title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button { isOpen.toggle() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                            .frame(width: 10)
                        Image(systemName: systemImage)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(isOpen ? colors.accent : Color.secondary)
                            .frame(width: 18)
                        // The whole title matters more than the number beside it.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                name.fixedSize()
                                if let count, count > 0 {
                                    Text("\(count)")
                                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .fixedSize()
                                        .padding(.horizontal, 6).padding(.vertical, 1)
                                        .background(Color.primary.opacity(0.08), in: Capsule())
                                }
                            }
                            name.fixedSize(horizontal: keepsTitle, vertical: false)
                        }
                        Spacer(minLength: 4)
                        if isOpen, isOnlyActive { OnlyActiveNote() }
                    }
                    .frame(height: 34)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityValue(isOpen ? "Open" : "Closed")
                .accessibilityIdentifier(identifier)
                trailing
            }
            if isOpen {
                VStack(alignment: .leading, spacing: 10) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2).padding(.bottom, 12)
            }
        }
        .padding(.horizontal, 10)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Sections remember their state in the same place as the rest of the interface preferences.
@MainActor enum StudioSectionStore {
    static var defaults: UserDefaults { UserPreferences.shared.defaults }
}

/// Text that stands for a key on the keyboard.
struct StudioKeycap: View {
    let key: String
    init(_ key: String) { self.key = key }
    var body: some View {
        Text(key)
            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
            .foregroundStyle(.primary.opacity(0.85))
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 4.5, style: .continuous).strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75))
    }
}

/// A square button with a symbol. Chosen means filled with the accent color, never a faint tint.
public struct StudioDockIconButton: View {
    @Environment(\.studioColors) private var colors
    @Environment(\.isEnabled) private var isEnabled
    let systemImage: String
    let label: String
    var isActive = false
    var size: CGFloat = 28
    let action: () -> Void
    @State private var isHovering = false

    public init(systemImage: String, label: String, isActive: Bool = false, size: CGFloat = 28, action: @escaping () -> Void) {
        self.systemImage = systemImage
        self.label = label
        self.isActive = isActive
        self.size = size
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.45, weight: .medium))
                .foregroundStyle(isActive ? colors.onAccent : Color.primary.opacity(isEnabled ? (isHovering ? 1 : 0.8) : 0.35))
                .frame(width: size, height: size)
                .background(isActive ? AnyShapeStyle(colors.accent) : AnyShapeStyle(Color.primary.opacity(isHovering ? 0.10 : 0)),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

/// A symbol with its name beside it. `isActive` means its panel is open; `isOn` marks a setting that is in effect.
public struct StudioDirectorPillButton: View {
    @Environment(\.studioColors) private var colors
    @Environment(\.isEnabled) private var isEnabled
    let title: String
    let systemImage: String
    var isActive = false
    var isOn = false
    var prominent = false
    let action: () -> Void
    @State private var isHovering = false

    public init(_ title: String, systemImage: String, isActive: Bool = false, isOn: Bool = false,
                prominent: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.isActive = isActive
        self.isOn = isOn
        self.prominent = prominent
        self.action = action
    }

    public var body: some View {
        let filled = isActive || prominent
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage).font(.system(size: 12, weight: .medium))
                if !title.isEmpty { Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1) }
            }
            .foregroundStyle(filled ? colors.onAccent : Color.primary.opacity(isHovering ? 1 : 0.86))
            .padding(.horizontal, title.isEmpty ? 8 : 10)
            .frame(height: 28)
            .background(filled ? AnyShapeStyle(colors.accent) : AnyShapeStyle(Color.primary.opacity(isHovering ? 0.10 : 0)),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if isOn && !filled {
                    Circle().fill(colors.accent).frame(width: 6, height: 6).padding(3).accessibilityHidden(true)
                }
            }
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityValue(isOn ? "On" : "")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

/// The single most important action in a panel or sheet.
struct StudioPrimaryButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize

    func makeBody(configuration: Configuration) -> some View {
        let colors = UserPreferences.shared.appearance.palette(scheme: scheme)
        let destructive = configuration.role == .destructive
        let height: CGFloat = switch controlSize { case .mini: 18; case .small: 22; case .large, .extraLarge: 34; default: 26 }
        configuration.label
            .font(.system(size: height < 20 ? 10.5 : height < 24 ? 11.5 : 13, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(destructive ? Color.white : colors.onAccent)
            .padding(.horizontal, height * 0.5)
            .frame(minHeight: height)
            .background(destructive ? Color(red: 0.80, green: 0.13, blue: 0.13) : colors.accent,
                        in: RoundedRectangle(cornerRadius: height * 0.28, style: .continuous))
            .brightness(configuration.isPressed ? -0.12 : 0)
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }
}

/// Beside a primary button on a card over the canvas, where the system's own button can hardly be seen in the dark.
struct StudioQuietButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .medium)).lineLimit(1)
            .padding(.horizontal, 11).frame(minHeight: 22)
            .background(Color.primary.opacity(configuration.isPressed ? 0.24 : 0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }
}

extension ButtonStyle where Self == StudioQuietButtonStyle {
    static var studioQuiet: StudioQuietButtonStyle { StudioQuietButtonStyle() }
}

extension ButtonStyle where Self == StudioPrimaryButtonStyle {
    static var studioPrimary: StudioPrimaryButtonStyle { StudioPrimaryButtonStyle() }
}

/// One choice out of a few, with names. The chosen one is filled.
struct StudioSegments<Value: Hashable>: View {
    struct Item: Identifiable {
        let value: Value
        let title: String
        let systemImage: String?
        var help = ""
        var label: String?
        var identifier: String?
        var id: Value { value }
    }
    @Environment(\.studioColors) private var colors
    let items: [Item]
    let selection: Value
    var height: CGFloat = 26
    /// Shows the name of the chosen item only.
    var compact = false
    var fill = false
    /// Four long titles need less room at their sides.
    var inset: CGFloat = 10
    let choose: (Value) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                let chosen = item.value == selection
                Button { choose(item.value) } label: {
                    HStack(spacing: 5) {
                        if let image = item.systemImage {
                            Image(systemName: image).font(.system(size: 11.5, weight: .medium))
                        }
                        if !compact || chosen || item.systemImage == nil {
                            Text(item.title).font(.system(size: 12, weight: chosen ? .semibold : .medium)).lineLimit(1).fixedSize()
                        }
                    }
                    .foregroundStyle(chosen ? colors.onAccent : Color.primary.opacity(0.82))
                    .padding(.horizontal, compact && !chosen ? 7 : inset)
                    .frame(maxWidth: fill ? .infinity : nil)
                    .frame(height: height)
                    .background(chosen ? colors.accent : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(item.help.isEmpty ? item.title : item.help)
                .accessibilityLabel(item.label ?? item.title)
                .accessibilityAddTraits(chosen ? .isSelected : [])
                .accessibilityIdentifier(item.identifier ?? "")
            }
        }
        .padding(3)
    }
}

/// Crisp Apple-style semantic X/Y/Z axis pill indicator.
public struct StudioAxisTag: View {
    public let axis: String
    public let color: Color

    public init(_ axis: String, color: Color) {
        self.axis = axis
        self.color = color
    }

    public var body: some View {
        Text(axis)
            .font(.system(size: 9.5, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: 17, height: 17)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
    }
}

/// Subtle hairline divider tuned for translucent Apple Glass docks.
public struct StudioHairlineDivider: View {
    public var vertical: Bool = true
    public var length: CGFloat = 16

    public init(vertical: Bool = true, length: CGFloat = 16) {
        self.vertical = vertical
        self.length = length
    }

    public var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.12))
            .frame(width: vertical ? 1 : length, height: vertical ? length : 1)
    }
}

/// Gives plain group boxes the same card as `StudioSection`.
public struct AppleStudioGroupBoxStyle: GroupBoxStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            configuration.label.font(.system(size: 12.5, weight: .semibold))
            configuration.content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
