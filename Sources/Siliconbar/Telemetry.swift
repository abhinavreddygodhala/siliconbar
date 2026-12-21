import Foundation
import IOKit
import Darwin

// MARK: - Models

struct CPUTier: Equatable, Identifiable {
    var id: String { label }
    var label: String          // "E", "P", "S", or "CPU" when tiers can't be told apart
    var cores: [Double]        // per-core active ratio, 0...1
    var freqMHz: Double        // 0 when unknown
    var usage: Double { cores.isEmpty ? 0 : cores.reduce(0, +) / Double(cores.count) }
}

struct PowerReading: Equatable {
    var cpu = 0.0, gpu = 0.0, ane = 0.0, dram = 0.0   // watts
    var total: Double { cpu + gpu + ane + dram }

    /// macOS exposes no ANE utilization counter, only its energy. Like asitop, this treats ~8 W as a fully busy
    /// Neural Engine, so the percentage is an estimate of load rather than a measured figure.
    static let aneFullLoadWatts = 8.0
    var aneLoad: Double { min(max(ane / Self.aneFullLoadWatts, 0), 1) }
}

struct SoCReading: Equatable {
    var tiers: [CPUTier] = []
    var gpuFreqMHz = 0.0
    var gpuActive: Double?             // from the GPU's P-state residency; backup for the registry figure
    var power = PowerReading()
    /// False when this Mac or macOS doesn't report energy (Intel, VMs, or counters that stopped updating).
    var powerAvailable = true
}

struct GPUStats: Equatable {
    var utilization = 0.0      // 0...1
    var hasUtilization = false
    var memInUse: UInt64 = 0
    var memAlloc: UInt64 = 0
}

enum MemoryPressure: Int {
    case normal = 1, warning = 2, critical = 4
    var title: String {
        switch self {
        case .normal: "Normal"
        case .warning: "Warning"
        case .critical: "Critical"
        }
    }
}

struct MemorySnapshot: Equatable {
    var total: UInt64 = 0
    var app: UInt64 = 0
    var wired: UInt64 = 0
    var compressed: UInt64 = 0
    var cached: UInt64 = 0
    var swapUsed: UInt64 = 0
    var swapTotal: UInt64 = 0
    var pressure: MemoryPressure = .normal
    var pressurePercent = 0

    var used: UInt64 { app + wired + compressed }
    var free: UInt64 { total > used + cached ? total - used - cached : 0 }
    var usedFraction: Double { total == 0 ? 0 : Double(used) / Double(total) }
}

struct Snapshot: Equatable {
    var memory = MemorySnapshot()
    var soc: SoCReading?
    var gpu = GPUStats()
    var dieTemp: Double?

    /// Average active ratio across every core, like Activity Monitor's total.
    var cpuUsage: Double {
        guard let tiers = soc?.tiers, !tiers.isEmpty else { return 0 }
        let count = tiers.reduce(0) { $0 + $1.cores.count }
        guard count > 0 else { return 0 }
        return tiers.reduce(0) { $0 + $1.cores.reduce(0, +) } / Double(count)
    }
}

struct History {
    static let capacity = 60
    var memory: [Double] = []
    var cpu: [Double] = []
    var gpu: [Double] = []
    var power: [Double] = []
    var ane: [Double] = []
    var tiers: [String: [Double]] = [:]

    mutating func push(_ s: Snapshot) {
        Self.append(&memory, s.memory.usedFraction)
        Self.append(&cpu, s.cpuUsage)
        Self.append(&gpu, s.gpu.utilization)
        Self.append(&power, s.soc?.power.total ?? 0)
        Self.append(&ane, s.soc?.power.ane ?? 0)
        for tier in s.soc?.tiers ?? [] {
            var arr = tiers[tier.label] ?? []
            Self.append(&arr, tier.usage)
            tiers[tier.label] = arr
        }
    }

    private static func append(_ a: inout [Double], _ v: Double) {
        a.append(v)
        if a.count > capacity { a.removeFirst(a.count - capacity) }
    }
}

struct ProcessMem: Identifiable, Equatable {
    var id: String { name }
    var name: String
    var bytes: UInt64
    var count: Int
}

struct ChipInfo {
    var name = "Mac"
    var coreSummary = ""
    var gpuCores: Int?
    var memoryGB = 0

    var subtitle: String {
        var parts: [String] = []
        if !coreSummary.isEmpty { parts.append(coreSummary) }
        if let g = gpuCores, g > 0 { parts.append("\(g)-core GPU") }
        if memoryGB > 0 { parts.append("\(memoryGB) GB") }
        return parts.joined(separator: " · ")
    }

