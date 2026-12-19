import Foundation

@main struct IntegrationTests {
    static func check(_ value: @autoclosure () -> Bool, _ name: String) {
        guard value() else { FileHandle.standardError.write(Data("FAIL \(name)\n".utf8)); exit(1) }
        print("PASS \(name)")
    }
    static func makeApp(_ root: URL, _ name: String, _ id: String) throws {
        let c = root.appendingPathComponent(name + ".app/Contents")
        let bin = c.appendingPathComponent("MacOS/mock")
        try FileManager.default.createDirectory(at: bin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: bin)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: bin.path)
        let p: [String: String] = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL", "CFBundleExecutable": "mock"]
        try PropertyListSerialization.data(fromPropertyList: p, format: .xml, options: 0).write(to: c.appendingPathComponent("Info.plist"))
    }
    static func main() throws {
        let fm = FileManager.default
        let test = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: test) }
        let internalRoot = test.appendingPathComponent("system")
        let externalRoot = test.appendingPathComponent("external")
        let away = test.appendingPathComponent("external-away")
        try makeApp(internalRoot, "地图", "test.maps")
        try makeApp(externalRoot, "地图副本", "test.maps")
        try makeApp(externalRoot, "录音", "test.audio")
        let roots = [internalRoot.path, externalRoot.path]
        let full = AppCatalog.read(roots: roots, safariFallback: false)
        check(full.count == 2 && full.first(where: { $0.id == "bundle:test.maps" })?.url.path.hasPrefix(internalRoot.path) == true, "stable identity dedup and internal precedence")
        let plist = internalRoot.appendingPathComponent("地图.app/Contents/Info.plist")
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -2700)], ofItemAtPath: plist.path)
        let updated = AppCatalog.read(roots: roots, safariFallback: false)
        check(full.map(\.id) == updated.map(\.id) && full != updated, "same-path app update changes icon revision without changing identity")
        let map = "bundle:test.maps", audio = "bundle:test.audio"
        var l = LPLayout()
        l.syncAvailable(full.map(\.id))
        guard let fid = l.createFolder(audio, over: map, name: "旅行") else { exit(2) }
        let initial = l
        try fm.moveItem(at: externalRoot, to: away)
        let absent = AppCatalog.read(roots: roots, safariFallback: false)
        l.syncAvailable(absent.map(\.id))
        let visible = l.visiblePages(available: Set(absent.map(\.id)))
        check(l == initial && visible.flatMap(\.items).flatMap(\.appIDs) == [map], "external fixture absent: projection hides item without mutating folder")
        let local = test.appendingPathComponent("layout.json")
        try l.save(to: local)
        l = try LPLayout.load(from: local)
        try fm.moveItem(at: away, to: externalRoot)
        let back = AppCatalog.read(roots: roots, safariFallback: false)
        l.syncAvailable(back.map(\.id))
        check(l == initial && l.visiblePages(available: Set(back.map(\.id))).flatMap(\.items).flatMap(\.appIDs) == [map,audio], "restart and remount recover same folder and order")
        check(l.renameFolder(fid, name: "新名字"), "first class folder operation")
        l.setHidden(audio, true)
        try l.save(to: local)
        let restarted = try LPLayout.load(from: local)
        check(restarted.hidden.contains(audio) && restarted.allAppIDs.contains(audio), "hidden remains persisted without losing application identity")
        let key = LauncherSearch.code("地图")
        check(LauncherSearch.matches(name: "地图", id: "test.maps", code: key, query: "ditu"), "Chinese full pinyin search")
        check(LauncherSearch.matches(name: "地图", id: "test.maps", code: key, query: "dt"), "Chinese initial search")
        check(LauncherSearch.matches(name: "地图", id: "test.maps", code: key, query: "test.maps"), "bundle identifier search")
        let system = AppCatalog.read()
        let safari = system.filter { $0.id == "bundle:com.apple.Safari" }
        check(safari.count == 1, "on this Mac Safari is found exactly once")
        let byID = Dictionary(uniqueKeysWithValues: system.map { ($0.id,$0) })
        let expected = ["com.apple.calculator":"计算器","com.apple.ActivityMonitor":"活动监视器",
                        "com.apple.iCal":"日历","com.apple.apps.launcher":"App",
                        "com.apple.Safari":"Safari浏览器","com.apple.AppStore":"App Store",
                        "com.apple.systempreferences":"系统设置"]
        for (id,name) in expected.sorted(by:{$0.key < $1.key}) {
            check(byID["bundle:"+id]?.name == name && !name.hasSuffix(".app"),"official simplified-Chinese title for \(id)")
        }
        let monitor = byID["bundle:com.apple.ActivityMonitor"]!
        let pinyin = LauncherSearch.code(monitor.name)
        for q in ["活动监视器","Activity Monitor","huodongjianshiqi","hdjsq"] {
            check(LauncherSearch.matches(name:monitor.name,id:monitor.id,code:pinyin,query:q,englishAlias:monitor.englishAlias),
                  "localized system title still matched by \(q)")
        }
        let oldSort = system.sorted { left,right in
            let cmp = left.originalName.localizedStandardCompare(right.originalName)
            return cmp == .orderedSame ? left.id < right.id : cmp == .orderedAscending
        }
        check(oldSort.map(\.id) == system.map(\.id),"new and persisted app order not sorted by the translated title")
        try makeApp(internalRoot,"English Calculator", "com.apple.calculator")
        let spoof = internalRoot.appendingPathComponent("English Calculator.app")
        let strings = spoof.appendingPathComponent("Contents/Resources/zh_CN.lproj/InfoPlist.strings")
        try fm.createDirectory(at:strings.deletingLastPathComponent(),withIntermediateDirectories:true)
        try PropertyListSerialization.data(fromPropertyList:["CFBundleName":"不要混同系统App"],format:.binary,options:0).write(to:strings)
        let personal = AppCatalog.item(at:spoof)!
        check(personal.name == personal.originalName && personal.englishAlias == nil && personal.canonicalPath == spoof.resolvingSymlinksInPath().path,
              "even a spoofed Apple ID and a Chinese resource outside system roots do not trigger the new localization")
        check(AppCatalog.simplifiedName(in:Bundle(url:spoof)!) == "不要混同系统App",
              "an absent localized display key falls back to the official localized bundle-name key")
        try makeApp(externalRoot,"Only English", "test.only-english")
        let en = externalRoot.appendingPathComponent("Only English.app")
        let enStrings = en.appendingPathComponent("Contents/Resources/en.lproj/InfoPlist.strings")
        try fm.createDirectory(at:enStrings.deletingLastPathComponent(),withIntermediateDirectories:true)
        try PropertyListSerialization.data(fromPropertyList:["CFBundleName":"Other name"],format:.binary,options:0).write(to:enStrings)
        check(AppCatalog.simplifiedName(in:Bundle(url:en)!) == nil,"no Simplified Chinese preserves the prior label, not Foundation fallback")
        print("Localized catalog and search checks passed; no UI/login/Dock changes.")
    }
}
