import Foundation

// The Mac side of the wire (docs/device-v2.md, "Wire"): the device sends {"pull":N} once for each
// frame, and gets one reply line.

/// The Mac clock on the wire, in ms (ADR-0005). It stops while the Mac sleeps, so that the charts
/// continue where they stopped.
func wireMs() -> Int64 { Int64(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1_000_000) }

/// Makes lines from the bytes of the device.
struct PullReader {
    private var pending = Data()

    /// The newest pull in the complete lines. The device drops a reply to an older pull.
    mutating func newestPull(adding bytes: Data) -> UInt32? {
        pending.append(bytes)
        guard let end = pending.lastIndex(of: UInt8(ascii: "\n")) else {
            if pending.count > 1024 { pending.removeAll() }  // not from a Tach device
            return nil
        }
        let lines = pending[..<end].split(separator: UInt8(ascii: "\n"))
        pending = Data(pending[(end + 1)...])
        return lines.reversed().lazy.compactMap(Self.pull).first
    }

    /// N of a {"pull":N} line, or nil for a different line.
    static func pull(_ line: Data) -> UInt32? {
        struct Request: Decodable { var pull: UInt32 }
        return try? JSONDecoder().decode(Request.self, from: line).pull
    }
}

/// The memory reads since the last reply, so that a short peak still gets to the device.
struct MemoryWindow {
    var newest: Double, lo: Double, hi: Double
    var at: Int64

    init(_ gb: Double, at: Int64) { (newest, lo, hi, self.at) = (gb, gb, gb, at) }

    mutating func add(_ gb: Double, at: Int64) {
        (newest, lo, hi, self.at) = (gb, min(lo, gb), max(hi, gb), at)
    }

    /// Start a new window at the newest read.
    mutating func restart() { self = MemoryWindow(newest, at: at) }
}

/// One reply line. Each value has the time of its read. An unknown value has no key.
struct Reply {
    static let version = 2
    /// The device drops a longer line (`LINE_MAX` in device/src/link.rs).
    static let maxBytes = 512

    var pull: UInt32
    var t: Int64
    var cpu: (reading: CPUSampler.Reading, at: Int64)?
    var gpu: (percent: Double, at: Int64)?
    var mem: MemoryWindow?
    var memTotal: Double
    var superFlags: [Bool]

    var text: String {
        var fields: [JSONField] = [("pull", "\(pull)"), ("v", "\(Self.version)"), ("t", "\(t)"),
                                   ("hz", String(format: "%.1f", 1000 / Double(Sampler.gpuIntervalMs)))]
        if let cpu {
            fields += [("cpu", String(format: "%.1f", cpu.reading.total)), ("tc", "\(cpu.at)")]
            fields += coreFields(cpu.reading.cores, superFlags: superFlags)
        }
        if let gpu { fields += [("gpu", String(format: "%.1f", gpu.percent)), ("tg", "\(gpu.at)")] }
        if let mem {
            fields += [("mem", String(format: "%.2f", mem.newest)), ("mem_lo", String(format: "%.2f", mem.lo)),
                       ("mem_hi", String(format: "%.2f", mem.hi)), ("tm", "\(mem.at)")]
        }
        fields += [("mem_total", String(format: "%.1f", memTotal)), ("ok", gpu == nil ? "false" : "true")]
        return jsonObject(fields)
    }
}

/// The samples for one connection. It exists only while a device is connected.
struct Sampler {
    /// A shorter window is mostly noise.
    static let gpuIntervalMs: Int64 = 100
    /// The same limit as `STALE_MS` in device/src/chart.rs.
    static let gpuStaleMs: Int64 = 5000

    private var cpu = CPUSampler()
    private let gpuSampler = GPUSampler()
    private let memory = MemorySampler()
    private let superFlags = CPUSampler.superFlags()
    private let memTotal = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824

    private var gpu: (percent: Double, at: Int64)?
    private var gpuReadMs: Int64
    private var mem: MemoryWindow?

    init() {
        // The first reads only start the window.
        _ = cpu.read()
        _ = gpuSampler?.read()
        gpuReadMs = wireMs()
    }

    mutating func readMemory() {
        guard let used = memory.usedGB() else { return }
        let now = wireMs()
        if mem == nil { mem = MemoryWindow(used, at: now) } else { mem?.add(used, at: now) }
    }

    mutating func reply(to pull: UInt32) -> Reply {
        readMemory()
        // Pulls come each 33 ms. The 10 ms let the third one read the GPU when it is a little early.
        if wireMs() - gpuReadMs >= Self.gpuIntervalMs - 10 {
            gpuReadMs = wireMs()
            if let busy = gpuSampler?.read() { gpu = (busy, gpuReadMs) }
        }
        let reading = cpu.read()
        let now = wireMs()
        if let last = gpu, now - last.at > Self.gpuStaleMs { gpu = nil }
        defer { mem?.restart() }
        return Reply(pull: pull, t: now, cpu: reading.map { ($0, now) }, gpu: gpu, mem: mem,
                     memTotal: memTotal, superFlags: superFlags)
    }
}
