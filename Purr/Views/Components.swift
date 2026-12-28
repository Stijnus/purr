import SwiftUI
import AppKit

enum Layout {
    static let maxContentWidth: CGFloat = 1_120
    static let horizontalPadding: CGFloat = 24
}

extension View {
    /// Constrains content to a readable max width and centers it within the
    /// detail pane so headers, search bars, banners and cards stay aligned.
    func contentColumn(maxWidth: CGFloat = Layout.maxContentWidth) -> some View {
        frame(maxWidth: maxWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
    }
}

enum Palette {
    static let accent = Color(red: 0.05, green: 0.63, blue: 0.60)
    static let accentBright = Color(red: 0.20, green: 0.82, blue: 0.75)
    static let deep = Color(red: 0.03, green: 0.16, blue: 0.20)
    static let deepest = Color(red: 0.02, green: 0.10, blue: 0.14)
    static let coral = Color(red: 0.94, green: 0.44, blue: 0.36)
    static let amber = Color(red: 0.95, green: 0.68, blue: 0.26)
    static let violet = Color(red: 0.50, green: 0.45, blue: 0.85)
    static let blue = Color(red: 0.27, green: 0.56, blue: 0.92)
    static let cyan = Color(red: 0.14, green: 0.67, blue: 0.85)
    static let green = Color(red: 0.28, green: 0.70, blue: 0.45)

    static var brandGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.357, green: 0.910, blue: 0.690),
                Color(red: 0.122, green: 0.710, blue: 0.604),
                Color(red: 0.043, green: 0.424, blue: 0.408)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static var sidebarGradient: LinearGradient {
        LinearGradient(colors: [Color(red: 0.04, green: 0.22, blue: 0.26), deepest], startPoint: .top, endPoint: .bottom)
    }

    static func background(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.055, green: 0.075, blue: 0.085) : Color(red: 0.945, green: 0.965, blue: 0.96)
    }

    static func barSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.072, green: 0.096, blue: 0.108) : Color(red: 0.968, green: 0.980, blue: 0.976)
    }

    static func card(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.055) : Color.white.opacity(0.92)
    }

    static func cardHover(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.09) : Color.white
    }

    static func cardStrong(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.095, green: 0.122, blue: 0.136) : Color.white
    }

    static func stroke(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.075)
    }

    static func strokeHover(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.19) : Color.black.opacity(0.14)
    }

    static func link(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? accentBright : accent
    }

    static func amberText(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? amber : Color(red: 0.66, green: 0.41, blue: 0.04)
    }

    static func tint(for category: ItemCategory) -> Color {
        switch category {
        case .cache, .appCache, .browserCache: return blue
        case .developerCache: return violet
        case .projectArtifact: return violet
        case .aiData: return cyan
        case .oldInstaller: return amber
        case .logs, .appLogs: return Color(red: 0.49, green: 0.55, blue: 0.62)
        case .crashReports: return coral
        case .temporary: return amber
        case .trash: return Color(red: 0.58, green: 0.47, blue: 0.40)
        case .largeFile: return violet
        case .brokenAlias: return amber
        case .invalidLaunchAgent: return coral
        case .brokenPreference: return amber
        case .leftover: return violet
        case .app: return accent
        case .appPreferences: return blue
        case .appSupport: return Color(red: 0.40, green: 0.64, blue: 0.38)
        case .appData: return coral
        case .appLaunchAgent: return amber
        case .sharedContainer: return Color(red: 0.55, green: 0.55, blue: 0.55)
        case .cookies: return amber
        case .browsingHistory: return blue
        case .downloadHistory: return green
        case .websiteData: return violet
        case .recentItems: return Color(red: 0.55, green: 0.55, blue: 0.62)
        case .systemExtension, .browserExtension: return violet
        case .loginItem: return accent
        }
    }
}

struct CardBackground: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var padding: CGFloat = 20
    var radius: CGFloat = 18
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Palette.card(scheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(Palette.stroke(scheme), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.18 : 0.045), radius: 12, y: 4)
            )
    }
}

extension View {
    func card(padding: CGFloat = 20, radius: CGFloat = 18) -> some View {
        modifier(CardBackground(padding: padding, radius: radius))
    }
}

struct BrandMark: View {
    var size: CGFloat = 34