    static func detect(gpuCores: Int?) -> ChipInfo {
        var info = ChipInfo()
        let brand = sysctlString("machdep.cpu.brand_string") ?? "Mac"
        info.name = brand.replacingOccurrences(of: "(R)", with: "").replacingOccurrences(of: "(TM)", with: "")
        info.gpuCores = gpuCores
        info.memoryGB = Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded())

        // Apple silicon: core counts per performance tier, slowest first ("12P + 6S").
        let parts = perfLevels().compactMap { level -> String? in
            guard let n = level.cores, let letter = level.name.first else { return nil }
            return "\(n)\(letter)"
        }
        if !parts.isEmpty {
            info.coreSummary = parts.joined(separator: " + ")
        } else if let n = sysctlInt("hw.physicalcpu") ?? sysctlInt("hw.ncpu") {
            info.coreSummary = "\(n) cores"            // Intel Macs, VMs
        }
        return info
    }
}

/// macOS performance levels (Efficiency / Performance / Super), slowest first.
func perfLevels() -> [(name: String, cores: Int?)] {
    let count = sysctlInt("hw.nperflevels") ?? 0
    return stride(from: count - 1, through: 0, by: -1).compactMap { i in
        guard let name = sysctlString("hw.perflevel\(i).name") else { return nil }
        return (name, sysctlInt("hw.perflevel\(i).logicalcpu"))
    }
}

// MARK: - sysctl helpers

func sysctlInt(_ name: String) -> Int? {
    var v: Int32 = 0
    var size = MemoryLayout<Int32>.size
    return sysctlbyname(name, &v, &size, nil, 0) == 0 ? Int(v) : nil
}

func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buf = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
    return String(cString: buf)
}

// MARK: - Memory

enum MemoryReader {
    static func read() -> MemorySnapshot {
        var snap = MemorySnapshot()
        snap.total = ProcessInfo.processInfo.physicalMemory
        // The kernel's page size, not the process's: they differ for an Intel build running under Rosetta.
        var hostPage: vm_size_t = 0
        host_page_size(mach_host_self(), &hostPage)
        let page = UInt64(hostPage > 0 ? hostPage : vm_size_t(getpagesize()))

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        if kr == KERN_SUCCESS {
            let internalPages = UInt64(stats.internal_page_count)
            let purgeable = UInt64(stats.purgeable_count)
            // Same definitions Activity Monitor uses.
            snap.app = (internalPages > purgeable ? internalPages - purgeable : 0) * page
            snap.wired = UInt64(stats.wire_count) * page
            snap.compressed = UInt64(stats.compressor_page_count) * page
            snap.cached = (UInt64(stats.external_page_count) + purgeable) * page
        }

        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
            snap.swapUsed = swap.xsu_used
            snap.swapTotal = swap.xsu_total
        }

        if let level = sysctlInt("kern.memorystatus_vm_pressure_level"),
           let p = MemoryPressure(rawValue: level) {
            snap.pressure = p
        }
        if let free = sysctlInt("kern.memorystatus_level") {
            snap.pressurePercent = max(0, min(100, 100 - free))
        }
        return snap
    }
}

// MARK: - CPU load from tick counters (works on every Mac)

/// Per-core busy ratio from `host_processor_info`. This is the fallback when the Apple-silicon
/// counters can't be read (Intel Macs, virtual machines, or a chip whose channel names are unknown).
final class CPUTicks {
    private var previous: [[UInt32]] = []

    /// Per-core busy ratio since the previous call; empty on the first call.
    func sample() -> [Double] {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info else { return [] }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                          vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        let states = Int(CPU_STATE_MAX)
        let current: [[UInt32]] = (0..<Int(cpuCount)).map { cpu in
            (0..<states).map { UInt32(bitPattern: info[cpu * states + $0]) }
        }
        defer { previous = current }
        guard previous.count == current.count else { return [] }
        return zip(previous, current).map { prev, cur in
            let d = (0..<states).map { Double(cur[$0] &- prev[$0]) }
            let total = d.reduce(0, +)
            return total > 0 ? 1 - d[Int(CPU_STATE_IDLE)] / total : 0
        }
    }
}

// MARK: - Top processes

