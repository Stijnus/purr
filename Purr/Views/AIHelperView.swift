import SwiftUI
import AppKit

// MARK: - Shared Calm AI UI Components (used by AIHelperSheet & OrganizerView)

struct AIEndpointChip: View {
    var text: String
    var icon: String
    var isLocal: Bool = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(isLocal ? Palette.green : Color.secondary)
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(isLocal ? Palette.green : Color.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            Capsule().fill(
                isLocal
                    ? Palette.green.opacity(scheme == .dark ? 0.14 : 0.10)
                    : Color.primary.opacity(scheme == .dark ? 0.065 : 0.05)
            )
        )
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct AIJSONSegmentedTabs: View {
    var options: [String]
    @Binding var selection: Int
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { index, title in
                let active = selection == index
                Button {
                    selection = index
                } label: {
                    Text(title)
                        .font(.system(size: 11, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? Color.primary : Color.secondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4.5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(active ? Color.primary.opacity(scheme == .dark ? 0.12 : 0.09) : Color.clear)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .fill(Color.primary.opacity(scheme == .dark ? 0.045 : 0.035))
        )
    }
}

struct AIJSONCodeBox: View {
    var text: String
    var minHeight: CGFloat = 140
    var maxHeight: CGFloat = 230
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollView {
            Text(aiSyntaxColoredJSON(text, scheme: scheme))
                .font(.system(size: 10.5, design: .monospaced))
                .lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(11)
        }
        .frame(minHeight: minHeight, maxHeight: maxHeight)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(scheme == .dark ? Color(red: 0.036, green: 0.050, blue: 0.058) : Color.black.opacity(0.035))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Palette.stroke(scheme), lineWidth: 1)
                )
        )
    }
}

struct AIStageProgressStrip: View {
    var currentStage: OrganizerAIStage
    var isActive: Bool
    var stageLabel: (OrganizerAIStage) -> String
    var accentTint: Color = Palette.violet

