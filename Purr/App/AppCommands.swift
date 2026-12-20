import SwiftUI
import AppKit

struct AppCommands: Commands {
    @ObservedObject var app: AppModel

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button(L("About Purr")) { app.showAbout = true }
            Divider()
            Button(L("Check for Updates…")) {
                Task { await app.checkForUpdates(manual: true) }
            }
            .disabled(app.updateState.isBusy)
        }
        CommandGroup(replacing: .newItem) {
            Button(L("Scan Again")) { app.scanCurrentOrAll() }
                .keyboardShortcut("r", modifiers: .command)
            Button(L("Stop Scan")) { app.cancelCurrentScan() }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(!app.isGlobalScanning && !app.isAnyModuleScanning)
        }
        CommandMenu(L("Select")) {
            Button(app.selectedModule == .optimize ? L("Select Safe Cleanup") : L("Select All")) {
                app.selectAllCurrent()
            }
                .keyboardShortcut("a", modifiers: .command)
            Button(L("Deselect All")) { app.deselectAllCurrent() }
                .keyboardShortcut("a", modifiers: [.command, .shift])
        }
        CommandGroup(after: .pasteboard) {
            Button(L("Search Results")) { app.focusSearch() }
                .keyboardShortcut("f", modifiers: .command)
        }
        CommandMenu(L("Go")) {
            ForEach(ModuleID.allCases.filter { $0.shortcutNumber != nil }) { module in
                Button(module.title) { app.select(module) }
                    .keyboardShortcut(KeyEquivalent(Character("\(module.shortcutNumber ?? 1)")), modifiers: .command)
            }
            Divider()
            Button(L("App Updater")) { app.select(.updater) }
                .keyboardShortcut("u", modifiers: [.command, .shift])
            Button(L("Speed Up & Optimize")) { app.select(.optimize) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .help) {
            Button(L("Help & Safety")) { app.showHelp = true }
                .keyboardShortcut("/", modifiers: .command)
        }
    }
}

extension AppModel {
    func selectAllCurrent() {
        if NSApp.keyWindow?.firstResponder is NSTextView {
            NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
            return
        }
        if isMainSheetKey {
            if uninstaller.showReview {
                uninstaller.selectAllReview()
            } else if uninstaller.showLeftovers {
                uninstaller.selectAllLeftovers()
            } else if updater.showReview {
                updater.selectAllReview()
            } else if health.showFreeMemory {
                health.selectAllFreeMemoryCandidates()
            }
            return
        }
        guard isMainWindowKey else { return }
        switch selectedModule {
        case .disk: disk.selectAll(query: searchText)
        case .optimize: optimize.selectSafeCleanup(query: searchText)
        case .maintenance: maintenance.selectAll(query: searchText)
        case .privacy: privacy.selectAll(query: searchText)
        case .uninstaller: uninstaller.selectAllApps(query: searchText)
        case .updater: updater.selectAll(query: searchText)
        default: break
        }
    }

    func deselectAllCurrent() {
        if isMainSheetKey {
            if uninstaller.showReview {
                uninstaller.deselectAllReview()
            } else if uninstaller.showLeftovers {
                uninstaller.deselectAllLeftovers()
            } else if updater.showReview {
                updater.deselectAllReview()
            } else if health.showFreeMemory {
                health.deselectAllFreeMemoryCandidates()
            }
            return
        }
        guard isMainWindowKey else { return }
        switch selectedModule {
        case .disk: disk.deselectVisible(query: searchText)
        case .optimize: optimize.deselectAll()
        case .maintenance: maintenance.deselectVisible(query: searchText)
        case .privacy: privacy.deselectVisible(query: searchText)
        case .uninstaller: uninstaller.deselectVisibleApps(query: searchText)
        case .updater: updater.deselectVisible(query: searchText)
        default: break
        }
    }
}
