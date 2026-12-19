import AppKit
@main struct EditThumbTests {
    static var n = 0
    static func check(_ ok: @autoclosure () -> Bool, _ message: String) {
        guard ok() else { FileHandle.standardError.write(Data(("FAIL " + message + "\n").utf8)); exit(1) }
        n += 1; print("PASS " + message)
    }
    static func main() {
        let cases: [(String, NSEvent.ModifierFlags, LauncherSearchEdit)] = [
            ("a", .command, .selectAll), ("c", .command, .copy), ("x", .command, .cut),
            ("V", .command, .paste), ("z", .command, .undo), ("Z", [.command,.shift], .redo)
        ]
        for (key,mods,kind) in cases {
            check(LauncherSearchEdit.command(key, flags: mods, hasMarkedText: false) == kind,
                  "explicit field edit \(kind)")
            check(LauncherSearchEdit.command(key, flags: mods, hasMarkedText: true) == nil,
                  "IME composing keeps \(kind) native")
        }
        check(LauncherSearchEdit.command("v", flags: [], hasMarkedText: false) == nil,
              "plain v remains normal typing")
        check(LauncherSearchEdit.command("v", flags: [.command,.option], hasMarkedText: false) == nil,
              "unknown key combination untouched")
        let source = NSImage(size: NSSize(width:1024,height:512), flipped:false) { rect in
            NSColor(red:0.6,green:0.2,blue:0.3,alpha:1).setFill()
            NSBezierPath(rect: rect).fill()
            return true
        }
        let t = LauncherIconThumbnail.make(source, points: 72)
        let reps = t.representations
        check(t !== source, "output is not the original multi-representation image")
        check(t.size == NSSize(width:72,height:72) && reps.count == 1 && reps[0].pixelsWide == 144 &&
              reps[0].pixelsHigh == 144 && reps[0].hasAlpha, "72 pt 2× sharp image is one RGBA bitmap")
        if let bitmap = reps[0] as? NSBitmapImageRep {
            check((bitmap.colorAt(x:72,y:72)?.alphaComponent ?? 0) > 0.95 &&
                  (bitmap.colorAt(x:72,y:3)?.alphaComponent ?? 1) < 0.02,
                  "aspect-fit preserves image and transparent margin")
        } else { exit(1) }
        let folder = LauncherIconThumbnail.make(source, points: 16)
        check(folder.size == NSSize(width:16,height:16) && folder.representations.first?.pixelsWide == 32,
              "folder preview retains only 32 pixel child bitmap")
        check(source.size == NSSize(width:1024,height:512), "source image logical size not changed")
        print("\(n) edit+thumbnail checks; no system clipboard use or GUI shown")
    }
}