    var body: some View {
        let corner = size * 0.24
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Palette.brandGradient)
                .overlay(
                    RadialGradient(
                        colors: [Color.white.opacity(0.28), .clear],
                        center: UnitPoint(x: 0.31, y: 0.16),
                        startRadius: 0,
                        endRadius: size * 0.68
                    )
                )
            Canvas { context, canvasSize in
                // Maps the 824pt inner body of scripts/make_icon.swift (100...924) into 0...canvasSize.
                let s = min(canvasSize.width, canvasSize.height) / 824.0
                let transform = CGAffineTransform(translationX: (520 - 100) * s, y: (528 - 100) * s)
                    .rotated(by: -.pi * 0.22)
                    .scaledBy(x: s, y: s)

                var leaf = Path()
                leaf.move(to: CGPoint(x: -250, y: 0))
                leaf.addCurve(to: CGPoint(x: 300, y: 0), control1: CGPoint(x: -215, y: -245), control2: CGPoint(x: 160, y: -250))
                leaf.addCurve(to: CGPoint(x: -250, y: 0), control1: CGPoint(x: 160, y: 250), control2: CGPoint(x: -215, y: 245))
                leaf.closeSubpath()

                var stem = Path()
                stem.move(to: CGPoint(x: -235, y: 0))
                stem.addQuadCurve(to: CGPoint(x: -330, y: 62), control: CGPoint(x: -290, y: 6))

                var pulse = Path()
                let pulsePts: [CGPoint] = [
                    CGPoint(x: -205, y: 0), CGPoint(x: -75, y: 0), CGPoint(x: -42, y: 62),
                    CGPoint(x: 2, y: -118), CGPoint(x: 48, y: 72), CGPoint(x: 80, y: 0), CGPoint(x: 215, y: 0)
                ]
                pulse.addLines(pulsePts)

                context.drawLayer { layer in
                    layer.fill(leaf.applying(transform), with: .color(.white))
                    layer.stroke(
                        stem.applying(transform),
                        with: .color(.white),
                        style: StrokeStyle(lineWidth: max(1.6, 36 * s), lineCap: .round)
                    )
                    layer.blendMode = .destinationOut
                    let pulseWidth = size <= 30 ? max(1.5, 48 * s) : max(1.8, 38 * s)
                    layer.stroke(
                        pulse.applying(transform),
                        with: .color(.black),
                        style: StrokeStyle(lineWidth: pulseWidth, lineCap: .round, lineJoin: .round)
                    )
                }

                // Four-point cleanup sparkles matching the app icon.
                func sparklePath(center: CGPoint, radius r: CGFloat) -> Path {
                    var p = Path()
                    let pts = [
                        CGPoint(x: 0, y: -r), CGPoint(x: r, y: 0),
                        CGPoint(x: 0, y: r), CGPoint(x: -r, y: 0)
                    ]
                    let pinch: CGFloat = 0.16
                    p.move(to: CGPoint(x: center.x + pts[0].x, y: center.y + pts[0].y))
                    for i in 0..<4 {
                        let next = pts[(i + 1) % 4]
                        p.addQuadCurve(
                            to: CGPoint(x: center.x + next.x, y: center.y + next.y),
                            control: CGPoint(
                                x: center.x + (pts[i].x + next.x) * pinch,
                                y: center.y + (pts[i].y + next.y) * pinch
                            )
                        )
                    }
                    p.closeSubpath()
                    return p
                }

                let topSparkle = sparklePath(
                    center: CGPoint(x: (300 - 100) * s, y: (318 - 100) * s),
                    radius: (size <= 30 ? 96 : 84) * s
                )
                context.fill(topSparkle, with: .color(.white.opacity(0.95)))
                if size >= 34 {
                    let bottomSparkle = sparklePath(
                        center: CGPoint(x: (762 - 100) * s, y: (742 - 100) * s),
                        radius: 46 * s
                    )
                    context.fill(bottomSparkle, with: .color(.white.opacity(0.92)))
                }
            }
            .shadow(color: Color(red: 0.02, green: 0.26, blue: 0.25).opacity(0.32), radius: max(1, size * 0.05), y: max(0.5, size * 0.02))
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(Color.white.opacity(0.22), lineWidth: max(0.75, size * 0.022))
        )
        .frame(width: size, height: size)
        .shadow(color: Palette.accent.opacity(0.28), radius: size * 0.16, y: size * 0.05)
    }
}

