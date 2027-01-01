import Foundation

typealias JSONField = (key: String, json: String)

func jsonObject(_ fields: [JSONField]) -> String {
    "{" + fields.map { "\"\($0.key)\":\($0.json)" }.joined(separator: ",") + "}"
}

/// `cores` (percent) and `super` (1 for a super core) have one hex byte for each core, in kernel
/// order. With no flags there is no `super`.
func coreFields(_ cores: [Double], superFlags: [Bool]) -> [JSONField] {
    func hex(_ bytes: [Int]) -> String { "\"" + bytes.map { String(format: "%02x", $0) }.joined() + "\"" }
    var fields: [JSONField] = [("cores", hex(cores.map { Int($0.rounded()) }))]
    if !superFlags.isEmpty {
        fields.append(("super", hex(cores.indices.map { $0 < superFlags.count && superFlags[$0] ? 1 : 0 })))
    }
    return fields
}

/// One line of `Tach --stdout`: a JSON object with the newest value of each metric.
struct DataLine {
    var cpu: CPUSampler.Reading?
    var gpu: Double?
    var mem: Double?
    var memTotal: Double
    var superFlags: [Bool]

    var text: String {
        var fields: [JSONField] = []
        if let cpu { fields.append(("cpu", String(format: "%.1f", cpu.total))) }
        if let gpu { fields.append(("gpu", String(format: "%.1f", gpu))) }
        if let mem { fields.append(("mem", String(format: "%.2f", mem))) }
        fields.append(("mem_total", String(format: "%.2f", memTotal)))
        if let cpu { fields += coreFields(cpu.cores, superFlags: superFlags) }
        return jsonObject(fields)
    }
}

/// `Tach --stdout`: two data lines each second, until the reader closes the pipe.
func writeDataLines() -> Never {
    signal(SIGPIPE, SIG_IGN)  // a closed pipe is then an error from `write`, below
    var cpuSampler = CPUSampler()
    let memorySampler = MemorySampler(), gpuSampler = GPUSampler()
    let superFlags = CPUSampler.superFlags()
    let memTotal = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
    // The first reads only start the window.
    _ = cpuSampler.read()
    _ = gpuSampler?.read()
    // There is no run loop to release the temporary objects of Foundation.
    while true {
        autoreleasepool {
            // CPU and GPU are the mean of the interval. Memory is the peak, so that a short rise shows.
            let start = Date()
            var mem: Double?
            for i in 1...10 {
                Thread.sleep(until: start + Double(i) * 0.05)
                if let used = memorySampler.usedGB() { mem = max(mem ?? used, used) }
            }
            let line = DataLine(cpu: cpuSampler.read(), gpu: gpuSampler?.read(), mem: mem,
                                memTotal: memTotal, superFlags: superFlags)
            do { try FileHandle.standardOutput.write(contentsOf: Data((line.text + "\n").utf8)) } catch { exit(0) }
        }
    }
}
