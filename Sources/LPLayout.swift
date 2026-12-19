import Foundation

enum LPLayoutError: Error, LocalizedError {
    case invalid(String)
    var errorDescription: String? {
        switch self { case let .invalid(message): return message }
    }
}

struct LPFolder: Codable, Equatable {
    let id: UUID
    var name: String
    var apps: [String]
}
enum LPEntry: Codable, Equatable {
    enum Key: Hashable { case app(String), folder(UUID) }
    case app(String), folder(LPFolder)
    var key: Key {
        switch self { case let .app(id): return .app(id); case let .folder(f): return .folder(f.id) }
    }
    var appIDs: [String] {
        switch self { case let .app(id): return [id]; case let .folder(f): return f.apps }
    }

    private enum CodingKeys: String, CodingKey { case type, bundleID, folder }
    private enum Kind: String, Codable { case app, folder }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(Kind.self, forKey: .type) {
        case .app: self = .app(try c.decode(String.self, forKey: .bundleID))
        case .folder: self = .folder(try c.decode(LPFolder.self, forKey: .folder))
        }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .app(id): try c.encode(Kind.app, forKey: .type); try c.encode(id, forKey: .bundleID)
        case let .folder(f): try c.encode(Kind.folder, forKey: .type); try c.encode(f, forKey: .folder)
        }
    }
}
struct LPPage: Codable, Equatable {
    var items: [LPEntry]
}
struct LPLayout: Codable, Equatable {
    static let capacity = 35
    static let maxImportBytes = 2_000_000
    let version: Int
    private(set) var pages: [LPPage]
    private(set) var hidden: Set<String>