struct IconTile: View {
    var symbol: String
    var tint: Color
    var size: CGFloat = 34
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let radius = size * 0.27
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(tint.opacity(scheme == .dark ? 0.18 : 0.125))
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(tint.opacity(scheme == .dark ? 0.24 : 0.14), lineWidth: 0.75)
                )
            Image(systemName: symbol)
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundStyle(tint)
        }
        .frame(width: size, height: size)
    }
}

struct Pill: View {
    var text: String
    var icon: String?
    var tint: Color = Palette.accent
    @Environment(\.colorScheme) private var scheme

    private var foreground: Color {
        tint == Palette.amber ? Palette.amberText(scheme) : tint
    }

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.system(size: 9.5, weight: .bold)) }
            Text(text)
                .font(.system(size: 10.5, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule()
                .fill(tint.opacity(scheme == .dark ? 0.16 : 0.115))
                .overlay(Capsule().strokeBorder(tint.opacity(scheme == .dark ? 0.24 : 0.18), lineWidth: 0.75))
        )
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// Compact 24×24 interactive icon button with subtle hover background and reliable hit target.
struct ActionIconButton: View {
    var symbol: String
    var help: String
    var tint: Color = .secondary
    var size: CGFloat = 12
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(hovering ? Color.primary : tint)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hovering ? Color.primary.opacity(0.08) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovering = $0 }
    }
}

/// Subtle tinted action link with a trailing arrow for in-app or System Settings jumps.
struct SectionNavButton: View {
    var title: String
    var external: Bool = false
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                Image(systemName: external ? "arrow.up.forward" : "chevron.right")
                    .font(.system(size: 8.5, weight: .bold))
            }
            .foregroundStyle(Palette.link(scheme))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(hovering ? Palette.accent.opacity(scheme == .dark ? 0.16 : 0.10) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Compact inline navigation link for diagnostic check cards with subtle hover pill highlight.
struct InlineNavLink: View {
    var title: String
    var external: Bool = true
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3.5) {
                Text(title)
                Image(systemName: external ? "arrow.up.forward" : "chevron.right")
                    .font(.system(size: 8.5, weight: .bold))
            }
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(Palette.link(scheme))
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(hovering ? Palette.accent.opacity(scheme == .dark ? 0.16 : 0.10) : Color.clear)
            )
            .padding(.leading, -6)
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Bordered ellipsis menu button matching the height and polish of `.controlSize(.large)` header buttons.
struct HeaderMoreMenu<MenuContent: View>: View {
    var helpText: String = L("More options")
    @ViewBuilder var content: MenuContent

    var body: some View {
        Menu {
            content
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 18)
        }
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .controlSize(.large)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(helpText)
    }
}

/// Consistent solid-frosted surface for sticky bottom bars so scrolled rows never bleed through.
struct BottomBarModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content
            .background(Palette.barSurface(scheme))
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(Palette.stroke(scheme))
                    .frame(height: 1)
            }
    }
}

extension View {
    func bottomBarSurface() -> some View {
        modifier(BottomBarModifier())
    }
}

struct SectionTitle: View {
    var title: String
    var subtitle: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 17, weight: .semibold, design: .rounded))
            if let subtitle {
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }
}

struct ModuleHeader<Actions: View>: View {
    var module: ModuleID
    var title: String
    var message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            IconTile(symbol: module.symbol, tint: module.tint, size: 48)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.system(size: 27, weight: .bold, design: .rounded))
                    .tracking(-0.4)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                Text(message)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .layoutPriority(0)
            HStack(spacing: 8) { actions }
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
                .padding(.top, 3)
        }
    }
}

struct ScanProgressBar: View {
    var progress: Double
    var phase: String
    var onCancel: (() -> Void)? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(phase.isEmpty ? L("Scanning…") : phase)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Spacer()
                Text(Fmt.percent(progress))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                if let onCancel {
                    Button(L("Cancel"), action: onCancel)
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(Palette.brandGradient)
                        .frame(width: max(6, geo.size.width * min(1, max(0, progress))))
                }
            }
            .frame(height: 5)
        }
        .card(padding: 14, radius: 13)
    }
}

