import Foundation
import CoreServices
import Darwin

/// Only an inexpensive epoch increment runs on callers' threads. Filesystem/API
/// calls and lifecycle of the native stream belong to a separate serial queue.
final class LauncherDirectoryWatcher: @unchecked Sendable {
    enum Notice { case ready, changed, topology }
    private final class Callback {
        weak var owner: LauncherDirectoryWatcher?
        let epoch: UInt64
        init(owner: LauncherDirectoryWatcher, epoch: UInt64) {
            self.owner = owner; self.epoch = epoch
        }
    }

    private let queue = DispatchQueue(label: "org.launchpadreplica.directory-watcher", qos:.utility)
    private let epochLock = NSLock()
    private var epoch: UInt64 = 0
    private var stopped = false
    private var stream: FSEventStreamRef?
    private var streamRunning = false
    private var callback: Callback?
    private var missingRootSources: [DispatchSourceFileSystemObject] = []
    private let notice: (Notice) -> Void
    private let beforeProbe: () -> Void

    init(beforeProbe: @escaping () -> Void = {}, notice: @escaping (Notice) -> Void) {
        self.beforeProbe = beforeProbe; self.notice = notice
    }
    func start(roots:[String]) { start { roots } }
    func start(roots: @escaping () -> [String]) {
        epochLock.lock()
        guard !stopped else { epochLock.unlock(); return }
        epoch &+= 1
        let token = epoch
        epochLock.unlock()
        queue.async { [self] in
            guard isCurrent(token) else { return }
            begin(roots:roots(),token:token)
        }
    }
    func stop() {
        epochLock.lock()
        guard !stopped else { epochLock.unlock(); return }
        stopped = true; epoch &+= 1
        epochLock.unlock()
        // Never wait for a kernel/filesystem path probe from shutdown or the UI.
        queue.async { [self] in tearDown() }
    }
    private func isCurrent(_ token:UInt64) -> Bool {
        epochLock.lock(); defer { epochLock.unlock() }
        return !stopped && token == epoch
    }
    private func post(_ signal:Notice, token:UInt64) {
        guard isCurrent(token) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isCurrent(token) else { return }
            self.notice(signal)
        }
    }
    private func tearDown() {
        dispatchPrecondition(condition:.onQueue(queue))
        for source in missingRootSources { source.cancel() }; missingRootSources.removeAll()
        if let stream {
            if streamRunning { FSEventStreamStop(stream) }
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        stream = nil; streamRunning = false; callback = nil
    }
    private func begin(roots:[String],token:UInt64) {
        dispatchPrecondition(condition:.onQueue(queue))
        tearDown()
        beforeProbe()
        guard isCurrent(token) else { return }
        let fm = FileManager.default
        let wanted = roots.filter { !$0.isEmpty }
        var online:[String] = []
        for root in wanted {
            guard isCurrent(token) else { tearDown(); return }
            if fm.fileExists(atPath:root) {
                online.append(URL(fileURLWithPath:root).resolvingSymlinksInPath().standardizedFileURL.path)
                continue
            }
            let parent = (root as NSString).deletingLastPathComponent
            let descriptor = Darwin.open(parent,O_EVTONLY)
            guard descriptor >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor:descriptor,eventMask:[.write,.rename,.delete],queue:queue)
            source.setEventHandler { [weak self, weak source] in
                guard let self, self.isCurrent(token) else { return }
                if source?.data.contains(.rename) == true || source?.data.contains(.delete) == true ||
                    FileManager.default.fileExists(atPath:root) {
                    self.post(.topology,token:token)
                }
            }
            source.setCancelHandler { Darwin.close(descriptor) }
            missingRootSources.append(source); source.resume()
        }
        guard isCurrent(token) else { tearDown(); return }
        if online.isEmpty {
            if !missingRootSources.isEmpty { post(.ready,token:token) }
            return
        }

        let bridge = Callback(owner:self,epoch:token)
        callback = bridge
        var context = FSEventStreamContext(version:0,info:Unmanaged.passUnretained(bridge).toOpaque(),retain:nil,release:nil,copyDescription:nil)
        stream = FSEventStreamCreate(nil,{ _, raw, count, _, flags, _ in
            guard let raw, count > 0 else { return }
            let bridge = Unmanaged<Callback>.fromOpaque(raw).takeUnretainedValue()
            guard let owner = bridge.owner, owner.isCurrent(bridge.epoch) else { return }
            let rebuild = FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged)
            if (0..<count).contains(where:{ flags[$0] & rebuild != 0 }) {
                owner.post(.topology,token:bridge.epoch)
            } else {
                // The stream is scoped to the requested roots. Do not reject native
                // events due to FSEvents' alternate /private/APFS-normalized path spellings.
                owner.post(.changed,token:bridge.epoch)
            }
        },&context,online as CFArray,FSEventStreamEventId(kFSEventStreamEventIdSinceNow),0.4,
        FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagFileEvents))
        guard isCurrent(token) else { tearDown(); return }
        if let stream {
            // Potentially blocking OS work stays off-main, as do its callbacks.
            FSEventStreamSetDispatchQueue(stream,queue)
            streamRunning = FSEventStreamStart(stream)
            guard isCurrent(token) else { tearDown(); return }
            if streamRunning { post(.ready,token:token); return }
        }
        NSLog("Directory watcher unavailable; existing launcher catalog remains usable.")
        // Parent inode watchers can still recover a missing path.
        if !missingRootSources.isEmpty { post(.ready,token:token) }
    }
}