    init() { version = 1; pages = [LPPage(items: [])]; hidden = [] }
    private enum CodingKeys: String, CodingKey { case version, pages, hidden }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        pages = try c.decode([LPPage].self, forKey: .pages)
        hidden = Set(try c.decodeIfPresent([String].self, forKey: .hidden) ?? [])
        try validate()
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(pages, forKey: .pages)
        try c.encode(hidden.sorted(), forKey: .hidden)
    }

    private static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 1024 &&
        !id.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }
    private static func validName(_ name: String) -> Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 80 &&
        !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }
    func validate() throws {
        guard version == 1, !pages.isEmpty, pages.count <= 300,
              hidden.count <= 10_000, hidden.allSatisfy(Self.validID)
        else { throw LPLayoutError.invalid("布局版本、页数或隐藏列表不受支持。") }
        var apps = Set<String>(), folders = Set<UUID>()
        for page in pages {
            guard page.items.count <= Self.capacity else { throw LPLayoutError.invalid("有一页超过 35 个图标。") }
            for item in page.items {
                if case let .folder(f) = item {
                    guard folders.insert(f.id).inserted, Self.validName(f.name), (2...500).contains(f.apps.count)
                    else { throw LPLayoutError.invalid("文件夹重复、名称无效或数量异常。") }
                }
                for id in item.appIDs {
                    guard Self.validID(id), apps.insert(id).inserted, apps.count <= 10_000
                    else { throw LPLayoutError.invalid("布局包含重复或无效的应用标识。") }
                }
            }
        }
    }

    var allAppIDs: Set<String> { Set(pages.flatMap { $0.items.flatMap(\.appIDs) }) }

    mutating func syncAvailable(_ ids: [String]) {
        var known = allAppIDs
        for id in ids where Self.validID(id) && known.count < 10_000 && known.insert(id).inserted {
            if pages[pages.count - 1].items.count == Self.capacity {
                guard pages.count < 300 else { break }
                pages.append(LPPage(items: []))
            }
            pages[pages.count - 1].items.append(.app(id))
        }
    }

    func visiblePages(available: Set<String>) -> [LPPage] {
        // Never mutate the stored order on ejection, permissions failure or transient scan gaps.
        pages.map { page in LPPage(items: page.items.compactMap { item in
            switch item {
            case let .app(id): return available.contains(id) && !hidden.contains(id) ? item : nil
            case var .folder(f):
                f.apps.removeAll { !available.contains($0) || hidden.contains($0) }
                return f.apps.isEmpty ? nil : .folder(f)
            }
        }) }
    }

    /// Reflow the visible projection, never the persisted order or folder membership.
    /// Page boundaries in an older save no longer leave holes in the visible grid.
    func packedVisiblePages(available: Set<String>) -> [LPPage] {
        let ordered = visiblePages(available:available).flatMap(\.items)
        return stride(from:0,to:ordered.count,by:Self.capacity).map { start in
            LPPage(items:Array(ordered[start..<min(start+Self.capacity,ordered.count)]))
        }
    }

    mutating func setHidden(_ id: String, _ hide: Bool) {
        guard Self.validID(id) else { return }
        if hide { if hidden.count < 10_000 { hidden.insert(id) } }
        else { hidden.remove(id) }
    }
    private func location(_ key: LPEntry.Key) -> (page: Int, index: Int)? {
        for p in pages.indices {
            if let i = pages[p].items.firstIndex(where: { $0.key == key }) { return (p, i) }
        }
        return nil
    }
    private mutating func insert(_ item: LPEntry, page: Int, index: Int) -> Bool {
        guard page >= 0 && page <= pages.count else { return false }
        if page == pages.count {
            guard pages.count < 300 else { return false }
            pages.append(LPPage(items: []))
        }
        pages[page].items.insert(item, at: max(0, min(index, pages[page].items.count)))
        var p = page
        while pages[p].items.count > Self.capacity {
            let extra = pages[p].items.removeLast()
            p += 1
            if p == pages.count {
                guard pages.count < 300 else { return false }
                pages.append(LPPage(items: []))
            }
            pages[p].items.insert(extra, at: 0)
        }
        return true
    }
    /// Index is interpreted in the destination page after removing the moving tile.
    @discardableResult mutating func move(_ key: LPEntry.Key, toPage page: Int, index: Int) -> Bool {
        guard let src = location(key) else { return false }
        var next = self
        let item = next.pages[src.page].items.remove(at: src.index)
        guard next.insert(item, page: page, index: index) else { return false }
        self = next
        return true
    }
    /// Use stable keys from compact UI grids; invisibility does not overwrite stored positions.
    @discardableResult mutating func move(_ key: LPEntry.Key, near target: LPEntry.Key, after: Bool) -> Bool {
        guard key != target, let src = location(key), let dst = location(target) else { return false }
        let removedBefore = src.page == dst.page && src.index < dst.index ? 1 : 0
        return move(key, toPage: dst.page, index: dst.index - removedBefore + (after ? 1 : 0))
    }
    @discardableResult mutating func createFolder(_ source: String, over target: String, name: String = "文件夹") -> UUID? {
        guard source != target, Self.validName(name), let src = location(.app(source)),
              location(.app(target)) != nil else { return nil }
        pages[src.page].items.remove(at: src.index)
        let dst = location(.app(target))!
        let folder = LPFolder(id: UUID(), name: name, apps: [target, source])
        pages[dst.page].items[dst.index] = .folder(folder)
        return folder.id
    }
    @discardableResult mutating func renameFolder(_ id: UUID, name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.validName(name), let dst = location(.folder(id)), case var .folder(f) = pages[dst.page].items[dst.index] else { return false }
        f.name = name
        pages[dst.page].items[dst.index] = .folder(f)
        return true
    }
    @discardableResult mutating func moveApp(_ app: String, into folder: UUID, at index: Int) -> Bool {
        guard let src = location(.app(app)), let dst = location(.folder(folder)),
              case var .folder(f) = pages[dst.page].items[dst.index], f.apps.count < 500 else { return false }
        pages[src.page].items.remove(at: src.index)
        let actualDst = location(.folder(folder))!
        f.apps.insert(app, at: max(0, min(index, f.apps.count)))
        pages[actualDst.page].items[actualDst.index] = .folder(f)
        return true
    }
    @discardableResult mutating func moveWithinFolder(_ id: UUID, app: String, to index: Int) -> Bool {
        guard let dst = location(.folder(id)), case var .folder(f) = pages[dst.page].items[dst.index],
              let from = f.apps.firstIndex(of: app) else { return false }
        f.apps.remove(at: from)
        f.apps.insert(app, at: max(0, min(index, f.apps.count)))
        pages[dst.page].items[dst.index] = .folder(f)
        return true
    }
    @discardableResult mutating func moveAppOut(_ app: String, from id: UUID, toPage page: Int, index: Int) -> Bool {
        guard let src = location(.folder(id)),
              case var .folder(f) = pages[src.page].items[src.index],
              let from = f.apps.firstIndex(of: app) else { return false }
        var next = self
        f.apps.remove(at: from)
        next.pages[src.page].items[src.index] = f.apps.count == 1 ? .app(f.apps[0]) : .folder(f)
        guard next.insert(.app(app), page: page, index: index) else { return false }
        self = next
        return true
    }
    /// The visible page end can be on a different storage page (or be the folder
    /// that is about to dissolve). Capture its storage location before the removal.
    @discardableResult mutating func moveAppOut(_ app: String, from id: UUID, after anchor: LPEntry.Key) -> Bool {
        return moveAppOut(app,from:id,near:anchor,after:true)
    }
    @discardableResult mutating func moveAppOut(_ app:String, from id:UUID, near anchor:LPEntry.Key, after:Bool) -> Bool {
        guard let destination=location(anchor) else { return false }
        return moveAppOut(app,from:id,toPage:destination.page,index:destination.index+(after ? 1 : 0))
    }
    /// Call only for a positively known uninstall, never for entries missing from a scan.
    mutating func removeUninstalled(_ id: String) {
        hidden.remove(id)
        for p in pages.indices {
            pages[p].items = pages[p].items.compactMap { item in
                switch item {
                case let .app(app): return app == id ? nil : item
                case var .folder(f):
                    f.apps.removeAll { $0 == id }
                    if f.apps.isEmpty { return nil }
                    return f.apps.count == 1 ? .app(f.apps[0]) : .folder(f)
                }
            }
        }
    }

    struct ImportPreview {
        let candidate: LPLayout
        let unavailable: Set<String>
        let introduced: Set<String>
        let removed: Set<String>
    }
    enum ImportMode { case replace, mergeMissing }
    func previewImport(_ data: Data, mode: ImportMode, available: Set<String>) throws -> ImportPreview {
        let incoming = try Self.decode(data)
        var next: LPLayout
        switch mode {
        case .replace: next = incoming
        case .mergeMissing:
            next = self
            var seen = allAppIDs
            var folderIDs = Set(pages.flatMap { $0.items.compactMap { entry -> UUID? in
                if case let .folder(f) = entry { return f.id }; return nil
            } })
            for page in incoming.pages {
                for item in page.items {
                    let addition: LPEntry
                    switch item {
                    case let .app(id):
                        guard seen.insert(id).inserted else { continue }
                        addition = .app(id)
                    case let .folder(f):
                        let missing = f.apps.filter { seen.insert($0).inserted }
                        guard !missing.isEmpty else { continue }
                        if missing.count == 1 { addition = .app(missing[0]) }
                        else {
                            let id = folderIDs.contains(f.id) ? UUID() : f.id
                            folderIDs.insert(id)
                            addition = .folder(LPFolder(id: id, name: f.name, apps: missing))
                        }
                    }
                    let last = next.pages.count - 1
                    guard next.insert(addition, page: last, index: next.pages[last].items.count) else {
                        throw LPLayoutError.invalid("合并后超出布局容量。")
                    }
                }
            }
            next.hidden.formUnion(incoming.hidden.intersection(seen.subtracting(allAppIDs)))
        }
        try next.validate()
        let nextIDs = next.allAppIDs
        return ImportPreview(candidate: next, unavailable: nextIDs.subtracting(available),
                             introduced: nextIDs.subtracting(allAppIDs), removed: allAppIDs.subtracting(nextIDs))
    }
    static func decode(_ data: Data) throws -> LPLayout {
        guard data.count <= maxImportBytes else { throw LPLayoutError.invalid("布局文件太大。") }
        if data.first(where: { ![9, 10, 13, 32].contains($0) }) == UInt8(ascii: "{") {
            return try JSONDecoder().decode(Self.self, from: data)
        }
        return try PropertyListDecoder().decode(Self.self, from: data)
    }
    static func load(from url: URL) throws -> LPLayout {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try decode(handle.read(upToCount: maxImportBytes + 1) ?? Data())
    }
    func makeJSON() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
    func save(to url: URL) throws {
        let data = try makeJSON()
        guard data.count <= Self.maxImportBytes else { throw LPLayoutError.invalid("布局文件太大。") }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}