enum ProcessReader {
    /// Resident footprint grouped by owning app bundle (so browser helpers roll up into the browser).
    static func topByMemory(limit: Int) -> [ProcessMem] {
        let cap = 4096
        var pids = [pid_t](repeating: 0, count: cap)
        let n = min(Int(proc_listallpids(&pids, Int32(cap * MemoryLayout<pid_t>.size))), cap)
        guard n > 0 else { return [] }

        var groups: [String: (bytes: UInt64, count: Int)] = [:]
        var pathBuf = [CChar](repeating: 0, count: 4096)
        for pid in pids.prefix(n) where pid > 0 {
            var info = rusage_info_v4()
            let rc = withUnsafeMutablePointer(to: &info) { p in
                p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            guard rc == 0, info.ri_phys_footprint > 0 else { continue }
            let len = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
            var name = "pid \(pid)"
            if len > 0 {
                let path = String(cString: pathBuf)
                let comps = path.split(separator: "/")
                if let app = comps.first(where: { $0.hasSuffix(".app") }) {
                    name = String(app.dropLast(4))
                } else if let last = comps.last {
                    name = String(last)
                }
            }
            var g = groups[name] ?? (0, 0)
            g.bytes += info.ri_phys_footprint
            g.count += 1
            groups[name] = g
        }
        return groups
            .map { ProcessMem(name: $0.key, bytes: $0.value.bytes, count: $0.value.count) }
            .sorted { $0.bytes > $1.bytes }
            .prefix(limit)
            .map { $0 }
    }
}

// MARK: - GPU memory / temperature sensors

final class SensorReader {
    private typealias CreateFn = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
    private typealias SetMatchingFn = @convention(c) (CFTypeRef, CFDictionary) -> Int32
    private typealias CopyServicesFn = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    private typealias CopyPropFn = @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
    private typealias CopyEventFn = @convention(c) (CFTypeRef, Int64, Int32, Int64) -> Unmanaged<CFTypeRef>?
    private typealias FloatValueFn = @convention(c) (CFTypeRef, Int32) -> Double

    private var client: CFTypeRef?
    private var dieSensors: [CFTypeRef] = []
    private(set) var sensorFamily = "none"
    private var copyEvent: CopyEventFn?
    private var floatValue: FloatValueFn?

    init() {
        guard let h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
              let create = dlsym(h, "IOHIDEventSystemClientCreate"),
              let setMatching = dlsym(h, "IOHIDEventSystemClientSetMatching"),
              let copyServices = dlsym(h, "IOHIDEventSystemClientCopyServices"),
              let copyProp = dlsym(h, "IOHIDServiceClientCopyProperty"),
              let copyEv = dlsym(h, "IOHIDServiceClientCopyEvent"),
              let floatVal = dlsym(h, "IOHIDEventGetFloatValue") else { return }

        let createFn = unsafeBitCast(create, to: CreateFn.self)
        guard let c = createFn(kCFAllocatorDefault)?.takeRetainedValue() else { return }
        // Vendor usage page 0xff00, usage 5 = temperature sensors.
        _ = unsafeBitCast(setMatching, to: SetMatchingFn.self)(c, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        guard let services = unsafeBitCast(copyServices, to: CopyServicesFn.self)(c)?.takeRetainedValue() as? [CFTypeRef] else { return }

        // Sensor naming differs between generations: the PMU die sensors are the most widespread; older
        // chips expose per-cluster "MTR" sensors instead. Use the first family that has any sensors.
        let propFn = unsafeBitCast(copyProp, to: CopyPropFn.self)
        var pmu: [CFTypeRef] = [], mtr: [CFTypeRef] = []
        for s in services {
            guard let name = propFn(s, "Product" as CFString)?.takeRetainedValue() as? String else { continue }
            if name.hasPrefix("PMU tdie") { pmu.append(s) }
            else if name.contains("MTR Temp Sensor") { mtr.append(s) }
        }
        if !pmu.isEmpty { dieSensors = pmu; sensorFamily = "PMU tdie" }
        else if !mtr.isEmpty { dieSensors = mtr; sensorFamily = "MTR" }
        client = c
        copyEvent = unsafeBitCast(copyEv, to: CopyEventFn.self)
        floatValue = unsafeBitCast(floatVal, to: FloatValueFn.self)
    }

    /// Average SoC die temperature in °C, or nil when this Mac exposes no readable sensor.
    func dieTemperature() -> Double? {
        guard let copyEvent, let floatValue, !dieSensors.isEmpty else { return nil }
        var values: [Double] = []
        for s in dieSensors {
            // kIOHIDEventTypeTemperature = 15, field = type << 16
            guard let ev = copyEvent(s, 15, 0, 0)?.takeRetainedValue() else { continue }
            let t = floatValue(ev, 15 << 16)
            if t > 0 && t < 150 { values.append(t) }
        }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    private func acceleratorProperties() -> (stats: [String: Any], cores: Int?)? {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iter) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iter) }
        var entry = IOIteratorNext(iter)
        while entry != 0 {
            if let stats = IORegistryEntryCreateCFProperty(entry, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any] {
                let cores = (IORegistryEntryCreateCFProperty(entry, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? NSNumber)?.intValue
                IOObjectRelease(entry)
                return (stats, cores)
            }
            IOObjectRelease(entry)
            entry = IOIteratorNext(iter)
        }
        return nil
    }

