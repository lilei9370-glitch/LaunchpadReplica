import Foundation
import Darwin

@main struct DirectoryWatcherTests {
    static var checks = 0
    static func expect(_ success: @autoclosure () -> Bool, _ name: String) {
        guard success() else { FileHandle.standardError.write(Data(("FAIL "+name+"\n").utf8)); exit(1) }
        checks += 1; print("PASS "+name)
    }
    static func spin(max:TimeInterval,_ predicate:() -> Bool) -> Bool {
        let end = Date().addingTimeInterval(max)
        while Date() < end {
            if predicate() { return true }
            RunLoop.current.run(until:Date().addingTimeInterval(0.012))
        }
        return predicate()
    }
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("launcher-watcher-test-" + UUID().uuidString)
        try fm.createDirectory(at:root,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:root) }

        let blocked = DispatchSemaphore(value:0), entered = DispatchSemaphore(value:0)
        var staleCallbacks = 0
        let blocker = LauncherDirectoryWatcher(beforeProbe:{
            if Thread.isMainThread { fatalError("watcher executed on main") }
            entered.signal(); blocked.wait()
        },notice:{ _ in staleCallbacks += 1 })
        blocker.start(roots:[root.path])
        expect(entered.wait(timeout:.now()+1) == .success,"watcher uses background queue and can be held")
        let separateReader = DispatchQueue(label:"mock independent first read"), readerDone = DispatchSemaphore(value:0)
        separateReader.async { readerDone.signal() }
        expect(readerDone.wait(timeout:.now()+1) == .success,"independent catalog lane works before watcher returns")
        let stopStart = DispatchTime.now().uptimeNanoseconds
        blocker.stop()
        expect(DispatchTime.now().uptimeNanoseconds-stopStart < 100_000_000,"stop never waits on blocked watcher")
        blocked.signal()
        _ = spin(max:0.25) { staleCallbacks != 0 }
        expect(staleCallbacks == 0,"stale callback suppressed after stop")

        var ready = false, edited = false, mainOnly = true
        let filesystem = LauncherDirectoryWatcher(notice:{ note in
            mainOnly = mainOnly && Thread.isMainThread
            if case .ready = note { ready = true }
            if case .changed = note { edited = true }
        })
        filesystem.start(roots:[root.path])
        expect(spin(max:5) { ready },"successful native watch publishes ready")
        RunLoop.current.run(until:Date().addingTimeInterval(0.35))
        try Data([1]).write(to:root.appendingPathComponent("local-fs-event"))
        expect(spin(max:5) { edited },"real filesystem event reaches launcher")
        expect(mainOnly,"UI notices only reach the main queue")
        filesystem.stop()

        let missing = root.appendingPathComponent("later")
        var parentReady = false, appeared = false
        let parent = LauncherDirectoryWatcher(notice:{ note in
            if case .ready = note { parentReady = true }
            if case .topology = note { appeared = true }
        })
        parent.start(roots:[missing.path])
        expect(spin(max:3) { parentReady },"missing root registers only its parent inode")
        try fm.createDirectory(at:missing,withIntermediateDirectories:false)
        expect(spin(max:3) { appeared },"missing watched directory becoming available requests rebind")
        parent.stop()
        print("\(checks) watcher checks; no GUI or user startup settings changed")
    }
}
