import AppKit
import SwiftUI

/// Colours for "Porcelain Doll" (light) and "Midnight Violet" (dark). Follows the system appearance.
enum Theme {
    static let bg = dyn(0xFFF7F8, 0x0A0A14)
    static let surface = dyn(0xFFFFFF, 0x12122A)
    static let raised = dyn(0xFCE8ED, 0x1B1B3A)
    static let hover = dyn(0xF8DCE4, 0x25254D)
    static let text = dyn(0x3B1F2B, 0xF2EFFF)
    static let text2 = dyn(0x7A5463, 0xA9A3CC)
    static let border = dyn(0x3B1F2B, 0xF2EFFF, 0.12, 0.11, highContrast: 0.45)
    static let borderStrong = dyn(0x3B1F2B, 0xF2EFFF, 0.24, 0.22, highContrast: 0.65)

    static let accent = dyn(0xB81E68, 0x7C3AED)
    static let accentText = dyn(0xA8195E, 0xA78BFA)
    static let accentTint = dyn(0xB81E68, 0x7C3AED, 0.12, 0.24)
    static let danger = dyn(0xC81E1E, 0xDC2626)
    static let dangerText = dyn(0xB91C1C, 0xFF6B8A)
    static let warningText = dyn(0x92400E, 0xFBBF24)
    static let warningTint = dyn(0xFEF3C7, 0xD97706, 1, 0.18)
    static let warningBorder = dyn(0xF59E0B, 0xFBBF24, 1, 0.45)
    static let successText = dyn(0x166534, 0x34D399)

    // Treemap
    static let boxLabel = dyn(0x3B1F2B, 0xFFFFFF)
    static let preview = dyn(0x3B1F2B, 0xFFFFFF, 0.18, 0.20, highContrast: 0.45)
    static let shimmer = dyn(0xFFFFFF, 0xA78BFA, 0.65, 0.35)
    static let outlineHover = dyn(0x3B1F2B, 0xE0E7FF)
    static let outlineCleanable = dyn(0x0F766E, 0x2DD4BF)
    static let outlineSelected = dyn(0x1D4ED8, 0x38BDF8)
    static let restricted = dyn(0xE5DDE0, 0x24263B)
    static let restrictedLine = dyn(0x6B5B63, 0x8B8FB5)
    static let merged = dyn(0xDDD6DA, 0x2D3148)

    // White 9 pt text sits on these, so both themes use the darker shades.
    static let badgeSafe = dyn(0x15803D, 0x15803D)
    static let badgeRebuildable = dyn(0x1D4ED8, 0x2563EB)
    static let badgeCaution = dyn(0xB45309, 0xB45309)

    static let chartUsed = dyn(0xB81E68, 0xA78BFA)
    static let chartFree = dyn(0x0F766E, 0x38BDF8)
    static let bar = LinearGradient(colors: [dyn(0xB81E68, 0x7C3AED), dyn(0xE05288, 0x3B82F6)], startPoint: .leading, endPoint: .trailing)
    static let loader = LinearGradient(colors: [dyn(0xD6337A, 0x7C3AED), dyn(0x9E1758, 0x2563EB)], startPoint: .topLeading, endPoint: .bottomTrailing)

    static func dyn(_ light: UInt32, _ dark: UInt32, _ lightAlpha: Double = 1, _ darkAlpha: Double = 1, highContrast: Double? = nil) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let match = a.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
            let isDark = match == .darkAqua || match == .accessibilityHighContrastDarkAqua
            let contrast = match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua
            let hex = isDark ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255,
                           alpha: (contrast ? highContrast : nil) ?? (isDark ? darkAlpha : lightAlpha))
        })
    }
}

struct ThemedButton: ButtonStyle {
    enum Kind { case normal, primary, danger, ghost }
    var kind = Kind.normal
    var small = false

    func makeBody(configuration: Configuration) -> some View { Label(style: self, configuration: configuration) }

    private struct Label: View {
        let style: ThemedButton
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false

        var fill: Color {
            switch style.kind {
            case .normal: hovering ? Theme.hover : Theme.surface
            case .primary: Theme.accent
            case .danger: Theme.danger
            case .ghost: hovering ? Theme.hover : .clear
            }
        }

        var body: some View {
            let filled = style.kind == .primary || style.kind == .danger
            let shape = RoundedRectangle(cornerRadius: 6)
            configuration.label
                .font(.system(size: style.small ? 11 : 12, weight: filled ? .semibold : .medium))
                .lineLimit(1)
                .foregroundStyle(filled ? Color.white : Theme.text)
                .padding(.horizontal, style.small ? 8 : 12).padding(.vertical, style.small ? 3 : 5)
                .background(fill, in: shape)
                .overlay(shape.strokeBorder(style.kind == .normal ? Theme.borderStrong : .clear))
                .brightness(filled && hovering && enabled ? -0.06 : 0)
                .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
                .contentShape(shape)
                .onHover { hovering = $0 }
        }
    }
}

extension ButtonStyle where Self == ThemedButton {
    static var themed: ThemedButton { ThemedButton() }
    static func themed(_ kind: ThemedButton.Kind, small: Bool = false) -> ThemedButton { ThemedButton(kind: kind, small: small) }
}