    func gpuStats() -> GPUStats {
        guard let p = acceleratorProperties()?.stats else { return GPUStats() }
        func num(_ k: String) -> Double? { (p[k] as? NSNumber)?.doubleValue }
        let util = num("Device Utilization %")
        return GPUStats(
            utilization: min(max((util ?? 0) / 100, 0), 1),
            hasUtilization: util != nil,
            memInUse: UInt64(max(num("In use system memory") ?? 0, 0)),
            memAlloc: UInt64(max(num("Alloc system memory") ?? 0, 0))
        )
    }

    func gpuCoreCount() -> Int? { acceleratorProperties()?.cores }
}

// MARK: - Chip topology (pure logic, covered by --selftest)

/// The three kinds of CPU core IOReport names: `ECPU` efficiency, `MCPU` performance (M5 Pro/Max and later),
/// `PCPU` the top tier (performance on M1–M4, "super" on M5 and later).
enum CoreKind: Int, Comparable {
    case e, m, p

    static func < (a: CoreKind, b: CoreKind) -> Bool { a.rawValue < b.rawValue }

    /// Names seen in the wild: `ECPU0`, `PCPU12`, `MCPU1_3`, `EACC_ECPU0`, `PACC0_MCPU2`, `DIE_0_PCPU1_CPU0` …
    init?(channel: String) {
        if channel.contains("PCPU") { self = .p }
        else if channel.contains("MCPU") { self = .m }
        else if channel.contains("ECPU") { self = .e }
        else { return nil }
    }
}

struct DVFSTable {
    var key: String
    var number: Int
    var sram: Bool
    var mhz: [Double]

    var isAscending: Bool { zip(mhz, mhz.dropFirst()).allSatisfy { $0 <= $1 } }
}

enum EnergyClass {
    case cpu, gpu, ane, dram

    /// `CPU Energy` / `DIE_0_CPU Energy` (Ultra), `GPU Energy`, `ANE` / `ANE0` / `ANE0_1`, `DRAM`.
    init?(channel c: String) {
        if c.hasSuffix("CPU Energy") { self = .cpu }
        else if c.hasSuffix("GPU Energy") { self = .gpu }
        else if c.hasPrefix("ANE") { self = .ane }
        else if c.hasPrefix("DRAM") { self = .dram }
        else { return nil }
    }
}

enum CPUTopology {
    static let idleStates: Set<String> = ["IDLE", "DOWN", "OFF"]

    /// Display letters per core kind. With the macOS performance-level names (Efficiency / Performance / Super)
    /// the mapping is exact; without them it falls back to the conventional naming.
    static func tierLabels(kinds: [CoreKind], perfLevels: [String]) -> [CoreKind: String] {
        let sorted = kinds.sorted()
        var out: [CoreKind: String] = [:]
        if perfLevels.count == sorted.count {
            for (kind, label) in zip(sorted, perfLevels) { out[kind] = label }
            return out
        }
        for kind in sorted {
            switch kind {
            case .e: out[kind] = "E"
            case .m: out[kind] = "P"
            case .p: out[kind] = sorted.contains(.m) ? "S" : "P"
            }
        }
        return out
    }

    /// `acc-clusters` (Apple silicon M5 and later): 8-byte entries, byte 0 = `voltage-states` index,
    /// byte 1 = cluster order. Returns the DVFS table keys, lowest cluster first.
    static func accClusterKeys(_ data: Data) -> [String] {
        let bytes = [UInt8](data)
        var entries: [(order: UInt8, index: Int, key: String)] = []
        var i = 0
        while i + 8 <= bytes.count {
            entries.append((bytes[i + 1], entries.count, "voltage-states\(bytes[i])-sram"))
            i += 8
        }
        return entries.sorted { ($0.order, $0.index) < ($1.order, $1.index) }.map(\.key)
    }

