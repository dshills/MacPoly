import SwiftUI

// MARK: - MacPoly Apple Pro Studio Design System (Liquid Glass & Continuous Squircle Language)

public enum AppleStudioMetrics {
    public static let headerHeight: CGFloat = 44
    public static let statusHeight: CGFloat = 24
    public static let cardCornerRadius: CGFloat = 12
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

/// Floating Apple Liquid Glass capsule container with specular rim light and subtle ambient shadow.
public struct StudioGlassCapsuleModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var material: Material = .ultraThinMaterial
    var elevated: Bool = true

    public func body(content: Content) -> some View {
        content
            .background(material, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: colorScheme == .dark
                                ? [Color.white.opacity(0.28), Color.white.opacity(0.06)]
                                : [Color.white.opacity(0.85), Color.black.opacity(0.10)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.8
                    )
            )
            .shadow(
                color: Color.black.opacity(elevated ? (colorScheme == .dark ? 0.36 : 0.14) : 0.0),
                radius: elevated ? 16 : 0,
                x: 0,
                y: elevated ? 6 : 0
            )
    }
}

/// Floating Apple Liquid Glass rounded squircle panel (for docks, sidebars, HUD badges).
public struct StudioGlassPanelModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 14
    var material: Material = .ultraThinMaterial
    var elevated: Bool = true

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(material, in: shape)
            .overlay(
                shape
                    .strokeBorder(
                        LinearGradient(
                            colors: colorScheme == .dark
                                ? [Color.white.opacity(0.24), Color.white.opacity(0.05)]
                                : [Color.white.opacity(0.80), Color.black.opacity(0.10)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.8
                    )
            )
            .shadow(
                color: Color.black.opacity(elevated ? (colorScheme == .dark ? 0.34 : 0.13) : 0.0),
                radius: elevated ? 16 : 0,
                x: 0,
                y: elevated ? 6 : 0
            )
    }
}

public extension View {
    func studioGlassCapsule(material: Material = .ultraThinMaterial, elevated: Bool = true) -> some View {
        modifier(StudioGlassCapsuleModifier(material: material, elevated: elevated))
    }

    func studioGlassPanel(cornerRadius: CGFloat = 14, material: Material = .ultraThinMaterial, elevated: Bool = true) -> some View {
        modifier(StudioGlassPanelModifier(cornerRadius: cornerRadius, material: material, elevated: elevated))
    }
}

/// Calm, Apple Keynote / Reality Composer Pro-style Inspector section card.
public struct StudioSectionCard<HeaderTrailing: View, Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    public let title: String
    public let systemImage: String
    public let tint: Color
    private let headerTrailing: HeaderTrailing
    private let content: Content

    public init(
        _ title: String,
        systemImage: String,
        tint: Color = .accentColor,
        @ViewBuilder headerTrailing: () -> HeaderTrailing,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.headerTrailing = headerTrailing()
        self.content = content()
    }

    public init(
        _ title: String,
        systemImage: String,
        tint: Color = .accentColor,
        @ViewBuilder content: () -> Content
    ) where HeaderTrailing == EmptyView {
        self.init(title, systemImage: systemImage, tint: tint, headerTrailing: { EmptyView() }, content: content)
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: AppleStudioMetrics.cardCornerRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 18, height: 18)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                headerTrailing
            }

            content
        }
        .padding(11)
        .background(
            shape.fill(colorScheme == .dark ? Color.white.opacity(0.045) : Color.black.opacity(0.028))
        )
        .overlay(
            shape.strokeBorder(
                colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07),
                lineWidth: 0.75
            )
        )
    }
}

/// Tactile Apple-style square-squircle icon button for floating tool docks & headers.
public struct StudioDockIconButton: View {
    let systemImage: String
    let label: String
    let isActive: Bool
    var tint: Color = .accentColor
    var size: CGFloat = 30
    let action: () -> Void

    @State private var isHovering: Bool = false

    public init(
        systemImage: String,
        label: String,
        isActive: Bool = false,
        tint: Color = .accentColor,
        size: CGFloat = 30,
        action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.label = label
        self.isActive = isActive
        self.tint = tint
        self.size = size
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: isActive ? .semibold : .medium))
                .foregroundStyle(isActive ? Color.white : (isHovering ? Color.primary : Color.primary.opacity(0.82)))
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            isActive
                                ? AnyShapeStyle(tint.gradient)
                                : AnyShapeStyle(isHovering ? Color.primary.opacity(0.09) : Color.clear)
                        )
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isHovering = hovering }
        }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Tactile Apple-style capsule pill button with SF Symbol + label for floating studio director dock & headers.
public struct StudioDirectorPillButton: View {
    let title: String
    let systemImage: String
    var isActive: Bool = false
    var tint: Color = .accentColor
    var prominent: Bool = false
    let action: () -> Void

    @State private var isHovering: Bool = false

    public init(
        _ title: String,
        systemImage: String,
        isActive: Bool = false,
        tint: Color = .accentColor,
        prominent: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isActive = isActive
        self.tint = tint
        self.prominent = prominent
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 11.5, weight: .semibold))
                if !title.isEmpty {
                    Text(title)
                        .font(.system(size: 11.5, weight: .medium))
                }
            }
            .foregroundStyle(
                (prominent || isActive)
                    ? Color.white
                    : (isHovering ? Color.primary : Color.primary.opacity(0.86))
            )
            .padding(.horizontal, title.isEmpty ? 8 : 10)
            .frame(height: 27)
            .background(
                Capsule()
                    .fill(
                        prominent
                            ? AnyShapeStyle(tint.gradient)
                            : (isActive
                                ? AnyShapeStyle(tint.gradient)
                                : AnyShapeStyle(isHovering ? Color.primary.opacity(0.09) : Color.clear))
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isHovering = hovering }
        }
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

/// Unified Apple Keynote / Settings GroupBoxStyle that upgrades every Inspector card cleanly.
public struct AppleStudioGroupBoxStyle: GroupBoxStyle {
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: AppleStudioMetrics.cardCornerRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            configuration.label
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.88))
            configuration.content
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            shape.fill(colorScheme == .dark ? Color.white.opacity(0.045) : Color.black.opacity(0.028))
        )
        .overlay(
            shape.strokeBorder(
                colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07),
                lineWidth: 0.75
            )
        )
    }
}
