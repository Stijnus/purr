import SwiftUI
import AppKit

struct AppCommands: Commands {
    @ObservedObject var app: AppModel

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button(L("About Purr")) {
                app.showMainWindow()
                app.showAbout = true
            }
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
                Button(module.title) {
                    app.showMainWindow()
                    app.select(module)
                }
                    .keyboardShortcut(KeyEquivalent(Character("\(module.shortcutNumber ?? 1)")), modifiers: .command)
            }
            Divider()
            Button(L("App Updater")) {
                app.showMainWindow()
                app.select(.updater)
            }
                .keyboardShortcut("u", modifiers: [.command, .shift])
            Button(L("Speed Up & Optimize")) {
                app.showMainWindow()
                app.select(.optimize)
            }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Button(L("Security")) {
                app.showMainWindow()
                app.select(.security)
            }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            Button(L("Folder Organizer")) {
                app.showMainWindow()
                app.select(.organizer)
            }
                .keyboardShortcut("g", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .help) {
            Button(L("AI Helper…")) {
                app.showMainWindow()
                app.openAIHelperForCurrentModule()
            }
                .keyboardShortcut("e", modifiers: [.command, .shift])
            Divider()
            Button(L("Help & Safety")) {
                app.showMainWindow()
                app.showHelp = true
            }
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
            guard !showAbout, !showHelp, !aiHelper.isPresented, drivePrompt == nil, trashedAppPrompt == nil else { return }
            if selectedModule == .uninstaller, uninstaller.showReview {
                uninstaller.selectAllReview()
            } else if selectedModule == .uninstaller, uninstaller.showLeftovers {
                uninstaller.selectAllLeftovers()
            } else if selectedModule == .updater, updater.showReview {
                updater.selectAllReview()
            } else if selectedModule == .health, health.showFreeMemory {
                health.selectAllFreeMemoryCandidates()
            }
            return
        }
        guard isMainWindowKey else { return }
        switch selectedModule {
        case .disk:
            if disk.mode != .spaceMap { disk.selectAll(query: searchText) }
        case .optimize: optimize.selectSafeCleanup(query: searchText)
        case .maintenance: maintenance.selectAll(query: searchText)
        case .privacy: privacy.selectAll(query: searchText)
        case .uninstaller: uninstaller.selectAllApps(query: searchText)
        case .updater:
            if updater.mode == .homebrew {
                if updater.homebrewSubTab == .updates { updater.selectAllBrew(query: searchText) }
            } else if updater.mode == .cliTools {
                updater.selectAllCLI(query: searchText)
            } else {
                updater.selectAll(query: searchText)
            }
        case .organizer:
            if organizer.mode != .history { organizer.selectAll(query: searchText) }
        default: break
        }
    }

    func deselectAllCurrent() {
        if isMainSheetKey {
            guard !showAbout, !showHelp, !aiHelper.isPresented, drivePrompt == nil, trashedAppPrompt == nil else { return }
            if selectedModule == .uninstaller, uninstaller.showReview {
                uninstaller.deselectAllReview()
            } else if selectedModule == .uninstaller, uninstaller.showLeftovers {
                uninstaller.deselectAllLeftovers()
            } else if selectedModule == .updater, updater.showReview {
                updater.deselectAllReview()
            } else if selectedModule == .health, health.showFreeMemory {
                health.deselectAllFreeMemoryCandidates()
            }
            return
        }
        guard isMainWindowKey else { return }
        switch selectedModule {
        case .disk:
            if disk.mode != .spaceMap { disk.deselectVisible(query: searchText) }
        case .optimize: optimize.deselectVisible(query: searchText)
        case .maintenance: maintenance.deselectVisible(query: searchText)
        case .privacy: privacy.deselectVisible(query: searchText)
        case .uninstaller: uninstaller.deselectVisibleApps(query: searchText)
        case .updater:
            if updater.mode == .homebrew {
                if updater.homebrewSubTab == .updates { updater.deselectVisibleBrew(query: searchText) }
            } else if updater.mode == .cliTools {
                updater.deselectVisibleCLI(query: searchText)
            } else {
                updater.deselectVisible(query: searchText)
            }
        case .organizer:
            if organizer.mode != .history { organizer.deselectVisible(query: searchText) }
        default: break
        }
    }
}
