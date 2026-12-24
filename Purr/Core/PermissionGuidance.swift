import Foundation

/// Help for macOS privacy denials. Ad hoc signatures are tied to one build, so
/// System Settings can keep showing Full Disk Access as enabled after an update
/// while the new build is no longer covered by the old grant.
enum PermissionGuidance {
    static var repairHint: String {
        L("If Full Disk Access is already enabled, remove Purr from the list with –, add this copy again with +, then return here.")
    }

    static func partialScanMessage(for entry: SkippedItem) -> String {
        let context = entry.path + " · " + entry.reason
        guard entry.unreadable == true, entry.reason == L("Permission denied") else { return context }
        return context + ". " + repairHint
    }
}