struct BannerView: View {
    var icon: String
    var title: String
    var message: String
    var tint: Color = Palette.accent
    var actionTitle: String?
    var action: (() -> Void)?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            IconTile(symbol: icon, tint: tint, size: 30)
            VStack(alignment: .leading, spacing: 2.5) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(tint.opacity(scheme == .dark ? 0.11 : 0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(tint.opacity(scheme == .dark ? 0.24 : 0.18), lineWidth: 1)
        )
    }
}

/// The shared notice for scans that could not read a protected location. It
/// refreshes automatically when the person returns from System Settings, even
/// if they switched away through another route.
struct PartialScanBanner: View {
    var entry: SkippedItem
    var onRescan: () -> Void
    @State private var rescanOnReturn = false

    var body: some View {
        BannerView(
            icon: "lock",
            title: L("Partial scan"),
            message: PermissionGuidance.partialScanMessage(for: entry),
            tint: Palette.amber,
            actionTitle: L("Open Privacy Settings"),
            action: {
                rescanOnReturn = true
                SystemActions.openPrivacySettings()
            }
        )
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard rescanOnReturn else { return }
            rescanOnReturn = false
            onRescan()
        }
    }
}

struct EmptyStateView: View {
    var icon: String
    var title: String
    var message: String
    var actionTitle: String?
    var action: (() -> Void)?
    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().fill(Palette.accent.opacity(0.10)).frame(width: 76, height: 76)
                Image(systemName: icon)
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(Palette.accent)
            }
            Text(title).font(.system(size: 18, weight: .semibold, design: .rounded))
            Text(message)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 400)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accent)
                    .controlSize(.large)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}

extension ModuleID {
    /// The colour that stands for this module in headers, cards and summaries.
    var tint: Color {
        switch self {
        case .overview, .health, .disk, .loginItems, .security: return Palette.accent
        case .maintenance: return Palette.amber
        case .uninstaller: return Palette.blue
        case .updater, .power, .optimize: return Palette.green
        case .privacy, .extensions: return Palette.violet
        case .organizer: return Palette.cyan
        case .permanentDelete: return Palette.coral
        }
    }
}

/// One small labelled value on the right side of a `SummaryCard`.
struct SummaryFact: Identifiable {
    var id: String { label }
    var icon: String
    var label: String
    var value: String
    var tint: Color
    var help: String?
    var action: (() -> Void)?
}

/// The summary at the top of a module: one main number on the left, an
/// optional middle block (such as the selection), and small facts on the right.
struct SummaryCard<Middle: View>: View {
    var label: String
    var value: String
    var caption: String?
    var facts: [SummaryFact]
    var middle: Middle

    init(label: String, value: String, caption: String? = nil, facts: [SummaryFact], @ViewBuilder middle: () -> Middle) {
        self.label = label
        self.value = value
        self.caption = caption
        self.facts = facts
        self.middle = middle()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                SummaryLabel(text: label)
                Text(value)
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .tracking(-0.8)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let caption {
                    Text(caption)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .layoutPriority(1)
            if Middle.self != EmptyView.self {
                Divider().frame(height: 64).opacity(0.5)
                middle
            }
            Spacer(minLength: 10)
            if facts.count >= 4 {
                HStack(alignment: .top, spacing: 16) {
                    factColumn(Array(facts.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)), wide: false)
                    factColumn(Array(facts.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)), wide: false)
                }
            } else {
                factColumn(facts, wide: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 16, radius: 16)
    }

    private func factColumn(_ column: [SummaryFact], wide: Bool) -> some View {
        let hasChevron = column.contains { $0.action != nil }
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(column.enumerated()), id: \.element.id) { index, fact in
                if index > 0 { Divider().opacity(0.35).padding(.horizontal, 6) }
                SummaryFactRow(fact: fact, reserveChevronSpace: hasChevron)
            }
        }
        .frame(minWidth: wide ? 225 : 175, idealWidth: wide ? 265 : 220, maxWidth: wide ? 295 : 245)
    }
}

extension SummaryCard where Middle == EmptyView {
    init(label: String, value: String, caption: String? = nil, facts: [SummaryFact]) {
        self.init(label: label, value: value, caption: caption, facts: facts) { EmptyView() }
    }
}

