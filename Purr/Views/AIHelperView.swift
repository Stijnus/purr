import SwiftUI

struct AIHelperSheet: View {
    @ObservedObject var helper: AIHelperModel
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var showJSONPreview = false
    @State private var payloadTab = 0
    @State private var showRunDetails = false
    @State private var detailsTab = 0
    @State private var copied = false
    @State private var copiedDetails = false

    private var config: AIConfiguration { app.settings.aiEndpointConfiguration }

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

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            Divider().opacity(0.5)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !app.settings.aiOrganizerEnabled {
                        disabledOptInCard
                    } else if let advice = helper.advice {
                        adviceBody(advice)
                    } else {
                        questionSection
                        if let err = helper.errorMessage {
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
                            payloadTransparencyCard(preview)
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            Divider().opacity(0.5)

            footer
        }
        .padding(22)
        .frame(width: 680, height: 610)
        .background(Palette.background(scheme))
        .preferredColorScheme(app.settings.appearance.colorScheme)
        .onChange(of: helper.userQuestion) { _, _ in
            if !helper.isWorking {
                helper.rebuildPreview()
            }
        }
        .onChange(of: payloadTab) { _, _ in
            copied = false
        }
        .onChange(of: detailsTab) { _, _ in
            copiedDetails = false
        }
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
            showJSONPreview = !config.isLocalEndpoint
            showRunDetails = false
            detailsTab = 0
            copied = false
            copiedDetails = false
            helper.rebuildPreview()
        }
    }

    private func refreshForSettingsChange() {
        guard !helper.isWorking else { return }
        helper.rebuildPreview()
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(
                symbol: helper.context?.symbol ?? "sparkles",
                tint: config.isLocalEndpoint ? Palette.green : Palette.violet,
                size: 40
            )
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(L("AI Helper"))
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                    Pill(text: L("Read-only"), icon: "eye", tint: Palette.accent)
                    if app.settings.aiOrganizerEnabled {
                        Pill(
                            text: config.isLocalEndpoint ? L("Local · %@", config.trimmedModel) : L("Cloud · %@", config.endpointHost),
                            icon: config.isLocalEndpoint ? "lock.fill" : "cloud",
                            tint: config.isLocalEndpoint ? Palette.green : Palette.violet
                        )
                    }
                }
                if let ctx = helper.context {
                    Text("\(ctx.title) — \(ctx.subtitle)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer()
            SettingsLink {
                Image(systemName: "gearshape")
            }
            .simultaneousGesture(TapGesture().onEnded {
                app.requestedSettingsTab = .ai
                helper.dismiss()
            })
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(L("AI Settings"))
        }
    }

    // MARK: - Opt-in Card when AI is Off

    private var disabledOptInCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                IconTile(symbol: "sparkles", tint: Palette.violet, size: 38)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("AI Helper is off by default"))
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                    Text(L("Enable AI Assistant in Settings with your own DeepSeek API key or a local Ollama / LM Studio model. Purr stays strictly read-only: AI only explains what items are and why you might remove, move, disable, or keep them — and always shows the exact sanitized JSON before sending anything to the cloud."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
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
        .card(padding: 16, radius: 14)
    }

    // MARK: - Question & Quick Prompts

    private var questionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Ask a question (optional)"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField(L("e.g. Why is it safe to remove this, or what happens if I disable it?"), text: $helper.userQuestion)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
                .disabled(helper.isWorking)

            if let prompts = helper.context?.quickPrompts, !prompts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(prompts, id: \.self) { prompt in
                            let selected = helper.userQuestion == prompt
                            Button {
                                helper.applyQuickPrompt(prompt)
                            } label: {
                                Text(prompt)
                                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(
                                        Capsule().fill(
                                            selected
                                                ? Palette.violet.opacity(scheme == .dark ? 0.24 : 0.14)
                                                : Color.primary.opacity(scheme == .dark ? 0.06 : 0.04)
                                        )
                                    )
                                    .overlay(
                                        Capsule().strokeBorder(
                                            selected ? Palette.violet.opacity(0.45) : Palette.stroke(scheme),
                                            lineWidth: 1
                                        )
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(helper.isWorking)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Payload Transparency & Consent Card

    private func payloadTransparencyCard(_ preview: AIHelperPayloadPreview) -> some View {
        let activeText = payloadTab == 0 ? preview.payloadJSON : preview.fullRequestJSON
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Palette.green)
                Text(config.isLocalEndpoint
                     ? L("Local-only JSON context (%@)", preview.configuration.endpointHost)
                     : L("Review sanitized JSON before sending to %@", preview.configuration.endpointHost))
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                Pill(text: Fmt.bytes(Int64(preview.estimatedBytes)), icon: "arrow.up.circle", tint: Palette.accent)
                Button(showJSONPreview ? L("Hide JSON") : L("Inspect JSON")) {
                    withAnimation(.easeOut(duration: 0.16)) { showJSONPreview.toggle() }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            Text(L("Purr sends only this read-only metadata summary so the AI can explain what these items are and why to remove, move, disable, or keep them. The AI cannot touch any files on your Mac."))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                Text(L("Destination:"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("POST \(preview.endpointURL)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(preview.context.privacyGuarantees, id: \.self) { guarantee in
                        Pill(text: guarantee, icon: "checkmark.shield", tint: Palette.green)
                    }
                    if preview.context.redactedSensitiveCount > 0 {
                        Pill(
                            text: L("%d sensitive filenames masked", preview.context.redactedSensitiveCount),
                            icon: "eye.slash",
                            tint: Palette.amber
                        )
                    }
                }
            }

            if showJSONPreview {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Picker("", selection: $payloadTab) {
                            Text(L("Context JSON")).tag(0)
                            Text(L("Full HTTP Request Body")).tag(1)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 300)
                        Spacer()
                        Button(copied ? L("Copied") : L("Copy JSON")) {
                            FileSafety.copyPath(activeText)
                            copied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                                copied = false
                            }
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.mini)
                    }
                    ScrollView {
                        Text(activeText)
                            .font(.system(size: 10, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(9)
                    }
                    .frame(minHeight: 150, maxHeight: 220)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(scheme == .dark ? 0.06 : 0.04))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Palette.stroke(scheme), lineWidth: 1)
                            )
                    )
                }
            }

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
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Palette.accent.opacity(scheme == .dark ? 0.07 : 0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Palette.accent.opacity(0.20), lineWidth: 1)
                )
        )
    }

    // MARK: - Live Streaming Progress Card

    private func liveProgressCard(_ trace: AIHelperRunTrace) -> some View {
        TimelineView(.periodic(from: .now, by: trace.isActive ? 0.5 : 3600)) { context in
            let elapsed = trace.elapsed(at: context.date)
            VStack(alignment: .leading, spacing: 10) {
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
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                    if let status = trace.httpStatus {
                        Pill(
                            text: trace.isStreaming ? L("HTTP %d · Live", status) : "HTTP \(status)",
                            tint: (200..<300).contains(status) ? Palette.green : Palette.coral
                        )
                    }
                    Text(Fmt.duration(elapsed))
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                HStack(spacing: 6) {
                    ForEach([OrganizerAIStage.preparing, .connecting, .streaming, .validating], id: \.rawValue) { stage in
                        let done = trace.stage.rawValue > stage.rawValue || trace.stage == .finished
                        let current = trace.isActive && trace.stage == stage
                        HStack(spacing: 4) {
                            Image(systemName: done ? "checkmark.circle.fill" : (current ? "circle.dotted.circle" : "circle"))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(done ? Palette.green : (current ? Palette.violet : Color.secondary.opacity(0.45)))
                            Text(stageTitle(stage))
                                .font(.system(size: 10.5, weight: current ? .semibold : .medium))
                                .foregroundStyle(done || current ? Color.primary : Color.secondary)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(current ? Palette.violet.opacity(0.14) : Color.primary.opacity(0.04)))
                        if stage != .validating {
                            Image(systemName: "chevron.right").font(.system(size: 8)).foregroundStyle(.tertiary)
                        }
                    }
                    Spacer()
                }

                if trace.isActive && (trace.receivedCharacters > 0 || trace.reasoningCharacters > 0) {
                    HStack(spacing: 8) {
                        if trace.receivedCharacters > 0 {
                            Pill(
                                text: L("%@ received", Fmt.bytes(Int64(trace.receivedCharacters))),
                                icon: "arrow.down.circle",
                                tint: Palette.blue
                            )
                        }
                        if trace.reasoningCharacters > 0 {
                            Pill(
                                text: L("Reasoning: %d chars", trace.reasoningCharacters),
                                icon: "brain",
                                tint: Palette.cyan
                            )
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    ForEach(trace.log) { entry in
                        HStack(alignment: .top, spacing: 8) {
                            Text(String(format: "%4.1fs", entry.offsetSeconds))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .frame(width: 38, alignment: .trailing)
                            Text(entry.message)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(entry.isWarning ? Palette.amberText(scheme) : .secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(scheme == .dark ? 0.05 : 0.035)))
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Palette.card(scheme))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.violet.opacity(0.32), lineWidth: 1))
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
        let vTint = verdictTint(advice.verdict)
        return VStack(alignment: .leading, spacing: 14) {
            // Verdict + Summary Card
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Pill(text: advice.verdict.title, icon: advice.verdict.symbol, tint: vTint)
                    Spacer(minLength: 8)
                    Pill(text: Fmt.duration(advice.elapsedSeconds), icon: "clock", tint: Palette.blue)
                    if let p = advice.promptTokens, let c = advice.completionTokens {
                        Pill(text: "\(p + c) tok", icon: "cpu", tint: Palette.cyan)
                    }
                }
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Palette.violet)
                    Text(advice.modelUsed)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("·")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                    Text(advice.wasStreaming ? L("HTTP %d · Live", advice.httpStatus) : "HTTP \(advice.httpStatus)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
                Text(advice.headline)
                    .font(.system(size: 15.5, weight: .bold, design: .rounded))
                    .fixedSize(horizontal: false, vertical: true)
                Text(advice.summary)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !advice.whyItMatters.isEmpty {
                    Divider().opacity(0.45)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("Why it matters & what happens"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                        Text(advice.whyItMatters)
                            .font(.system(size: 11.5))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(vTint.opacity(scheme == .dark ? 0.11 : 0.06))
                    .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(vTint.opacity(0.28), lineWidth: 1))
            )

            // Recommendations
            if !advice.recommendations.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Recommendations"))
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    ForEach(advice.recommendations) { rec in
                        recommendationCard(rec)
                    }
                }
            }

            // Cautions
            if !advice.cautions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Palette.amberText(scheme))
                        Text(L("Things to keep in mind"))
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    ForEach(advice.cautions, id: \.self) { caution in
                        HStack(alignment: .top, spacing: 6) {
                            Circle().fill(Palette.amber).frame(width: 4, height: 4).padding(.top, 6)
                            Text(caution)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 11).fill(Palette.amber.opacity(scheme == .dark ? 0.10 : 0.07)))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Palette.amber.opacity(0.25), lineWidth: 1))
            }

            // Expandable Activity Log & JSON Inspector
            if let trace = helper.runTrace {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Button(showRunDetails ? L("Hide Activity & JSON") : L("Show Activity & JSON")) {
                            withAnimation(.easeOut(duration: 0.16)) { showRunDetails.toggle() }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Spacer()
                        Text(L("Read-only advice — Purr never changes files automatically."))
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                    if showRunDetails {
                        Picker("", selection: $detailsTab) {
                            Text(L("Activity Log")).tag(0)
                            Text(L("Sent JSON")).tag(1)
                            if trace.rawResponseText != nil { Text(L("AI Reply JSON")).tag(2) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 340)

                        if detailsTab == 0 {
                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(trace.log) { entry in
                                    HStack(alignment: .top, spacing: 8) {
                                        Text(String(format: "%4.1fs", entry.offsetSeconds))
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(.tertiary)
                                            .frame(width: 38, alignment: .trailing)
                                        Text(entry.message)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .textSelection(.enabled)
                                    }
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                        } else {
                            let code = detailsTab == 1 ? trace.sentPayloadJSON : (trace.rawResponseText ?? "")
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Spacer()
                                    Button(copiedDetails ? L("Copied") : L("Copy JSON")) {
                                        FileSafety.copyPath(code)
                                        copiedDetails = true
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                                            copiedDetails = false
                                        }
                                    }
                                    .buttonStyle(.borderless)
                                    .controlSize(.mini)
                                }
                                ScrollView {
                                    Text(code)
                                        .font(.system(size: 10, design: .monospaced))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .textSelection(.enabled)
                                        .padding(8)
                                }
                                .frame(maxHeight: 160)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                            }
                        }
                    }
                }
            }
        }
    }

    private func recommendationCard(_ rec: AIHelperRecommendation) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top, spacing: 6) {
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
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 0, radius: 11)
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
                        config.isLocalEndpoint ? L("Run Local Explanation") : L("Send Metadata & Explain"),
                        systemImage: "sparkles"
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(config.isLocalEndpoint ? Palette.accent : Palette.violet)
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
