import AppKit
import CoreText

/// One point of a curve: the lowest, highest and newest value of a span of time.
struct CurvePoint {
    /// Distance from the right edge of the plot ("now"), in points.
    var x: CGFloat
    var lo: Double
    var hi: Double
    var last: Double
    /// True if a line joins this point to the next newer one. False makes a gap.
    var joinsNewer: Bool
}

/// The three rows, with the colours of the device (device/src/ra8875.rs).
enum Row: Int, CaseIterable {
    case cpu, gpu, mem

    var label: String { ["CPU", "GPU", "MEM"][rawValue] }
    var colour: RGB { [RGB(0x40C0FF), RGB(0x60FF60), RGB(0xFFB040)][rawValue] }
}

struct RGB {
    var r, g, b: Double

    init(_ hex: UInt32) {
        (r, g, b) = (Double(hex >> 16 & 0xFF) / 255, Double(hex >> 8 & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }

    func mixed(with o: RGB, _ t: Double) -> RGB {
        var out = self
        (out.r, out.g, out.b) = (r + (o.r - r) * t, g + (o.g - g) * t, b + (o.b - b) * t)
        return out
    }

    var cg: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }

    static let black = RGB(0x000000), dim = RGB(0x808080)

    /// A lit core segment at height `f` (0 to 1): dark at the bottom, the core's own colour at
    /// 60 %, yellow at 80 %, red at the top.
    static func led(superCore: Bool, _ f: Double) -> RGB {
        let core = core(superCore), yellow = RGB(0xFFDC28)
        if f < 0.6 { return black.mixed(with: core, 0.35).mixed(with: core, f / 0.6) }
        if f < 0.8 { return core.mixed(with: yellow, (f - 0.6) / 0.2) }
        return yellow.mixed(with: RGB(0xFF281E), (f - 0.8) / 0.2)
    }

    static func ledOff(superCore: Bool) -> RGB { black.mixed(with: core(superCore), 0.12) }

    private static func core(_ superCore: Bool) -> RGB { RGB(superCore ? 0x5AD8FF : 0x9678FF) }
}

/// The places of the slots and plots. It is the layout of the device (device/src/layout.rs) at
/// scale 1, which is a 480 x 272 view. Text follows the scale; the charts fill the view.
struct Layout {
    let size: CGSize
    let scale: CGFloat

    init(size: CGSize) {
        self.size = size
        scale = max(min(size.width / 280, size.height / 272), 0.1)
    }

    /// Chart travel: 12 points each second at scale 1.
    var travelPerMs: CGFloat { 12 * scale / 1000 }

    func plot(_ row: Row) -> CGRect {
        let margin = 4 * scale, left = 118 * scale, rowHeight = size.height / 3
        return CGRect(x: left, y: CGFloat(row.rawValue) * rowHeight + 2 * margin,
                      width: max(size.width - left - margin, 1), height: max(rowHeight - 4 * margin, 1))
    }
}

/// Draws the parts of the display in a context with the origin at the top left.
struct Painter {
    let context: CGContext
    let layout: Layout
    /// Device pixels for each point. Bars and frames sit on whole pixels, so they are sharp.
    let pixels: CGFloat

    func clear() {
        context.setFillColor(RGB.black.cg)
        context.fill(CGRect(origin: .zero, size: layout.size))
    }

    // MARK: Number slot

    /// The row's name, its number, and for memory the limits of the y axis. A nil number is
    /// stale and shows "--": a dead source must not look live.
    func slot(_ row: Row, number: String?, limits: (lo: String, hi: String)? = nil) {
        let plot = layout.plot(row), s = layout.scale
        let left = 4 * s, right = plot.minX - 6 * s
        text(row.label, size: 22 * s, .bold, row.colour, x: left, baseline: plot.minY + 16 * s)
        if let limits {
            text(limits.hi, size: 14 * s, .medium, .dim, right: right, baseline: plot.minY + 10 * s)
            text(limits.lo, size: 14 * s, .medium, .dim, right: right, baseline: plot.maxY)
        }
        text(number ?? "--", size: 34 * s, .bold, number == nil ? .dim : row.colour,
             right: right, baseline: plot.midY + (limits == nil ? 16 : 13) * s)
    }