extension View {
    /// Rounded surface with a hairline border.
    func card(_ fill: Color = Theme.surface, radius: CGFloat = 10) -> some View {
        background(fill.opacity(0.75), in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.border))
    }

    /// Native List or Table on a card.
    func themedList() -> some View {
        scrollContentBackground(.hidden).clipShape(RoundedRectangle(cornerRadius: 10)).card()
    }

    func screen() -> some View {
        padding(.horizontal, 20).padding(.vertical, 16).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ScreenHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 18, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.text2).monospacedDigit()
            }
            Spacer(minLength: 0)
            trailing
        }
    }
}

/// Big number on the right of a header: "42 GB / reclaimable".
struct HeroNumber: View {
    let value: String
    let label: String
    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(value).font(.system(size: 22, weight: .bold)).monospacedDigit().foregroundStyle(Theme.accentText)
            Text(label).font(.system(size: 11)).foregroundStyle(Theme.text2)
        }
        .fixedSize()
    }
}

struct CountPill: View {
    let count: Int
    var body: some View {
        Text("\(count)").font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.text2)
            .padding(.horizontal, 6).padding(.vertical, 1).background(Theme.raised, in: Capsule())
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    var detail = ""
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 32, weight: .light)).padding(.bottom, 4).accessibilityHidden(true)
            Text(title).fontWeight(.semibold).foregroundStyle(Theme.text)
            if !detail.isEmpty { Text(detail).font(.system(size: 12)).multilineTextAlignment(.center) }
        }
        .foregroundStyle(Theme.text2)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Orange notice strip used by the access banner and the clean sheet.
struct WarningLabel: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.warningText)
    }
}

/// Soft violet (or porcelain pink) glow behind the whole window.
struct Backdrop: View {
    var body: some View {
        ZStack {
            Theme.bg
            RadialGradient(colors: [Theme.dyn(0xE05288, 0x7C3AED, 0.20, 0.34), .clear], center: .top, startRadius: 0, endRadius: 620)
            RadialGradient(colors: [Theme.dyn(0xF59E0B, 0x2563EB, 0.10, 0.20), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 560)
        }
        .ignoresSafeArea()
    }
}

extension AppTab {
    /// Each section has its own two colours, used by its sidebar tile, overview row and scan card.
    var tint: [Color] {
        let hex: (UInt32, UInt32) = switch self {
        case .overview: (0xE05288, 0x7C3AED)
        case .system: (0x22D3EE, 0x0E7490)
        case .developer: (0x34D399, 0x0F766E)
        case .projects: (0x38BDF8, 0x1D4ED8)
        case .mobile: (0xA78BFA, 0x5B21B6)
        case .files: (0x818CF8, 0x3730A3)
        case .clutter: (0xFBBF24, 0xC2410C)
        case .apps: (0xF472B6, 0xBE185D)
        case .activity: (0xFB7185, 0xB91C1C)
        case .growth: (0x2DD4BF, 0x0369A1)
        case .quarantine: (0x94A3B8, 0x475569)
        }
        return [Theme.dyn(hex.0, hex.0), Theme.dyn(hex.1, hex.1)]
    }
    var gradient: LinearGradient { LinearGradient(colors: tint, startPoint: .topLeading, endPoint: .bottomTrailing) }
}

struct IconTile: View {
    let tab: AppTab
    var size: CGFloat = 22
    var body: some View {
        Image(systemName: tab.icon).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(tab.gradient, in: RoundedRectangle(cornerRadius: size * 0.28))
            .accessibilityHidden(true)
    }
}

/// Glossy floating badge: the artwork of the scan and clean stages.
struct Orb: View {
    let tab: AppTab
    var size: CGFloat = 110
    var active = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || !active)) { context in
            let t = reduceMotion || !active ? 0 : context.date.timeIntervalSinceReferenceDate
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.36, style: .continuous).fill(tab.gradient)
                Ellipse().fill(LinearGradient(colors: [.white.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom))
                    .frame(width: size * 0.74, height: size * 0.4).offset(y: -size * 0.23)
                Image(systemName: tab.icon).font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(width: size, height: size)
            .shadow(color: tab.tint[0].opacity(0.55), radius: size * (0.2 + 0.05 * sin(t * 3)))
            .rotation3DEffect(.degrees(12 * sin(t * 1.3)), axis: (x: 0.2, y: 1, z: 0))
            .offset(y: 5 * sin(t * 2))
        }
        .accessibilityHidden(true)
    }
}

/// Round button at the bottom of a running stage, with a spinning ring.
struct RingButton: View {
    let title: String
    let progress: Double
    let action: () -> Void
    @State private var spin = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 64, height: 64)
                .background(AppTab.overview.gradient, in: Circle())
                .overlay {
                    Circle().trim(from: 0, to: max(0.08, min(progress, 1)))
                        .stroke(Theme.text.opacity(0.8), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(spin ? 270 : -90))
                        .padding(-6)
                }
                .shadow(color: AppTab.overview.tint[0].opacity(0.6), radius: 18)
        }
        .buttonStyle(.plain)
        .padding(10)
        .onAppear { if !reduceMotion { withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) { spin = true } } }
    }
}

/// Fades and lifts a view in, a little later for each `index`.
private struct Entrance: ViewModifier {
    let index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.opacity(shown ? 1 : 0).offset(y: shown || reduceMotion ? 0 : 14)
            .onAppear { withAnimation(.spring(response: 0.45, dampingFraction: 0.82).delay(Double(index) * 0.05)) { shown = true } }
    }
}

extension View {
    func entrance(_ index: Int) -> some View { modifier(Entrance(index: index)) }
}
