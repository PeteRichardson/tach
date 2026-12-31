// Draws the app icon: core bars, a curve and a filled curve, in the colours of the three rows.
import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
var images: [[String: String]] = []

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let side = points * scale, s = CGFloat(side) / 1024
        let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.scaleBy(x: s, y: s)
        c.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil))
        c.clip()
        c.setFillColor(CGColor(srgbRed: 0.03, green: 0.04, blue: 0.07, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
        // CPU bars.
        for (i, level) in [3, 5, 4, 2, 3, 1].enumerated() {
            for k in 0..<level {
                c.setFillColor(k == 4 ? CGColor(srgbRed: 1, green: 0.86, blue: 0.16, alpha: 1) : CGColor(srgbRed: 0.25, green: 0.75, blue: 1, alpha: 1))
                c.fill(CGRect(x: 200 + i * 106, y: 645 + k * 40, width: 92, height: 28))
            }
        }
        func curve(_ ys: [CGFloat], _ colour: CGColor, fill: CGColor?, floor: CGFloat) {
            let points = ys.enumerated().map { CGPoint(x: 200 + CGFloat($0) * 624 / CGFloat(ys.count - 1), y: $1) }
            if let fill {
                c.addLines(between: points + [CGPoint(x: 824, y: floor), CGPoint(x: 200, y: floor)])
                c.setFillColor(fill)
                c.fillPath()
            }
            c.addLines(between: points)
            c.setStrokeColor(colour)
            c.setLineWidth(26)
            c.setLineJoin(.round)
            c.setLineCap(.round)
            c.strokePath()
        }
        curve([440, 455, 540, 470, 445, 570, 520, 450], CGColor(srgbRed: 0.38, green: 1, blue: 0.38, alpha: 1), fill: nil, floor: 0)
        curve([225, 230, 228, 340, 335, 300, 305, 300], CGColor(srgbRed: 1, green: 0.69, blue: 0.25, alpha: 1),
              fill: CGColor(srgbRed: 0.35, green: 0.24, blue: 0.09, alpha: 1), floor: 190)
        let name = "icon-\(points)@\(scale)x.png"
        try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: folder.appending(path: name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let info = ["author": "xcode", "version": 1] as [String: Any]
try JSONSerialization.data(withJSONObject: ["images": images, "info": info], options: [.prettyPrinted, .sortedKeys])
    .write(to: folder.appending(path: "Contents.json"))