/// The selected count and size with a Select All / Deselect All button, for a `SummaryCard`.
struct SelectionSummary: View {
    var count: Int
    var bytes: Int64?
    var allSelected: Bool = false
    var isEnabled: Bool = true
    var onSelectAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SummaryLabel(text: L("Selected"))
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(count)")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .monospacedDigit()
                if let bytes {
                    Text(Fmt.bytes(bytes))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            Button(action: onSelectAll) {
                Label(allSelected ? L("Deselect All") : L("Select All"), systemImage: allSelected ? "xmark.circle" : "checkmark.circle")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!isEnabled)
            .help(allSelected
                  ? L("Deselect all visible items (⌘⇧A)")
                  : L("Select all visible items (⌘A)"))
        }
    }
}

/// The small uppercase label used above summary values.
struct SummaryLabel: View {
    var text: String
    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .tracking(0.4)
            .lineLimit(1)
    }
}

struct SummaryFactRow: View {
    var fact: SummaryFact
    var reserveChevronSpace: Bool = false
    @State private var hovering = false

    var body: some View {
        if let action = fact.action {
            Button(action: action) { row(chevron: true) }
                .buttonStyle(.plain)
                .help(fact.help ?? "")
                .onHover { hovering = $0 }
        } else {
            row(chevron: false)
                .help(fact.help ?? "")
        }
    }

    private func row(chevron: Bool) -> some View {
        HStack(spacing: 10) {
            IconTile(symbol: fact.icon, tint: fact.tint, size: 26)
            Text(fact.label)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 6)
            Text(fact.value)
                .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .fixedSize()
                .layoutPriority(1)
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(hovering ? fact.tint : Color.secondary.opacity(0.5))
                    .frame(width: 8)
            } else if reserveChevronSpace {
                Color.clear.frame(width: 8, height: 1)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(chevron && hovering ? Color.primary.opacity(0.045) : Color.clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// A one-line explanation for information that needs no action. Warnings
/// and anything with a button keep using `BannerView`.
struct InfoNote: View {
    var icon: String
    var title: String
    var message: String
    var tint: Color = Palette.blue

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(tint)
            if title.isEmpty {
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                (Text(title).fontWeight(.semibold).foregroundColor(.primary) + Text("  ") + Text(message).foregroundColor(.secondary))
                    .font(.system(size: 11.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

struct MetricTile: View {
    var icon: String
    var label: String
    var value: String
    var caption: String?
    var tint: Color = Palette.accent
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint)
                Text(label).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase).tracking(0.3).lineLimit(1).minimumScaleFactor(0.62)
            }
            Text(value).font(.system(size: 24, weight: .bold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
            if let caption {
                Text(caption).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card(padding: 14, radius: 14)
    }
}

struct CheckCircle: View {
    var selected: Bool
    var enabled: Bool = true
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(selected ? Palette.accent : Color.clear)
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(selected ? Palette.accent : Color.primary.opacity(enabled ? 0.24 : 0.18), lineWidth: 1.4)
                )
            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 16, height: 16)
        .opacity(enabled ? 1 : 0.55)
    }
}

struct ScanItemRow: View {
    var item: ScanItem
    var selected: Bool
    var selectable: Bool
    var showLocation: Bool = false
    var onToggle: () -> Void
    var onReveal: () -> Void
    var onInfo: () -> Void
    var onIgnore: (() -> Void)?
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 11) {
            Button(action: onToggle) {
                CheckCircle(selected: selected, enabled: selectable)
            }
            .buttonStyle(.plain)
            .disabled(!selectable)
            .help(selectable ? L("Select") : L("Information only"))

            if item.category == .app {
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                    .resizable().frame(width: 30, height: 30)
            } else if item.category == .cache, let bundleID = item.bundleID, SystemActions.appURL(for: bundleID) != nil {
                AppIconBadge(bundleID: bundleID, fallback: item.category.symbol, size: 30)
            } else {
                IconTile(symbol: item.category.symbol, tint: Palette.tint(for: item.category), size: 30)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if item.isAppData { Pill(text: L("App data"), tint: Palette.coral) }
                    if item.isDeepScanCandidate { Pill(text: L("Deep scan"), icon: "doc.text.magnifyingglass", tint: Palette.amber) }
                    if item.isRunningApp { Pill(text: L("Running"), tint: Palette.amber) }
                    if item.isProtected && !item.isRunningApp { Pill(text: L("Protected"), tint: Palette.coral) }
                    if item.isInformational { Pill(text: L("Information only"), icon: "info.circle", tint: .secondary) }
                    if item.isExternal { Pill(text: L("External drive"), icon: "externaldrive", tint: Palette.blue) }
                }
                HStack(spacing: 5) {
                    if showLocation, !item.location.isEmpty {
                        Text(item.location).foregroundStyle(.tertiary).lineLimit(1)
                        Text("·").foregroundStyle(.quaternary)
                    }
                    Text(item.displayPath)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.system(size: 10.5))
                if let detail = item.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(Fmt.bytes(item.size))
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 62, alignment: .trailing)
            HStack(spacing: 2) {
                if item.canReveal {
                    ActionIconButton(symbol: "eye", help: L("Quick Look"), size: 11.5) {
                        QuickLookController.shared.preview(item.url)
                    }
                    ActionIconButton(symbol: "folder", help: L("Reveal in Finder"), size: 11.5, action: onReveal)
                }
                ActionIconButton(symbol: "sparkles", help: L("Explain with AI"), tint: Palette.violet, size: 11.5) {
                    AppModel.current?.explainItemWithAI(item)
                }
                ActionIconButton(symbol: "info.circle", help: L("Show Details"), size: 12, action: onInfo)
            }
            .opacity(hovering ? 1 : 0.55)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hovering ? Color.primary.opacity(scheme == .dark ? 0.045 : 0.03) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            if item.canReveal {
                Button(L("Quick Look")) { QuickLookController.shared.preview(item.url) }
                Button(L("Reveal in Finder"), action: onReveal)
            }
            Button(L("Copy Path")) { FileSafety.copyPath(item.path) }
            Button(L("Explain with AI")) { AppModel.current?.explainItemWithAI(item) }
            Button(L("Show Details"), action: onInfo)
            if let onIgnore, !item.isInformational {
                Divider()
                Button(L("Add to Ignore List"), action: onIgnore)
            }
        }
    }
}

