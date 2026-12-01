// Renders Icon/huddle-icon.svg into the PNGs of Icon/AppIcon.iconset and Icon/Assets.xcassets.
// Run from app/: swift Icon/make_icns.swift, then iconutil (see build_app.sh comments).
import AppKit
let svg = NSImage(contentsOfFile: "Icon/huddle-icon.svg")!
let set = "Icon/AppIcon.iconset"
try? FileManager.default.removeItem(atPath: set)
try! FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
let cat = "Icon/Assets.xcassets/AppIcon.appiconset"
try? FileManager.default.removeItem(atPath: "Icon/Assets.xcassets")
try! FileManager.default.createDirectory(atPath: cat, withIntermediateDirectories: true)
try! #"{"info":{"version":1,"author":"xcode"}}"#.write(toFile: "Icon/Assets.xcassets/Contents.json", atomically: true, encoding: .utf8)
var images: [String] = []
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        svg.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        let png = rep.representation(using: .png, properties: [:])!
        try! png.write(to: URL(fileURLWithPath: "\(set)/\(name)"))
        try! png.write(to: URL(fileURLWithPath: "\(cat)/\(name)"))
        images.append("{\"idiom\":\"mac\",\"size\":\"\(base)x\(base)\",\"scale\":\"\(scale)x\",\"filename\":\"\(name)\"}")
    }
}
try! "{\"images\":[\(images.joined(separator: ","))],\"info\":{\"version\":1,\"author\":\"xcode\"}}".write(toFile: "\(cat)/Contents.json", atomically: true, encoding: .utf8)
