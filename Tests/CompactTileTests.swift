import AppKit

@main struct CompactTileTests {
    static var count = 0
    static func expect(_ result: @autoclosure () -> Bool, _ name: String) {
        guard result() else { FileHandle.standardError.write(Data(("FAIL " + name + "\n").utf8)); exit(1) }
        count += 1; print("PASS " + name)
    }
    static func measure(_ name: String) -> CGFloat {
        let button = NSButton(frame:CGRect(x:0,y:0,width:220,height:100))
        button.isBordered = false; button.imagePosition = .imageAbove; button.imageScaling = .scaleProportionallyDown
        button.image = NSImage(size:CGSize(width:72,height:72))
        button.attributedTitle = NSAttributedString(string:name,attributes:[.font:NSFont.systemFont(ofSize:13),.foregroundColor:NSColor.white])
        return button.cell?.cellSize.width ?? 220
    }
    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let base = CGRect(x:200,y:90,width:220,height:100)
        let small = LauncherCompactTile.visualFrame(in:base,nativeWidth:72)
        expect(small.width == 96, "short native labels and 72pt icon keep adequate padding")
        expect(small.midX == base.midX && small.midY == base.midY && small.height == base.height, "exact cell centers, y and height")
        let protected = LauncherCompactTile.visualFrame(in:base,nativeWidth:500)
        expect(protected == base, "overlong native title retains the former width exactly")
        expect(LauncherCompactTile.visualFrame(in:base,nativeWidth:.nan) == base, "unknown size falls back to old bounds")
        let thin = CGRect(x:4,y:90,width:70,height:100)
        expect(LauncherCompactTile.visualFrame(in:thin,nativeWidth:72) == thin, "narrow existing cell never expands")
        for name in ["地图", "CC Switch", "十二三四五六七八九十", "A name with medium width"] {
            let width = measure(name)
            let result = LauncherCompactTile.visualFrame(in:base,nativeWidth:width)
            expect(result.width >= min(base.width,width), "measured native cell fit")
        }
        let bounds = LauncherBlankClick.gridBounds(slots: [
            CGRect(x: 100, y: 500, width: 220, height: 100),
            CGRect(x: 1420, y: 100, width: 220, height: 100)
        ])
        expect(bounds == CGRect(x: 162, y: 100, width: 1416, height: 500), "grid excludes spare outer slot width")
        for point in [CGPoint(x: 150, y: 300), CGPoint(x: 1600, y: 300), CGPoint(x: 500, y: 660), CGPoint(x: 500, y: 50)] {
            expect(LauncherBlankClick.shouldDismiss(at: point, within: bounds, clickCount: 1), "perimeter blank single click dismisses")
        }
        for point in [CGPoint(x: 320, y: 550), CGPoint(x: 210, y: 460), CGPoint(x: 875, y: 330)] {
            expect(!LauncherBlankClick.shouldDismiss(at: point, within: bounds, clickCount: 1), "inter-icon blank single click stays open")
            expect(LauncherBlankClick.shouldDismiss(at: point, within: bounds, clickCount: 2), "inter-icon blank double click dismisses")
        }
        expect(LauncherBlankClick.shouldDismiss(at: .zero, within: .null, clickCount: 1), "no grid: blank single click dismisses")
        print("\(count) geometry and click policy checks, no visible windows")
        precondition(NSApp.windows.allSatisfy{ !$0.isVisible })
    }
}
