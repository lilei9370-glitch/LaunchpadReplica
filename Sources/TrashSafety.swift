import Foundation

/// Guards the user-initiated Finder Trash action. This does not remove files or edit layout.
enum LauncherTrashSafety {
    struct Plan: Equatable {
        let path: URL
        let identity: String
        let dev: UInt64
        let inode: UInt64
    }
    static let userRoots = ["/Applications", NSHomeDirectory() + "/Applications"]
    static func plan(_ entry: AppEntry, roots: [String] = userRoots) -> Plan? {
        let fm = FileManager.default
        let found = entry.originURL.standardizedFileURL
        let canonical = found.resolvingSymlinksInPath().standardizedFileURL
        // Never recycle through an alias, symlink, redirected ancestor, readonly/system-root path,
        // nor a child within an app or unrelated package.
        guard found.path == canonical.path, entry.url.standardizedFileURL.path == canonical.path, canonical.pathExtension.lowercased() == "app",
              !canonical.path.hasPrefix("/System/"), !canonical.path.hasPrefix("/Library/"),
              !canonical.path.hasPrefix("/private/"), !canonical.path.hasPrefix("/usr/"),
              let root = roots.map({ URL(fileURLWithPath: $0).standardizedFileURL.path })
                .first(where: { canonical.path.hasPrefix($0 + "/") }) else { return nil }
        let relative = String(canonical.path.dropFirst(root.count+1)).split(separator: "/")
        guard relative.last != nil,
              relative.dropLast().allSatisfy({ URL(fileURLWithPath: String($0)).pathExtension.isEmpty }),
              let props = try? canonical.resourceValues(forKeys: [.isDirectoryKey, .isAliasFileKey, .isSymbolicLinkKey, .volumeIsReadOnlyKey]),
              props.isDirectory == true, props.isAliasFile != true, props.isSymbolicLink != true, props.volumeIsReadOnly == false,
              fm.isWritableFile(atPath: canonical.deletingLastPathComponent().path),
              let clean = AppCatalog.item(at: canonical), clean.id == entry.id,
              let attrs = try? fm.attributesOfItem(atPath: canonical.path),
              let dev = attrs[.systemNumber] as? NSNumber, let inode = attrs[.systemFileNumber] as? NSNumber else { return nil }
        return Plan(path: canonical, identity: clean.id, dev: dev.uint64Value, inode: inode.uint64Value)
    }
}