struct ItemDetailView: View {
    var item: ScanItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                IconTile(symbol: item.category.symbol, tint: Palette.tint(for: item.category), size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.system(size: 18, weight: .semibold, design: .rounded)).lineLimit(2)
                    Text(item.category.title).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Text(Fmt.bytes(item.size)).font(.system(size: 15, weight: .semibold).monospacedDigit())
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    detailRow(L("Exact path"), item.path)
                    if !item.location.isEmpty { detailRow(L("Location"), item.location) }
                    if let detail = item.detail { detailRow(L("Details"), detail) }
                    if let bundleID = item.bundleID { detailRow(L("Bundle ID"), bundleID) }
                    if !item.evidence.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("Evidence")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                            ForEach(Array(item.evidence.enumerated()), id: \.offset) { _, line in
                                HStack(alignment: .top, spacing: 6) {
                                    Circle().fill(Palette.accent).frame(width: 4, height: 4).padding(.top, 6)
                                    Text(line).font(.system(size: 11.5)).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    if item.isRunningApp {
                        BannerView(icon: "exclamationmark.triangle.fill", title: L("Running"), message: L("This app is running. Quit it before removing its files, or the removal will be skipped."), tint: Palette.amber)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Button(L("Copy Path")) { FileSafety.copyPath(item.path) }
                Button {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        AppModel.current?.explainItemWithAI(item)
                    }
                } label: {
                    Label(L("Explain with AI"), systemImage: "sparkles")
                }
                .buttonStyle(.bordered)
                Spacer()
                if item.canReveal {
                    Button(L("Reveal in Finder")) { FileSafety.revealInFinder(item.url) }
                        .buttonStyle(.borderedProminent).tint(Palette.accent)
                }
                Button(L("Close")) { dismiss() }
            }
        }
        .padding(22)
        .frame(width: 560, height: 440)
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            Text(value).font(.system(size: 11.5)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SkippedList: View {
    var skipped: [SkippedItem]
    @State private var expanded = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                    Text(L("What Purr skipped")).font(.system(size: 12, weight: .semibold))
                    Text("\(skipped.count)").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                VStack(spacing: 0) {
                    let entries = Array(skipped.prefix(60))
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "minus.circle").font(.system(size: 10)).foregroundStyle(.tertiary).padding(.top, 3)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.path).font(.system(size: 10.5, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                                Text(entry.reason).font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 4)
                        if index < entries.count - 1 {
                            Divider().opacity(0.35)
                        }
                    }
                    if skipped.count > 60 {
                        Text("+ \(skipped.count - 60)").font(.system(size: 10)).foregroundStyle(.secondary).padding(.top, 6)
                    }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.card(scheme)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.stroke(scheme), lineWidth: 1))
    }
}