extension LPLayout {
    private static let legacyPrefix = "legacy-path:"

    /// Migration works with an exact (or catalog-canonical) path lookup. Unknown choices survive migrations and later remounts.
    static func migratingLegacy(order: [String], hiddenPaths: [String],
                                resolve: (String) -> String?) -> LPLayout {
        var result = Self()
        func identity(_ path: String) -> String {
            resolve(path) ?? legacyPrefix + path
        }
        result.syncAvailable(order.map(identity))
        for path in hiddenPaths { result.setHidden(identity(path), true) }
        return result
    }

    /// Resolve before syncing a newly available catalog to avoid duplicate old and new choices.
    mutating func resolveLegacyPaths(_ resolve: (String) -> String?) {
        func identity(_ id: String) -> String {
            guard id.hasPrefix(Self.legacyPrefix),
                  let now = resolve(String(id.dropFirst(Self.legacyPrefix.count))), Self.validID(now)
            else { return id }
            return now
        }
        var seen = Set<String>()
        for p in pages.indices {
            pages[p].items = pages[p].items.compactMap { item in
                switch item {
                case let .app(id):
                    let current = identity(id)
                    return seen.insert(current).inserted ? .app(current) : nil
                case var .folder(f):
                    f.apps = f.apps.map(identity).filter { seen.insert($0).inserted }
                    switch f.apps.count {
                    case 0: return nil
                    case 1: return .app(f.apps[0])
                    default: return .folder(f)
                    }
                }
            }
        }
        hidden = Set(hidden.map(identity))
    }
}