    /// Picks the frequency table for a CPU tier. Every candidate must match the tier's real number of
    /// P-states, so a wrong guess is rejected instead of producing wrong numbers.
    /// - Parameter fromTop: 0 for the highest tier, 1 for the next one down, …
    static func chooseTable(kind: CoreKind, fromTop: Int, states: Int, accKeys: [String],
                            tables: [DVFSTable], claimed: Set<String>) -> DVFSTable? {
        func table(_ key: String) -> DVFSTable? {
            tables.first { $0.key == key && $0.mhz.count == states && $0.isAscending }
        }
        var candidates: [String] = []
        if fromTop < accKeys.count { candidates.append(accKeys[accKeys.count - 1 - fromTop]) }   // M5 and later
        if kind == .e { candidates.append("voltage-states1-sram") }                              // M1–M4 efficiency
        if fromTop == 0 { candidates.append("voltage-states5-sram") }                            // M1–M4 performance
        for key in candidates { if let t = table(key) { return t } }

        // Unknown layout: any plausible CPU table of the right length, preferring the SRAM-rail ones.
        let plausible = tables.filter {
            $0.mhz.count == states && $0.isAscending && ($0.mhz.first ?? 0) >= 300 && ($0.mhz.last ?? 0) <= 8000
        }
        let pool = plausible.contains { $0.sram } ? plausible.filter(\.sram) : plausible
        return pool.first { !claimed.contains($0.key) } ?? pool.first
    }
}

// MARK: - IOReport (CPU residency / frequency / power)

final class IOReportSampler {
    private typealias CopyInGroup = @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFMutableDictionary>?
    private typealias Merge = @convention(c) (CFMutableDictionary, CFDictionary, CFTypeRef?) -> Void
    private typealias GetStr = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    private typealias Create = @convention(c) (UnsafeRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?) -> UnsafeRawPointer?
    private typealias Samples = @convention(c) (UnsafeRawPointer, CFMutableDictionary?, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias Delta = @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias IntVal = @convention(c) (CFDictionary, Int32) -> Int64
    private typealias Count = @convention(c) (CFDictionary) -> Int32
    private typealias NameAt = @convention(c) (CFDictionary, Int32) -> Unmanaged<CFString>?

    private let group: GetStr, subgroup: GetStr, channelName: GetStr, unitLabel: GetStr
    private let samples: Samples, delta: Delta, intValue: IntVal
    private let stateCount: Count, stateName: NameAt, stateResidency: IntVal

    private let subscription: UnsafeRawPointer
    private let subscribed: CFMutableDictionary
    private var previous: CFDictionary?
    private var previousTime: UInt64 = 0

    private let dvfs: [DVFSTable]
    private let accKeys: [String]
    private let perfLevelLabels: [String]
    private var tierTables: [CoreKind: [Double]] = [:]
    private var claimedKeys = Set<String>()
    private var stalePowerSamples = 0

    /// Human-readable notes on what was detected, printed by `--dump` to help diagnose other Macs.
    private(set) var diagnostics: [String] = []

    init?() {
        guard let h = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW) else { return nil }
        func load<T>(_ name: String, _ type: T.Type) -> T? {
            dlsym(h, name).map { unsafeBitCast($0, to: type) }
        }
        guard let copyIn = load("IOReportCopyChannelsInGroup", CopyInGroup.self),
              let merge = load("IOReportMergeChannels", Merge.self),
              let group = load("IOReportChannelGetGroup", GetStr.self),
              let subgroup = load("IOReportChannelGetSubGroup", GetStr.self),
              let channelName = load("IOReportChannelGetChannelName", GetStr.self),
              let unitLabel = load("IOReportChannelGetUnitLabel", GetStr.self),
              let create = load("IOReportCreateSubscription", Create.self),
              let samples = load("IOReportCreateSamples", Samples.self),
              let delta = load("IOReportCreateSamplesDelta", Delta.self),
              let intValue = load("IOReportSimpleGetIntegerValue", IntVal.self),
              let stateCount = load("IOReportStateGetCount", Count.self),
              let stateName = load("IOReportStateGetNameForIndex", NameAt.self),
              let stateResidency = load("IOReportStateGetResidency", IntVal.self) else { return nil }

        self.group = group; self.subgroup = subgroup; self.channelName = channelName; self.unitLabel = unitLabel
        self.samples = samples; self.delta = delta; self.intValue = intValue
        self.stateCount = stateCount; self.stateName = stateName; self.stateResidency = stateResidency

        // Only the three groups we need keeps each sample cheap. Groups a Mac doesn't have are skipped.
        let wanted: [(String, String?)] = [
            ("Energy Model", nil),
            ("CPU Stats", "CPU Core Performance States"),
            ("GPU Stats", "GPU Performance States"),
        ]
        var merged: CFMutableDictionary?
        var found: [String] = []
        for (g, sg) in wanted {
            guard let c = copyIn(g as CFString, sg as CFString?, 0, 0, 0)?.takeRetainedValue() else { continue }
            found.append(g)
            if let m = merged { merge(m, c, nil) } else { merged = c }
        }
        guard let channels = merged else { return nil }

        var sub: Unmanaged<CFMutableDictionary>?
        guard let subscription = create(nil, channels, &sub, 0, nil), let subscribed = sub?.takeUnretainedValue() else { return nil }
        self.subscription = subscription
        self.subscribed = subscribed

        let (tables, acc) = Self.loadDVFS()
        self.dvfs = tables
        self.accKeys = acc
        self.perfLevelLabels = perfLevels().compactMap { $0.name.first.map { String($0).uppercased() } }
        diagnostics.append("ioreport groups: \(found.joined(separator: ", "))")
        diagnostics.append("dvfs tables: \(tables.count), acc-clusters: \(acc.isEmpty ? "none" : acc.joined(separator: ","))")
        diagnostics.append("performance levels: \(perfLevelLabels.isEmpty ? "none" : perfLevelLabels.joined(separator: ","))")

        _ = sampleRaw() // baseline
    }

