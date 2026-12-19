import Foundation
import Darwin

struct AppEntry: Equatable {
    let id: String
    let url: URL
    let originURL: URL
    let canonicalPath: String
    let name: String
    let originalName: String
    let englishAlias: String?
    let iconRevision: String
}
enum AppCatalog {
    static let safariLink = "/Applications/Safari.app"
    private static let systemAppRoot = "/System/Applications"
    private static let cryptexAppRoot = "/System/Cryptexes/App/System/Applications"
    private static let builtInRoots = [systemAppRoot,cryptexAppRoot].map {
        URL(fileURLWithPath:$0,isDirectory:true).resolvingSymlinksInPath().standardizedFileURL.path
    }
    private static let simplifiedChinese = Locale.Language(identifier:"zh-Hans-CN")
    // Explicit precedence: Apple's system bundles, local third-party copies,
    // user copies, supplemental Apple app volume, explicit external catalog.
    static let standardRoots = [
        systemAppRoot, "/Applications", NSHomeDirectory() + "/Applications",
        cryptexAppRoot
    ]
    static func read(roots: [String] = standardRoots, safariFallback: Bool = true) -> [AppEntry] {
        let fm = FileManager.default
        defer { LPBuiltinLabels.cache.flush() }
        let allowed = canonicalRoots(roots)
        var entries: [AppEntry] = [], canonical = Set<String>(), identities = Set<String>()
        func add(_ item: AppEntry) {
            guard !canonical.contains(item.canonicalPath), !identities.contains(item.id) else { return }
            canonical.insert(item.canonicalPath); identities.insert(item.id); entries.append(item)
        }
        for root in roots {
            // Finder/Foundation enumeration may omit restricted system App links,
            // even though the same path can be resolved explicitly.
            if safariFallback && root == "/Applications",
               let safari = item(at: URL(fileURLWithPath: safariLink), allowedRoots: allowed),
               safari.id == "bundle:com.apple.Safari" { add(safari) }
            guard let walker = fm.enumerator(at: URL(fileURLWithPath: root, isDirectory: true),
                includingPropertiesForKeys: [.isAliasFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in true }) else { continue }
            var apps: [URL] = []
            for case let url as URL in walker where url.pathExtension.caseInsensitiveCompare("app") == .orderedSame {
                walker.skipDescendants()
                apps.append(url)
            }
            // Do not let enumeration order select the visible duplicate.
            apps.sort {
                let a = $0.pathComponents.count, b = $1.pathComponents.count
                return a == b ? $0.path < $1.path : a < b
            }
            for url in apps { if let e = autoreleasepool(invoking:{item(at:url,allowedRoots:allowed)}) { add(e) } }
        }
        return entries.sorted {
            let c = $0.originalName.localizedStandardCompare($1.originalName)
            return c == .orderedSame ? $0.id < $1.id : c == .orderedAscending
        }
    }
    static func canonicalRoots(_ roots: [String]) -> [String] {
        roots.map { URL(fileURLWithPath:$0,isDirectory:true).resolvingSymlinksInPath().standardizedFileURL.path }
    }
    static func item(at url: URL, allowedRoots: [String]? = nil) -> AppEntry? {
        let fm = FileManager.default
        let values = try? url.resourceValues(forKeys: [.isAliasFileKey, .isSymbolicLinkKey])
        let alias = values?.isAliasFile == true && values?.isSymbolicLink != true
        guard let launch = alias ? try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting]) : url else { return nil }
        let canonical = launch.resolvingSymlinksInPath().standardizedFileURL
        let path = canonical.path
        if let allowedRoots, !allowedRoots.contains(where: { path.hasPrefix($0 + "/") }) { return nil }
        let contents = canonical.appendingPathComponent("Contents", isDirectory: true)
        let plist = contents.appendingPathComponent("Info.plist", isDirectory: false)
        guard let bytes = try? Data(contentsOf: plist),
              let info = (try? PropertyListSerialization.propertyList(from: bytes, options: [], format: nil)) as? [String: Any]
              else { return nil }
        let identifier = (info["CFBundleIdentifier"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        // Safari installed web apps are launch-services stubs with no Mach-O.
        // Passwords is an Apple .app whose bundle package type is XPC!.
        if !(identifier?.hasPrefix("com.apple.Safari.WebApp.") ?? false) {
            guard let exe = info["CFBundleExecutable"] as? String, !exe.isEmpty,
                  !exe.contains("/"), exe != ".", exe != "..",
                  fm.isExecutableFile(atPath: contents.appendingPathComponent("MacOS", isDirectory: true).appendingPathComponent(exe).path)
                  else { return nil }
        }
        let originalName = stripAppSuffix(fm.displayName(atPath:url.path))
        let localized = builtInChineseName(identifier:identifier,canonical:canonical)
        let english = localized == nil ? nil : [info["CFBundleDisplayName"],info["CFBundleName"],canonical.lastPathComponent]
            .compactMap { $0 as? String }.lazy.map(stripAppSuffix).first { !$0.isEmpty && $0 != localized }
        let name = localized ?? originalName
        let iconURLs = (info["CFBundleIconFile"] as? String).flatMap { icon -> [URL]? in
            guard !icon.isEmpty, icon != ".", icon != "..", !icon.contains("/") else { return nil }
            let resources = contents.appendingPathComponent("Resources", isDirectory: true)
            return [resources.appendingPathComponent(icon), resources.appendingPathComponent(icon + ".icns")]
        } ?? []
        let revision = ([canonical, contents, plist] + iconURLs).map { url -> String in
            let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return "\(vals?.contentModificationDate?.timeIntervalSince1970 ?? 0):\(vals?.fileSize ?? 0)"
        }.joined(separator: ",")
        return AppEntry(id: identifier.map { "bundle:" + $0 } ?? "path:" + path,
                        url:launch.standardizedFileURL,originURL:url.standardizedFileURL,canonicalPath:path,
                        name:name,originalName:originalName,englishAlias:english,iconRevision:revision)
    }
    private static func stripAppSuffix(_ name: String) -> String {
        name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
    private static func builtInChineseName(identifier: String?, canonical: URL) -> String? {
        // Bundle ID alone is not sufficient: personal apps may spoof it. Check
        // the canonical path against read-only macOS roots, including Cryptex.
        guard let id=identifier,id.hasPrefix("com.apple."),
              builtInRoots.contains(where:{ canonical.path.hasPrefix($0+"/") }) else { return nil }
        return LPBuiltinLabels.read(id,canonical) {
            guard let bundle=Bundle(url:canonical) else {return nil}
            return simplifiedName(in:bundle)
        }
    }
    static func simplifiedName(in bundle: Bundle) -> String? {
        // The explicit Foundation lookup handles .loctable and .strings alike.
        // If this bundle has no Simplified Chinese at all, Foundation can fall
        // back to its development language; keep the existing Finder name then.
        guard bundle.localizations.contains(where:{
            let code=$0.lowercased().replacingOccurrences(of:"_",with:"-")
            return code=="zh-cn" || code=="zh-sg" || code=="zh-hans" || code.hasPrefix("zh-hans-")
        }) else { return nil }
        let missing="__LaunchpadMissingLocalizedName__"
        for key in ["CFBundleDisplayName","CFBundleName"] {
            let value=bundle.localizedString(forKey:key,value:missing,table:"InfoPlist",
                                             localizations:[simplifiedChinese]).trimmingCharacters(in:.whitespacesAndNewlines)
            if !value.isEmpty && value != missing && value != key { return stripAppSuffix(value) }
        }
        return nil
    }
    // No removal from persisted identity lists when absent: a volume may be gone.
    static func migrate(_ saved: [String], against found: [AppEntry]) -> [String] {
        let paths = Dictionary(found.flatMap { [( $0.url.path, $0.id), ($0.canonicalPath, $0.id)] },
                               uniquingKeysWith: { first, _ in first })
        let ids = Set(found.map(\.id))
        var seen = Set<String>()
        return saved.compactMap { old in
            let id: String
            if old.hasPrefix("/") {
                let url = URL(fileURLWithPath: old)
                if let known = paths[old] ?? paths[url.resolvingSymlinksInPath().path] {
                    id = known
                } else if let legacy = item(at: url), ids.contains(legacy.id) {
                    id = legacy.id
                } else {
                    id = old // Retain unresolved paths so they can migrate when SSD reconnects.
                }
            } else { id = old }
            return seen.insert(id).inserted ? id : nil
        }
    }
}

/// Bounded, optional cache for derived strings. A miss never changes the source
/// algorithm. No launch URL or saved user layout is read from these files.
final class LPDerivedStrings: @unchecked Sendable {
    private let file:URL?,stamp:String
    private let lock=NSLock(),writer=NSLock()
    private var loaded=false,dirty=false
    private var entries=[String:String]()
    static var systemContext:String {
        ProcessInfo.processInfo.operatingSystemVersionString+"|"+Locale.current.identifier+"|"+Locale.preferredLanguages.joined(separator:",")
    }
    static func location(_ name:String)->URL? {
        guard let identifier=Bundle.main.bundleIdentifier,
              let dir=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask).first else {return nil}
        return dir.appendingPathComponent(identifier,isDirectory:true).appendingPathComponent("DerivedLookups",isDirectory:true).appendingPathComponent(name)
    }
    init(file:URL?,stamp:String) {self.file=file;self.stamp=stamp}
    // Detect accidental corruption of a successfully parsed plist, not an authenticity check.
    private static func integrity(_ data:Data)->String {
        String(data.reduce(UInt64(14695981039346656037)){($0 ^ UInt64($1)) &* 1099511628211},radix:16)
    }
    private func loadLocked() {
        guard !loaded else {return}; loaded=true
        guard let file,let attrs=try? FileManager.default.attributesOfItem(atPath:file.path),
              attrs[.type] as? FileAttributeType == .typeRegular,let size=attrs[.size] as? NSNumber,size.intValue<=2*1024*1024,
              let data=try? Data(contentsOf:file),let outer=(try? PropertyListSerialization.propertyList(from:data,options:[],format:nil)) as? [String:Any],
              outer["stamp"] as? String==stamp,let payload=outer["data"] as? Data,outer["integrity"] as? String == Self.integrity(payload),
              let values=(try? PropertyListSerialization.propertyList(from:payload,options:[],format:nil)) as? [String:String],values.count<=2048,
              values.allSatisfy({!$0.key.isEmpty && $0.key.utf8.count<=1024 && $0.value.utf8.count<=4096}) else{return}
        entries=values
    }
    func resolve(_ key:String,miss:()->String?)->String? {
        guard file != nil else{return miss()}
        lock.lock();loadLocked();let hit=entries[key];lock.unlock()
        if let hit {return hit}
        guard let value=miss() else {return nil}
        guard !key.isEmpty,key.utf8.count<=1024,value.utf8.count<=4096 else{return value}
        lock.lock()
        if entries.count>=2048 && entries[key]==nil {entries.removeAll(keepingCapacity:true)}
        entries[key]=value;dirty=true;lock.unlock();return value
    }
    func flush() {
        guard let file else{return}
        writer.lock();defer{writer.unlock()}
        lock.lock();guard dirty else{lock.unlock();return}
        let snapshot=entries;dirty=false;lock.unlock()
        do {
            let payload=try PropertyListSerialization.data(fromPropertyList:snapshot,format:.binary,options:0)
            let bytes=try PropertyListSerialization.data(fromPropertyList:["stamp":stamp,"data":payload,"integrity":Self.integrity(payload)],format:.binary,options:0)
            guard bytes.count<=2*1024*1024 else{return}
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            try bytes.write(to:file,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
        }catch{lock.lock();dirty=true;lock.unlock()}
    }
}
private enum LPBuiltinLabels {
    private static let root="/System/Applications"
    private static let volume:(device:dev_t?,stamp:String)={
        var fs=statfs(),s=stat()
        guard statfs(root,&fs)==0,(fs.f_flags & UInt32(MNT_RDONLY)) != 0,stat(root,&s)==0 else{return(nil,"writable")}
        return(s.st_dev,[String(s.st_dev),String(s.st_ino),String(s.st_mtimespec.tv_sec),String(s.st_mtimespec.tv_nsec)].joined(separator:":"))
    }()
    static let cache=LPDerivedStrings(file:LPDerivedStrings.location("SystemChineseNames-v1.plist"),stamp:"names1|zh-Hans-CN|"+LPDerivedStrings.systemContext+"|"+volume.stamp)
    static func read(_ id:String,_ canonical:URL,_ load:()->String?)->String? {
        // Skip independently updated Cryptex and all personal/SSD locations.
        guard let device=volume.device,canonical.path.hasPrefix(root+"/") else{return load()}
        var s=stat();guard stat(canonical.path,&s)==0,s.st_dev==device else{return load()}
        let key=[id,canonical.path,String(s.st_ino),String(s.st_mtimespec.tv_sec),String(s.st_mtimespec.tv_nsec)].joined(separator:"|")
        return cache.resolve(key,miss:load)
    }
}
