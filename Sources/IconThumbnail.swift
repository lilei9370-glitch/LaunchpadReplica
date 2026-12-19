import AppKit

enum LauncherIconThumbnail {
    /// Keep 2× pixels at the original logical point size; discard source icon reps after the draw.
    static func make(_ original: NSImage, points: Int) -> NSImage {
        guard (1...256).contains(points) else { return original }
        let pixels = points * 2
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                          colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: bitmap)
        else { return original }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        let rect = NSRect(x: 0, y: 0, width: pixels, height: pixels)
        context.cgContext.clear(rect)
        let source = original.size
        let fitted: NSRect
        if source.width > 0 && source.height > 0 {
            let ratio = min(rect.width / source.width, rect.height / source.height)
            let w = source.width * ratio, h = source.height * ratio
            fitted = NSRect(x: (rect.width - w)/2, y: (rect.height - h)/2, width: w, height: h)
        } else { fitted = rect }
        original.draw(in: fitted, from: .zero, operation: .copy, fraction: 1,
                      respectFlipped: false, hints: [.interpolation: NSImageInterpolation.high])
        NSGraphicsContext.restoreGraphicsState()

        let logical = NSSize(width: points, height: points)
        bitmap.size = logical
        let result = NSImage(size: logical)
        result.addRepresentation(bitmap)
        return result
    }
}