    // MARK: sampling

    private func sampleRaw() -> (delta: CFDictionary, seconds: Double)? {
        guard let current = samples(subscription, subscribed, nil)?.takeRetainedValue() else { return nil }
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        defer { previous = current; previousTime = now }
        guard let prev = previous, now > previousTime,
              let d = delta(prev, current, nil)?.takeRetainedValue() else { return nil }
        return (d, Double(now - previousTime) / 1e9)
    }

    private struct CoreSample {
        var name: String
        var kind: CoreKind
        var states: [(name: String, residency: Double)]
        var activeStateCount: Int { states.filter { !CPUTopology.idleStates.contains($0.name) }.count }
    }

    private func readStates(_ ch: CFDictionary) -> [(name: String, residency: Double)] {
        (0..<Int(stateCount(ch))).map { i in
            (stateName(ch, Int32(i))?.takeUnretainedValue() as String? ?? "", Double(stateResidency(ch, Int32(i))))
        }
    }

    func sample() -> SoCReading? {
        guard let (d, dt) = sampleRaw(),
              let channels = (d as NSDictionary)["IOReportChannels"] as? [CFDictionary] else { return nil }

        var cores: [CoreSample] = []
        var energy: [String: Double] = [:]       // watts by channel name
        var gpuStates: [(name: String, residency: Double)]?

        for ch in channels {
            let g = string(group, ch), sg = string(subgroup, ch), name = string(channelName, ch)
            switch g {
            case "Energy Model":
                let joules = Double(intValue(ch, 0)) * Self.joulesPerUnit(string(unitLabel, ch))
                energy[name] = joules / dt
            case "CPU Stats" where sg == "CPU Core Performance States":
                guard let kind = CoreKind(channel: name) else { continue }
                cores.append(CoreSample(name: name, kind: kind, states: readStates(ch)))
            case "GPU Stats" where sg == "GPU Performance States":
                if gpuStates == nil { gpuStates = readStates(ch) }
            default: break
            }
        }

        // --- CPU tiers
        let kinds = Set(cores.map(\.kind)).sorted()
        let labels = CPUTopology.tierLabels(kinds: kinds, perfLevels: perfLevelLabels)
        var tiers: [CPUTier] = []
        for (index, kind) in kinds.enumerated() {
            let members = cores.filter { $0.kind == kind }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            let stateTotal = members.map(\.activeStateCount).max() ?? 0
            let table = tierTable(kind: kind, fromTop: kinds.count - 1 - index, states: stateTotal, label: labels[kind] ?? "?")

            var usage: [Double] = []
            var active = 0.0, idle = 0.0, weighted = 0.0
            for core in members {
                var total = 0.0, coreActive = 0.0, k = 0
                for (name, res) in core.states {
                    total += res
                    if name == "IDLE" { idle += res }
                    if !CPUTopology.idleStates.contains(name) {
                        coreActive += res
                        weighted += res * (k < table.count ? table[k] : 0)
                        k += 1
                    }
                }
                active += coreActive
                usage.append(total > 0 ? coreActive / total : 0)
            }
            // Effective frequency: idle (clock-gated) time counts at the lowest P-state, so a quiet
            // cluster reads its floor instead of flickering to whatever a brief burst ran at.
            let floor = table.first ?? 0
            let denom = active + idle
            let freq = table.isEmpty ? 0 : (denom > 0 ? (weighted + idle * floor) / denom : floor)
            tiers.append(CPUTier(label: labels[kind] ?? "CPU", cores: usage, freqMHz: freq))
        }

        // --- GPU
        var gpuFreq = 0.0
        var gpuActive: Double?
        if let states = gpuStates {
            let table = Self.gpuTable(dvfs)
            let total = states.reduce(0) { $0 + $1.residency }
            var active = 0.0, weighted = 0.0, k = 0
            for (name, res) in states where !CPUTopology.idleStates.contains(name) {
                active += res
                weighted += res * (k < table.count ? table[k] : 0)
                k += 1
            }
            gpuFreq = active > 0 ? weighted / active : (table.first ?? 0)
            gpuActive = total > 0 ? active / total : 0
        }

        // --- Power
        var power = PowerReading()
        for (name, watts) in energy {
            guard let cls = EnergyClass(channel: name) else { continue }
            switch cls {
            case .cpu: power.cpu += watts
            case .gpu: power.gpu += watts
            case .ane: power.ane += watts
            case .dram: power.dram += watts
            }
        }
        if power.cpu == 0 {      // older layouts without an aggregate: sum the cluster totals
            power.cpu = energy.filter { k, _ in CoreKind(channel: k) != nil && !k.contains("_") && !k.contains("SRAM") }
                .values.reduce(0, +)
        }
        if power.gpu == 0 { power.gpu = energy["GPU"] ?? 0 }

        // Counters that exist but never move (e.g. a macOS version that gates them) must read "unavailable", not 0 W.
        let moving = power.cpu + power.gpu + power.dram + power.ane > 0
        stalePowerSamples = moving ? 0 : stalePowerSamples + 1
        let powerAvailable = !energy.isEmpty && stalePowerSamples < 5

        return SoCReading(tiers: tiers, gpuFreqMHz: gpuFreq, gpuActive: gpuActive, power: power, powerAvailable: powerAvailable)
    }

