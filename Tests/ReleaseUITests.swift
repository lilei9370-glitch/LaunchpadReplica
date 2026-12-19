import Foundation
import Carbon

@main struct ReleaseUITests {
    private static var count = 0
    static func check(_ condition: @autoclosure () -> Bool, _ name: String) {
        guard condition() else { FileHandle.standardError.write(Data("FAIL: \(name)\n".utf8)); exit(1) }
        count += 1; print("PASS \(name)")
    }
    static func fixture(_ dir: URL, _ bundle: String) throws -> AppEntry {
        let fm = FileManager.default
        let contents = dir.appendingPathComponent("Contents")
        let executable = contents.appendingPathComponent("MacOS/not-run")
        try fm.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let meta = ["CFBundleExecutable":"not-run", "CFBundlePackageType":"APPL", "CFBundleIdentifier":bundle]
        try PropertyListSerialization.data(fromPropertyList: meta, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        guard let found = AppCatalog.item(at: dir) else { fatalError("bad synthetic fixture") }; return found
    }
    static func main() throws {
        let f4 = LauncherShortcut.make(keyCode: UInt32(kVK_F4), modifiers: 0, visibleKey: nil)
        check(f4 == .standard, "physical F4 key binding")
        let custom = LauncherShortcut.make(keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(controlKey | shiftKey), visibleKey: "l")
        check(custom?.description == "Control + Shift + L", "custom Carbon keycode and modifiers")
        check(LauncherShortcut.make(keyCode: UInt32(kVK_ANSI_L), modifiers: 0, visibleKey: "l") == nil, "unmodified text entry not intercepted")
        check(LauncherShortcut.make(keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(shiftKey), visibleKey: "L") == nil, "Shift-only text entry not intercepted")
        check(LauncherShortcut.make(keyCode: UInt32(kVK_ANSI_Q), modifiers: UInt32(cmdKey | controlKey), visibleKey: "Q") == nil, "Lock Screen shortcut preserved")
        check(LauncherShortcut.make(keyCode: UInt32(kVK_Space), modifiers: UInt32(cmdKey), visibleKey: " ") == nil, "Spotlight shortcut preserved")
        check(LauncherShortcut.make(keyCode: UInt32(kVK_Escape), modifiers: UInt32(controlKey), visibleKey: nil) == nil, "Escape not assigned globally")
        check(LauncherShortcut.make(keyCode: UInt32(kVK_ANSI_Q), modifiers: 0xffff, visibleKey: nil) == nil, "unknown modifiers rejected")
        let domain = "org.launchpadreplica.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        check(LauncherShortcut.read(defaults) == .standard, "no preferences falls back to F4")
        custom?.save(to: defaults)
        check(LauncherShortcut.read(defaults) == custom, "custom keyboard preferences roundtrip")
        defaults.set(-5, forKey: "hotKeyCode")
        check(LauncherShortcut.read(defaults) == .standard, "corrupted keyboard preferences fall back without trapping")

        let fm = FileManager.default
        let dir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".launcher-stage-tests-" + UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let app = dir.appendingPathComponent("Fixture.app")
        let original = try fixture(app, "local.test.launcherdummy")
        check(LauncherTrashSafety.plan(original) == nil, "out-of-catalog fixture protected by default")
        guard let initial = LauncherTrashSafety.plan(original, roots: [dir.path]) else { fatalError("safe fixture plan missing") }
        check(initial.path.path == app.path, "exact physical app plans only matching fixture")
        let symlink = dir.appendingPathComponent("Link.app")
        try fm.createSymbolicLink(at: symlink, withDestinationURL: app)
        let linkEntry = AppCatalog.item(at: symlink)!
        check(LauncherTrashSafety.plan(linkEntry, roots: [dir.path]) == nil, "symlink app rejected without following target")
        let internalChild = app.appendingPathComponent("Contents/Test.app")
        let childEntry = try fixture(internalChild, "local.test.launchernested")
        check(LauncherTrashSafety.plan(childEntry, roots: [dir.path]) == nil, "nested app helper rejected")
        let replaced = dir.appendingPathComponent("replaced.app")
        try fm.moveItem(at: app, to: replaced)
        let new = try fixture(app, "local.test.launcherdummy")
        check(LauncherTrashSafety.plan(new, roots: [dir.path]) != initial, "inode change invalidates old confirmation")
        if let system = AppCatalog.item(at: URL(fileURLWithPath: "/System/Applications/Calculator.app")) {
            check(LauncherTrashSafety.plan(system, roots: ["/System/Applications"]) == nil, "actual Apple protected application always rejected")
        }
        print("\(count) release-UI policy checks; no app was run or moved to Trash.")
    }
}
