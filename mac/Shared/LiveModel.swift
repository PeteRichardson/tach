import Foundation

/// Milliseconds on a clock that also runs while the Mac sleeps, so that sleep shows as a gap.
func nowMs() -> Int64 { Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1_000_000) }

/// The history of one row: a ring of buckets, each a fixed span of time (ADR-0002).
struct Series {
    static let bucketMs: Int64 = 83
    /// 5 minutes.
    static let windowMs: Int64 = 300_000
    static let gapMs: Int64 = 1500
    static let staleMs: Int64 = 5000
    private static let count = windowMs / bucketMs + 1

    private struct Bucket {
        var span: Int64 = -1
        var lo = 0.0, hi = 0.0, last = 0.0
    }

    private var buckets = Array(repeating: Bucket(), count: Int(count))
    private var newestMs: Int64?

    mutating func add(_ v: Double, at t: Int64) {
        let span = t / Self.bucketMs, i = Int(span % Self.count)
        if buckets[i].span == span {
            buckets[i].lo = min(buckets[i].lo, v)
            buckets[i].hi = max(buckets[i].hi, v)
            buckets[i].last = v
        } else {
            buckets[i] = Bucket(span: span, lo: v, hi: v, last: v)
        }
        newestMs = t
    }

    private func bucket(_ span: Int64) -> Bucket? {
        guard span >= 0 else { return nil }
        let b = buckets[Int(span % Self.count)]
        return b.span == span ? b : nil
    }

    func isStale(at now: Int64) -> Bool { newestMs.map { now - $0 > Self.staleMs } ?? true }

    var newest: Double? { newestMs.flatMap { bucket($0 / Self.bucketMs)?.last } }

    /// The mean of the buckets in the `window` ms that end at the newest sample.
    func mean(over window: Int64) -> Double? {
        guard let end = newestMs.map({ $0 / Self.bucketMs }) else { return nil }
        let values = (0..<max(window / Self.bucketMs, 1)).compactMap { bucket(end - $0)?.last }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    /// The curve at time `now`, newest first. `x` gives the place of an age in ms. Buckets less
    /// than one point apart become one point that keeps their extremes, so a short peak still
    /// shows (GLOSSARY, "Peak keep").
    func points(at now: Int64, width: CGFloat, x: (Double) -> CGFloat) -> [CurvePoint] {
        var out: [CurvePoint] = []
        var oldestSpan: Int64 = 0
        for back in 0..<Self.count {
            guard let b = bucket(now / Self.bucketMs - back) else { continue }
            let place = x(Double(max(now - b.span * Self.bucketMs - Self.bucketMs / 2, 0)))
            if let newer = out.last, place - newer.x < 1 {
                out[out.count - 1].lo = min(newer.lo, b.lo)
                out[out.count - 1].hi = max(newer.hi, b.hi)
            } else {
                let joins = !out.isEmpty && (oldestSpan - b.span) * Self.bucketMs <= Self.gapMs
                out.append(CurvePoint(x: place, lo: b.lo, hi: b.hi, last: b.last, joinsNewer: joins))
            }
            oldestSpan = b.span
            // One point past the left edge, so that the curve reaches the edge.
            if place > width { break }
        }
        return out
    }
}

/// The compressed time axis of the memory row: 5 minutes in the width of the plot. The right edge
/// travels at the speed of the other charts, and further left each point covers more time.
struct CompressedAxis {
    private let width: CGFloat
    private let travelPerMs: CGFloat
    /// Nil when the plot is wide enough for 5 minutes at the common speed.
    private let bend: CGFloat?

    init(width: CGFloat, travelPerMs: CGFloat) {
        self.width = width
        self.travelPerMs = travelPerMs
        let window = CGFloat(Series.windowMs) * travelPerMs
        guard window > width else { bend = nil; return }
        // The left edge is at `window` of travel: b * (e^(width / b) - 1) = window.
        var lo = width / 500, hi = width * 10_000
        for _ in 0..<60 {
            let b = (lo + hi) / 2
            if b * expm1(width / b) > window { lo = b } else { hi = b }
        }
        bend = (lo + hi) / 2
    }

    func x(age: Double) -> CGFloat {
        guard let bend else { return age / CGFloat(Series.windowMs) * width }
        return bend * log1p(age * travelPerMs / bend)
    }
}

/// The level and the peak marker of each core, as on an audio spectrum analyser.
struct CoreBars {
    private struct Bar {
        var level = 0.0, peak = 0.0
        var peakAt: Int64 = 0