    // MARK: helpers

    private func string(_ f: GetStr, _ ch: CFDictionary) -> String {
        f(ch)?.takeUnretainedValue() as String? ?? ""
    }

    private static func joulesPerUnit(_ unit: String) -> Double {
        switch unit {
        case "mJ": return 1e-3
        case "uJ", "µJ": return 1e-6
        case "nJ": return 1e-9
        default: return 1e-3
        }
    }

    private func tierTable(kind: CoreKind, fromTop: Int, states: Int, label: String) -> [Double] {
        if let t = tierTables[kind] { return t }
        let pick = CPUTopology.chooseTable(kind: kind, fromTop: fromTop, states: states,
                                           accKeys: accKeys, tables: dvfs, claimed: claimedKeys)
        if let pick { claimedKeys.insert(pick.key) }
        diagnostics.append("tier \(label) (\(kind)): \(states) states → \(pick?.key ?? "no matching table")")
        tierTables[kind] = pick?.mhz ?? []
        return tierTables[kind] ?? []
    }

    /// GPU table without its leading 0 entry (the "off" state).
    private static func gpuTable(_ tables: [DVFSTable]) -> [Double] {
        guard let t = tables.first(where: { $0.key == "voltage-states9" })?.mhz else { return [] }
        return t.first == 0 ? Array(t.dropFirst()) : t
    }

    /// DVFS tables live on the `pmgr` registry node (M1–M5) or `pmgr-child` (M6 and later).
    private static func loadDVFS() -> (tables: [DVFSTable], accClusters: [String]) {
        var out: [DVFSTable] = []
        var seen = Set<String>()
        var acc: [String] = []
        for nodeName in ["pmgr", "pmgr-child"] {
            var iter: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceNameMatching(nodeName), &iter) == KERN_SUCCESS else { continue }
            var entry = IOIteratorNext(iter)
            while entry != 0 {
                var props: Unmanaged<CFMutableDictionary>?
                if IORegistryEntryCreateCFProperties(entry, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                   let dict = props?.takeRetainedValue() as? [String: Any] {
                    if acc.isEmpty, let data = dict["acc-clusters"] as? Data { acc = CPUTopology.accClusterKeys(data) }
                    for (key, value) in dict where key.hasPrefix("voltage-states") && !seen.contains(key) {
                        guard let data = value as? Data, data.count >= 8 else { continue }
                        let freqs: [Double] = data.withUnsafeBytes { raw in
                            (0..<(data.count / 8)).map { Double(raw.loadUnaligned(fromByteOffset: $0 * 8, as: UInt32.self)) }
                        }
                        // Older chips store Hz, newer ones kHz.
                        let mhz = freqs.map { $0 >= 1e8 ? $0 / 1e6 : $0 / 1e3 }
                        let digits = key.dropFirst("voltage-states".count).prefix { $0.isNumber }
                        seen.insert(key)
                        out.append(DVFSTable(key: key, number: Int(digits) ?? 0, sram: key.hasSuffix("-sram"), mhz: mhz))
                    }
                }
                IOObjectRelease(entry)
                entry = IOIteratorNext(iter)
            }
            IOObjectRelease(iter)
        }
        return (out.sorted { $0.number < $1.number }, acc)
    }
}

// MARK: - Monitor

final class Monitor: ObservableObject {
    @Published private(set) var snapshot = Snapshot()
    @Published private(set) var history = History()
    @Published private(set) var topProcesses: [ProcessMem] = []
    @Published private(set) var countersAvailable = true
    /// Seconds between readings. Chosen in the dashboard settings and remembered across launches.
    @Published private(set) var refreshInterval: Double
    static let intervalChoices: [Double] = [1, 3, 5, 10]
    let chip: ChipInfo

