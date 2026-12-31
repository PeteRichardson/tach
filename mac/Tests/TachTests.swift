import Foundation
import Testing

@Suite struct SamplerTests {
    /// The real kernel calls, on the Mac that runs the tests.
    @Test func readsThisMac() async throws {
        var cpu = CPUSampler()
        let first = cpu.read()
        #expect(first == nil, "the first read only starts the window")
        try await Task.sleep(for: .milliseconds(200))
        let second = cpu.read()
        let reading = try #require(second)
        #expect((0...100).contains(reading.total))
        #expect(reading.cores.count == ProcessInfo.processInfo.processorCount)
        #expect(reading.cores.allSatisfy { (0...100).contains($0) })

        let used = try #require(MemorySampler().usedGB())
        #expect(used > 0 && used < Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824)
    }

    @Test func theFastestClusterTypeIsSuper() {
        #expect(CPUSampler.superFlags(kinds: [0: "E", 1: "P", 2: "E"]) == [false, true, false])
        #expect(CPUSampler.superFlags(kinds: [0: "M", 1: "P"]) == [false, true])
        #expect(CPUSampler.superFlags(kinds: [:]) == [])
    }
}

@Suite struct SeriesTests {
    private let t0: Int64 = 1_000 * Series.bucketMs

    @Test func aPeakStaysWhenBucketsMerge() {
        var s = Series()
        for i in 0..<100 { s.add(i == 40 ? 90 : 20, at: t0 + Int64(i) * Series.bucketMs) }
        let points = s.points(at: t0 + 100 * Series.bucketMs, width: 100) { CGFloat($0) / 1_000_000 }
        #expect(points.count == 1)
        #expect(points.first?.hi == 90)
        #expect(points.first?.lo == 20)
        #expect(points.first?.last == 20)
    }

    @Test func aLongGapBreaksTheCurve() {
        var s = Series()
        s.add(1, at: t0)
        s.add(2, at: t0 + 1000)
        s.add(3, at: t0 + 5000)
        let points = s.points(at: t0 + 5000, width: 1000) { CGFloat($0) / 100 }
        #expect(points.map(\.last) == [3, 2, 1])
        #expect(points.map(\.joinsNewer) == [false, false, true])
    }

    @Test func aSeriesIsStaleAfterFiveSeconds() {
        var s = Series()
        #expect(s.isStale(at: t0))
        s.add(1, at: t0)
        #expect(!s.isStale(at: t0 + 5000))
        #expect(s.isStale(at: t0 + 5001))
    }

    @Test func theMeanCoversOnlyItsWindow() {
        var s = Series()
        s.add(100, at: t0)
        s.add(10, at: t0 + 3000)
        s.add(20, at: t0 + 3100)
        #expect(s.mean(over: 1000) == 15)
    }
}

@Suite struct DisplayTests {
    @Test func theMemoryAxisHoldsFiveMinutes() {
        let axis = CompressedAxis(width: 358, travelPerMs: 0.012)
        #expect(abs(axis.x(age: 300_000) - 358) < 0.1)
        // The right edge travels at the common speed.
        #expect(abs(axis.x(age: 100) - 1.2) < 0.02)
        let wide = CompressedAxis(width: 5000, travelPerMs: 0.012)
        #expect(wide.x(age: 300_000) == 5000)
    }

    /// The cases of the device's test, `the_memory_scale_rounds_out_to_steps_as_in_v1`.
    @Test(arguments: [((7.3, 9.1), (7.0, 9.5)), ((8.0, 8.2), (7.6, 8.6)), ((0.0, 0.1), (0.0, 0.6)),
                      ((12.4, 61.9), (10.0, 70.0)), ((100.0, 127.5), (100.0, 130.0))])
    func theMemoryRangeRoundsOut(_ given: (Double, Double), _ want: (Double, Double)) {
        let range = niceRange(given.0, given.1)
        #expect(abs(range.lowerBound - want.0) < 1e-6 && abs(range.upperBound - want.1) < 1e-6)
    }

    @Test func aPeakHoldsThenFalls() {
        var bars = CoreBars()
        bars.add([80], at: 1000)
        bars.add([0], at: 1500)
        #expect(bars.peaks(at: 1600) == [80])
        #expect(bars.peaks(at: 2600) == [50])
        #expect(bars.peaks(at: 60_000) == bars.levels)
    }

    @Test func numbersHaveAtMostFiveCharacters() {
        #expect(gbText(97.42) == "97.4G")
        #expect(gbText(99.96) == "100G")
        #expect(percentText(7.4) == "7%")
    }
}
