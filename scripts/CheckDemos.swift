import Foundation
import ImageIO

// Sample only the right edge of the plots, away from the guided pointer.
// A moving cursor or caption must not make a frozen chart pass.
let fan = CGRect(x: 933, y: 350, width: 17, height: 79)
let temperature = CGRect(x: 933, y: 525, width: 17, height: 83)
let cooling = CGRect(x: 933, y: 401, width: 17, height: 140)
let menu = CGRect(x: 692, y: 4, width: 150, height: 28)
let folder = CommandLine.arguments.dropFirst().first ?? "docs"
var passed = true
for (name, regions) in [("overview", [fan, temperature]), ("cooling", [cooling]),
                        ("adaptive", [fan, temperature]), ("settings", [menu])] {
    let url = URL(fileURLWithPath: folder + "/" + name + ".gif")
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { fatalError(name) }
    let count = CGImageSourceGetCount(source)
    var changes = regions.map { _ in Set<Data>() }
    for index in 0..<count {
        autoreleasepool {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil),
                  image.width == 1024, image.height == 670 else { fatalError("Invalid frame in " + name) }
            for (i, region) in regions.enumerated() {
                let w = Int(region.width), h = Int(region.height)
                var pixels = Data(count: w * h * 4)
                pixels.withUnsafeMutableBytes { buffer in
                    let context = CGContext(data: buffer.baseAddress, width: w, height: h,
                                            bitsPerComponent: 8, bytesPerRow: w * 4,
                                            space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                    context.draw(image.cropping(to: region)!, in: CGRect(x: 0, y: 0, width: w, height: h))
                }
                changes[i].insert(pixels)
            }
        }
    }
    print(name, count, "frames, distinct readings per region", changes.map(\.count))
    if changes.contains(where: { $0.count < 18 }) { passed = false }
}
exit(passed ? 0 : 1)