    private func text(_ string: String, size: CGFloat, _ weight: NSFont.Weight, _ colour: RGB,
                      x: CGFloat = 0, right: CGFloat? = nil, baseline: CGFloat) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: size, weight: weight),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): colour.cg,
        ]))
        let start = right.map { $0 - CTLineGetTypographicBounds(line, nil, nil, nil) } ?? x
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: start, y: baseline)
        CTLineDraw(line, context)
    }

    // MARK: Plots

    private func snap(_ v: CGFloat) -> CGFloat { (v * pixels).rounded() / pixels }

    /// The frame of a plot, just outside it.
    func frame(_ row: Row) {
        let plot = layout.plot(row), width = max(snap(layout.scale), 1 / pixels)
        let (l, t, r, b) = (snap(plot.minX), snap(plot.minY), snap(plot.maxX), snap(plot.maxY))
        context.setFillColor(row.colour.cg)
        context.fill([
            CGRect(x: l - width, y: t - width, width: r - l + 2 * width, height: width),
            CGRect(x: l - width, y: b, width: r - l + 2 * width, height: width),
            CGRect(x: l - width, y: t, width: width, height: b - t),
            CGRect(x: r, y: t, width: width, height: b - t),
        ])
    }

    /// One bar of LED segments for each core, lit up to its level, and one more segment at its
    /// peak (ADR-0008).
    func bars(levels: [Double], peaks: [Double], superFlags: [Bool]) {
        guard !levels.isEmpty else { return }
        let plot = layout.plot(.cpu)
        let count = min(max(Int(plot.height / (4 * layout.scale)), 4), 31)
        let pitch = plot.height / CGFloat(count), step = plot.width / CGFloat(levels.count)
        let gap = max(snap(pitch / 4), 1 / pixels)
        func segments(_ v: Double) -> Int { Int((min(max(v, 0), 100) / 100 * Double(count)).rounded()) }

        // One fill for each colour: at 36 cores there are more than 600 segments.
        var lit = [[[CGRect]]](repeating: Array(repeating: [], count: count), count: 2)
        var off = [[CGRect]](repeating: [], count: 2)
        for i in levels.indices {
            let kind = i < superFlags.count && superFlags[i] ? 1 : 0
            let level = segments(levels[i]), peak = segments(peaks[i])
            let x0 = snap(plot.minX + CGFloat(i) * step), x1 = snap(plot.minX + CGFloat(i + 1) * step)
            for s in 0..<count {
                let top = snap(plot.maxY - CGFloat(s + 1) * pitch), bottom = snap(plot.maxY - CGFloat(s) * pitch)
                let rect = CGRect(x: x0, y: top + gap, width: max(x1 - x0 - gap, 1 / pixels), height: max(bottom - top - gap, 1 / pixels))
                if s < level || s == peak - 1 { lit[kind][s].append(rect) } else { off[kind].append(rect) }
            }
        }
        for kind in 0...1 {
            context.setFillColor(RGB.ledOff(superCore: kind == 1).cg)
            context.fill(off[kind])
            for s in 0..<count where !lit[kind][s].isEmpty {
                context.setFillColor(RGB.led(superCore: kind == 1, Double(s + 1) / Double(count)).cg)
                context.fill(lit[kind][s])
            }
        }
    }

    /// A curve with its newest point first. `ticks` are the marks of the time axis, as distances
    /// from the right edge.
    func curve(_ row: Row, _ points: [CurvePoint], range: ClosedRange<Double>, ticks: [CGFloat], filled: Bool) {
        let plot = layout.plot(row), s = layout.scale
        let width = max(1.25 * s, 1)
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: plot)

        context.setFillColor(row.colour.mixed(with: .black, 0.5).cg)
        context.fill(ticks.map { CGRect(x: plot.maxX - $0, y: plot.minY, width: max(s, 1 / pixels), height: 5 * s) })

        // Keep the full line width inside the plot at both ends of the range.
        let inner = plot.insetBy(dx: 0, dy: width / 2)
        func y(_ v: Double) -> CGFloat {
            let part = (v - range.lowerBound) / (range.upperBound - range.lowerBound)
            return inner.maxY - CGFloat(min(max(part, 0), 1)) * inner.height
        }

        if filled {
            let area = CGMutablePath()
            for (n, p) in zip(points, points.dropFirst()) where p.joinsNewer {
                let x = plot.maxX - p.x, nx = plot.maxX - n.x
                area.addLines(between: [CGPoint(x: x, y: plot.maxY), CGPoint(x: x, y: y(p.last)),
                                        CGPoint(x: nx, y: y(n.last)), CGPoint(x: nx, y: plot.maxY)])
                area.closeSubpath()
            }
            // No antialiasing: it shows a seam at each edge that two pieces share.
            context.setShouldAntialias(false)
            context.addPath(area)
            context.setFillColor(row.colour.mixed(with: .black, 0.75).cg)
            context.fillPath()
            context.setShouldAntialias(true)
        }

        context.setStrokeColor(row.colour.cg)
        context.setLineWidth(width)
        context.setLineJoin(.bevel)
        context.setLineCap(.square)
        for (i, p) in points.enumerated() {
            let x = plot.maxX - p.x, end = CGPoint(x: x, y: y(p.last))
            let joins = i > 0 && p.joinsNewer
            // Short pieces: one path for the full curve took a full CPU core, because the cost of
            // a stroke increases quickly with the number of parts that overlap.
            if joins, i % 16 != 0 {
                context.addLine(to: end)
            } else {
                context.strokePath()
                context.move(to: joins ? CGPoint(x: plot.maxX - points[i - 1].x, y: y(points[i - 1].last)) : end)
                context.addLine(to: end)
            }
            if p.hi > p.lo {
                context.addLine(to: CGPoint(x: x, y: y(p.hi)))
                context.addLine(to: CGPoint(x: x, y: y(p.lo)))
                context.addLine(to: end)
            }
        }
        context.strokePath()
    }
}

