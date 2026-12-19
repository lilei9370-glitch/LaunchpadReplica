import Foundation

@main
struct LayoutTests {
    static var checks = 0
    static func expect(_ condition: Bool, _ message: String) {
        checks += 1
        precondition(condition, message)
    }
    static func rejects(_ data: Data, _ message: String) {
        do { _ = try LPLayout.decode(data); expect(false, message) }
        catch { expect(true, message) }
    }
    static func main() throws {
        var l = LPLayout()
        l.syncAvailable(["a", "b", "c", "d", "b"])
        expect(l.allAppIDs.count == 4, "dedup scan")
        let id = l.createFolder("b", over: "c")!
        expect(l.renameFolder(id, name: "  工具  "), "folder name")
        expect(!l.renameFolder(id, name: "  "), "empty folder name")
        expect(l.moveApp("d", into: id, at: 1), "add app")
        expect(l.moveWithinFolder(id, app: "b", to: 0), "folder ordering")
        guard case let .folder(f) = l.pages[0].items[1] else { fatalError("folder missing") }
        expect(f.name == "工具" && f.apps == ["b", "c", "d"], "folder state")
        expect(l.moveAppOut("d", from: id, toPage: 1, index: 0), "detach to next page")
        expect(l.moveAppOut("b", from: id, toPage: 0, index: 1), "detach and dissolve")
        expect(l.pages == [LPPage(items: [.app("a"), .app("b"), .app("c")]), LPPage(items: [.app("d")])], "dissolve position")
        expect(l.move(.app("a"), near: .app("c"), after: true), "stable-key reorder")
        expect(l.pages[0].items == [.app("b"), .app("c"), .app("a")], "forward reorder")
        l.setHidden("d", true)
        expect(l.visiblePages(available: ["a","b","c","d"])[1].items.isEmpty, "hide")
        let first = l
        _ = l.visiblePages(available: ["a","c"])
        expect(first == l && l.allAppIDs.contains("d"), "ejection leaves layout alone")
        l.setHidden("d", false)
        expect(l.visiblePages(available: ["a","b","c","d"])[1].items == [.app("d")], "restore")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let file = tmp.appendingPathComponent("new/layout.json")
        try l.save(to: file)
        expect(try LPLayout.load(from: file) == l, "atomic disk roundtrip")
        l.setHidden("a", true)
        try l.save(to: file)
        expect(try LPLayout.load(from: file) == l, "atomic replacement, hidden survives")
        let encoded = try l.makeJSON()
        expect(String(decoding: encoded, as: UTF8.self).contains("bundleID"), "wire format")
        let plist = try PropertyListEncoder().encode(l)
        expect(try LPLayout.decode(plist) == l, "plist roundtrip")
        let preview = try LPLayout().previewImport(encoded, mode: .replace, available: ["b"])
        expect(preview.unavailable == ["a","c","d"] && preview.introduced.count == 4, "dry-run unavailable")
        var existing = LPLayout(); existing.syncAvailable(["b","x"])
        let merged = try existing.previewImport(encoded, mode: .mergeMissing, available: ["a","b","c","d","x"])
        expect(existing.allAppIDs == ["b","x"] && merged.candidate.allAppIDs == ["a","b","c","d","x"], "nonmutating preview and merge dedup")
        expect(merged.candidate.hidden == ["a"], "merge hidden new app only")
        rejects(Data(#"{"version":2,"pages":[{"items":[]}]}"#.utf8), "unsupported version")
        rejects(Data(#"{"version":1,"pages":[{"items":[{"type":"app","bundleID":"a"},{"type":"app","bundleID":"a"}]}]}"#.utf8), "duplicate")
        rejects(Data(#"{"version":1,"pages":[{"items":[{"type":"launch","bundleID":"a"}]}]}"#.utf8), "unrecognized type")
        rejects(Data(repeating: 1, count: LPLayout.maxImportBytes + 1), "bounded read")
        var full = LPLayout()
        full.syncAvailable((0..<71).map(String.init))
        expect(full.move(.app("0"), toPage: 1, index: 0), "cross-page move")
        expect(full.pages[2].items == [.app("69"),.app("70")], "overflow cascades; no drops")
        expect(full.allAppIDs.count == 71, "no duplicate or lost apps")
        full.removeUninstalled("35")
        expect(!full.allAppIDs.contains("35"), "explicit remove")
        var old = LPLayout.migratingLegacy(order: ["/Applications/A.app", "/Volumes/ExampleDisk/Apps/External.app"], hiddenPaths: ["/Volumes/ExampleDisk/Apps/External.app"]) { $0.hasPrefix("/Applications") ? "id.a" : nil }
        let oldWire = try old.makeJSON()
        expect(try LPLayout.decode(oldWire) == old, "unresolved migration saved")
        old.resolveLegacyPaths { $0.hasPrefix("/Volumes") ? "id.external" : nil }
        old.syncAvailable(["id.a", "id.external"])
        expect(old.pages[0].items == [.app("id.a"), .app("id.external")] && old.hidden == ["id.external"], "remount resolves both slot and hidden")
        old.setHidden("id.external", false)
        expect(old.visiblePages(available: ["id.a","id.external"])[0].items.count == 2, "unhidden on remount")
        var grouped = LPLayout()
        let allIDs = (0..<129).map(String.init)
        grouped.syncAvailable(allIDs)
        let firstGroup = grouped.createFolder("1",over:"0")!
        for k in 2...13 {
            expect(grouped.moveApp(String(k),into:firstGroup,at:k), "append member without disturbing order")
        }
        grouped.setHidden("14",true)
        expect(grouped.pages.map { $0.items.count } == [22,35,35,24],"reproduce stored sparse first page after forming a large folder")
        let all = Set(allIDs)
        let beforePacked = try grouped.makeJSON()
        let visibleLinear = grouped.visiblePages(available:all).flatMap(\.items)
        let packed = grouped.packedVisiblePages(available:all)
        expect(packed.map{$0.items.count} == [35,35,35,10],"fill every nonfinal screen with up to 35 visible entries")
        expect(packed.flatMap(\.items)==visibleLinear && packed[0].items.contains(.app("35")) &&
             !packed.flatMap(\.items).contains(.app("14")),"previous next page flows into first in exact order without hidden item")
        let absent = all.subtracting(["3","5","22","40","87"])
        let ejected = grouped.packedVisiblePages(available:absent)
        expect(ejected[0].items.count == 35 && ejected[0].items[0].appIDs.count == 12,"pack available apps and visible folder members while SSD missing")
        let reloaded = try LPLayout.decode(beforePacked)
        expect(try grouped.makeJSON() == beforePacked && reloaded.packedVisiblePages(available:all)==packed &&
             grouped.packedVisiblePages(available:all)==packed && grouped.hidden==["14"],"no migration or rewrite; remount restores projection and hidden order")
        var projectedCross = grouped
        let visibleBoundary = packed[1].items.first!.key
        expect(projectedCross.move(.app("20"),near:visibleBoundary,after:true), "cross-page move by packed stable ID")
        expect(projectedCross.packedVisiblePages(available:all)[1].items.first!.key == .app("20"),"edge drop really lands on requested packed page despite saved page boundaries")
        var dissolve=LPLayout(); dissolve.syncAvailable(["x","y"])
        let dissolved=dissolve.createFolder("y",over:"x")!
        expect(dissolve.moveAppOut("y",from:dissolved,after:.folder(dissolved)), "last folder tile can anchor drag-out even as it dissolves")
        expect(dissolve.packedVisiblePages(available:["x","y"])[0].items == [.app("x"),.app("y")],"dissolving folder preserves surviving icons and order")
        print("PASS: \(checks) layout checks")
    }
}
