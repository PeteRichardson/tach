import Foundation
import IOKit

// The same sources as tach-sender.py, read in this process: CPU from the per-core Mach ticks
// (ADR-0007), memory from host_statistics64, and GPU from IOReport, the private library that
// macmon reads.

/// CPU busy percent between two reads: busy / (busy + idle), as in Activity Monitor.
struct CPUSampler {
    struct Reading {
        /// All cores together.
        var total: Double
        /// Each core, in kernel order.
        var cores: [Double]
    }

    private let host = mach_host_self()  // get once: each call adds a port reference
    private var previous: [(busy: UInt32, idle: UInt32)] = []
    private var latest: Reading?

    /// Nil on the first read. A window with no ticks is too short to measure, so it keeps the
    /// previous value.
    mutating func read() -> Reading? {
        guard let now = ticks() else { return nil }
        defer { previous = now }
        guard previous.count == now.count else { return nil }
        var cores = latest?.cores ?? Array(repeating: 0, count: now.count)
        var busySum = 0.0, allSum = 0.0
        for (i, (new, old)) in zip(now, previous).enumerated() {
            // The counters are 32-bit and wrap.
            let busy = Double(new.busy &- old.busy)
            let all = busy + Double(new.idle &- old.idle)
            if all > 0 { cores[i] = 100 * busy / all }
            busySum += busy
            allSum += all
        }
        latest = Reading(total: allSum > 0 ? 100 * busySum / allSum : latest?.total ?? 0, cores: cores)
        return latest
    }

    private func ticks() -> [(busy: UInt32, idle: UInt32)]? {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        // The kernel gives a new buffer on each call.
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        return (0..<Int(count)).map { core in
            func state(_ s: Int32) -> UInt32 { UInt32(bitPattern: info[core * Int(CPU_STATE_MAX) + Int(s)]) }
            return (state(CPU_STATE_USER) &+ state(CPU_STATE_SYSTEM) &+ state(CPU_STATE_NICE), state(CPU_STATE_IDLE))
        }
    }

    /// Per core, in kernel order: is it in the fastest cluster type? Empty if the device tree has
    /// no cluster types.
    static func superFlags() -> [Bool] {
        let cpus = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard cpus != 0 else { return [] }
        defer { IOObjectRelease(cpus) }
        var children: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(cpus, "IODeviceTree", &children) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(children) }

        var kinds: [Int: String] = [:]
        while case let cpu = IOIteratorNext(children), cpu != 0 {
            defer { IOObjectRelease(cpu) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(cpu, key as CFString, nil, 0)?.takeRetainedValue()
            }
            guard let id = property("logical-cpu-id") as? Int, let type = property("cluster-type") as? Data else { continue }
            kinds[id] = String(decoding: type.prefix { $0 != 0 }, as: UTF8.self)
        }
        return superFlags(kinds: kinds)
    }

    /// "P", then "M", then "E" is the order from fast to slow.
    static func superFlags(kinds: [Int: String]) -> [Bool] {
        guard let last = kinds.keys.max(), let fastest = ["P", "M", "E"].first(where: kinds.values.contains) else { return [] }
        return (0...last).map { kinds[$0] == fastest }
    }
}

/// "Memory Used" as in Activity Monitor: app + wired + compressed.
struct MemorySampler {
    private let host = mach_host_self()
    private let pageSize = Double(sysconf(_SC_PAGESIZE))

    func usedGB() -> Double? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let pages = Double(stats.internal_page_count) - Double(stats.purgeable_count)
            + Double(stats.wire_count) + Double(stats.compressor_page_count)
        return pages * pageSize / 1_073_741_824
    }
}

/// GPU busy percent between two reads: the part of the time that the GPU was not in an idle
/// state. This is the `gpu_active_ratio` of macmon.
///
/// IOReport has no public header, so the functions come from dlsym. If one is missing, or on a
/// Mac with no such channel (Intel), `init` gives nil and the GPU row shows "--".
final class GPUSampler {
    private typealias CopyChannels = @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFMutableDictionary>?
    private typealias Subscribe = @convention(c) (UnsafeRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?) -> Unmanaged<CFTypeRef>?
    private typealias CreateSamples = @convention(c) (CFTypeRef, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias CreateDelta = @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias ChannelName = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    private typealias StateCount = @convention(c) (CFDictionary) -> Int32
    private typealias StateName = @convention(c) (CFDictionary, Int32) -> Unmanaged<CFString>?
    private typealias StateResidency = @convention(c) (CFDictionary, Int32) -> Int64

    private let createSamples: CreateSamples
    private let createDelta: CreateDelta
    private let channelName: ChannelName
    private let stateCount: StateCount
    private let stateName: StateName
    private let stateResidency: StateResidency
    private let subscription: CFTypeRef
    private let channels: CFMutableDictionary
    private var previous: CFDictionary?

    init?() {
        guard let library = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW) else { return nil }
        func function<T>(_ name: String, as type: T.Type) -> T? {
            dlsym(library, name).map { unsafeBitCast($0, to: type) }
        }
        guard let copyChannels = function("IOReportCopyChannelsInGroup", as: CopyChannels.self),
              let subscribe = function("IOReportCreateSubscription", as: Subscribe.self),
              let createSamples = function("IOReportCreateSamples", as: CreateSamples.self),
              let createDelta = function("IOReportCreateSamplesDelta", as: CreateDelta.self),
              let channelName = function("IOReportChannelGetChannelName", as: ChannelName.self),
              let stateCount = function("IOReportStateGetCount", as: StateCount.self),
              let stateName = function("IOReportStateGetNameForIndex", as: StateName.self),
              let stateResidency = function("IOReportStateGetResidency", as: StateResidency.self),
              let wanted = copyChannels("GPU Stats" as CFString, "GPU Performance States" as CFString, 0, 0, 0)?.takeRetainedValue()
        else { return nil }
        var subscribed: Unmanaged<CFMutableDictionary>?
        guard let subscription = subscribe(nil, wanted, &subscribed, 0, nil)?.takeRetainedValue(),
              let channels = subscribed?.takeRetainedValue() else { return nil }
        self.createSamples = createSamples
        self.createDelta = createDelta
        self.channelName = channelName
        self.stateCount = stateCount
        self.stateName = stateName
        self.stateResidency = stateResidency
        self.subscription = subscription
        self.channels = channels
    }

    /// Nil on the first read, and when IOReport gives no data.
    func read() -> Double? {
        guard let now = createSamples(subscription, channels, nil)?.takeRetainedValue() else { return nil }
        defer { previous = now }
        guard let previous, let delta = createDelta(previous, now, nil)?.takeRetainedValue() as NSDictionary?,
              let entries = delta["IOReportChannels"] as? [NSDictionary] else { return nil }
        var active: Int64 = 0, all: Int64 = 0
        for entry in entries {
            let channel = entry as CFDictionary
            guard channelName(channel)?.takeUnretainedValue() as String? == "GPUPH" else { continue }
            for state in 0..<stateCount(channel) {
                let time = stateResidency(channel, state)
                all += time
                let name = stateName(channel, state)?.takeUnretainedValue() as String?
                if !["OFF", "IDLE", "DOWN"].contains(name) { active += time }
            }
        }
        return all > 0 ? 100 * Double(active) / Double(all) : nil
    }
}
