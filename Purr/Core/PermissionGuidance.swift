import Foundation
import ApplicationServices
import ServiceManagement
import UserNotifications

enum PermissionState: Equatable, Sendable {
    case granted
    case optionalNotGranted
    case needsApproval
    case unknown

    var title: String {
        switch self {
        case .granted: return L("Granted")
        case .optionalNotGranted: return L("Optional · Off")
        case .needsApproval: return L("Needs approval")
        case .unknown: return L("Unavailable")
        }
    }
}

struct PermissionStatusItem: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var symbol: String
    var state: PermissionState
    var detail: String
    var settingsURL: String
    var buttonTitle: String
}

/// Help for macOS privacy denials and unified read-only readiness checks.
/// Every check is passive and never triggers a macOS permission prompt on its own.
enum PermissionGuidance {
    static var repairHint: String {
        L("If Full Disk Access is already enabled, remove Purr from the list with –, add this copy again with +, then return here.")
    }

    static func partialScanMessage(for entry: SkippedItem) -> String {
        let context = entry.path + " · " + entry.reason
        guard entry.unreadable == true, entry.reason == L("Permission denied") else { return context }
        return context + ". " + repairHint
    }

    static func probeFullDiskAccess() -> PermissionState {
        let probes = [
            AppPaths.safari.appendingPathComponent("Bookmarks.plist"),
            AppPaths.safari.appendingPathComponent("History.db"),
            AppPaths.applicationSupport.appendingPathComponent("com.apple.TCC/TCC.db"),
            AppPaths.library.appendingPathComponent("Mail")
        ]
        var sawDenied = false
        for url in probes {
            if access(url.path, R_OK) == 0 {
                return .granted
            }
            if errno == EACCES || errno == EPERM {
                sawDenied = true
            }
        }
        return sawDenied ? .optionalNotGranted : .unknown
    }

    static func probeAccessibility() -> PermissionState {
        AXIsProcessTrusted() ? .granted : .optionalNotGranted
    }

    static func probeNotifications() async -> PermissionState {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        switch status {
        case .authorized, .provisional: return .granted
        case .denied, .notDetermined: return .optionalNotGranted
        @unknown default: return .unknown
        }
    }

    static func probeLoginItem() -> PermissionState {
        switch LoginItemManager.status {
        case .enabled: return .granted
        case .requiresApproval: return .needsApproval
        case .notRegistered, .notFound: return .optionalNotGranted
        @unknown default: return .unknown
        }
    }

    static func readinessItems() async -> [PermissionStatusItem] {
        let fda = probeFullDiskAccess()
        let ax = probeAccessibility()
        let notif = await probeNotifications()
        let login = probeLoginItem()

        return [
            PermissionStatusItem(
                id: "fda",
                title: L("Full Disk Access"),
                symbol: "internaldrive.fill",
                state: fda,
                detail: fda == .granted
                    ? L("Purr can read Safari browser data, Trash sizes and Time Machine metadata cleanly.")
                    : L("Optional. Only needed for Safari history/cookies and some protected macOS folders. Routine cache, developer, app and health scans work without it."),
                settingsURL: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles",
                buttonTitle: L("Open Full Disk Access")
            ),
            PermissionStatusItem(
                id: "accessibility",
                title: L("Accessibility"),
                symbol: "figure.walk.circle.fill",
                state: ax,
                detail: ax == .granted
                    ? L("Mac Health can detect unresponsive apps accurately on the CPU page.")
                    : L("Optional. Used only by Mac Health's app responsiveness check. Never requested automatically."),
                settingsURL: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
                buttonTitle: L("Open Accessibility")
            ),
            PermissionStatusItem(
                id: "notifications",
                title: L("Notifications"),
                symbol: "bell.badge.fill",
                state: notif,
                detail: notif == .granted
                    ? L("Alerts for low disk space, large Trash, health warnings and Sentinel trashed-app leftovers can be delivered.")
                    : L("Optional. In-app banners always appear inside Purr; enable notifications if you want background alerts."),
                settingsURL: SystemSettingsPane.notifications.rawValue,
                buttonTitle: L("Open Notification Settings")
            ),
            PermissionStatusItem(
                id: "login-item",
                title: L("Open at Login"),
                symbol: "person.badge.key.fill",
                state: login,
                detail: login == .granted
                    ? L("Purr is registered via macOS Login Items to start with your session.")
                    : L("Optional. Lets Purr keep live menu bar readings and Sentinel Trash monitoring ready after restart."),
                settingsURL: SystemSettingsPane.loginItems.rawValue,
                buttonTitle: L("Open Login Items Settings")
            )
        ]
    }
}
