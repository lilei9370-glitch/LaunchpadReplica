import Foundation
import SQLite3

struct LPLegacyImportPreview {
    let layout: LPLayout
    let warnings: [String]
    let skippedDuplicateCount: Int
    let skippedUnidentifiedCount: Int

    static func read(_ source: URL, resolve: (String) -> String? = { _ in nil }) throws -> Self {
        return try withSnapshot(source) { try Loader(snapshot: $0).preview(resolve: resolve) }
    }

    private struct Stamp: Equatable { let dev: UInt64; let inode: UInt64; let bytes: UInt64; let mtime: Date }

    private static func withSnapshot<T>(_ source: URL, _ consume: (URL) throws -> T) throws -> T {
        guard source.isFileURL else { throw LPLayoutError.invalid("请选择本地布局数据库。") }
        let fm = FileManager.default
        let sourceWAL = URL(fileURLWithPath: source.path + "-wal")
        func stamp(_ url: URL) throws -> Stamp? {
            if !fm.fileExists(atPath: url.path) { return nil }
            let a = try fm.attributesOfItem(atPath: url.path)
            guard (a[.type] as? FileAttributeType) == .typeRegular,
                  let dev = a[.systemNumber] as? NSNumber, let inode = a[.systemFileNumber] as? NSNumber,
                  let size = a[.size] as? NSNumber, let mtime = a[.modificationDate] as? Date,
                  size.uint64Value <= 96 * 1024 * 1024
            else { throw LPLayoutError.invalid("旧布局数据库不是普通文件，或大小超出可预览范围。") }
            return Stamp(dev: dev.uint64Value, inode: inode.uint64Value, bytes: size.uint64Value, mtime: mtime)
        }
        for _ in 0..<3 {
            guard let before = try stamp(source) else { throw LPLayoutError.invalid("找不到旧布局数据库。") }
            let beforeWAL = try stamp(sourceWAL)
            let dir = fm.temporaryDirectory.appendingPathComponent("LaunchpadLayoutPreview-" + UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: dir) }
            let copy = dir.appendingPathComponent("db")
            do {
                try fm.copyItem(at: source, to: copy)
                if let wal = beforeWAL, wal.bytes > 0 {
                    try fm.copyItem(at: sourceWAL, to: dir.appendingPathComponent("db-wal"))
                }
            } catch {
                if try stamp(source) != before || stamp(sourceWAL) != beforeWAL { continue }
                throw error
            }
            if try stamp(source) != before || stamp(sourceWAL) != beforeWAL { continue }
            return try consume(copy)
        }
        throw LPLayoutError.invalid("旧布局数据库仍在变化，请稍后重新预览。")
    }

    private final class Loader {
        let db: OpaquePointer
        struct Row {
            let id: Int64
            let uuid: String?
            let kind: Int
            let parent: Int64
            let order: Int64
            let bundleID: String?
            let title: String?
        }
        init(snapshot: URL) throws {
            var handle: OpaquePointer?
            let result = sqlite3_open_v2(snapshot.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_PRIVATECACHE, nil)
            guard result == SQLITE_OK, let handle else {
                if let handle { sqlite3_close(handle) }
                throw LPLayoutError.invalid("无法读取旧布局数据库副本。")
            }
            db = handle
            sqlite3_limit(db, SQLITE_LIMIT_LENGTH, 1_000_000)
            sqlite3_limit(db, SQLITE_LIMIT_SQL_LENGTH, 8_192)
        }
        deinit { sqlite3_close(db) }

        func rows() throws -> [Row] {
            let sql = """
                SELECT i.rowid, i.uuid, i.type, i.parent_id, i.ordering, a.bundleid, g.title
                FROM items i LEFT JOIN apps a ON a.item_id = i.rowid
                LEFT JOIN groups g ON g.item_id = i.rowid
                ORDER BY i.parent_id, i.ordering, i.rowid LIMIT 20001
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                if let stmt { sqlite3_finalize(stmt) }
                throw LPLayoutError.invalid("这个数据库不是受支持的旧 Launchpad 布局。")
            }
            defer { sqlite3_finalize(stmt) }
            func string(_ column: Int32) -> String? {
                guard let p = sqlite3_column_text(stmt, column), sqlite3_column_bytes(stmt, column) <= 4096 else { return nil }
                return String(validatingUTF8: UnsafeRawPointer(p).assumingMemoryBound(to: CChar.self))
            }
            var output = [Row]()
            while true {
                let step = sqlite3_step(stmt)
                if step == SQLITE_DONE { return output }
                guard step == SQLITE_ROW, output.count < 20_000 else { throw LPLayoutError.invalid("无法读取旧布局，或条目超出上限。") }
                output.append(Row(id: sqlite3_column_int64(stmt, 0), uuid: string(1), kind: Int(sqlite3_column_int(stmt, 2)),
                                  parent: sqlite3_column_int64(stmt, 3), order: sqlite3_column_int64(stmt, 4),
                                  bundleID: string(5), title: string(6)))
            }
        }
        func preview(resolve: (String) -> String?) throws -> LPLegacyImportPreview {
            let all = try rows()
            guard Set(all.map(\.id)).count == all.count else { throw LPLayoutError.invalid("旧布局数据库存在重复条目。") }
            let byParent = Dictionary(grouping: all, by: \.parent)
            let rootOptions = (byParent[0] ?? []).filter { $0.kind == 1 && $0.id != 0 }
            let root: Row
            if let primary = rootOptions.first(where: { $0.id == 1 }) { root = primary }
            else if rootOptions.count == 1, let sole = rootOptions.first { root = sole }
            else { throw LPLayoutError.invalid("无法确认旧布局的主根目录。") }
            let startPages = (byParent[root.id] ?? []).filter { $0.kind == 3 && $0.id != root.id }
            guard !startPages.isEmpty else { throw LPLayoutError.invalid("旧布局数据库没有可解析的页面。") }

            var claimed = Set<String>()
            var folderIDs = Set<UUID>()
            var warnings = [String]()
            var duplicates = 0
            var unknown = 0
            func appID(_ row: Row) -> String? {
                guard let bundle = row.bundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !bundle.isEmpty
                else { unknown += 1; return nil }
                let id = resolve(bundle) ?? bundle
                guard !id.isEmpty, id.utf8.count <= 1024,
                      !id.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
                else { unknown += 1; return nil }
                guard claimed.insert(id.lowercased()).inserted else { duplicates += 1; return nil }
                return id
            }
            func stableFolderUUID(_ row: Row) -> UUID {
                if let saved = row.uuid.flatMap(UUID.init(uuidString:)), folderIDs.insert(saved).inserted { return saved }
                let rowHex = String(format: "%016llx", UInt64(bitPattern: row.id))
                let formatted = "4c504144-0000-4000-8" + String(rowHex.suffix(15).prefix(3)) + "-" + String(rowHex.suffix(12))
                if let candidate = UUID(uuidString: formatted), folderIDs.insert(candidate).inserted { return candidate }
                var candidate: UUID
                repeat { candidate = UUID() } while !folderIDs.insert(candidate).inserted
                return candidate
            }
            func folderTitle(_ row: Row) -> String {
                let cleaned = (row.title ?? "").unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
                let name = String(String.UnicodeScalarView(cleaned)).trimmingCharacters(in: .whitespacesAndNewlines)
                return name.isEmpty ? "文件夹" : String(name.prefix(80))
            }

            var pages = [LPPage]()
            var containsOldContent = false
            for page in startPages {
                var entries = [LPEntry]()
                let children = byParent[page.id] ?? []
                // Untyped/empty primary-root placeholders exist in actual databases; preserve a real empty
                // page only when it contains recognized item rows which became unavailable during conversion.
                guard children.contains(where: { $0.kind == 4 || $0.kind == 2 }) else { continue }
                for item in children {
                    if item.kind == 4, let id = appID(item) { entries.append(.app(id)) }
                    else if item.kind == 2 {
                        let direct = byParent[item.id] ?? []
                        let memberRows = direct.flatMap { r -> [Row] in
                            if r.kind == 4 { return [r] }
                            guard r.kind == 3 else { return [] }
                            return (byParent[r.id] ?? []).filter { $0.kind == 4 }
                        }
                        let ids = memberRows.compactMap(appID)
                        if ids.count >= 2 {
                            entries.append(.folder(LPFolder(id: stableFolderUUID(item), name: folderTitle(item), apps: Array(ids.prefix(500)))))
                            if ids.count > 500 {
                                entries.append(contentsOf: ids.dropFirst(500).map(LPEntry.app))
                                warnings.append("有文件夹超过成员上限，其余成员移到同页网格。")
                            }
                        } else if let only = ids.first { entries.append(.app(only)) }
                    }
                }
                if entries.isEmpty { pages.append(LPPage(items: [])); continue }
                containsOldContent = true
                if entries.count > LPLayout.capacity { warnings.append("有旧页面超出每页 35 项，溢出图标已顺延到相邻页。") }
                for i in stride(from: 0, to: entries.count, by: LPLayout.capacity) {
                    pages.append(LPPage(items: Array(entries[i ..< min(i + LPLayout.capacity, entries.count)])))
                }
            }
            guard containsOldContent else { throw LPLayoutError.invalid("旧布局没有可导入的应用。") }
            struct Wire: Encodable { let version = 1; let pages: [LPPage]; let hidden: [String] = [] }
            let layout = try JSONDecoder().decode(LPLayout.self, from: JSONEncoder().encode(Wire(pages: pages)))
            if rootOptions.count > 1 { warnings.append("只读取主布局；备份根目录、系统隐藏项和图标缓存没有导入。") }
            return LPLegacyImportPreview(layout: layout, warnings: warnings, skippedDuplicateCount: duplicates, skippedUnidentifiedCount: unknown)
        }
    }
}
