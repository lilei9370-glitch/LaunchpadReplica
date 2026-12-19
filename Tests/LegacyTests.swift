import Foundation
import SQLite3

@main enum LegacyTests {
    static func main() throws {
        if CommandLine.arguments.count == 2 {
            let preview = try LPLegacyImportPreview.read(URL(fileURLWithPath: CommandLine.arguments[1]))
            try preview.layout.validate()
            let pages = preview.layout.pages
            let folderCounts = pages.flatMap(\.items).compactMap { entry -> Int? in
                if case let .folder(f) = entry { return f.apps.count }; return nil
            }
            print("actual sanitized: pages=\(pages.map { $0.items.count }), folderSizes=\(folderCounts), uniqueApps=\(preview.layout.allAppIDs.count), duplicateSkips=\(preview.skippedDuplicateCount), unidentifiedSkips=\(preview.skippedUnidentifiedCount)")
            return
        }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: nil)
        defer { try? fm.removeItem(at: dir) }
        let source = dir.appendingPathComponent("db")
        let wal = dir.appendingPathComponent("db-wal")
        let shm = dir.appendingPathComponent("db-shm")
        var db: OpaquePointer?
        precondition(sqlite3_open(source.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
        PRAGMA journal_mode=WAL;
        PRAGMA wal_autocheckpoint=0;
        CREATE TABLE items(uuid TEXT, flags INTEGER, type INTEGER, parent_id INTEGER, ordering INTEGER);
        CREATE TABLE apps(item_id INTEGER PRIMARY KEY, title TEXT, bundleid TEXT);
        CREATE TABLE groups(item_id INTEGER PRIMARY KEY, category_id INTEGER, title TEXT);
        INSERT INTO items(rowid,uuid,type,parent_id,ordering) VALUES
            (1,NULL,1,0,0),(2,NULL,3,1,0),(5,NULL,1,0,0),(6,NULL,3,5,0),
            (100,NULL,3,1,1),(110,NULL,3,1,2),
            (11,NULL,4,100,0),(12,'11111111-1111-1111-1111-111111111111',2,100,1),
            (13,NULL,4,100,2),(14,NULL,4,100,3),
            (15,NULL,3,12,0),(16,NULL,4,15,1),(17,NULL,4,15,0),
            (18,NULL,4,110,0),(19,NULL,4,6,0),(20,NULL,4,110,1);
        INSERT INTO apps(item_id,bundleid) VALUES
            (11,'a.old'),(13,'a.old'),(14,'f.out'),(16,'b.y'),(17,'b.x'),
            (18,'a.other'),(19,'ignore.backup'),(20,NULL);
        INSERT INTO groups VALUES (12,NULL,'工作');
        """
        precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        let beforeSource = try Data(contentsOf: source), beforeWAL = try Data(contentsOf: wal), beforeSHM = try Data(contentsOf: shm)
        let preview = try LPLegacyImportPreview.read(source, resolve: { $0 == "a.old" ? "a.new" : nil })
        let items = preview.layout.pages.map(\.items)
        precondition(items.count == 2 && items[0].count == 3 && items[1] == [.app("a.other")])
        precondition(items[0][0] == .app("a.new") && items[0][2] == .app("f.out"))
        guard case let .folder(folder) = items[0][1] else { fatalError("folder absent") }
        precondition(folder.id.uuidString.lowercased() == "11111111-1111-1111-1111-111111111111")
        precondition(folder.name == "工作" && folder.apps == ["b.x", "b.y"])
        precondition(preview.skippedDuplicateCount == 1 && preview.skippedUnidentifiedCount == 1)
        let afterSource = try Data(contentsOf: source), afterWAL = try Data(contentsOf: wal), afterSHM = try Data(contentsOf: shm)
        precondition(beforeSource == afterSource && beforeWAL == afterWAL && beforeSHM == afterSHM)
        let bad = dir.appendingPathComponent("bad")
        try Data("this is not SQLite".utf8).write(to: bad)
        do { _ = try LPLegacyImportPreview.read(bad); fatalError("invalid input accepted") }
        catch is LPLayoutError {}
        print("PASS ordering, folders, remapped app IDs, dedup, skip backup/orphan, WAL visibility, DB/WAL/SHM unchanged, corrupt input rejected")
    }
}