struct SelectionBar: View {
    var count: Int
    var bytes: Int64
    var showBytes: Bool = true
    var primaryTitle: String
    var primaryIcon: String = "trash"
    var isDestructive: Bool = false
    var isEnabled: Bool
    var onPrimary: () -> Void
    var onClear: () -> Void

    private var selectionText: String {
        guard count > 0 else { return L("Nothing selected") }
        if showBytes {
            return count == 1
                ? L("1 item selected · %@", Fmt.bytes(bytes))
                : L("%d items selected · %@", count, Fmt.bytes(bytes))
        }
        return count == 1 ? L("1 item selected") : L("%d items selected", count)
    }

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: count > 0 ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(count > 0 ? Palette.accent : .secondary)
                Text(selectionText)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(count > 0 ? .primary : .secondary)
                    .monospacedDigit()
            }
            if count > 0 {
                Button(L("Clear"), action: onClear)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            Spacer()
            Button(action: onPrimary) {
                Label(primaryTitle, systemImage: primaryIcon)
            }
            .buttonStyle(.borderedProminent)
            .tint(isDestructive ? Palette.coral : Palette.accent)
            .controlSize(.large)
            .disabled(!isEnabled)
        }
        .padding(.horizontal, Layout.horizontalPadding)
        .padding(.vertical, 11)
        .contentColumn()
        .bottomBarSurface()
    }
}

struct ToastView: View {
    var text: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.accent)
            Text(text).font(.system(size: 12, weight: .medium))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
        .shadow(color: .black.opacity(0.15), radius: 12, y: 5)
        .padding(.bottom, 18)
        .allowsHitTesting(false)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

struct ConfirmationSheet: View {
    var request: ConfirmationRequest
    var onConfirm: () -> Void
    var onCancel: () -> Void
    @State private var typed = ""
    @State private var showItems = false
    @Environment(\.colorScheme) private var scheme

    private var canConfirm: Bool {
        guard let required = request.requiresTyping else { return true }
        return typed.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == required.uppercased()
    }

    private var confirmationSymbol: String {
        if request.isPermanent { return "exclamationmark.triangle.fill" }
        switch request.action {
        case .moveSelectedToTrash, .emptyTrash, .removeApps, .deleteExternalTrash:
            return "trash.fill"
        case .resetApps:
            return "arrow.counterclockwise"
        case .moveToExternal:
            return "externaldrive.fill.badge.plus"
        case .repairFindings:
            return "wrench.adjustable.fill"
        case .clearBrowserData:
            return "eraser.fill"
        case .toggleLoginItem:
            return "power"
        case .permanentDelete:
            return "exclamationmark.triangle.fill"
        case .custom:
            return "checkmark.shield.fill"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                IconTile(symbol: confirmationSymbol, tint: request.isPermanent ? Palette.coral : Palette.accent, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(request.title).font(.system(size: 19, weight: .bold, design: .rounded)).fixedSize(horizontal: false, vertical: true)
                    Text(request.message)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !request.items.isEmpty || request.byteCount > 0 {
                HStack(spacing: 14) {
                    Label(Fmt.items(request.itemCount), systemImage: "list.bullet")
                    if request.byteCount > 0 || !request.items.isEmpty {
                        Label(Fmt.bytes(request.byteCount), systemImage: "externaldrive")
                    }
                    Spacer()
                    if !request.items.isEmpty {
                        Button(showItems ? L("Hide item details") : L("Show item details")) {
                            withAnimation(.easeOut(duration: 0.18)) { showItems.toggle() }
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                    }
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            }

            if showItems && !request.items.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        let previewItems = Array(request.items.prefix(100))
                        ForEach(Array(previewItems.enumerated()), id: \.element.id) { index, item in
                            HStack(spacing: 8) {
                                Text(item.name).font(.system(size: 11, weight: .medium)).lineLimit(1)
                                Text(item.displayPath).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(Fmt.bytes(item.size)).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                            if index < previewItems.count - 1 {
                                Divider().opacity(0.3)
                            }
                        }
                        if request.items.count > 100 {
                            Text("+ \(request.items.count - 100)").font(.system(size: 10)).foregroundStyle(.secondary).padding(.top, 4)
                        }
                    }
                }
                .frame(maxHeight: 170)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.035)))
            }

