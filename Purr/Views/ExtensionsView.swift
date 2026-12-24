import SwiftUI

struct ExtensionsView: View {
    @ObservedObject var model: ExtensionsModel
    @State private var refreshOnReturn = false
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme

    private var visible: [ExtensionRecord] {
        let query = app.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return model.records }
        return model.records.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.host.localizedCaseInsensitiveContains(query)
                || $0.provider.localizedCaseInsensitiveContains(query)
        }
    }

    private enum ExtensionSection: String, CaseIterable {
        case system, safari, browser

        func matches(_ kind: ExtensionRecord.Kind) -> Bool {
            switch self {
            case .system: return kind == .system
            case .safari: return kind == .safari
            case .browser: return kind == .chromium || kind == .firefox
            }
        }
    }

    private var grouped: [(section: ExtensionSection, records: [ExtensionRecord])] {
        ExtensionSection.allCases.compactMap { section in
            let records = visible.filter { section.matches($0.kind) }
            return records.isEmpty ? nil : (section, records)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeader(
                module: .extensions,
                title: L("Extensions"),
                message: L("Purr uses macOS and browser-provided information. It can only change extensions where macOS or the browser exposes a supported control; otherwise it opens the right settings.")
            ) {
                Button {
                    model.startScan()
                } label: {
                    Label(model.lastScan == nil ? L("Scan") : L("Scan Again"), systemImage: "puzzlepiece.extension")
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.accent)
                .controlSize(.large)
                .disabled(model.isScanning)
                Button {
                    refreshOnReturn = true; model.openLoginItemsSettings()
                } label: {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .help(L("Open Login Items & Extensions"))
            }
            .padding(.horizontal, Layout.horizontalPadding)
            .contentColumn()
            .padding(.top, 20)
            .padding(.bottom, 12)

            if !model.isScanning, let entry = model.firstUnreadable {
                PartialScanBanner(entry: entry) { model.startScan() }
                    .padding(.horizontal, Layout.horizontalPadding)
                    .contentColumn()
                    .padding(.bottom, 10)
            }
            if model.isScanning {
                ScanProgressBar(progress: model.progress, phase: model.phase) { model.cancel() }
                    .padding(.horizontal, Layout.horizontalPadding)
                    .contentColumn()
                    .padding(.bottom, 10)
            }

            if model.lastScan == nil && model.records.isEmpty && !model.isScanning {
                EmptyStateView(icon: "puzzlepiece.extension", title: L("Scan extensions"), message: L("Extension information is limited to what the system exposes."), actionTitle: L("Scan extensions"), action: { model.startScan() })
            } else if model.records.isEmpty && !model.isScanning {
                EmptyStateView(icon: "puzzlepiece.extension", title: L("No extensions were reported."), message: L("Extension information is limited to what the system exposes."), actionTitle: L("Scan Again"), action: { model.startScan() })
            } else if model.records.isEmpty && model.isScanning {
                Spacer(minLength: 0)
            } else {
                let profileCaption: String = {
                    if model.profiles.isEmpty { return L("No supported browser profile was found.") }
                    if model.profiles.count == 1 { return model.profiles[0] }
                    return L("%d browser profiles", model.profiles.count)
                }()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        SummaryCard(
                            label: L("Extensions"),
                            value: "\(model.records.count)",
                            caption: profileCaption,
                            facts: [
                                SummaryFact(icon: "puzzlepiece", label: L("System extensions"), value: "\(model.records.filter { $0.kind == .system }.count)", tint: Palette.violet, help: L("System-managed")),
                                SummaryFact(icon: "safari", label: L("Safari extensions"), value: "\(model.records.filter { $0.kind == .safari }.count)", tint: Palette.blue, help: L("Managed in Safari")),
                                SummaryFact(icon: "globe", label: L("Browser add-ons"), value: "\(model.records.filter { $0.kind == .chromium || $0.kind == .firefox }.count)", tint: Palette.accent, help: L("Chrome, Edge, Opera and Firefox")),
                                SummaryFact(icon: "person.crop.rectangle.stack", label: L("Profiles"), value: "\(model.profiles.count)", tint: Palette.amber)
                            ]
                        )
                        if grouped.isEmpty && !app.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            EmptyStateView(icon: "magnifyingglass", title: L("No results"), message: L("Try a different search."))
                                .frame(height: 220)
                        }
                        ForEach(grouped, id: \.section) { group in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .bottom) {
                                    SectionTitle(title: sectionTitle(group.section), subtitle: sectionSubtitle(group.section))
                                    Spacer()
                                    if group.section == .system, let first = group.records.first {
                                        Button(L("Open Login Items & Extensions")) { refreshOnReturn = true; model.open(first) }
                                            .buttonStyle(.bordered)
                                            .controlSize(.small)
                                    }
                                }
                                VStack(spacing: 8) {
                                    ForEach(group.records) { record in
                                        ExtensionRow(record: record, action: record.kind == .system ? nil : { refreshOnReturn = true; model.open(record) })
                                    }
                                }
                            }
                        }
                        if !model.notes.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(Set(model.notes)).sorted(), id: \.self) { note in
                                    HStack(alignment: .top, spacing: 6) {
                                        Circle().fill(Palette.accent.opacity(0.5)).frame(width: 4, height: 4).padding(.top, 6)
                                        Text(note).font(.system(size: 10.5)).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))
                        }
                    }
                    .padding(.horizontal, Layout.horizontalPadding)
                    .padding(.bottom, 24)
                    .contentColumn()
                }
                .background(Palette.background(scheme))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.background(scheme))
        .overlay(alignment: .bottom) {
            if let toast = model.toast { ToastView(text: toast).padding(.bottom, 24) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard refreshOnReturn else { return }
            refreshOnReturn = false
            if !model.isScanning { model.startScan() }
        }
        .task {
            if model.lastScan == nil && model.records.isEmpty && !model.isScanning { model.startScan() }
        }
    }

    private func sectionTitle(_ section: ExtensionSection) -> String {
        switch section {
        case .system: return L("System extensions")
        case .safari: return L("Safari extensions")
        case .browser: return L("Browser add-ons")
        }
    }

    private func sectionSubtitle(_ section: ExtensionSection) -> String {
        switch section {
        case .system: return L("macOS manages this extension. Purr opens the matching settings pane.")
        case .safari: return L("System-managed")
        case .browser: return L("This browser add-on is managed by its browser. Purr opens the browser's extension page.")
        }
    }
}

