import Foundation

/// Extra sources are *opt-in* and read-only for catalog purposes; selecting a
/// folder does not bypass any macOS Files & Folders or removable-volume policy.
struct LauncherFolderSource: Codable, Equatable {
    let id: UUID
    let lastKnownPath: String
    let bookmark: Data
    let volumeUUID: String?

    init(chosen url: URL) throws {
        let normalized = url.resolvingSymlinksInPath().standardizedFileURL
        guard Self.canScan(normalized) else {
            throw LPLayoutError.invalid("请选择一个专门放应用的文件夹，而不是磁盘根目录、系统目录或应用本身。")
        }
        id = UUID()
        lastKnownPath = normalized.path
        bookmark = try normalized.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: [.volumeUUIDStringKey], relativeTo: nil)
        volumeUUID = try? normalized.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
    }

    var displayName: String { URL(fileURLWithPath: lastKnownPath).lastPathComponent }

    func resolve() -> URL? {
        var stale = false
        guard let path = try? URL(resolvingBookmarkData: bookmark, options: [.withoutMounting, .withoutUI],
                                  relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        let normalized = path.resolvingSymlinksInPath().standardizedFileURL
        guard Self.canScan(normalized) else { return nil }
        if let volumeUUID, (try? normalized.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString) != volumeUUID {
            return nil
        }
        // If Cocoa falls back to an old pathname while resolving a stale
        // marker, don't grant it access to a replacement drive with that name.
        if stale && volumeUUID == nil { return nil }
        return normalized
    }

    private static func canScan(_ url: URL) -> Bool {
        guard url.isFileURL,
              let props = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .volumeURLKey]),
              props.isDirectory == true, props.isPackage != true,
              !url.pathComponents.contains(where: { $0.lowercased().hasSuffix(".app") || $0 == ".Trash" || $0 == ".Trashes" }),
              !["/", "/Applications", "/System", "/Library", "/private", "/Users", "/Volumes", NSHomeDirectory()].contains(url.path),
              !url.path.hasPrefix("/System/"), !url.path.hasPrefix("/Library/"),
              !url.path.hasPrefix(NSHomeDirectory() + "/Library/"),
              props.volume?.standardizedFileURL.path != url.path,
              FileManager.default.isReadableFile(atPath: url.path) else { return false }
        return true
    }
}
enum LauncherFolderSources {
    static let maxCount = 8
    private static let preferencesKey = "chosenApplicationFolders"
    private static let byteLimit = 512 * 1024

    static func load(_ defaults: UserDefaults) -> [LauncherFolderSource] {
        guard let data = defaults.data(forKey: preferencesKey), data.count <= byteLimit,
              let roots = try? JSONDecoder().decode([LauncherFolderSource].self, from: data),
              roots.count <= maxCount, Set(roots.map(\.id)).count == roots.count else { return [] }
        return roots
    }

    static func save(_ roots: [LauncherFolderSource], to defaults: UserDefaults) throws {
        let data = try JSONEncoder().encode(roots)
        guard roots.count <= maxCount, data.count <= byteLimit else {
            throw LPLayoutError.invalid("额外应用目录清单超出限制。")
        }
        defaults.set(data, forKey: preferencesKey)
    }

    static func scanRoots(extra: [LauncherFolderSource]) -> [String] {
        var seen = Set<String>()
        return (AppCatalog.standardRoots + extra.compactMap { $0.resolve()?.path }).filter { seen.insert($0).inserted }
    }
}