    /// SB_NO_IOREPORT=1 forces the fallback path (as on Intel Macs and VMs), for testing.
    let sampler = ProcessInfo.processInfo.environment["SB_NO_IOREPORT"] == nil ? IOReportSampler() : nil
    private let sensors = SensorReader()
    private let ticks = CPUTicks()
    private let queue = DispatchQueue(label: "siliconbar.telemetry", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var detailVisible = false
    private var lastProcessRefresh = 0.0
    private var queueInterval: Double          // queue's copy of refreshInterval
    private var scheduledInterval = 0.0        // what the running timer uses

    init() {
        chip = ChipInfo.detect(gpuCores: sensors.gpuCoreCount())
        countersAvailable = sampler != nil
        let saved = UserDefaults.standard.double(forKey: "refreshInterval")
        let interval = Self.intervalChoices.contains(saved) ? saved : 5
        refreshInterval = interval
        queueInterval = interval
    }

    func setRefreshInterval(_ seconds: Double) {
        guard Self.intervalChoices.contains(seconds), seconds != refreshInterval else { return }
        refreshInterval = seconds
        UserDefaults.standard.set(seconds, forKey: "refreshInterval")
        queue.async { [weak self] in
            self?.queueInterval = seconds
            self?.reconcile()
        }
    }

    var diagnostics: [String] {
        var lines = sampler?.diagnostics ?? ["ioreport: unavailable (using tick counters)"]
        lines.append("temperature sensors: \(sensors.sensorFamily)")
        return lines
    }

    /// Sampling runs only while something can show it: the menu bar item is on screen, or the dashboard is open.
    /// Everything below touches its state on `queue` only.
    private var started = false
    private var barVisible = true

    func start() {
        queue.async { [weak self] in
            self?.started = true
            self?.reconcile()
        }
    }

    /// The menu bar item is on screen (not hidden, screen on, session active).
    func setBarVisible(_ visible: Bool) {
        queue.async { [weak self] in
            guard let self, self.barVisible != visible else { return }
            self.barVisible = visible
            self.reconcile()
        }
    }

    /// The process list is only worth computing while the dashboard is on screen.
    func setDetailVisible(_ visible: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            self.detailVisible = visible
            if visible { self.refreshProcesses() }
            self.reconcile()
        }
    }

    /// Starts, retimes or stops the timer so it only ticks while someone can see the result.
    private func reconcile() {
        let shouldRun = started && (barVisible || detailVisible)
        if shouldRun, timer == nil {
            // The counters are deltas since the previous read. Take a throwaway reading so the first tick
            // covers one interval, not the whole time we were paused.
            _ = collect()
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.setEventHandler { [weak self] in self?.step() }
            schedule(t)
            t.resume()
            timer = t
        } else if shouldRun, let t = timer, scheduledInterval != queueInterval {
            schedule(t)
        } else if !shouldRun, let t = timer {
            t.cancel()
            timer = nil
        }
    }

    /// First reading after 1 s (so a launch, resume or new setting shows up quickly), then the chosen beat.
    private func schedule(_ t: DispatchSourceTimer) {
        scheduledInterval = queueInterval
        let leeway = Int(min(1000, queueInterval * 200))      // slack lets the OS coalesce wakeups
        t.schedule(deadline: .now() + 1, repeating: queueInterval, leeway: .milliseconds(leeway))
    }

    func collect() -> Snapshot {
        var soc = sampler?.sample()
        let coreLoad = ticks.sample()          // always advance, so the fallback is ready the moment it's needed

        // Fallbacks so CPU never silently reads 0%: no IOReport at all (Intel, VMs), or no recognisable cores.
        if !coreLoad.isEmpty {
            let tier = CPUTier(label: "CPU", cores: coreLoad, freqMHz: 0)
            if soc == nil, sampler == nil {
                soc = SoCReading(tiers: [tier], powerAvailable: false)
            } else if var s = soc, s.tiers.isEmpty {
                s.tiers = [tier]
                soc = s
            }
        }

        var gpu = sensors.gpuStats()
        if !gpu.hasUtilization, let active = soc?.gpuActive {
            gpu.utilization = active
        }
        return Snapshot(memory: MemoryReader.read(), soc: soc, gpu: gpu, dieTemp: sensors.dieTemperature())
    }

    private func step() {
        let snap = collect()
        // Walking every process is the costliest part of a tick, so it never runs more than every 3 s.
        if detailVisible, ProcessInfo.processInfo.systemUptime - lastProcessRefresh >= 3 { refreshProcesses() }
        DispatchQueue.main.async {
            self.snapshot = snap
            self.history.push(snap)
        }
    }

    private func refreshProcesses() {
        lastProcessRefresh = ProcessInfo.processInfo.systemUptime
        let procs = ProcessReader.topByMemory(limit: 3)
        DispatchQueue.main.async { self.topProcesses = procs }
    }
}