        /// The peak holds for 600 ms, then falls at 30 % each second.
        func peak(at now: Int64) -> Double {
            max(peak - 30 * Double(max(now - peakAt - 600, 0)) / 1000, level)
        }
    }

    private var bars: [Bar] = []
    private var newestMs: Int64?

    /// The level follows the raw value with a time constant of 100 ms. The peak takes the raw value.
    mutating func add(_ cores: [Double], at t: Int64) {
        if cores.count != bars.count {
            bars = Array(repeating: Bar(), count: cores.count)
            newestMs = nil
        }
        let k = newestMs.map { 1 - exp(-Double(t - $0) / 100) } ?? 1
        newestMs = t
        for (i, raw) in cores.enumerated() {
            bars[i].level += (raw - bars[i].level) * k
            if raw >= bars[i].peak(at: t) { (bars[i].peak, bars[i].peakAt) = (raw, t) }
        }
    }

    var levels: [Double] { bars.map(\.level) }
    func peaks(at now: Int64) -> [Double] { bars.map { $0.peak(at: now) } }
}

/// The live display: takes samples of this Mac and draws them.
final class LiveModel {
    private var cpuSampler = CPUSampler()
    private let memorySampler = MemorySampler()
    private let gpuSampler = GPUSampler()
    private let superFlags = CPUSampler.superFlags()

    private var cpu = Series(), gpu = Series(), mem = Series()
    private var bars = CoreBars()
    private var gpuReadMs: Int64 = 0

    /// The CPU and GPU numbers. They change 3 times each second: faster is hard to read.
    private var numbers: (cpu: String?, gpu: String?) = (nil, nil)
    private var numbersMs: Int64 = 0

    func sample() {
        let now = nowMs()
        if let reading = cpuSampler.read() {
            cpu.add(reading.total, at: now)
            bars.add(reading.cores, at: now)
        }
        if let used = memorySampler.usedGB() { mem.add(used, at: now) }
        // The GPU read is the slow one (about 1 ms), and a shorter window is only noise.
        if now - gpuReadMs >= 95 {
            gpuReadMs = now
            if let busy = gpuSampler?.read() { gpu.add(busy, at: now) }
        }
        if now - numbersMs >= 300 {
            numbersMs = now
            numbers = (cpu.mean(over: 1000).map(percentText), gpu.mean(over: 1000).map(percentText))
        }
    }

    func number(_ row: Row) -> String? {
        let now = nowMs()
        switch row {
        case .cpu: return cpu.isStale(at: now) ? nil : numbers.cpu
        case .gpu: return gpu.isStale(at: now) ? nil : numbers.gpu
        case .mem: return mem.isStale(at: now) ? nil : mem.newest.map(gbText)
        }
    }

    func draw(_ painter: Painter) {
        let now = nowMs(), layout = painter.layout
        painter.clear()

        painter.slot(.cpu, number: number(.cpu))
        painter.bars(levels: bars.levels, peaks: bars.peaks(at: now), superFlags: superFlags)

        // A very wide plot shows the full history, and no more.
        let width = layout.plot(.gpu).width
        let travel = max(layout.travelPerMs, width / CGFloat(Series.windowMs))
        let tickMs: Int64 = 5000
        let ticks = stride(from: now % tickMs, to: Int64(width / travel), by: Int(tickMs)).map { CGFloat($0) * travel }
        painter.slot(.gpu, number: number(.gpu))
        painter.curve(.gpu, gpu.points(at: now, width: width) { CGFloat($0) * travel },
                      range: 0...100, ticks: ticks, filled: false)

        let axis = CompressedAxis(width: width, travelPerMs: layout.travelPerMs)
        let points = mem.points(at: now, width: width, x: axis.x)
        let range = points.isEmpty ? nil : niceRange(points.map(\.lo).min()!, points.map(\.hi).max()!)
        painter.slot(.mem, number: number(.mem), limits: range.map { (gbText($0.lowerBound), gbText($0.upperBound)) })
        painter.curve(.mem, points, range: range ?? 0...1,
                      ticks: (1...4).map { axis.x(age: Double($0) * 60_000) }, filled: true)

        Row.allCases.forEach(painter.frame)
    }
}
