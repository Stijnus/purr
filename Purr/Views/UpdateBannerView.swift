import SwiftUI

/// Persistent, dismissible prompt for a verified Purr update found by the
/// launch-time check. It stays visible across modules until the update is
/// installed or postponed for this launch.
struct UpdateBannerView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme

    private var isFailed: Bool {
        if case .failed = app.updateState { return true }
        return false
    }

    private var bannerTint: Color {
        isFailed ? Palette.coral : Palette.accent
    }

    var body: some View {
        if let feed = app.updateState.feed, app.shouldShowUpdateBanner {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 11) {
                    IconTile(symbol: isFailed ? "exclamationmark.triangle.fill" : "arrow.down.circle.fill", tint: bannerTint, size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 7) {
                            Text(headline(for: feed))
                                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                                .lineLimit(1)
                            Pill(
                                text: isFailed ? L("Update failed") : L("Signed release"),
                                icon: isFailed ? "exclamationmark.circle.fill" : "checkmark.seal.fill",
                                tint: bannerTint
                            )
                        }
                        Text(detail(for: feed))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 10)
                    controls(for: feed)
                }
                if case .downloading(_, let progress, _) = app.updateState {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .tint(Palette.accent)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(background)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(bannerTint.opacity(scheme == .dark ? 0.32 : 0.22), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(scheme == .dark ? 0.16 : 0.045), radius: 10, y: 3)
            .padding(.horizontal, Layout.horizontalPadding)
            .padding(.top, 12)
            .contentColumn()
        }
    }

    @ViewBuilder
    private func controls(for feed: UpdateFeed) -> some View {
        switch app.updateState {
        case .available:
            HStack(spacing: 6) {
                if SelfUpdater.canInstallInPlace().allowed, SelfUpdater.canDownloadInApp(feed) {
                    Button {
                        app.startUpdateDownload(feed, installWhenReady: true)
                    } label: {
                        Label(L("Install Update"), systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accent)
                    .controlSize(.small)
                    .fixedSize()
                } else if let url = URL(string: feed.url) {
                    Button {
                        SystemActions.open(url)
                    } label: {
                        Label(L("Open Download Page"), systemImage: "arrow.up.right.square")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accent)
                    .controlSize(.small)
                    .fixedSize()
                }
                Button(L("Later")) {
                    app.dismissUpdateBanner()
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .fixedSize()
            }
        case .downloading:
            Button(L("Cancel")) {
                app.cancelUpdateDownload()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
        case .readyToInstall(let staged):
            HStack(spacing: 6) {
                Button(L("Later")) {
                    app.dismissUpdateBanner()
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .fixedSize()
                Button {
                    app.installStagedUpdate(staged)
                } label: {
                    Label(L("Install & Relaunch"), systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.accent)
                .controlSize(.small)
                .fixedSize()
            }
        case .installing:
            ProgressView()
                .controlSize(.small)
        case .failed:
            HStack(spacing: 6) {
                if SelfUpdater.canInstallInPlace().allowed, SelfUpdater.canDownloadInApp(feed) {
                    Button {
                        app.startUpdateDownload(feed, installWhenReady: true)
                    } label: {
                        Label(L("Retry"), systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.coral)
                    .controlSize(.small)
                    .fixedSize()
                }
                if let url = URL(string: feed.url) {
                    Button(L("Open Download Page")) {
                        SystemActions.open(url)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                }
                Button(L("Later")) {
                    app.dismissUpdateBanner()
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .fixedSize()
            }
        default:
            EmptyView()
        }
    }

    private func headline(for feed: UpdateFeed) -> String {
        switch app.updateState {
        case .readyToInstall:
            return L("Purr %@ is ready to install", feed.version)
        case .installing:
            return L("Installing Purr %@…", feed.version)
        case .failed:
            return L("Update to Purr %@ failed", feed.version)
        default:
            return L("Purr %@ is available", feed.version)
        }
    }

    private func detail(for feed: UpdateFeed) -> String {
        switch app.updateState {
        case .available:
            let inPlace = SelfUpdater.canInstallInPlace()
            if !inPlace.allowed {
                return inPlace.reason ?? L("Cannot update in place.")
            }
            if !SelfUpdater.canDownloadInApp(feed) {
                return L("In-app install requires an HTTPS ZIP release archive. Use Open Download Page instead.")
            }
            return L("Download, verify and install this update now. Purr will relaunch automatically.")
        case .downloading(_, _, let status):
            return status
        case .readyToInstall:
            return L("Signature and checksum verified. Purr will quit, replace the app and reopen.")
        case .installing:
            return L("Purr will reopen automatically.")
        case .failed(let message, _):
            return message
        default:
            return ""
        }
    }

    private var background: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Palette.cardStrong(scheme))
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [bannerTint.opacity(scheme == .dark ? 0.14 : 0.08), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
        }
    }
}
