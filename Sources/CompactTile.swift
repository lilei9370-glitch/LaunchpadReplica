import AppKit

enum LauncherCompactTile {
    static let minimumWidth: CGFloat = 96
    static func visualFrame(in cell: CGRect, nativeWidth: CGFloat) -> CGRect {
        guard nativeWidth.isFinite, nativeWidth > 0, cell.width.isFinite, cell.width > 0 else { return cell }
        // No contrast, font, icon or grid change. Drop only width beyond native cell's natural fit.
        // Extra 12 points ensure borderless NSButton's size hint is not clipped by subtle font metrics.
        let width = min(cell.width, max(minimumWidth, ceil(nativeWidth + 12)))
        return CGRect(x:cell.midX-width/2, y:cell.minY, width:width, height:cell.height)
    }
}


enum LauncherGridMetric {
    static let baseIcon=72
    static let maxIcon=90
    static let labelAllowance=28
    static let baseCellWidth:CGFloat=220
    static let baseCellHeight:CGFloat=170

    /// Reference the spacing this *screen* can present at 1×, so a smaller
    /// window does not downsize defaults when there is still room for 72pt art.
    static func resolve(gap:CGFloat, limitWidth:CGFloat, limitHeight:CGFloat) -> (width:CGFloat,height:CGFloat,icon:Int,maxGap:CGFloat) {
        let w=max(1,min(baseCellWidth*gap,limitWidth))
        let h=max(1,min(baseCellHeight*gap,limitHeight))
        let referenceW=max(1,min(baseCellWidth,limitWidth))
        let referenceH=max(1,min(baseCellHeight,limitHeight))
        let applied=sqrt((w/referenceW)*(h/referenceH))
        let quantized=Int((CGFloat(baseIcon)*applied/2).rounded())*2
        let fit=max(1,Int(min(w-16,h-CGFloat(labelAllowance))/2)*2)
        let icon=min(maxIcon,max(48,quantized),fit)
        // Once both axes are full, extra wheel ticks should change nothing.
        // Permit one axis to grow even when the other already hit its boundary.
        let maxGap=min(1.75,max(1,limitWidth/baseCellWidth,limitHeight/baseCellHeight))
        return (w,h,icon,maxGap)
    }
}

enum LauncherBlankClick {
    static func gridBounds(slots: [CGRect], minimumTileWidth:CGFloat=LauncherCompactTile.minimumWidth) -> CGRect {
        guard let first = slots.first, let last = slots.last else { return .null }
        // Keep the outer boundary at the first and last icon columns, not the full-width invisible slots.
        let edgeInset = max(0, (first.width - minimumTileWidth) / 2)
        return first.union(last).insetBy(dx: edgeInset, dy: 0)
    }

    static func shouldDismiss(at point: CGPoint, within grid: CGRect, clickCount: Int) -> Bool {
        clickCount >= (grid.contains(point) ? 2 : 1)
    }
}

enum LauncherDragIntent {
    struct Insertion: Equatable {
        let index: Int
        let after: Bool
    }
    enum Zone: Equatable {
        case center(Int)
        case side(Int, after: Bool)
    }
    /// Resolve from the committed grid, never from animated button frames.
    static func zone(at point: CGPoint, in frames: ArraySlice<CGRect>, iconPoints:Int=LauncherGridMetric.baseIcon) -> Zone? {
        guard let index = frames.indices.min(by: { distance(point, frames[$0]) < distance(point, frames[$1]) }) else { return nil }
        let cell = frames[index]
        let dx = point.x - cell.midX, dy = point.y - cell.midY
        let ratio=CGFloat(iconPoints)/CGFloat(LauncherGridMetric.baseIcon)
        let halfW=min(cell.width*0.24,38*ratio), halfH=min(cell.height*0.44,42*ratio)
        let center=CGRect(x:cell.midX-halfW,y:cell.midY-halfH,width:halfW*2,height:halfH*2)
        if center.contains(point) { return .center(index) }
        // Search rows top-to-bottom; AppKit's y grows upward.
        let horizontal = abs(dx)/max(1,cell.width) >= abs(dy)/max(1,cell.height)
        return .side(index, after: horizontal ? dx > 0 : dy < 0)
    }
    private static func distance(_ p: CGPoint, _ cell: CGRect) -> CGFloat {
        let dx=p.x-cell.midX, dy=p.y-cell.midY
        return dx*dx + dy*dy
    }
}

enum LauncherBackdropGesture {
    enum Action: Equatable { case none, dismiss, previous, next }
    static func action(start: CGPoint, end: CGPoint, furthest: CGFloat, clickCount: Int, within grid: CGRect) -> Action {
        let x=end.x-start.x, y=end.y-start.y
        if abs(x) >= 54 && abs(x) >= abs(y)*1.5 { return x < 0 ? .next : .previous }
        guard max(furthest,hypot(x,y)) <= 7 else { return .none }
        return LauncherBlankClick.shouldDismiss(at: start, within: grid, clickCount: clickCount) ? .dismiss : .none
    }
}
