import AppKit

func icon(_ size: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                  bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let scale = CGFloat(size) / 1024
    NSGraphicsContext.current!.cgContext.scaleBy(x: scale, y: scale)
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    // Keep the antialiased mask, but avoid random gradient dithering in the PNGs.
    NSColor.white.setFill()
    tile.fill()
    let angle = 65 * Double.pi / 180
    let dx = cos(angle), dy = sin(angle)
    let span = 824 * scale * (dx + dy)
    let mid = Double(size - 1) / 2
    for y in 0..<size {
        let row = bitmap.bitmapData! + y * bitmap.bytesPerRow
        for x in 0..<size {
            let pixel = row + 4 * x
            let alpha = Double(pixel[3])
            guard alpha > 0 else { continue }
            let position = 0.5 + ((Double(x) - mid) * dx + (mid - Double(y)) * dy) / span
            let t = (position * 255).rounded() / 255
            pixel[0] = UInt8((alpha * (0.05 + 0.14 * t)).rounded())
            pixel[1] = UInt8((alpha * (0.26 + 0.58 * t)).rounded())
            pixel[2] = UInt8((alpha * (0.81 + 0.12 * t)).rounded())
        }
    }
    NSColor.white.setStroke()
    for (start, y, x, radius) in [(300.0, 618.0, 509.0, 68.0), (230, 496, 713, 80), (300, 374, 558, -68)] {
        let path = NSBezierPath()
        path.lineWidth = 62
        path.lineCapStyle = .round
        path.move(to: NSPoint(x: start, y: y))
        path.line(to: NSPoint(x: x, y: y))
        path.appendArc(withCenter: NSPoint(x: x, y: y+radius), radius: abs(radius),
                       startAngle: radius > 0 ? -90 : 90, endAngle: radius > 0 ? 155 : -155, clockwise: radius < 0)
        path.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}
for size in [16,32,128,256,512] {
    for multiplier in [1,2] {
        let suffix = multiplier == 1 ? "" : "@2x"
        try icon(size * multiplier).write(to: URL(fileURLWithPath: ".build/Breeze.iconset/icon_\(size)x\(size)\(suffix).png"))
    }
}
