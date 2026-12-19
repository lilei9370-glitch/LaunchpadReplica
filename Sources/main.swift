import AppKit
import Carbon
import CoreServices
import UniformTypeIdentifiers
import QuartzCore
import ServiceManagement
import Darwin
final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    weak var launcher: Launcher?
    override func cancelOperation(_ sender: Any?) { launcher?.handleEscape() }
    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        if event.type == .keyDown, launcher?.browseArrow(event) == true { return true }
        return super.performKeyEquivalent(with:event)
    }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown,
           (firstResponder as? NSTextView)?.hasMarkedText() != true,
           launcher?.handleKey(event) == true { return }
        super.sendEvent(event)
    }
}
final class Backdrop: NSVisualEffectView {
    weak var owner: Launcher?
    private var lastScroll: TimeInterval = 0
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private var leftGesture: (start: NSPoint, furthest: CGFloat, count: Int)?
    override func mouseDown(with event: NSEvent) {
        leftGesture = (convert(event.locationInWindow, from: nil), 0, event.clickCount)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let gesture = leftGesture else { return }
        let point = convert(event.locationInWindow, from: nil)
        let travel = hypot(point.x-gesture.start.x, point.y-gesture.start.y)
        leftGesture?.furthest = max(gesture.furthest,travel)
    }
    override func mouseUp(with event: NSEvent) {
        guard let gesture = leftGesture else { return }
        leftGesture = nil
        owner?.handleBackdropRelease(from:gesture.start, to:convert(event.locationInWindow, from:nil),
                                     furthest:gesture.furthest, count:gesture.count)
    }
    override func rightMouseDown(with event: NSEvent) { owner?.showHiddenMenu(event, in: self) }
    override func scrollWheel(with event: NSEvent) {
        let now = Date.timeIntervalSinceReferenceDate
        let delta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) ? event.scrollingDeltaY : event.scrollingDeltaX
        if event.modifierFlags.contains(.control) { owner?.adjustGap(delta); return }
        guard abs(delta) > (event.hasPreciseScrollingDeltas ? 0.5 : 0.1), now - lastScroll > 0.25 else { return }
        lastScroll = now
        if delta > 0 { owner?.previous() } else { owner?.nextPage() }
    }
}
/// Calm translucent fill, matching the collapsed folder icon; it never steals hits.
final class FolderCard: NSView {
    private static let radius:CGFloat=22
    static let fill=NSColor(white:1,alpha:0.17)

    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer=true
        layer?.backgroundColor=Self.fill.cgColor
        layer?.cornerRadius=Self.radius
    }
    required init?(coder:NSCoder) { super.init(coder:coder) }
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
    func contains(_ point:NSPoint) -> Bool {
        // 'frame' is in our backdrop's coordinates, as are click and drag points.
        guard frame.contains(point) else { return false }
        return NSBezierPath(roundedRect:frame,xRadius:Self.radius,yRadius:Self.radius).contains(point)
    }
}
final class FolderDropCue:NSView {
    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer=true
        layer?.backgroundColor=FolderCard.fill.cgColor
        layer?.cornerRadius=min(15,frame.width*0.24)
        layer?.borderWidth=1
        layer?.borderColor=NSColor(white:1,alpha:0.22).cgColor
    }
    required init?(coder:NSCoder) { super.init(coder:coder) }
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
}
final class Tile: NSButton {
    weak var owner: Launcher?
    var representedPath: String?; var contentKey = ""
    var nominalInputFrame = NSRect.zero
    var iconPoints=0
    private var folderOutline:FolderDropCue?
    func showFolderOutline(_ show: Bool) {
        folderOutline?.removeFromSuperview(); folderOutline=nil
        guard show, let parent=superview, let cell else { return }
        let imageRect=cell.imageRect(forBounds:bounds)
        guard !imageRect.isEmpty else { return }
        let titleRect=cell.titleRect(forBounds:bounds)
        let imageSide=max(imageRect.width,imageRect.height)
        let labelGap=abs(imageRect.midY-titleRect.midY)-(imageSide+titleRect.height)/2
        let pad=titleRect.isEmpty ? 6 : max(0,min(6,labelGap-0.5))
        let side=imageSide+2*pad
        let square=NSRect(x:imageRect.midX-side/2,y:imageRect.midY-side/2,width:side,height:side)
        // Match the real AppKit icon, not the button's title or its invisible grid slot.
        // A sibling behind the tile may extend a few points outside the tile without clipping.
        let cue=FolderDropCue(frame:convert(square,to:parent))
        parent.addSubview(cue,positioned:.below,relativeTo:self)
        folderOutline=cue
    }
    private var downPoint = NSPoint.zero
    private var dragging = false
    override func mouseDown(with event: NSEvent) { downPoint = event.locationInWindow; dragging = false }
    override func mouseDragged(with event: NSEvent) {
        let p = event.locationInWindow
        if !dragging && hypot(p.x - downPoint.x, p.y - downPoint.y) > 8 { dragging = true; owner?.startDrag(self, from: downPoint) }
        if dragging { owner?.updateDrag(self, at: p) }
    }
    override func rightMouseDown(with event: NSEvent) { owner?.showHideMenu(event, in: self) }
    override func mouseUp(with event: NSEvent) {
        if dragging { owner?.finishDrag(self, at: event.locationInWindow) } else { owner?.openApp(self) }
        dragging = false
    }
}
final class Launcher: NSObject, NSApplicationDelegate, NSSearchFieldDelegate {
    struct VisibleItem {
        let key: LPEntry.Key
        let name: String
        let app: AppEntry?
        let folder: LPFolder?
        var token: String { switch key { case let .app(id): return id; case let .folder(id): return "folder:" + id.uuidString } }
    }
    var window: OverlayWindow!
    var background: Backdrop!
    var search: NSSearchField!
    private lazy var gapScale: CGFloat = {
        let value = UserDefaults.standard.double(forKey: "gapScale")
        return value > 0 && value.isFinite ? CGFloat(value) : 1.0
    }()
    private lazy var layoutURL: URL = {
        let folder = Bundle.main.bundleIdentifier ?? "org.launchpadreplica.app"
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            .appendingPathComponent(folder).appendingPathComponent("layout.json")
    }()
    private var extraRoots = LauncherFolderSources.load(.standard)
    private var layout = LPLayout()
    private var saveBlocked = false
    private var entries: [AppEntry] = []
    private var byID: [String: AppEntry] = [:]
    private var queryKeys: [String: String] = [:]
    private var appQueryKeys: [String: String] = [:]
    private var indexingSearch = false
    private var catalogVersion = 0
    private var filtered: [VisibleItem] = []
    private var pageSlices: [[Int]] = [[]]
    private var page = 0
    private let perPage = LPLayout.capacity
    private var activeFolder: UUID?
    private var folderReturnPage = 0
    private var hotkey: LauncherHotKey?
    private var hotkeyError: OSStatus?
    private var explicitlyTrashed = Set<String>()
    private var watcher: LauncherDirectoryWatcher?
    private var hasInitialCatalog = false
    private var refreshPendingAfterInitial = false
    private var terminating = false
    private var refresh: DispatchWorkItem?
    private var generation = 0
    private let reader = DispatchQueue(label:"launcher.search-and-import",qos:.userInitiated)
    private let catalogReader = DispatchQueue(label:"launcher.catalog",qos:.userInitiated)
    private var pendingCatalog: (generation: Int, entries: [AppEntry], aliases: [String: String])?
    private var disposeWindowWork: DispatchWorkItem?
    private var exitWork: DispatchWorkItem?
    private var isDismissed = false
    private var visitsInFlight = 0
    private var pendingTrashFlush = false
    private var residentOptIn: Bool { UserDefaults.standard.bool(forKey: "keepResident") }
    private var policy: LauncherVisitPolicy { LauncherVisitPolicy(resident: residentOptIn) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let startup = policy.startup(backgroundEvent: LauncherEntry.startInBackground())
        if startup == .exit { NSApp.terminate(nil); return }
        NSApp.setActivationPolicy(.accessory)
        // Keep Cmd+A local to the field editor and avoid an eager process-wide AppKit menu.
        if FileManager.default.fileExists(atPath: layoutURL.path) {
            do { layout = try LPLayout.load(from: layoutURL) }
            catch { saveBlocked = true; NSLog("Layout rejected, leaving existing file intact: %@", String(describing: error)) }
        }
        if policy.usesCarbon {
            hotkeyError = registerShortcut(LauncherShortcut.read(.standard))
        }
        scheduleRefresh(delay:0, submitBeforeWindow:true)
        if startup == .open { present() }
        startWatching()
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didWakeNotification] {
            nc.addObserver(self, selector: #selector(volumeChanged(_:)), name: name, object: nil)
        }
    }
    private func registerShortcut(_ binding: LauncherShortcut) -> OSStatus? {
        if hotkey == nil {
            hotkey = LauncherHotKey { [weak self] in
                guard NSApp.modalWindow == nil else { return }
                self?.toggle()
            }
        }
        guard let code = hotkey?.register(keyCode: binding.keyCode, modifiers: binding.modifiers) else {
            return OSStatus(eventNotHandledErr)
        }
        return code == noErr ? nil : code
    }
    func buildWindow() {
        let frame = targetScreen()?.frame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        window = OverlayWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.launcher = self
        window.isOpaque = false; window.backgroundColor = .clear; window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        background = Backdrop(frame: NSRect(origin: .zero, size: frame.size)); background.owner = self
        background.appearance = NSAppearance(named: .darkAqua)
        background.material = .hudWindow; background.blendingMode = .behindWindow
        background.state = .active; background.autoresizingMask = [.width, .height]; window.contentView = background
        search = NSSearchField(frame: .zero); search.placeholderString = "搜索应用"; search.delegate = self
        background.addSubview(search)
    }
    private func targetScreen() -> NSScreen? {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
    }
    private func startWatching() {
        guard !terminating else { return }
        if watcher == nil {
            watcher = LauncherDirectoryWatcher(notice: { [weak self] notice in
                guard let self, !self.terminating else { return }
                if case .topology = notice { self.startWatching() }
                // Always take a second snapshot after successful registration: a
                // directory event could have landed between first scan and start.
                self.requestObservedRefresh(delay:0.15)
            })
        }
        let roots = extraRoots
        watcher?.start { LauncherFolderSources.scanRoots(extra: roots) }
    }
    private func requestObservedRefresh(delay:TimeInterval) {
        guard !terminating else { return }
        guard hasInitialCatalog else { refreshPendingAfterInitial = true; return }
        scheduleRefresh(delay:delay)
    }
    @objc func volumeChanged(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.terminating else { return }
            self.startWatching(); self.requestObservedRefresh(delay:0.15)
        }
    }
    func scheduleRefresh(delay: TimeInterval = 0.35, submitBeforeWindow:Bool = false) {
        guard !terminating else { return }
        refresh?.cancel(); generation += 1
        let now = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == now else { return }
            let prefix = "legacy-path:"
            let migrated = self.layout.allAppIDs.union(self.layout.hidden).compactMap {
                $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : nil
            }
            let sources = self.extraRoots
            self.catalogReader.async { [weak self] in
                // Publish one complete authorized inventory, independent of watcher readiness.
                let roots = LauncherFolderSources.scanRoots(extra: sources)
                let entries = AppCatalog.read(roots:roots)
                let known = Set(entries.map(\.id))
                var aliases = Dictionary(entries.flatMap { [($0.url.path, $0.id), ($0.canonicalPath, $0.id)] },
                                         uniquingKeysWith: { left, _ in left })
                let allowedRoots = AppCatalog.canonicalRoots(roots)
                for path in Set(migrated) where aliases[path] == nil {
                    let url = URL(fileURLWithPath: path)
                    if let id = aliases[url.resolvingSymlinksInPath().path] {
                        aliases[path] = id
                    } else if let entry = AppCatalog.item(at: url, allowedRoots: allowedRoots), known.contains(entry.id) {
                        aliases[path] = entry.id
                    }
                }
                let snapshot = aliases
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.terminating, self.generation == now else { return }
                    self.hasInitialCatalog = true
                    if self.dragTile != nil { self.pendingCatalog = (now, entries, snapshot) }
                    else { self.applyCatalog(entries, aliases: snapshot) }
                    if self.refreshPendingAfterInitial {
                        self.refreshPendingAfterInitial = false
                        self.scheduleRefresh(delay:0.15)
                    }
                }
            }
        }
        refresh = work
        // Start the initial background scan before window construction occupies the main run loop.
        // Positive delays remain cancellable/debounced exactly as before.
        if submitBeforeWindow && delay == 0 { work.perform() }
        else { DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work) }
    }
    func applicationWillTerminate(_ notification: Notification) {
        terminating = true
        refresh?.cancel(); exitWork?.cancel(); disposeWindowWork?.cancel()
        watcher?.stop()
        if !queryKeys.isEmpty || !appQueryKeys.isEmpty { LauncherSearch.persistReadings() }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
    private func applyCatalog(_ scanned: [AppEntry], aliases: [String: String]) {
        // A transient empty enumeration never erases an established inventory.
        guard !scanned.isEmpty else {
            if pendingTrashFlush { pendingTrashFlush = false; operationFinished() }
            return
        }
        let oldEntries = entries
        let resolver: (String) -> String? = { aliases[$0] }
        let old = layout
        layout.resolveLegacyPaths(resolver)
        let foundIDs = Set(scanned.map(\.id))
        for id in explicitlyTrashed where !foundIDs.contains(id) { layout.removeUninstalled(id) }
        explicitlyTrashed.removeAll()
        if pendingTrashFlush { pendingTrashFlush = false; operationFinished() }
        layout.syncAvailable(scanned.map(\.id))
        guard oldEntries != scanned || old != layout else { return }
        entries = scanned
        byID = Dictionary(uniqueKeysWithValues: scanned.map { ($0.id, $0) })
        if oldEntries != scanned {
            catalogVersion += 1; indexingSearch = false
            appQueryKeys.removeAll(keepingCapacity: true)
        }
        queryKeys.removeAll(keepingCapacity: true)
        if old != layout { persist() }
        applyFilter(resetPage: false)
    }
    private func persist() {
        guard !saveBlocked else { return }
        do { try layout.save(to: layoutURL) }
        catch { NSLog("Could not save local layout: %@", String(describing: error)) }
    }
    private func currentFolder(_ id: UUID) -> LPFolder? {
        for p in layout.pages { for i in p.items { if case let .folder(f) = i, f.id == id { return f } } }
        return nil
    }
    private func makeItem(_ entry: LPEntry) -> VisibleItem? {
        switch entry {
        case let .app(id):
            guard let app = byID[id] else { return nil }
            return VisibleItem(key: entry.key, name: app.name, app: app, folder: nil)
        case let .folder(f): return VisibleItem(key: entry.key, name: f.name, app: nil, folder: f)
        }
    }
    private var keyword: String { search?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    private func matches(_ item: VisibleItem, _ q: String) -> Bool {
        let terms: String
        if item.folder != nil {
            terms = queryKeys[item.token] ?? LauncherSearch.code(item.name)
            queryKeys[item.token] = terms
        } else { terms = appQueryKeys[item.token] ?? "" }
        return LauncherSearch.matches(name:item.name,id:item.app?.id ?? "",code:terms,query:q,englishAlias:item.app?.englishAlias)
    }
    private func prepareSearchIfNeeded(_ query: String) {
        guard !query.isEmpty, query.utf8.allSatisfy({ $0 < 128 }), !entries.isEmpty, appQueryKeys.isEmpty, !indexingSearch else { return }
        indexingSearch = true
        let catalog = entries, version = catalogVersion
        reader.async { [weak self] in
            let indexed = Dictionary(uniqueKeysWithValues: catalog.map { ($0.id, LauncherSearch.code($0.name)) })
            LauncherSearch.persistReadings()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.catalogVersion == version else { return }
                self.appQueryKeys = indexed; self.indexingSearch = false
                if !self.keyword.isEmpty, self.dragTile == nil { self.applyFilter(resetPage: false) }
            }
        }
    }
    func applyFilter(resetPage: Bool = true) {
        let available = Set(byID.keys)
        let visible = layout.packedVisiblePages(available: available)
        let q = keyword
        var pages: [[VisibleItem]]
        if !q.isEmpty {
            prepareSearchIfNeeded(q)
            let apps = entries.compactMap { layout.hidden.contains($0.id) ? nil : makeItem(.app($0.id)) }
            let folders = visible.flatMap(\.items).compactMap { entry -> VisibleItem? in
                if case .folder = entry { return makeItem(entry) }; return nil
            }
            pages = paginate((apps + folders).filter { matches($0, q) })
        } else if let id = activeFolder, let f = currentFolder(id) {
            pages = paginate(f.apps.compactMap { layout.hidden.contains($0) ? nil : makeItem(.app($0)) })
        } else {
            activeFolder = nil
            pages = visible.map { $0.items.compactMap(makeItem) }
        }
        if pages.isEmpty { pages = [[]] }
        let last = pages.lastIndex(where: { !$0.isEmpty }) ?? 0
        pages = Array(pages.prefix(last + 1))
        filtered = []
        pageSlices = pages.map { list in
            let start = filtered.count
            filtered.append(contentsOf: list)
            return Array(start..<filtered.count)
        }
        page = resetPage ? 0 : min(page, pageSlices.count - 1)
        if window?.isVisible == true { render() }
    }
    private func paginate(_ items: [VisibleItem]) -> [[VisibleItem]] {
        stride(from: 0, to: items.count, by: perPage).map { start in
            Array(items[start..<min(start + perPage, items.count)])
        }
    }
    private func append(_ menu: NSMenu, _ title: String, _ action: Selector, _ payload: Any? = nil) {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self; i.representedObject = payload; menu.addItem(i)
    }
    func showHideMenu(_ event: NSEvent, in tile: Tile) {
        guard filtered.indices.contains(tile.tag) else { return }
        let entry = filtered[tile.tag], menu = NSMenu()
        if let app = entry.app {
            append(menu, "隐藏 " + entry.name, #selector(hideItem(_:)), app.id)
            if LauncherTrashSafety.plan(app) != nil {
                menu.addItem(.separator())
                append(menu, "移到废纸篓…", #selector(trashApp(_:)), app.id)
            }
        } else if let folder = entry.folder {
            append(menu, "重命名 " + entry.name, #selector(rename(_:)), folder.id.uuidString)
        }
        NSMenu.popUpContextMenu(menu, with: event, for: tile)
    }
    func showHiddenMenu(_ event: NSEvent, in view: NSView) {
        let menu = NSMenu()
        for entry in entries where layout.hidden.contains(entry.id) {
            append(menu, "恢复 " + entry.name, #selector(restoreItem(_:)), entry.id)
        }
        if menu.items.isEmpty { let i = NSMenuItem(title: "没有隐藏的应用", action: nil, keyEquivalent: ""); i.isEnabled = false; menu.addItem(i) }
        menu.addItem(.separator())
        append(menu, "导入布局…", #selector(importLayout(_:)))
        append(menu, "预览本机旧启动台布局…", #selector(importLegacy(_:)))
        append(menu, "导出布局…", #selector(exportLayout(_:)))
        menu.addItem(.separator())
        append(menu, "添加应用文件夹…", #selector(addSourceFolder(_:)))
        if !extraRoots.isEmpty { append(menu, "管理额外应用目录…", #selector(manageSourceFolders(_:))) }
        append(menu, "启动台设置…", #selector(settings(_:)))
        if let hotkeyError { let warning = NSMenuItem(title: "全局快捷键注册失败（\(hotkeyError)）", action: nil, keyEquivalent: ""); warning.isEnabled = false; menu.addItem(warning) }
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }
    @objc func hideItem(_ sender: NSMenuItem) { if let id = sender.representedObject as? String { layout.setHidden(id, true); persist(); applyFilter(resetPage: false) } }
    @objc func restoreItem(_ sender: NSMenuItem) { if let id = sender.representedObject as? String { layout.setHidden(id, false); persist(); applyFilter(resetPage: false) } }
    private func runningAt(_ plan: LauncherTrashSafety.Plan) -> Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path == plan.path.path
        }
    }
    @objc private func trashApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let available = byID[id],
              let planned = LauncherTrashSafety.plan(available) else { return }
        guard !runningAt(planned) else {
            NSAlert(error: LPLayoutError.invalid("先退出这个应用，再把它移到废纸篓。")).runModal(); return
        }
        let alert = NSAlert()
        alert.messageText = "将“\(available.name)”移到废纸篓？"
        alert.informativeText = "只移动下面这个应用本体，不删除设置、文档或其他副本。可从废纸篓恢复。\n" + planned.path.path
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "移到废纸篓").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        guard byID[id] == available, LauncherTrashSafety.plan(available) == planned, !runningAt(planned) else {
            NSAlert(error: LPLayoutError.invalid("应用在确认期间发生变化，未移动任何东西。")).runModal(); return
        }
        visitsInFlight += 1
        NSWorkspace.shared.recycle([planned.path]) { [weak self] moved, error in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if let error { NSAlert(error: error).runModal(); self.operationFinished(); return }
                guard moved.keys.contains(where: { $0.standardizedFileURL.path == planned.path.path }) else {
                    NSAlert(error: LPLayoutError.invalid("系统未确认应用已移到废纸篓，布局没有修改。")).runModal()
                    self.operationFinished(); return
                }
                self.explicitlyTrashed.insert(id)
                if self.pendingTrashFlush { self.operationFinished() }
                self.pendingTrashFlush = true
                self.scheduleRefresh(delay: 0)
            }
        }
    }
    @objc func rename(_ sender: NSMenuItem) {
        guard let s = sender.representedObject as? String, let id = UUID(uuidString: s), let folder = currentFolder(id) else { return }
        promptRename(folder)
    }
    @objc private func renameActive() { if let id = activeFolder, let folder = currentFolder(id) { promptRename(folder) } }
    private func promptRename(_ folder: LPFolder) {
        let alert = NSAlert(); alert.messageText = "重命名文件夹"
        let field = NSTextField(string: folder.name); field.frame.size.width = 220; alert.accessoryView = field
        alert.addButton(withTitle: "保存"); alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn && layout.renameFolder(folder.id, name: field.stringValue) {
            queryKeys.removeAll(); persist(); applyFilter(resetPage: false)
        }
    }
    @objc func importLayout(_ sender: Any?) {
        let panel = NSOpenPanel(); panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json, .propertyList]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try presentImport(try LPLayout.load(from: url)) }
        catch { NSAlert(error: error).runModal() }
    }
    private static func oldLayoutURL() -> URL? {
        let length = confstr(_CS_DARWIN_USER_DIR, nil, 0)
        guard length > 0, length < 4096 else { return nil }
        var path = [CChar](repeating: 0, count: length)
        let count = path.withUnsafeMutableBufferPointer { confstr(_CS_DARWIN_USER_DIR, $0.baseAddress, length) }
        guard count == length else { return nil }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
            .appendingPathComponent("com.apple.dock.launchpad/db/db", isDirectory: false)
    }
    @objc func importLegacy(_ sender: Any?) {
        guard let url = Self.oldLayoutURL(), FileManager.default.fileExists(atPath: url.path) else {
            NSAlert(error: LPLayoutError.invalid("这台 Mac 上没有找到可读的旧启动台数据库。")).runModal(); return
        }
        let ids = Dictionary(byID.keys.map { ($0.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        reader.async { [weak self] in
            let result = Result {
                try LPLegacyImportPreview.read(url) { bundle in
                    let key = "bundle:" + bundle
                    return ids[key.lowercased()] ?? key
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window?.isVisible == true else { return }
                do {
                    let preview = try result.get()
                    try self.presentImport(preview.layout, warnings: preview.warnings, preserveHidden: true)
                } catch { NSAlert(error: error).runModal() }
            }
        }
    }
    private func presentImport(_ imported: LPLayout, warnings: [String] = [], preserveHidden: Bool = false) throws {
        let data = try imported.makeJSON()
        let available = Set(byID.keys)
        let preview = try layout.previewImport(data, mode: .replace, available: available)
        let confirm = NSAlert()
        confirm.messageText = "预览：导入新布局"
        confirm.informativeText = "\(preview.candidate.pages.count) 页；新增 \(preview.introduced.count) 项，\(preview.unavailable.count) 项目前不在线。可替换布局或只合并目前缺少的应用。" +
            (warnings.isEmpty ? "" : "\n" + warnings.joined(separator: "\n"))
        confirm.addButton(withTitle: "取消"); confirm.addButton(withTitle: "合并缺少项"); confirm.addButton(withTitle: "替换布局")
        let result: LPLayout.ImportPreview
        switch confirm.runModal() {
        case .alertSecondButtonReturn: result = try layout.previewImport(data, mode: .mergeMissing, available: available)
        case .alertThirdButtonReturn: result = preview
        default: return
        }
        guard !saveBlocked else { throw LPLayoutError.invalid("现有布局无法读取，未覆盖原文件。") }
        let backup = layoutURL.deletingLastPathComponent().appendingPathComponent("layout.before-import-\(UUID().uuidString).json")
        try layout.save(to: backup)
        var next = result.candidate
        next.syncAvailable(entries.map(\.id))
        if preserveHidden { for id in layout.hidden { next.setHidden(id, true) } }
        try next.save(to: layoutURL)
        layout = next; activeFolder = nil; applyFilter()
    }
    @objc func exportLayout(_ sender: Any?) {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "启动台布局.json"; panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try guardSafeExport(url)
                try layout.save(to: url)
            } catch { NSAlert(error: error).runModal() }
        }
    }
    private func guardSafeExport(_ url: URL) throws {
        let file = url.resolvingSymlinksInPath().standardizedFileURL.path
        let dock = NSHomeDirectory() + "/Library/Application Support/Dock/"
        if file.contains("/com.apple.dock.launchpad/") || file.hasPrefix(dock) ||
            file.hasSuffix("/Library/Preferences/com.apple.dock.plist") ||
            file.hasSuffix("/Library/Preferences/com.apple.LaunchPad.plist") {
            throw LPLayoutError.invalid("不能将布局写到系统启动台或 Dock 的数据位置。")
        }
    }
    @objc private func addSourceFolder(_ sender: Any?) {
        guard extraRoots.count < LauncherFolderSources.maxCount else {
            NSAlert(error: LPLayoutError.invalid("最多添加 8 个额外应用目录。")).runModal(); return
        }
        let picker = NSOpenPanel()
        picker.title = "添加应用文件夹"
        picker.message = "只扫描你选的文件夹。磁盘未连接或系统没有授予访问权限时，会保留布局。"
        picker.prompt = "添加目录"
        picker.canChooseDirectories = true; picker.canChooseFiles = false
        picker.canCreateDirectories = false; picker.allowsMultipleSelection = false
        guard picker.runModal() == .OK, let selection = picker.url else { return }
        do {
            let root = try LauncherFolderSource(chosen: selection)
            guard !extraRoots.contains(where: { $0.lastKnownPath == root.lastKnownPath ||
                $0.resolve()?.path == root.lastKnownPath }) else { return }
            try updateExtraRoots(extraRoots + [root])
        } catch { NSAlert(error: error).runModal() }
    }

    @objc private func manageSourceFolders(_ sender: Any?) {
        guard !extraRoots.isEmpty else { return }
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 420, height: 28))
        for (index, root) in extraRoots.enumerated() {
            picker.addItem(withTitle: "\(index+1). " + root.lastKnownPath)
        }
        let alert = NSAlert()
        alert.messageText = "额外应用目录"
        alert.informativeText = "移除来源只停止扫描，不会删除文件或原有布局。"
        alert.accessoryView = picker
        alert.addButton(withTitle: "关闭")
        alert.addButton(withTitle: "移除选中的目录").hasDestructiveAction = true
        let result = alert.runModal()
        guard result == .alertSecondButtonReturn, extraRoots.indices.contains(picker.indexOfSelectedItem) else { return }
        var roots = extraRoots
        roots.remove(at: picker.indexOfSelectedItem)
        do { try updateExtraRoots(roots) }
        catch { NSAlert(error: error).runModal() }
    }

    private func updateExtraRoots(_ roots: [LauncherFolderSource]) throws {
        try LauncherFolderSources.save(roots, to: .standard)
        extraRoots = roots
        if dragTile != nil { cancelDrag() }
        pendingCatalog = nil
        startWatching()
        scheduleRefresh(delay: 0)
    }
    @objc func settings(_ sender: Any?) {
        let alert = NSAlert(); alert.messageText = "启动台设置"
        alert.informativeText = "默认打开才运行，关闭即退出。驻留才启用这里的全局快捷键；按需模式用 Dock 或外部启动快捷键。"
        let box = NSStackView(); box.orientation = .vertical; box.alignment = .leading; box.spacing = 10
        let shortcut = ShortcutCapture(current: LauncherShortcut.read(.standard), allowCapture: true)
        shortcut.widthAnchor.constraint(greaterThanOrEqualToConstant: 395).isActive = true
        shortcut.heightAnchor.constraint(greaterThanOrEqualToConstant: 55).isActive = true
        let residentCheck = NSButton(checkboxWithTitle: "关闭后仍在后台，使用启动台自己的快捷键", target: nil, action: nil)
        residentCheck.state = residentOptIn ? .on : .off
        let check = NSButton(checkboxWithTitle: "开机登录时自动在后台启动（需同时勾选上项）", target: nil, action: nil)
        let loginStatus = LauncherEntry.loginStatus
        let login = loginStatus == .enabled || loginStatus == .requiresApproval
        if loginStatus == .requiresApproval { alert.informativeText += " 当前登录项尚待系统设置批准；也可以在此关闭。" }
        check.state = login ? .on : .off
        box.addArrangedSubview(shortcut); box.addArrangedSubview(residentCheck); box.addArrangedSubview(check); alert.accessoryView = box
        alert.addButton(withTitle: "保存"); alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let new = shortcut.selection
        let chosenResident = residentCheck.state == .on, chosenLogin = check.state == .on
        if chosenLogin && !chosenResident {
            NSAlert(error: LPLayoutError.invalid("要登录时自启，请同时勾选后台运行；按需模式不注册登录项。")).runModal(); return
        }
        if chosenResident {
            if let error = registerShortcut(new) {
                if !residentOptIn { hotkey = nil }
                showHotkeyFailure(error); return
            }
        }
        if chosenLogin != login {
            do { try LauncherEntry.setLaunchAtLogin(chosenLogin) }
            catch {
                if !residentOptIn { hotkey = nil }
                else { _ = registerShortcut(LauncherShortcut.read(.standard)) }
                NSAlert(error: error).runModal(); return
            }
        }
        UserDefaults.standard.set(chosenResident, forKey: "keepResident")
        new.save(to: .standard)
        hotkeyError = nil
        if !chosenResident { hotkey = nil }
    }
    private func showHotkeyFailure(_ code: OSStatus) {
        let failure = NSAlert()
        failure.messageText = "快捷键不可用"
        failure.informativeText = "可能与系统或其他应用冲突（\(code)）。保留原快捷键，本次设置未保存。"
        failure.runModal()
    }
    func controlTextDidChange(_ obj: Notification) {
        if dragTile != nil { cancelDrag() }
        if !keyword.isEmpty { activeFolder = nil }
        applyFilter()
    }
    func handleEscape() {
        if dragTile != nil { cancelDrag(); return }
        if !keyword.isEmpty { search.stringValue = ""; applyFilter(); return }
        if activeFolder != nil { returnToMainGrid(); return }
        closeOverlay()
    }
    private func returnToMainGrid() {
        guard let id=activeFolder else { return }
        page=folderHome(id)?.page ?? folderReturnPage
        activeFolder=nil; applyFilter(resetPage:false)
        if window.isVisible { window.makeFirstResponder(search) }
    }
    func controlTextDidBeginEditing(_ notification: Notification) {
        (search.currentEditor() as? NSTextView)?.allowsUndo = true
    }
    func handleKey(_ event: NSEvent) -> Bool {
        if event.keyCode == 53 { handleEscape(); return true }
        if !search.isHidden, let editor = search.currentEditor(),
           let command = LauncherSearchEdit.command(event.charactersIgnoringModifiers,
                flags: event.modifierFlags, hasMarkedText: (editor as? NSTextView)?.hasMarkedText() == true) {
            command.apply(to: editor); return true
        }
        return browseArrow(event)
    }
    private func browse(_ direction:Int, editor:NSTextView? = nil) -> Bool {
        guard dragTile == nil, NSApp.modalWindow == nil, !isDismissed, pageSlices.count > 1,
              search.stringValue.isEmpty,
              editor?.hasMarkedText() != true, editor?.string.isEmpty != false,
              (window.firstResponder as? NSTextView)?.hasMarkedText() != true,
              (search.currentEditor() as? NSTextView)?.string.isEmpty != false else { return false }
        if direction < 0 { previous() } else { nextPage() }
        return true
    }
    func browseArrow(_ event:NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command,.option,.control,.shift]).isEmpty else { return false }
        let ch = event.charactersIgnoringModifiers
        if event.keyCode == 123 || ch == "\u{f702}" { return browse(-1) }
        if event.keyCode == 124 || ch == "\u{f703}" { return browse(1) }
        return false
    }
    func control(_ control:NSControl, textView:NSTextView, doCommandBy commandSelector:Selector) -> Bool {
        guard control === search else { return false }
        if let event=NSApp.currentEvent, event.type == .keyDown,
           !event.modifierFlags.intersection([.command,.option,.control,.shift]).isEmpty { return false }
        if commandSelector == #selector(NSResponder.moveLeft(_:)) { return browse(-1,editor:textView) }
        if commandSelector == #selector(NSResponder.moveRight(_:)) { return browse(1,editor:textView) }
        return false
    }
    func closeOverlay() {
        if dragTile != nil { cancelDrag() }
        window?.orderOut(nil)
        for tile in displayedTiles.values { tile.image = nil; tile.removeFromSuperview() }
        displayedTiles.removeAll(keepingCapacity: true)
        folderCard?.removeFromSuperview(); folderCard=nil
        activeFolder = nil
        disposeWindowWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.window?.isVisible == false else { return }
            // Drop the backing surface, backdrop effect and the search field after use.
            self.previousButton.removeFromSuperview(); self.nextButton.removeFromSuperview()
            self.pageLabel.removeFromSuperview(); self.folderTitle.removeFromSuperview()
            self.window?.contentView = nil
            self.window = nil; self.background = nil; self.search = nil
        }
        disposeWindowWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        isDismissed = true
        scheduleVisitExit()
    }
    private func operationFinished() {
        visitsInFlight = max(0, visitsInFlight - 1)
        if isDismissed { scheduleVisitExit() }
    }
    private func scheduleVisitExit() {
        exitWork?.cancel()
        guard isDismissed, !policy.resident else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isDismissed else { return }
            if self.policy.mayExitAfterDismissal(windowVisible: self.window?.isVisible == true,
                                                  modalActive: NSApp.modalWindow != nil,
                                                  inFlight: self.visitsInFlight) {
                NSApp.terminate(nil)
            } else if NSApp.modalWindow != nil {
                self.scheduleVisitExit()
            }
            // Completion handlers reschedule once an explicit file/app operation finishes.
        }
        exitWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: work)
    }
    @objc func toggle() { if window?.isVisible == true { closeOverlay() } else { present() } }
    func present() {
        exitWork?.cancel(); exitWork = nil; isDismissed = false
        disposeWindowWork?.cancel(); disposeWindowWork = nil
        if window == nil { buildWindow() }
        if let screen = targetScreen() { window.setFrame(screen.frame, display: false) }
        search.stringValue = ""; activeFolder = nil
        applyFilter()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        render(); window.makeFirstResponder(search)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { present() }; return false
    }
    private lazy var previousButton = NSButton(title: "‹", target: self, action: #selector(previous))
    private lazy var nextButton = NSButton(title: "›", target: self, action: #selector(nextPage))
    private lazy var pageLabel = NSTextField(labelWithString: "")
    private lazy var folderTitle = NSButton(title: "", target: self, action: #selector(renameActive))
    private var displayedTiles: [String: Tile] = [:]
    private var blankGrid = NSRect.null
    private var folderCard:FolderCard?
    func handleBackdropRelease(from start: NSPoint, to end: NSPoint, furthest: CGFloat, count: Int) {
        guard dragTile == nil else { return }
        if let card=folderCard, activeFolder != nil,
           max(furthest,hypot(end.x-start.x,end.y-start.y)) <= 7 {
            if !card.contains(start), !card.contains(end) { returnToMainGrid() }
            return
        }
        switch LauncherBackdropGesture.action(start:start,end:end,furthest:furthest,clickCount:count,within:blankGrid) {
        case .none: break
        case .dismiss: closeOverlay()
        case .previous: previous()
        case .next: nextPage()
        }
    }

    private typealias Grid = (pager:CGFloat, frames:[NSRect], iconPoints:Int, maxGap:CGFloat)
    private func grid() -> Grid {
        activeFolder == nil ? mainGrid() : folderGeometry().grid
    }
    private func mainGrid() -> Grid {
        let w = background.bounds.width, h = background.bounds.height
        let cols = 7, rows = 5
        let pagerY = max(h * 0.07, ((window.screen ?? targetScreen()).map { $0.visibleFrame.minY - $0.frame.minY } ?? 0) + 6)
        let availableH = max(1.0, h - 110.0 - (pagerY + 40.0))
        let metric=LauncherGridMetric.resolve(gap:gapScale,limitWidth:max(1,w-20)/CGFloat(cols),
                                             limitHeight:availableH/CGFloat(rows))
        let cellW=metric.width, cellH=metric.height
        let tileH=min(cellH,CGFloat(metric.icon+LauncherGridMetric.labelAllowance))
        let startX = (w - cellW * CGFloat(cols))/2
        let gridBottom = pagerY + 40.0 + (availableH - cellH * CGFloat(rows))/2
        return (pagerY, (0..<perPage).map { i in
            NSRect(x: startX + CGFloat(i % cols)*cellW,
                   y: gridBottom + CGFloat(rows - 1 - i/cols)*cellH + (cellH - tileH)/2,
                   width: cellW, height: tileH)
        },metric.icon,metric.maxGap)
    }
    private func folderGeometry() -> (card:NSRect,title:NSRect,grid:Grid) {
        let bounds=background.bounds
        // Use the longest page, not the current page or the number of visible
        // buttons during a drag. The card never jumps or shrinks mid-gesture.
        let count=max(1,pageSlices.map(\.count).max() ?? 1)
        let columns=min(7,count), rows=(count+columns-1)/columns
        let dock=(window.screen ?? targetScreen()).map { $0.visibleFrame.minY-$0.frame.minY } ?? 0
        let safeBottom=max(30,dock+18), safeTop=bounds.maxY-36
        let outerMargin:CGFloat=30, padding:CGFloat=18, chrome:CGFloat=98
        let usableWidth=max(1,bounds.width-2*outerMargin)
        let usableHeight=max(1,safeTop-safeBottom)
        let metric=LauncherGridMetric.resolve(gap:gapScale,limitWidth:(usableWidth-2*padding)/CGFloat(columns),
                                             limitHeight:(usableHeight-chrome)/CGFloat(rows))
        let cellW=metric.width, cellH=metric.height
        let width=min(usableWidth,max(320,CGFloat(columns)*cellW+2*padding))
        let height=min(usableHeight,CGFloat(rows)*cellH+chrome)
        let bottom=max(safeBottom,min(bounds.midY-height/2,safeTop-height))
        let card=NSRect(x:bounds.midX-width/2,y:bottom,width:width,height:height)
        let titleWidth=min(300,width-2*padding)
        let title=NSRect(x:bounds.midX-titleWidth/2,y:card.maxY-43,width:titleWidth,height:28)
        let startX=bounds.midX-CGFloat(columns)*cellW/2
        let tileHeight=min(cellH,CGFloat(metric.icon+LauncherGridMetric.labelAllowance))
        let frames=(0..<count).map { i in
            NSRect(x:startX+CGFloat(i%columns)*cellW,
                   y:card.minY+48+CGFloat(rows-1-i/columns)*cellH+(cellH-tileHeight)/2,
                   width:cellW,height:tileHeight)
        }
        return (card,title,(card.minY+13,frames,metric.icon,metric.maxGap))
    }
    private func tileThumbnail(_ url: URL, points: Int) -> NSImage {
        autoreleasepool {
            let source = NSWorkspace.shared.icon(forFile: url.path)
            return LauncherIconThumbnail.make(source, points: points)
        }
    }
    private func makeFolderIcon(_ folder:LPFolder, points:Int) -> NSImage {
        let size=NSSize(width:points,height:points)
        let scale=CGFloat(points)/CGFloat(LauncherGridMetric.baseIcon)
        let appIcons=folder.apps.prefix(9).compactMap{byID[$0]}.map{tileThumbnail($0.url,points:Int(ceil(16*scale)))}
        return NSImage(size:size,flipped:false) { rect in
            FolderCard.fill.setFill()
            NSBezierPath(roundedRect:rect.insetBy(dx:2*scale,dy:2*scale),xRadius:13*scale,yRadius:13*scale).fill()
            for (i,icon) in appIcons.enumerated() {
                icon.draw(in:NSRect(x:rect.minX+CGFloat(9+(i%3)*19)*scale,y:rect.minY+CGFloat(47-(i/3)*19)*scale,
                                   width:16*scale,height:16*scale),from:.zero,operation:.sourceOver,fraction:1)
            }
            return true
        }
    }
    private func tileContentKey(_ item: VisibleItem) -> String {
        if let app = item.app { return item.name + "|" + app.url.path + "|" + app.iconRevision }
        return item.name + "|" + (item.folder?.apps.prefix(9).compactMap { id in
            byID[id].map { id + ":" + $0.iconRevision }
        }.joined(separator: "|") ?? "")
    }
    func render(animated: Bool = false) {
        guard let background else { return }
        let w=background.bounds.width, h=background.bounds.height
        let folder=activeFolder.flatMap(currentFolder)
        let panel=folder == nil ? nil : folderGeometry()
        let geometry=panel?.grid ?? mainGrid()
        let points=geometry.iconPoints
        blankGrid=LauncherBlankClick.gridBounds(slots:geometry.frames,minimumTileWidth:CGFloat(points+24))
        if let panel {
            if let card=folderCard { card.frame=panel.card }
            else {
                let card=FolderCard(frame:panel.card)
                background.addSubview(card,positioned:.below,relativeTo:nil)
                folderCard=card
            }
        } else { folderCard?.removeFromSuperview(); folderCard=nil }
        search.frame = NSRect(x: (w - 300)/2, y: h - 90, width: 300, height: 28)
        search.isHidden = folder != nil
        if folderTitle.superview == nil { background.addSubview(folderTitle); folderTitle.isBordered = false }
        folderTitle.title = folder?.name ?? ""
        folderTitle.frame = panel?.title ?? search.frame; folderTitle.isHidden = folder == nil
        if folder != nil { folderTitle.attributedTitle = NSAttributedString(string: folderTitle.title, attributes: [.foregroundColor: NSColor.white, .font: NSFont.boldSystemFont(ofSize: 17)]) }
        let raw = pageSlices.indices.contains(page) ? pageSlices[page] : []
        var projected = raw
        if let source = dragSource {
            projected.removeAll { $0 == source }
            if let placement = dragInsertion, let targetPosition = projected.firstIndex(of: placement.index) {
                projected.insert(source, at: targetPosition + (placement.after ? 1 : 0))
            } else if dragStartPage == page, raw.contains(source) {
                projected.insert(source, at: min(raw.firstIndex(of: source) ?? 0, projected.count))
            }
        }
        // Release images not visible on the next page before creating their replacements.
        // Both operations occur during the same synchronous render transaction.
        do {
            let nextKeys = Set(projected.prefix(perPage).filter { $0 != dragSource && filtered.indices.contains($0) }.map { filtered[$0].token })
            let stale = displayedTiles.keys.filter { !nextKeys.contains($0) }
            for key in stale {
                guard let tile = displayedTiles.removeValue(forKey: key), tile !== dragTile else { continue }
                tile.image = nil; tile.removeFromSuperview()
            }
        }
        var retained: [String: Tile] = [:], moves: [(Tile, NSRect)] = []
        for (offset, index) in projected.prefix(perPage).enumerated() where index != dragSource {
            guard filtered.indices.contains(index) else { continue }
            let item = filtered[index], key = item.token, slot = geometry.frames[offset], content = tileContentKey(item)
            let tile = displayedTiles[key] ?? Tile(frame: slot)
            let isNewTile = tile.superview == nil
            if isNewTile {
                tile.isBordered = false; tile.imagePosition = .imageAbove; tile.imageScaling = .scaleProportionallyDown
                tile.owner = self
            }
            let changedContent=tile.contentKey != content
            if changedContent || tile.iconPoints != points {
                // Do not hold the old representation while decoding a newly sized one.
                tile.image=nil
                if let app=item.app { tile.image=tileThumbnail(app.url,points:points) }
                else if let folder=item.folder { tile.image=makeFolderIcon(folder,points:points) }
                tile.iconPoints=points
            }
            if changedContent {
                tile.attributedTitle=NSAttributedString(string:item.name,
                    attributes:[.foregroundColor:NSColor.white,.font:NSFont.systemFont(ofSize:13)])
                tile.contentKey=content
            }
            tile.tag = index; tile.representedPath = key; retained[key] = tile
            tile.nominalInputFrame = slot
            let frame = LauncherCompactTile.visualFrame(in: slot, nativeWidth: tile.cell?.cellSize.width ?? slot.width)
            if isNewTile {
                // Size before attachment: don't transiently allocate a full-slot native backing.
                tile.frame = frame
                if let dragTile { background.addSubview(tile, positioned: .below, relativeTo: dragTile) }
                else { background.addSubview(tile) }
            } else if tile.frame != frame { moves.append((tile,frame)) }
        }
        for (key,tile) in displayedTiles where retained[key] == nil && tile !== dragTile {
            tile.image = nil; tile.removeFromSuperview()
        }
        displayedTiles = retained
        if animated && !moves.isEmpty {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                for (tile,frame) in moves {
                    if tile.frame.size != frame.size { tile.frame = frame }
                    else { tile.animator().setFrameOrigin(frame.origin) }
                }
            }
        } else { for (tile,frame) in moves { tile.frame = frame } }
        if previousButton.superview == nil {
            pageLabel.alignment = .center; pageLabel.textColor = .white
            for view in [previousButton, pageLabel, nextButton] as [NSView] { background.addSubview(view) }
        }
        previousButton.frame = NSRect(x: w/2 - 90, y: geometry.pager, width: 35, height: 28)
        pageLabel.frame = NSRect(x: w/2 - 50, y: geometry.pager + 4, width: 100, height: 20)
        nextButton.frame = NSRect(x: w/2 + 55, y: geometry.pager, width: 35, height: 28)
        previousButton.isEnabled = dragTile == nil && page > 0
        nextButton.isEnabled = dragTile == nil && page+1 < pageSlices.count
        pageLabel.stringValue = "\(page + 1) / \(pageSlices.count)"
    }
    func adjustGap(_ delta: CGFloat) {
        guard dragTile == nil, background != nil, delta.isFinite, delta != 0 else { return }
        let maximum=grid().maxGap
        let bounded=min(maximum,max(0.65,gapScale))
        let proposed=min(maximum,max(0.65,bounded+max(-0.08,min(0.08,delta*0.0025))))
        guard proposed != gapScale else { return }
        gapScale=proposed
        UserDefaults.standard.set(Double(gapScale), forKey: "gapScale")
        render()
    }
    var dragTile: Tile?
    private var dragSource: Int?
    private var dragInsertion: LauncherDragIntent.Insertion?
    private var reorderHover: (placement: LauncherDragIntent.Insertion, anchor: NSPoint)?
    private var reorderWork: DispatchWorkItem?
    private var dragOffset = NSPoint.zero
    private var dragLocation = NSPoint.zero
    private var dragStartPage = 0
    // Only view state changes before mouse-up. Keep the immutable member identity across
    // rebuilding filtered for the parent grid; Escape returns to the very same folder page.
    private var liftedMember: (id:UUID, folderPage:Int, parentPage:Int, end:LPEntry.Key)?
    private var edgeDidTurn = false
    private lazy var dragHint:NSTextField = {
        let label=NSTextField(labelWithString:"")
        label.alignment = .center; label.textColor = .white; label.font = .systemFont(ofSize:13)
        return label
    }()
    private func showDragHint(_ label:String?) {
        guard let label else { dragHint.removeFromSuperview(); return }
        if dragHint.superview == nil { background.addSubview(dragHint, positioned:.below,relativeTo:dragTile) }
        dragHint.stringValue=label
        let y=folderCard.map { $0.frame.minY-24 } ?? grid().pager-24
        dragHint.frame=NSRect(x:background.bounds.midX-245,y:max(0,y),width:490,height:20)
    }
    private var edgeDirection = 0
    private var edgeWork: DispatchWorkItem?
    private var folderWork: DispatchWorkItem?
    private var folderCandidate: Tile?
    private var folderArmed = false
    func startDrag(_ tile: Tile, from point: NSPoint) {
        guard dragTile == nil, keyword.isEmpty, filtered.indices.contains(tile.tag) else { return }
        let key = filtered[tile.tag].token
        guard displayedTiles[key] === tile else { return }
        // A floating tile is no longer a grid tile: it cannot hover itself or leave an
        // emptied image in the reuse cache when the drag ends without an intervening render.
        displayedTiles.removeValue(forKey: key)
        dragStartPage = page; dragSource = tile.tag; dragInsertion = nil; dragTile = tile
        let local = background.convert(point, from: nil)
        dragOffset = NSPoint(x: local.x - tile.frame.minX, y: local.y - tile.frame.minY)
        background.addSubview(tile, positioned: .above, relativeTo: nil)
        if activeFolder != nil { showDragHint("拖到文件夹图标区域外，可移回启动台") }
    }
    private func clearFolderHover() {
        folderWork?.cancel(); folderWork = nil
        folderCandidate?.showFolderOutline(false)
        folderArmed = false; folderCandidate = nil
    }
    private func hoverFolder(_ tile: Tile?) {
        guard let tile, activeFolder == nil, liftedMember == nil, let source = dragSource, filtered[source].app != nil else { clearFolderHover(); return }
        guard folderCandidate !== tile else { return }
        clearFolderHover(); folderCandidate = tile
        let work = DispatchWorkItem { [weak self, weak tile] in
            guard let self, let tile, self.folderCandidate === tile, self.dragTile != nil else { return }
            self.folderArmed = true
            tile.showFolderOutline(true)
        }
        folderWork = work; DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
    }
    private func turnDragPage(_ direction:Int) {
        guard !edgeDidTurn, let tile=dragTile else { return }
        let next=page+direction
        guard pageSlices.indices.contains(next) else { return }
        clearFolderHover(); clearReorderHover()
        edgeDidTurn = true; page=next
        let boundary = direction > 0 ? pageSlices[next].first : pageSlices[next].last
        let after = liftedMember == nil && (direction > 0 ? dragStartPage < next : dragStartPage <= next)
        dragInsertion=boundary.map { LauncherDragIntent.Insertion(index:$0,after:after) }
        render()
        tile.setFrameOrigin(NSPoint(x:dragLocation.x-dragOffset.x,y:dragLocation.y-dragOffset.y))
    }
    private func hoverEdge(_ direction:Int) {
        guard edgeDirection != direction else { return }
        edgeWork?.cancel(); edgeWork=nil; edgeDirection=direction; edgeDidTurn=false
        guard direction != 0, pageSlices.indices.contains(page+direction) else { return }
        let work=DispatchWorkItem { [weak self] in
            guard let self, self.edgeDirection == direction else { return }
            self.turnDragPage(direction)
        }
        edgeWork=work; DispatchQueue.main.asyncAfter(deadline:.now()+0.48,execute:work)
    }
    private func dragPageDirection(_ p:NSPoint, frames:[NSRect]) -> Int {
        if previousButton.frame.insetBy(dx:-7,dy:-7).contains(p) { return -1 }
        if nextButton.frame.insetBy(dx:-7,dy:-7).contains(p) { return 1 }
        guard activeFolder == nil, frames.count >= 7 else { return 0 }
        // The outer margin belongs to paging, never the first or last app itself.
        // On a wide display the pointer can enter this zone far before the display bezel.
        let left=max(34,min(frames[0].midX-62,frames[0].maxX-1))
        let right=min(background.bounds.width-34,max(frames[6].midX+62,frames[6].minX+1))
        return p.x < left ? -1 : (p.x > right ? 1 : 0)
    }
    private func liftFromFolder(at p:NSPoint) {
        guard let card=folderCard, !card.contains(p), let id=activeFolder,
              let source=dragSource, filtered.indices.contains(source),
              let home=folderHome(id), filtered[source].app != nil else { return }
        let member=filtered[source]
        liftedMember=(id,page,home.page,home.lastKey)
        clearReorderHover(); clearFolderHover(); hoverEdge(0)
        activeFolder=nil; dragSource=nil; dragInsertion=nil; page=home.page; dragStartPage=home.page
        applyFilter(resetPage:false)
        // The member is not in the stored top-level layout yet. Append just its identity
        // to the view table for the floating preview, not to any committed page.
        dragSource=filtered.count; filtered.append(member)
        render(); showDragHint("松开可移到此处，按 Esc 取消")
    }
    private func clearReorderHover() {
        reorderWork?.cancel(); reorderWork = nil; reorderHover = nil
    }
    private func showDragInsertion(_ placement: LauncherDragIntent.Insertion?, animated: Bool) {
        guard placement != dragInsertion else { return }
        dragInsertion = placement
        render(animated:animated)
    }
    private func hoverReorder(_ placement: LauncherDragIntent.Insertion, at p: NSPoint, releasing: Bool) {
        if releasing {
            clearReorderHover()
            showDragInsertion(placement,animated:false)
            return
        }
        if dragInsertion == placement { clearReorderHover(); return }
        if let previous = reorderHover, previous.placement == placement,
           hypot(p.x-previous.anchor.x,p.y-previous.anchor.y) <= 6 { return }
        clearReorderHover()
        reorderHover = (placement,p)
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.dragTile != nil, self.reorderHover?.placement == placement else { return }
            self.showDragInsertion(placement,animated:true)
        }
        reorderWork = work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.18,execute:work)
    }
    private func positionDrag(_ tile: Tile, at p: NSPoint, releasing: Bool) {
        tile.setFrameOrigin(NSPoint(x:p.x-dragOffset.x,y:p.y-dragOffset.y))
        liftFromFolder(at:p)
        let geometry=grid()
        let direction=dragPageDirection(p,frames:geometry.frames)
        hoverEdge(direction)
        if direction != 0 && (edgeDidTurn || pageSlices.indices.contains(page+direction)) {
            clearFolderHover(); clearReorderHover()
            // A deliberate drop in the margin need not wait for the hover timer.
            // If a dwell already changed the page, mouse-up must not page a second time.
            if releasing { turnDragPage(direction) }
            return
        }
        if liftedMember != nil && p.y < geometry.pager+33 { clearFolderHover(); clearReorderHover(); return }
        let raw = pageSlices[page]
        guard let zone = LauncherDragIntent.zone(at:p,in:geometry.frames.prefix(raw.count),iconPoints:geometry.iconPoints), let source = dragSource else {
            clearFolderHover(); clearReorderHover()
            return
        }
        let slot: Int
        let after: Bool
        switch zone {
        case let .center(index):
            slot = index
            after = source < raw[index]
            if activeFolder == nil, liftedMember == nil, filtered[source].app != nil, raw[index] != source {
                // A quick center drop after changing pages places the app at this slot;
                // only a deliberate armed hover creates or joins a folder.
                if releasing, page != dragStartPage, !folderArmed {
                    clearFolderHover(); hoverReorder(.init(index:raw[index],after:after),at:p,releasing:true); return
                }
                clearReorderHover()
                // An insertion preview may have moved the destination. Restore the
                // committed grid before showing folder feedback on its stable identity.
                showDragInsertion(nil,animated:false)
                hoverFolder(displayedTiles[filtered[raw[index]].token])
                return
            }
        case let .side(index, insertAfter):
            slot = index; after = insertAfter
        }
        clearFolderHover()
        if raw[slot] == source {
            clearReorderHover()
            showDragInsertion(nil,animated:false)
        } else {
            hoverReorder(LauncherDragIntent.Insertion(index:raw[slot],after:after),at:p,releasing:releasing)
        }
    }
    func updateDrag(_ tile: Tile, at point: NSPoint) {
        guard dragTile === tile else { return }
        dragLocation = background.convert(point,from:nil)
        positionDrag(tile,at:dragLocation,releasing:false)
    }
    private func resetDrag() {
        clearFolderHover(); clearReorderHover(); hoverEdge(0)
        if let tile = dragTile { tile.image = nil; tile.removeFromSuperview() }
        dragTile = nil; dragSource = nil; dragInsertion = nil; liftedMember=nil
        showDragHint(nil)
    }
    private func flushPendingCatalog() {
        if let pendingCatalog {
            self.pendingCatalog = nil
            if pendingCatalog.generation == generation { applyCatalog(pendingCatalog.entries, aliases: pendingCatalog.aliases) }
        }
    }
    private func cancelDrag() {
        let lift=liftedMember
        resetDrag()
        if let lift { activeFolder=lift.id; page=lift.folderPage; applyFilter(resetPage:false) }
        else { page=dragStartPage }
        render(); flushPendingCatalog()
    }
    private func folderHome(_ id: UUID) -> (page: Int, lastKey: LPEntry.Key)? {
        let pages = layout.packedVisiblePages(available:Set(byID.keys))
        guard !pages.isEmpty else { return nil }
        let page = pages.firstIndex { $0.items.contains { $0.key == .folder(id) } } ?? min(folderReturnPage,pages.count-1)
        guard let last = pages[page].items.last else { return nil }
        return (page,last.key)
    }
    private func folderDrop(_ src: VisibleItem, _ dst: VisibleItem) -> Bool {
        guard let app = src.app, src.key != dst.key else { return false }
        if let target = dst.app { return layout.createFolder(app.id, over: target.id) != nil }
        if let folder = dst.folder { return layout.moveApp(app.id, into: folder.id, at: currentFolder(folder.id)?.apps.count ?? 0) }
        return false
    }
    func finishDrag(_ tile: Tile, at point: NSPoint) {
        guard dragTile === tile else { return }
        dragLocation = background.convert(point,from:nil)
        positionDrag(tile,at:dragLocation,releasing:true)
        guard let source=dragSource, filtered.indices.contains(source) else { cancelDrag(); return }
        let src = filtered[source]
        let lift=liftedMember
        let placement = dragInsertion
        let target = placement.flatMap { filtered.indices.contains($0.index) ? filtered[$0.index] : nil }
        let holdingFolderCenter = folderCandidate != nil
        let hovered = folderArmed ? folderCandidate.flatMap { filtered.indices.contains($0.tag) ? filtered[$0.tag] : nil } : nil
        let samePage = dragStartPage == page
        let shouldInsertAfter = placement?.after ?? false
        resetDrag()
        var changed = false
        if let lift, let app=src.app {
            let footer = dragLocation.y < grid().pager + 33 && dragPageDirection(dragLocation,frames:grid().frames)==0
            if footer && page == lift.parentPage { changed=layout.moveAppOut(app.id,from:lift.id,after:lift.end) }
            else if let target {
                changed=layout.moveAppOut(app.id,from:lift.id,near:target.key,after:shouldInsertAfter)
            } else { changed=layout.moveAppOut(app.id,from:lift.id,after:.folder(lift.id)) }
            if !changed { activeFolder=lift.id; page=lift.folderPage }
        } else if let id = activeFolder, let app = src.app, let f = currentFolder(id) {
            if let dst = target?.app, dst.id != app.id, let i = f.apps.firstIndex(of: dst.id), let old = f.apps.firstIndex(of: app.id) {
                changed = layout.moveWithinFolder(id, app: app.id, to: i - (old < i ? 1 : 0) + (shouldInsertAfter ? 1 : 0))
            }
        } else if let hovered, folderDrop(src, hovered) { changed = true }
        else if let target, target.key != src.key { changed = layout.move(src.key, near: target.key, after: shouldInsertAfter) }
        else if !holdingFolderCenter && !samePage,
                let index = pageSlices[page].first(where: { $0 != source }), filtered.indices.contains(index) {
            changed = layout.move(src.key,near:filtered[index].key,after:dragStartPage < page)
        }
        if changed { persist() }
        applyFilter(resetPage: false); flushPendingCatalog()
    }
    @objc func previous() { if dragTile == nil && page > 0 { page -= 1; render() } }
    @objc func nextPage() { if dragTile == nil && page+1 < pageSlices.count { page += 1; render() } }
    @objc func openApp(_ sender: NSButton) {
        guard filtered.indices.contains(sender.tag) else { return }
        let item = filtered[sender.tag]
        if let folder = item.folder {
            folderReturnPage = page; activeFolder = folder.id; search.stringValue = ""; applyFilter(); return
        }
        if let app = item.app {
            visitsInFlight += 1
            closeOverlay()
            NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration()) { [weak self] _, error in
                DispatchQueue.main.async { [weak self] in
                    if let error { NSAlert(error: error).runModal() }
                    self?.operationFinished()
                }
            }
        }
    }
}
let app = NSApplication.shared
let delegate = Launcher()
app.delegate = delegate
app.run()
