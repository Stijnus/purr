import Foundation

/// A directory or file node in Purr's interactive Disk Space Map.
struct DiskMapNode: Identifiable, Hashable, Codable, Sendable {
    var id: String { path }
    var path: String
    var name: String
    var size: Int64
    var fileCount: Int
    var isDirectory: Bool
    var isSyntheticGroup: Bool = false
    var isProtected: Bool = false
    var children: [DiskMapNode] = []

    var url: URL { URL(fileURLWithPath: path) }
    var displayPath: String { PathDisplay.short(path) }

    func node(atPath targetPath: String) -> DiskMapNode? {
        let target = FileSafety.canonicalPathPreservingLastComponent(targetPath)
        let current = FileSafety.canonicalPathPreservingLastComponent(path)
        if current == target { return self }
        for child in children {
            let childPath = FileSafety.canonicalPathPreservingLastComponent(child.path)
            if target == childPath || target.hasPrefix(childPath + "/") {
                if let found = child.node(atPath: target) { return found }
            }
        }
        return nil
    }

    func removing(path targetPath: String) -> DiskMapNode? {
        let target = FileSafety.canonicalPathPreservingLastComponent(targetPath)
        let current = FileSafety.canonicalPathPreservingLastComponent(path)
        if current == target { return nil }
        var copy = self
        var newChildren: [DiskMapNode] = []
        var removedBytes: Int64 = 0
        var removedFiles = 0
        for child in children {
            let childPath = FileSafety.canonicalPathPreservingLastComponent(child.path)
            if childPath == target {
                removedBytes += child.size
                removedFiles += child.fileCount
            } else if target.hasPrefix(childPath + "/") {
                if let updated = child.removing(path: target) {
                    removedBytes += (child.size - updated.size)
                    removedFiles += (child.fileCount - updated.fileCount)
                    newChildren.append(updated)
                } else {
                    removedBytes += child.size
                    removedFiles += child.fileCount
                }
            } else {
                newChildren.append(child)
            }
        }
        copy.children = newChildren.sorted { $0.size > $1.size }
        copy.size = max(0, copy.size - removedBytes)
        copy.fileCount = max(0, copy.fileCount - removedFiles)
        return copy
    }
}

enum DiskMapScanner {
    static let maxDepth = 5
    static let maxChildrenPerNode = 24
    static let maxTotalEntries = 220_000

    struct ScanOutput: Sendable {
        var root: DiskMapNode
        var skipped: [SkippedItem]
        var truncated: Bool
        var duration: TimeInterval
    }

    static func scan(
        root: URL,
        ignoreList: [String],
        progress: @escaping @Sendable (ScanProgress) -> Void,
        cancelled: @escaping @Sendable () -> Bool
    ) -> ScanOutput? {
        let started = Date()
        var skipped: [SkippedItem] = []
        var visited = 0
        var truncated = false
        let rootStd = root.standardizedFileURL

        func isProtectedLocation(_ url: URL) -> Bool {
            let p = url.standardizedFileURL.path
            if p == "/" || p == AppPaths.home.standardizedFileURL.path { return true }
            for prefix in ["/System", "/usr", "/bin", "/sbin", "/etc", "/Library", "/private"] {
                if FileSafety.isInsideCaseInsensitive(p, root: prefix) { return true }
            }
            return !FileSafety.isPathAllowed(url, scope: .permanentDelete)
        }

        func walk(_ url: URL, depth: Int) -> DiskMapNode? {
            if cancelled() { return nil }
            if visited >= maxTotalEntries {
                truncated = true
                return nil
            }
            visited += 1
            if visited % 1_000 == 0 {
                progress(ScanProgress(
                    fraction: min(0.92, 0.05 + Double(visited) / Double(maxTotalEntries) * 0.85),
                    message: L("Mapping %@…", url.lastPathComponent)
                ))
            }

            let info = FileSafety.lstatInfo(url)
            guard info.exists else { return nil }
            if info.isSymlink { return nil }
            if DiskCleanupScanner.isIgnored(url, ignoreList) {
                skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("This folder is on the ignore list."), category: .largeFile))
                return nil
            }

            let name = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
            let protected = isProtectedLocation(url)

            if !info.isDirectory {
                let vals = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
                let bytes = Int64(vals?.totalFileAllocatedSize ?? vals?.fileSize ?? Int(info.size))
                return DiskMapNode(path: url.path, name: name, size: max(0, bytes), fileCount: 1, isDirectory: false, isProtected: protected)
            }

            // Treat app & library packages as atomic leaves so maps stay legible and fast.
            let lowerName = name.lowercased()
            let atomicPackage = lowerName.hasSuffix(".app") || lowerName.hasSuffix(".photoslibrary") || lowerName.hasSuffix(".musiclibrary") || lowerName.hasSuffix(".framework") || lowerName.hasSuffix(".bundle")
            if atomicPackage || depth >= maxDepth {
                let measured = FileSafety.directorySize(url, deadline: 8)
                return DiskMapNode(
                    path: url.path,
                    name: name,
                    size: measured.size,
                    fileCount: max(1, measured.count),
                    isDirectory: true,
                    isProtected: protected || atomicPackage
                )
            }

            let childrenURLs: [URL]
            switch FileSafety.childrenReportingErrors(of: url) {
            case .success(let list):
                childrenURLs = list
            case .failure(let error):
                if !FileSafety.isMissingFileError(error) {
                    skipped.append(SkippedItem(
                        path: PathDisplay.short(url.path),
                        reason: DiskCleanupScanner.permissionReason(error),
                        category: .largeFile,
                        unreadable: FileSafety.isPermissionError(error)
                    ))
                }
                return nil
            }

            var childNodes: [DiskMapNode] = []
            var totalSize: Int64 = 0
            var totalFiles = 0
            for child in childrenURLs {
                if cancelled() { return nil }
                if let childNode = walk(child, depth: depth + 1) {
                    totalSize += childNode.size
                    totalFiles += childNode.fileCount
                    if childNode.size > 0 {
                        childNodes.append(childNode)
                    }
                }
            }
            childNodes.sort { $0.size > $1.size }

            // Collapse long tail of tiny entries into a readable synthetic group.
            if childNodes.count > maxChildrenPerNode {
                let kept = Array(childNodes.prefix(maxChildrenPerNode - 1))
                let tail = childNodes.dropFirst(maxChildrenPerNode - 1)
                let tailSize = tail.reduce(Int64(0)) { $0 + $1.size }
                let tailFiles = tail.reduce(0) { $0 + $1.fileCount }
                if tailSize > 0 {
                    let otherNode = DiskMapNode(
                        path: url.path + "/__purr_other__",
                        name: L("%d smaller items", tail.count),
                        size: tailSize,
                        fileCount: tailFiles,
                        isDirectory: false,
                        isSyntheticGroup: true,
                        isProtected: true
                    )
                    childNodes = kept + [otherNode]
                } else {
                    childNodes = kept
                }
            }

            return DiskMapNode(
                path: url.path,
                name: name,
                size: totalSize,
                fileCount: totalFiles,
                isDirectory: true,
                isProtected: protected,
                children: childNodes
            )
        }

        progress(ScanProgress(fraction: 0.04, message: L("Mapping %@…", rootStd.lastPathComponent)))
        guard let rootNode = walk(rootStd, depth: 0), !cancelled() else { return nil }
        progress(ScanProgress(fraction: 1, message: L("Map ready")))
        return ScanOutput(root: rootNode, skipped: skipped, truncated: truncated, duration: Date().timeIntervalSince(started))
    }
}