    var body: some View {
        HStack(spacing: 6) {
            ForEach([OrganizerAIStage.preparing, .connecting, .streaming, .validating], id: \.rawValue) { stage in
                let done = currentStage.rawValue > stage.rawValue || currentStage == .finished
                let current = isActive && currentStage == stage
                HStack(spacing: 4) {
                    Image(systemName: done ? "checkmark.circle.fill" : (current ? "circle.dotted.circle" : "circle"))
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(done ? Palette.green : (current ? accentTint : Color.secondary.opacity(0.42)))
                    Text(stageLabel(stage))
                        .font(.system(size: 10.5, weight: current ? .semibold : .medium))
                        .foregroundStyle(done || current ? Color.primary : Color.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    Capsule().fill(current ? accentTint.opacity(0.12) : Color.clear)
                )
                if stage != .validating {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 7.5, weight: .semibold))
                        .foregroundStyle(.quaternary)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct AIActivityLogBox: View {
    var entries: [OrganizerAILogEntry]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(entries) { entry in
                HStack(alignment: .top, spacing: 8) {
                    Text(String(format: "%4.1fs", entry.offsetSeconds))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .frame(width: 38, alignment: .trailing)
                    Text(entry.message)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(entry.isWarning ? Palette.amberText(scheme) : .secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(scheme == .dark ? Color(red: 0.036, green: 0.050, blue: 0.058) : Color.black.opacity(0.03))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Palette.stroke(scheme), lineWidth: 1)
                )
        )
    }
}

private func aiSyntaxColoredJSON(_ raw: String, scheme: ColorScheme) -> AttributedString {
    var result = AttributedString()
    let keyColor: Color = scheme == .dark
        ? Color(red: 0.44, green: 0.80, blue: 0.78)
        : Color(red: 0.05, green: 0.45, blue: 0.44)
    let stringColor: Color = scheme == .dark
        ? Color(white: 0.88).opacity(0.94)
        : Color(white: 0.16)
    let numColor: Color = scheme == .dark
        ? Color(red: 0.76, green: 0.71, blue: 0.96)
        : Color(red: 0.36, green: 0.28, blue: 0.72)
    let punctColor: Color = .secondary.opacity(scheme == .dark ? 0.65 : 0.75)

    let lines = raw.split(separator: "\n", omittingEmptySubsequences: false)
    for (idx, lineSub) in lines.enumerated() {
        let line = String(lineSub)
        if let colonRange = line.range(of: " : ") {
            let lhs = String(line[..<colonRange.lowerBound])
            let rhs = String(line[colonRange.upperBound...])
            var aLhs = AttributedString(lhs)
            aLhs.foregroundColor = keyColor
            var aColon = AttributedString(" : ")
            aColon.foregroundColor = punctColor
            var aRhs = AttributedString(rhs)
            let trimmed = rhs.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
            if trimmed.first == "\"" {
                aRhs.foregroundColor = stringColor
            } else if Double(trimmed) != nil || trimmed == "true" || trimmed == "false" || trimmed == "null" {
                aRhs.foregroundColor = numColor
            } else {
                aRhs.foregroundColor = punctColor
            }
            result += aLhs + aColon + aRhs
        } else {
            var aLine = AttributedString(line)
            aLine.foregroundColor = punctColor
            result += aLine
        }
        if idx < lines.count - 1 {
            result += AttributedString("\n")
        }
    }
    return result
}

// MARK: - AI Helper Sheet (Prompt-First Calm Dialog)

struct AIHelperSheet: View {
    @ObservedObject var helper: AIHelperModel
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme
    @FocusState private var questionFocused: Bool
    @State private var showJSONPreview = false
    @State private var payloadTab = 0
    @State private var showRunDetails = false
    @State private var detailsTab = 0
    @State private var copied = false
    @State private var copiedDetails = false
    @State private var hoveredPrompt: String?

    private var config: AIConfiguration { app.settings.aiEndpointConfiguration }
    private var isLocal: Bool { config.isLocalEndpoint }
    private var accentTint: Color { isLocal ? Palette.green : Palette.violet }

    private var validationError: String? {
        let _ = app.settings.aiKeychainRevision
        guard app.settings.aiOrganizerEnabled else { return AIClientError.disabled.localizedDescription }
        do {
            try AIClient.validateEndpoint(config, hasStoredKey: app.settings.aiHasStoredKey)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private var usesScrollableBody: Bool {
        helper.advice != nil || showJSONPreview || helper.isWorking
    }

    private var sheetWidth: CGFloat {
        (helper.advice != nil || showJSONPreview || helper.isWorking) ? 780 : 680
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header

            if usesScrollableBody {
                ScrollView {
                    mainContent
                        .padding(.vertical, 1)
                }
                .frame(maxHeight: 680)
            } else {
                mainContent
            }

            footer
        }
        .padding(24)
        .frame(width: sheetWidth)
        .background(Palette.background(scheme))
        .preferredColorScheme(app.settings.appearance.colorScheme)
        .animation(.easeOut(duration: 0.18), value: showJSONPreview)
        .animation(.easeOut(duration: 0.18), value: showRunDetails)
        .animation(.easeOut(duration: 0.2), value: helper.advice != nil)
        .onChange(of: helper.userQuestion) { _, _ in
            if !helper.isWorking {
                helper.rebuildPreview()
            }
        }
        .onChange(of: payloadTab) { _, _ in copied = false }
        .onChange(of: detailsTab) { _, _ in copiedDetails = false }
        .onChange(of: app.settings.aiProviderPreset) { _, _ in refreshForSettingsChange() }
        .onChange(of: app.settings.aiBaseURL) { _, _ in refreshForSettingsChange() }
        .onChange(of: app.settings.aiModel) { _, _ in refreshForSettingsChange() }
        .onChange(of: app.settings.aiOrganizerEnabled) { _, _ in refreshForSettingsChange() }
        .onChange(of: app.settings.language) { _, _ in refreshForSettingsChange() }
        .onChange(of: app.settings.aiKeychainRevision) { _, _ in refreshForSettingsChange() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshForSettingsChange()
        }
        .onAppear {
            showJSONPreview = false
            showRunDetails = false
            detailsTab = 0
            copied = false
            copiedDetails = false
            helper.rebuildPreview()
        }
    }

    @ViewBuilder
    private var mainContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !app.settings.aiOrganizerEnabled {
                disabledOptInCard
            } else if let advice = helper.advice {
                adviceBody(advice)
            } else {
                questionComposer
                quickPromptsSection
                if let err = helper.errorMessage, helper.runTrace?.errorMessage == nil {
                    BannerView(
                        icon: "exclamationmark.triangle.fill",
                        title: L("AI explanation unavailable"),
                        message: err,
                        tint: Palette.amber
                    )
                }
                if let trace = helper.runTrace, helper.isWorking || trace.errorMessage != nil || trace.cancelled {
                    liveProgressCard(trace)
                }
                if let preview = helper.preview, !helper.isWorking {
                    privacyDisclosureSection(preview)
                }
            }
        }
    }

    private func refreshForSettingsChange() {
        guard !helper.isWorking else { return }
        helper.rebuildPreview()
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            IconTile(
                symbol: helper.context?.symbol ?? "sparkles",
                tint: accentTint,
                size: 38
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(L("AI Helper"))
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                if let ctx = helper.context {
                    Text("\(ctx.title) · \(ctx.subtitle)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: 8)
            if app.settings.aiOrganizerEnabled {
                AIEndpointChip(
                    text: isLocal ? config.trimmedModel : config.endpointHost,
                    icon: isLocal ? "lock.fill" : "cloud",
                    isLocal: isLocal
                )
            }
            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(scheme == .dark ? 0.045 : 0.04))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .simultaneousGesture(TapGesture().onEnded {
                app.requestedSettingsTab = .ai
                helper.dismiss()
            })
            .buttonStyle(.plain)
            .help(L("AI Settings"))
        }
    }

    // MARK: - Opt-in Card when AI is Off

    private var disabledOptInCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(L("AI Helper is off by default"))
                    .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                Text(L("Enable AI Assistant in Settings with your own DeepSeek API key or a local Ollama / LM Studio model. Purr stays strictly read-only: AI only explains what items are and why you might remove, move, disable, or keep them — and always shows the exact sanitized JSON before sending anything to the cloud."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                SettingsLink {
                    Label(L("Configure AI Settings…"), systemImage: "gearshape")
                }
                .simultaneousGesture(TapGesture().onEnded {
                    app.requestedSettingsTab = .ai
                    helper.dismiss()
                })
                .buttonStyle(.borderedProminent)
                .tint(Palette.violet)
                .controlSize(.regular)
            }
        }
        .card(padding: 18, radius: 13)
    }

    // MARK: - Hero Question Composer

    private var questionComposer: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accentTint)
                .padding(.top, 2)
            TextField(
                L("Ask a question about this screen (optional)…"),
                text: $helper.userQuestion,
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .lineLimit(2...5)
            .focused($questionFocused)
            .disabled(helper.isWorking)
            .onSubmit {
                if validationError == nil && !helper.isWorking {
                    helper.sendApprovedRequest()
                }
            }
            if !helper.userQuestion.isEmpty && !helper.isWorking {
                Button {
                    helper.userQuestion = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help(L("Clear"))
            }
        }
        .padding(14)
        .frame(minHeight: 68, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Palette.cardStrong(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    questionFocused ? accentTint.opacity(0.62) : accentTint.opacity(0.32),
                    lineWidth: questionFocused ? 1.4 : 1.1
                )
        )
    }

    // MARK: - Quick Prompts (Full text, stacked, zero clipping)

    @ViewBuilder
    private var quickPromptsSection: some View {
        if let prompts = helper.context?.quickPrompts, !prompts.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text(L("Quick questions"))
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .textCase(.uppercase)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 2)

                VStack(spacing: 0) {
                    ForEach(Array(prompts.enumerated()), id: \.offset) { idx, prompt in
                        let selected = helper.userQuestion == prompt
                        let hovered = hoveredPrompt == prompt
                        Button {
                            helper.applyQuickPrompt(prompt)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: selected ? "checkmark.circle.fill" : "arrow.turn.down.right")
                                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? accentTint : Color.secondary.opacity(0.6))
                                    .frame(width: 14)
                                Text(prompt)
                                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.88))
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(hovered || selected ? Color.secondary : Color.secondary.opacity(0.32))
                            }
                            .padding(.horizontal, 13)
                            .padding(.vertical, 10.5)
                            .background(
                                selected
                                    ? accentTint.opacity(scheme == .dark ? 0.14 : 0.08)
                                    : (hovered ? Color.primary.opacity(scheme == .dark ? 0.045 : 0.03) : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(helper.isWorking)
                        .onHover { hovering in
                            hoveredPrompt = hovering ? prompt : (hoveredPrompt == prompt ? nil : hoveredPrompt)
                        }
                        if idx < prompts.count - 1 {
                            Divider().opacity(0.35).padding(.leading, 37)
                        }
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Palette.card(scheme))
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Palette.stroke(scheme), lineWidth: 1)
                )
            }
        }
    }

    // MARK: - Calm Privacy & JSON Disclosure Bar

    private func privacyDisclosureSection(_ preview: AIHelperPayloadPreview) -> some View {
        let activeText = payloadTab == 0 ? preview.payloadJSON : preview.fullRequestJSON
        let bytesStr = Fmt.bytes(Int64(preview.estimatedBytes))
        let summaryText = isLocal
            ? L("Local · %@ metadata · 0 bytes content · ~ anonymized", bytesStr)
            : L("Read-only · %@ metadata · 0 bytes content · ~ anonymized", bytesStr)

        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { showJSONPreview.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.green)
                        Text(summaryText)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 8)
                        HStack(spacing: 4) {
                            Text(showJSONPreview ? L("Hide JSON") : L("Inspect JSON"))
                                .font(.system(size: 11, weight: .medium))
                            Image(systemName: showJSONPreview ? "chevron.up" : "chevron.down")
                                .font(.system(size: 8.5, weight: .bold))
                        }
                        .foregroundStyle(Palette.link(scheme))
                        .fixedSize()
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showJSONPreview {
                    Divider().opacity(0.35)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Text(L("Destination:"))
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text("POST \(preview.endpointURL)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        }

                        if preview.context.redactedSensitiveCount > 0 {
                            InfoNote(
                                icon: "eye.slash",
                                title: "",
                                message: L("%d sensitive filenames masked", preview.context.redactedSensitiveCount),
                                tint: Palette.amberText(scheme)
                            )
                        }

                        HStack(spacing: 8) {
                            AIJSONSegmentedTabs(
                                options: [L("Context JSON"), L("Full HTTP Request Body")],
                                selection: $payloadTab
                            )
                            Spacer()
                            Button {
                                FileSafety.copyPath(activeText)
                                copied = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                                    copied = false
                                }
                            } label: {
                                Label(copied ? L("Copied") : L("Copy JSON"), systemImage: copied ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(copied ? Palette.green : Color.secondary)
                            }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                        }

                        AIJSONCodeBox(text: activeText, minHeight: 145, maxHeight: 225)
                    }
                    .padding(13)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(scheme == .dark ? 0.035 : 0.025))
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Palette.stroke(scheme), lineWidth: 1)
            )

            if let err = validationError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.amberText(scheme))
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.amberText(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 2)
            }
        }
    }

    // MARK: - Live Streaming Progress Card

    private func liveProgressCard(_ trace: AIHelperRunTrace) -> some View {
        TimelineView(.periodic(from: .now, by: trace.isActive ? 0.5 : 3600)) { context in
            let elapsed = trace.elapsed(at: context.date)
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    if trace.isActive {
                        ProgressView().controlSize(.small)
                    } else if trace.errorMessage != nil {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.amberText(scheme))
                    } else if trace.cancelled {
                        Image(systemName: "stop.circle.fill").foregroundStyle(.secondary)
                    } else {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.green)
                    }
                    Text(traceHeadline(trace))
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                    if let status = trace.httpStatus {
                        Text(trace.isStreaming ? L("HTTP %d · Live", status) : "HTTP \(status)")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle((200..<300).contains(status) ? Palette.green : Palette.coral)
                    }
                    Text(Fmt.duration(elapsed))
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                AIStageProgressStrip(
                    currentStage: trace.stage,
                    isActive: trace.isActive,
                    stageLabel: stageTitle,
                    accentTint: accentTint
                )

                if trace.isActive && (trace.receivedCharacters > 0 || trace.reasoningCharacters > 0) {
                    HStack(spacing: 12) {
                        if trace.receivedCharacters > 0 {
                            Text(L("%@ received", Fmt.bytes(Int64(trace.receivedCharacters))))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        if trace.reasoningCharacters > 0 {
                            Text(L("Reasoning: %d chars", trace.reasoningCharacters))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                AIActivityLogBox(entries: trace.log)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Palette.card(scheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(trace.isActive ? accentTint.opacity(0.35) : Palette.stroke(scheme), lineWidth: 1)
                    )
            )
        }
    }

    private func traceHeadline(_ trace: AIHelperRunTrace) -> String {
        if trace.isActive {
            return helper.phase.isEmpty ? L("Generating explanation…") : helper.phase
        }
        if trace.errorMessage != nil {
            return L("AI explanation failed")
        }
        if trace.cancelled {
            return L("AI request cancelled.")
        }
        return L("Explanation ready")
    }

    private func stageTitle(_ stage: OrganizerAIStage) -> String {
        if stage == .streaming {
            return L("Receiving explanation")
        }
        return stage.title
    }

    // MARK: - Structured Advisory Result

    private func adviceBody(_ advice: AIHelperAdvice) -> some View {
        let _ = helper.actionRevision
        let vTint = verdictTint(advice.verdict)
        let actionBundle = AIHelperActionResolver.resolve(advice: advice, context: helper.context, app: app)
        return VStack(alignment: .leading, spacing: 14) {
            // Verdict + Summary Card
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Pill(text: advice.verdict.title, icon: advice.verdict.symbol, tint: vTint)
                    Spacer(minLength: 8)
                    HStack(spacing: 6) {
                        Text(Fmt.duration(advice.elapsedSeconds))
                        if let p = advice.promptTokens, let c = advice.completionTokens {
                            Text("·")
                            Text("\(p + c) tok")
                        }
                    }
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                }

                Text(advice.headline)
                    .font(.system(size: 15.5, weight: .bold, design: .rounded))
                    .fixedSize(horizontal: false, vertical: true)
                Text(advice.summary)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !advice.whyItMatters.isEmpty {
                    Divider().opacity(0.35)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("Why it matters & what happens"))
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(.tertiary)
                            .textCase(.uppercase)
                        Text(advice.whyItMatters)
                            .font(.system(size: 11.5))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(accentTint)
                    Text(advice.modelUsed)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("·")
                    Text(advice.wasStreaming ? L("HTTP %d · Live", advice.httpStatus) : "HTTP \(advice.httpStatus)")
                        .font(.system(size: 10))
                }
                .foregroundStyle(.tertiary)
            }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(vTint.opacity(scheme == .dark ? 0.08 : 0.045))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(vTint.opacity(0.24), lineWidth: 1)
                    )
            )

            // Next Steps / Follow-up Actions Card ("What would you like to do?")
            if !actionBundle.followUpActions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("What would you like to do?"))
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.8)
                        .textCase(.uppercase)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 2)

                    HStack(spacing: 8) {
                        ForEach(actionBundle.followUpActions) { action in
                            actionChipButton(action)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Palette.card(scheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Palette.stroke(scheme), lineWidth: 1)
                    )
                }
            }

            // Grouped Recommendations Card
            if !advice.recommendations.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Text(L("Recommendations"))
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.8)
                        .textCase(.uppercase)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 2)

                    VStack(spacing: 0) {
                        ForEach(Array(advice.recommendations.enumerated()), id: \.element.id) { idx, rec in
                            recommendationRow(rec, actions: actionBundle.perRecommendation[rec.id] ?? [])
                            if idx < advice.recommendations.count - 1 {
                                Divider().opacity(0.35).padding(.horizontal, 14)
                            }
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Palette.card(scheme))
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Palette.stroke(scheme), lineWidth: 1)
                    )
                }
            }

            // Cautions
            if !advice.cautions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.amberText(scheme))
                        Text(L("Things to keep in mind"))
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    ForEach(advice.cautions, id: \.self) { caution in
                        HStack(alignment: .top, spacing: 7) {
                            Circle().fill(Palette.amber).frame(width: 4, height: 4).padding(.top, 5.5)
                            Text(caution)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Palette.amber.opacity(scheme == .dark ? 0.08 : 0.055)))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Palette.amber.opacity(0.22), lineWidth: 1))
            }

            // Collapsed Activity Log & JSON Inspector Bar
            if let trace = helper.runTrace {
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { showRunDetails.toggle() }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "lock.shield.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Palette.green)
                            Text(L("Actions require your click — Trash & changes confirm first."))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 8)
                            HStack(spacing: 4) {
                                Text(showRunDetails ? L("Hide Activity & JSON") : L("Show Activity & JSON"))
                                    .font(.system(size: 11, weight: .medium))
                                Image(systemName: showRunDetails ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 8.5, weight: .bold))
                            }
                            .foregroundStyle(Palette.link(scheme))
                            .fixedSize()
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if showRunDetails {
                        Divider().opacity(0.35)
                        VStack(alignment: .leading, spacing: 10) {
                            let tabs: [String] = trace.rawResponseText != nil
                                ? [L("Activity Log"), L("Sent JSON"), L("AI Reply JSON")]
                                : [L("Activity Log"), L("Sent JSON")]

                            HStack {
                                AIJSONSegmentedTabs(options: tabs, selection: $detailsTab)
                                Spacer()
                                if detailsTab != 0 {
                                    let code = detailsTab == 1 ? trace.sentPayloadJSON : (trace.rawResponseText ?? "")
                                    Button {
                                        FileSafety.copyPath(code)
                                        copiedDetails = true
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                                            copiedDetails = false
                                        }
                                    } label: {
                                        Label(copiedDetails ? L("Copied") : L("Copy JSON"), systemImage: copiedDetails ? "checkmark" : "doc.on.doc")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(copiedDetails ? Palette.green : Color.secondary)
                                    }
                                    .buttonStyle(.borderless)
                                    .controlSize(.small)
                                }
                            }

                            if detailsTab == 0 {
                                AIActivityLogBox(entries: trace.log)
                            } else {
                                let code = detailsTab == 1 ? trace.sentPayloadJSON : (trace.rawResponseText ?? "")
                                AIJSONCodeBox(text: code, minHeight: 120, maxHeight: 180)
                            }
                        }
                        .padding(13)
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(scheme == .dark ? 0.035 : 0.025))
                )
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Palette.stroke(scheme), lineWidth: 1)
                )
            }
        }
    }

    private func recommendationRow(_ rec: AIHelperRecommendation, actions: [AIHelperResolvedAction]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Text(rec.subject)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                HStack(spacing: 5) {
                    Pill(text: rec.action.title, tint: actionTint(rec.action))
                    Pill(text: rec.risk.title, tint: riskTint(rec.risk))
                }
            }
            Text(rec.why)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !rec.impact.isEmpty {
                HStack(alignment: .top, spacing: 5) {
                    Text(L("Impact:"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    Text(rec.impact)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !actions.isEmpty {
                HStack(spacing: 8) {
                    ForEach(actions) { action in
                        actionChipButton(action)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 2)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func actionChipButton(_ action: AIHelperResolvedAction) -> some View {
        let completed = action.isAlreadyActive || helper.completedActionIDs.contains(action.id)
        let effectiveTint: Color = completed ? Palette.green : action.tint
        let labelText = completed ? (action.completedTitle ?? action.title) : action.title
        let iconName = completed ? "checkmark" : action.symbol
        return Button {
            action.execute(app, helper)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: iconName)
                    .font(.system(size: 10, weight: .semibold))
                Text(labelText)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(
                completed
                    ? Palette.green
                    : (action.isPrimary ? effectiveTint : Color.secondary)
            )
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        completed
                            ? Palette.green.opacity(scheme == .dark ? 0.14 : 0.09)
                            : (action.isPrimary
                                ? effectiveTint.opacity(scheme == .dark ? 0.13 : 0.085)
                                : Color.primary.opacity(scheme == .dark ? 0.05 : 0.04))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        completed
                            ? Palette.green.opacity(0.30)
                            : (action.isPrimary ? effectiveTint.opacity(0.28) : Palette.stroke(scheme)),
                        lineWidth: 0.75
                    )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Footer

    private var footer: some View {
        HStack {
            if helper.isWorking {
                Button {
                    helper.cancel()
                } label: {
                    Label(L("Cancel"), systemImage: "stop.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.coral)
            } else {
                Button(L("Close")) { helper.dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            Spacer()
            if helper.advice != nil {
                Button {
                    helper.resetForFollowUp()
                } label: {
                    Label(L("Ask Follow-up"), systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.bordered)
                Button(L("Done")) { helper.dismiss() }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accent)
                    .keyboardShortcut(.defaultAction)
            } else if app.settings.aiOrganizerEnabled && !helper.isWorking {
                Button {
                    helper.sendApprovedRequest()
                } label: {
                    Label(
                        isLocal ? L("Run locally") : L("Send & explain"),
                        systemImage: "sparkles"
                    )
                    .font(.system(size: 12.5, weight: .semibold))
                    .padding(.horizontal, 4)
                }
                .buttonStyle(.borderedProminent)
                .tint(accentTint)
                .keyboardShortcut(.defaultAction)
                .disabled(validationError != nil)
            }
        }
    }

    // MARK: - Tints

    private func verdictTint(_ v: AIHelperVerdict) -> Color {
        switch v {
        case .safeToRemove: return Palette.green
        case .reviewCarefully: return Palette.amber
        case .keep: return Palette.blue
        case .recommendedAction: return Palette.violet
        case .informational: return Palette.cyan
        }
    }

    private func actionTint(_ a: AIHelperActionKind) -> Color {
        switch a {
        case .remove: return Palette.accent
        case .move: return Palette.violet
        case .disable: return Palette.amber
        case .enable: return Palette.green
        case .update: return Palette.blue
        case .keep: return Palette.blue
        case .inspect: return .secondary
        }
    }

    private func riskTint(_ r: AIHelperRisk) -> Color {
        switch r {
        case .low: return Palette.green
        case .medium: return Palette.amber
        case .high: return Palette.coral
        }
    }
}