/// A picture of `size` points. Give the colour space of the display: then the system does not
/// convert each frame.
func renderImage(size: CGSize, pixels: CGFloat, space: CGColorSpace?, _ draw: (Painter) -> Void) -> CGImage? {
    guard let context = CGContext(data: nil, width: Int(size.width * pixels), height: Int(size.height * pixels),
                                  bitsPerComponent: 8, bytesPerRow: 0, space: space ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
    context.translateBy(x: 0, y: CGFloat(context.height))
    context.scaleBy(x: pixels, y: -pixels)
    draw(Painter(context: context, layout: Layout(size: size), pixels: pixels))
    return context.makeImage()
}

// MARK: - Numbers

func percentText(_ v: Double) -> String { String(format: "%.0f%%", v) }

/// One decimal below 100, whole from there, so the text has at most five characters.
func gbText(_ v: Double) -> String { String(format: v < 99.95 ? "%.1fG" : "%.0fG", v) }

/// The memory axis: `lo` to `hi` rounded out to steps, and at least 1 GB, so that noise does not
/// look large (`Scale::nice` on the device).
func niceRange(_ lo: Double, _ hi: Double) -> ClosedRange<Double> {
    var (lo, hi) = (lo, hi)
    if hi - lo < 1 {
        let middle = (lo + hi) / 2
        (lo, hi) = (middle - 0.5, middle + 0.5)
    }
    let step = [0.1, 0.2, 0.5, 1, 2, 5, 10, 20, 50, 100].first { (hi - lo) / $0 <= 5.0001 } ?? 100
    // The small bias stops float noise from adding a step.
    let bottom = max((lo / step + 1e-4).rounded(.down) * step, 0)
    return bottom...max((hi / step - 1e-4).rounded(.up) * step, bottom + step)
}