            if request.isPermanent {
                BannerView(
                    icon: "exclamationmark.octagon.fill",
                    title: L("This cannot be undone."),
                    message: L("On SSDs, APFS snapshots, Time Machine backups and cloud copies can retain data even after a file is removed. Purr cannot guarantee physical erasure."),
                    tint: Palette.coral
                )
            }

            if let required = request.requiresTyping {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("Type DELETE")).font(.system(size: 11, weight: .semibold))
                    TextField(required, text: $typed)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 260)
                }
            }

            Divider()
            HStack {
                Button(L("Cancel"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(action: onConfirm) {
                    Text(L(request.actionLabelKey))
                }
                .buttonStyle(.borderedProminent)
                .tint(request.isPermanent ? Palette.coral : Palette.accent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canConfirm)
            }
        }
        .padding(24)
        .frame(width: 590)
        .interactiveDismissDisabled(request.isPermanent)
    }
}

struct OutcomeSheet: View {
    var outcome: OperationOutcome
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var showAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            let hasWarning = outcome.failureCount > 0 || (outcome.successCount == 0 && outcome.skippedCount > 0)
            HStack(alignment: .top, spacing: 12) {
                IconTile(
                    symbol: hasWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                    tint: hasWarning ? Palette.amber : Palette.accent,
                    size: 46
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text(outcome.title).font(.system(size: 20, weight: .bold, design: .rounded))
                    Text(outcome.message).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                MetricTile(icon: "checkmark.circle", label: L("Success"), value: "\(outcome.successCount)", tint: Palette.accent)
                MetricTile(icon: "arrow.uturn.left.circle", label: L("Skipped"), value: "\(outcome.skippedCount)", tint: Palette.amber)
                MetricTile(icon: "xmark.octagon", label: L("Failed"), value: "\(outcome.failureCount)", tint: Palette.coral)
                MetricTile(icon: "externaldrive", label: L("Size"), value: Fmt.bytes(outcome.touchedBytes), tint: Palette.blue)
            }
            .fixedSize(horizontal: false, vertical: true)

            if let before = outcome.freeSpaceBefore, let after = outcome.freeSpaceAfter {
                HStack {
                    Text(L("Actual free space")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Fmt.bytes(before)) → \(Fmt.bytes(after))").font(.system(size: 11, weight: .medium).monospacedDigit())
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.035)))
            }

            if !outcome.results.isEmpty {
                DisclosureGroup(isExpanded: $showAll) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(outcome.results) { result in
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: result.success ? "checkmark.circle" : (result.skipped ? "minus.circle" : "xmark.circle"))
                                        .foregroundStyle(result.success ? Palette.green : (result.skipped ? Palette.amber : Palette.coral))
                                        .font(.system(size: 10))
                                        .padding(.top, 2)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(result.path).font(.system(size: 10.5, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                                        if let message = result.message {
                                            Text(message)
                                                .font(.system(size: 10))
                                                .foregroundStyle(.secondary)
                                                .textSelection(.enabled)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                    Spacer()
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 170)
                } label: {
                    Text(L("Item results") + " · \(outcome.results.count)")
                        .font(.system(size: 11, weight: .semibold))
                }
            }

            Divider()
            HStack {
                Spacer()
                Button(L("Done")) { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 620)
    }
}

struct DeleteTrashBar: View {
    var count: Int
    var bytes: Int64
    var isEnabled: Bool = true
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 11) {
            IconTile(symbol: "trash.fill", tint: Palette.coral, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Trash is separate")).font(.system(size: 12, weight: .semibold))
                Text(L("Emptying the Trash is its own confirmed action and is never part of routine cleanup."))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text(count == 1
                 ? L("1 item · %@", Fmt.bytes(bytes))
                 : L("%d items · %@", count, Fmt.bytes(bytes)))
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
            Button(L("Empty Trash…"), action: action)
                .buttonStyle(.bordered)
                .tint(Palette.coral)
                .controlSize(.regular)
                .fixedSize()
                .disabled(count == 0 || !isEnabled)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Palette.cardStrong(scheme))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Palette.coral.opacity(scheme == .dark ? 0.11 : 0.055))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Palette.coral.opacity(scheme == .dark ? 0.28 : 0.20), lineWidth: 1)
        )
    }
}
