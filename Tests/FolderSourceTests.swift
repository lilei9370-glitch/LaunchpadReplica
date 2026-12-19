import Foundation

@main struct FolderSourceTests {
    static func check(_ expr: Bool, _ label:String) {
        guard expr else { fputs("FAIL "+label+"\n",stderr);exit(1) }
        print("PASS "+label)
    }
    static func fixture(in dir:URL, name:String, id:String) throws -> URL {
        let app=dir.appendingPathComponent(name+".app")
        let bin=app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at:bin,withIntermediateDirectories:true)
        let data=try PropertyListSerialization.data(fromPropertyList:["CFBundleIdentifier":id,"CFBundleExecutable":"Fixture"],
                                                    format:.xml,options:0)
        try data.write(to:app.appendingPathComponent("Contents/Info.plist"))
        let exec=bin.appendingPathComponent("Fixture")
        try "#!/bin/sh\nexit 0\n".write(to:exec,atomically:true,encoding:.utf8)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:exec.path)
        return app
    }
    static func main() throws {
        let fm=FileManager.default
        let scratch=URL(fileURLWithPath:NSTemporaryDirectory(),isDirectory:true)
            .appendingPathComponent("launchpad-sources-"+UUID().uuidString)
        try fm.createDirectory(at:scratch,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:scratch) }
        let testDomain="org.launchpadreplica.tests."+UUID().uuidString
        let defaults=UserDefaults(suiteName:testDomain)!
        defer { defaults.removePersistentDomain(forName:testDomain) }
        let extra=scratch.appendingPathComponent("Portable Apps")
        let unchosen=scratch.appendingPathComponent("Unchosen")
        let outside=try fixture(in:unchosen,name:"Outside",id:"org.example.outside")
        let sample=try fixture(in:extra,name:"Portable",id:"org.example.portable")
        let link=extra.appendingPathComponent("Escaping link.app")
        try fm.createSymbolicLink(at:link,withDestinationURL:outside)
        let root=try LauncherFolderSource(chosen: extra)
        let fresh=LauncherFolderSources.load(defaults)
        check(fresh.isEmpty,"fresh defaults do not opt into any folder")
        check(!LauncherFolderSources.scanRoots(extra:fresh).contains{ $0.hasPrefix("/Volumes/") },"standard path list does not include any external volume")
        try LauncherFolderSources.save([root],to:defaults)
        let chosen=LauncherFolderSources.load(defaults)
        check(chosen==[root] && LauncherFolderSources.scanRoots(extra:chosen).contains(extra.resolvingSymlinksInPath().path),"chosen folder persists and resolves")
        check(AppCatalog.read(roots:[],safariFallback:false).isEmpty,"empty catalog request scans nothing")
        let apps=AppCatalog.read(roots:chosen.compactMap{$0.resolve()?.path},safariFallback:false)
        check(apps.map(\.id)==["bundle:org.example.portable"],"outside alias/symlink does not broaden user's opt-in root")
        check(LauncherTrashSafety.plan(apps[0])==nil,"folder opt-in does not grant a Trash action")
        do { _=try LauncherFolderSource(chosen:sample);check(false,"app incorrectly accepted as scan directory") }
        catch { check(true,"cannot select inside a package") }
        try fm.setAttributes([.posixPermissions:0o000],ofItemAtPath:extra.path)
        check(root.resolve()==nil,"unreadable chosen folder not forwarded to catalog")
        try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:extra.path)
        var layout=LPLayout()
        layout.syncAvailable(["bundle:org.example.portable","bundle:org.example.local"])
        let old=layout
        try fm.removeItem(at:extra)
        check(root.resolve()==nil,"missing folder stays offline; no implicit discovery of other disks")
        check(layout.packedVisiblePages(available:["bundle:org.example.local"]).flatMap(\.items).flatMap(\.appIDs)==["bundle:org.example.local"] && layout==old,"offline folder does not erase saved membership")
        _=try fixture(in:extra,name:"Portable",id:"org.example.portable")
        check(root.resolve()?.path==extra.resolvingSymlinksInPath().path,"same-volume restoration reopens authorized source")
        check(layout.packedVisiblePages(available:["bundle:org.example.portable","bundle:org.example.local"]).flatMap(\.items).flatMap(\.appIDs)==["bundle:org.example.portable","bundle:org.example.local"],"returning apps retain original order")
        try LauncherFolderSources.save([],to:defaults)
        check(LauncherFolderSources.load(defaults).isEmpty && layout==old,"forget folder does not delete app or recorded layout")
    }
}