struct ExtensionRow: View {
    var record: ExtensionRecord
    var action: (() -> Void)?
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 11) {
            IconTile(symbol: symbol, tint: tint, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(displayName).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    if let enabled = record.enabled {
                        Pill(text: enabled ? L("Enabled") : L("Disabled"), tint: enabled ? Palette.green : .secondary)
                    } else {
                        Pill(text: L("Unknown"), tint: .secondary)
                    }
                }
                Text(detailLine)
                    .font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                if let note = record.note, !note.isEmpty {
                    Text(record.kind == .system ? L(note) : note).font(.system(size: 9.5)).foregroundStyle(.tertiary).lineLimit(1)
                }
            }
            Spacer()
            ActionIconButton(symbol: "sparkles", help: L("Explain with AI"), tint: Palette.violet, size: 11.5) {
                AppModel.current?.explainExtensionWithAI(record)
            }
            .opacity(hovering ? 1 : 0.55)
            if let action {
                Button(record.kind == .safari ? L("Open Safari") : L("Review in Browser"), action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(hovering ? Palette.cardHover(scheme) : Palette.card(scheme))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(hovering ? tint.opacity(0.35) : Palette.stroke(scheme), lineWidth: 1))
        )
        .onHover { hovering = $0 }
        .contextMenu {
            Button(L("Explain with AI")) { AppModel.current?.explainExtensionWithAI(record) }
            if let action {
                Button(record.kind == .safari ? L("Open Safari") : L("Review in Browser"), action: action)
            }
        }
    }

    /// A readable name. System extensions often only report a bundle
    /// identifier, so "com.vendor.DriverKit.SamsungACMControl" becomes
    /// "Samsung ACM Control".
    private var displayName: String {
        guard isIdentifier else { return record.name }
        return Self.splitWords(String(record.name.split(separator: ".").last ?? Substring(record.name)))
    }

    private var isIdentifier: Bool {
        !record.name.contains(" ") && record.name.split(separator: ".").count >= 3
    }

    private var detailLine: String {
        let version = record.version.isEmpty ? "—" : record.version
        if isIdentifier { return "\(record.name) · \(record.provider) · \(version)" }
        return "\(record.host) · \(record.provider) · \(version)"
    }

    static func splitWords(_ text: String) -> String {
        let chars = Array(text)
        var result = ""
        for (index, char) in chars.enumerated() {
            if index > 0, char.isUppercase {
                let previous = chars[index - 1]
                let next = index + 1 < chars.count ? chars[index + 1] : nil
                if previous.isLowercase || previous.isNumber || (previous.isUppercase && (next?.isLowercase ?? false)) {
                    result.append(" ")
                }
            }
            result.append(char)
        }
        return result.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
    }

    private var symbol: String {
        switch record.kind {
        case .system: return "puzzlepiece"
        case .safari: return "safari"
        case .chromium: return "globe"
        case .firefox: return "flame"
        }
    }

    private var tint: Color {
        switch record.kind {
        case .system: return Palette.violet
        case .safari: return Palette.blue
        case .chromium: return Palette.accent
        case .firefox: return Palette.amber
        }
    }
}
