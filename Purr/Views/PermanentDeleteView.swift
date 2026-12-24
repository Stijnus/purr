import SwiftUI
import UniformTypeIdentifiers
import AppKit

struct PermanentDeleteView: View {
    @ObservedObject var model: PermanentDeleteModel
    @Environment(\.colorScheme) private var scheme
    @State private var isTargeted = false
    @State private var isHoveringDropZone = false
    @State private var detailItem: ScanItem?

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeader(
                module: .permanentDelete,
                title: L("Permanent Delete"),
                message: L("Drop files or folders here to review their exact paths and sizes. This action bypasses the Trash and cannot be undone.")
            ) {
                Button {
                    chooseFiles()
                } label: {
                    Label(L("Choose Files or Folders…"), systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.coral)
                .controlSize(.large)
            }
            .padding(.horizontal, Layout.horizontalPadding)
            .contentColumn()
            .padding(.top, 22)
            .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    BannerView(
                        icon: "exclamationmark.octagon.fill",
                        title: L("Permanent deletion is not secure erasure"),
                        message: L("On SSDs, APFS snapshots, Time Machine backups and cloud copies can retain data even after a file is removed. Purr cannot guarantee physical erasure."),
                        tint: Palette.coral
                    )
                    dropZone
                    if !model.items.isEmpty {
                        itemsList
                    }
                    if !model.refusals.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(L("This location is protected")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Palette.coral)
                                Spacer()
                                Button(L("Clear")) { model.refusals.removeAll() }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                            ForEach(Array(model.refusals.enumerated()), id: \.offset) { _, line in
                                Text(line).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.coral.opacity(scheme == .dark ? 0.11 : 0.06)))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.coral.opacity(0.22), lineWidth: 1))
                    }
                    HStack(spacing: 16) {
                        Label(L("This is separate from Disk Cleanup and the Uninstaller."), systemImage: "arrow.triangle.branch")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer()
                        Label(L("Symlinks are removed as links. Their targets are never followed."), systemImage: "link")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 2)
                }
                .padding(.horizontal, Layout.horizontalPadding)
                .padding(.bottom, 24)
                .contentColumn()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.background(scheme))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 12) {
                HStack(spacing: 7) {
                    Image(systemName: "xmark.bin.fill").foregroundStyle(model.items.isEmpty ? Color.secondary : Palette.coral)
                    Text(model.items.isEmpty
                         ? L("No files were chosen.")
                         : (model.items.count == 1
                            ? L("1 item selected · %@", Fmt.bytes(model.totalBytes))
                            : L("%d items selected · %@", model.items.count, Fmt.bytes(model.totalBytes))))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(model.items.isEmpty ? .secondary : .primary)
                        .monospacedDigit()
                }
                Spacer()
                if model.isCalculating {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(L("Calculating…")).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                if !model.items.isEmpty || !model.refusals.isEmpty {
                    Button(L("Clear List")) { model.clear() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(model.isWorking)
                }
                Button {
                    model.requestDelete()
                } label: {
                    Label(L("Delete Permanently"), systemImage: "xmark.bin.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.coral)
                .controlSize(.large)
                .disabled(model.items.isEmpty || model.isCalculating || model.isWorking)
            }
            .padding(.horizontal, Layout.horizontalPadding)
            .padding(.vertical, 11)
            .contentColumn()
            .bottomBarSurface()
        }
        .sheet(item: $model.confirmation) { request in
            ConfirmationSheet(request: request) { model.performConfirmed(request) } onCancel: { model.confirmation = nil }
        }
        .sheet(item: $model.outcome) { outcome in OutcomeSheet(outcome: outcome) }
        .sheet(item: $detailItem) { item in ItemDetailView(item: item) }
        .overlay(alignment: .bottom) {
            if let toast = model.toast { ToastView(text: toast).padding(.bottom, 70) }
        }
    }

    private var dropZone: some View {
        Button {
            chooseFiles()
        } label: {
            VStack(spacing: 12) {
                ZStack {
                    Circle().fill(Palette.coral.opacity(isTargeted ? 0.18 : 0.11)).frame(width: 72, height: 72)
                    Image(systemName: isTargeted ? "arrow.down.doc.fill" : "xmark.bin")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(Palette.coral)
                }
                Text(isTargeted ? L("Drop files or folders") : L("Drop files or folders here to review their exact paths and sizes."))
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                Text(L("A separate, deliberate erase.")).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Palette.coral.opacity(isTargeted ? 0.09 : (isHoveringDropZone ? 0.05 : 0.025)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(style: StrokeStyle(lineWidth: isTargeted ? 1.8 : 1.4, dash: [7, 5]))
                            .foregroundStyle(Palette.coral.opacity(isTargeted ? 0.72 : (isHoveringDropZone ? 0.45 : 0.28)))
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHoveringDropZone = $0 }
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            handleDrop(providers)
            return true
        }
    }

    private var itemsList: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("Review before erasing")).font(.system(size: 12.5, weight: .semibold))
                Text("\(model.items.count)").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Text(L("Exact path")).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            }
            .padding(.bottom, 8)
            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                let isSymlink = FileSafety.isSymbolicLink(item.url)
                HStack(spacing: 10) {
                    IconTile(symbol: isSymlink ? "link" : (item.fingerprint.isDirectory ? "folder.fill" : "doc.fill"), tint: Palette.coral, size: 28)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(item.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        Text(item.path).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        if let detail = item.detail, !detail.isEmpty {
                            Text(detail).font(.system(size: 10)).foregroundStyle(.tertiary)
                        } else if item.fingerprint.isDirectory {
                            Text(L("Folders are removed with their contents.")).font(.system(size: 10)).foregroundStyle(.tertiary)
                        }
                    }
                    Spacer()
                    Text(Fmt.bytes(item.size)).font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(.secondary)
                    ActionIconButton(symbol: "sparkles", help: L("Explain with AI"), tint: Palette.violet, size: 11.5) {
                        AppModel.current?.explainItemWithAI(item, module: .permanentDelete)
                    }
                    ActionIconButton(symbol: "info.circle", help: L("Show Details"), size: 12) {
                        detailItem = item
                    }
                    ActionIconButton(symbol: "xmark.circle.fill", help: L("Remove from list"), tint: .secondary, size: 12) {
                        model.remove(item)
                    }
                    .disabled(model.isWorking)
                }
                .padding(.vertical, 6)
                if index < model.items.count - 1 {
                    Divider().opacity(0.32)
                }
            }
        }
        .card(padding: 15, radius: 14)
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = L("Add Files…")
        panel.message = L("Files stay on this Mac until you confirm.")
        if panel.runModal() == .OK {
            model.add(urls: panel.urls)
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) {
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        for provider in providers {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                var url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let itemURL = item as? URL {
                    url = itemURL
                } else if let string = item as? String {
                    url = URL(string: string)
                }
                if let url {
                    lock.lock(); urls.append(url); lock.unlock()
                }
            }
        }
        group.notify(queue: .main) {
            model.add(urls: urls)
        }
    }
}
