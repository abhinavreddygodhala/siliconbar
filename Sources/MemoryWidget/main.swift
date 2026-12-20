import AppKit
import SwiftUI

// MARK: - Entry point

/// `MemoryWidget --dump` prints one reading to stdout, for checking the counters without the UI.
func runDump() {
    let monitor = Monitor()
    _ = monitor.collect()
    Thread.sleep(forTimeInterval: 1.0)
    let s = monitor.collect()
    print("chip: \(monitor.chip.name) — \(monitor.chip.subtitle)")
    let m = s.memory
    print(String(format: "memory: used %.2f GB of %.0f GB | app %.2f wired %.2f compressed %.2f cached %.2f | swap %.2f/%.2f GB | pressure %@ (%d%%)",
                 Double(m.used) / 1_073_741_824, Double(m.total) / 1_073_741_824,
                 Double(m.app) / 1_073_741_824, Double(m.wired) / 1_073_741_824,
                 Double(m.compressed) / 1_073_741_824, Double(m.cached) / 1_073_741_824,
                 Double(m.swapUsed) / 1_073_741_824, Double(m.swapTotal) / 1_073_741_824,
                 m.pressure.title, m.pressurePercent))
    if let soc = s.soc {
        for t in soc.tiers {
            print(String(format: "%@: %.1f%% active @ %@ (%d cores)", t.label == "CPU" ? "CPU" : "\(t.label)-CPU", t.usage * 100, t.freqMHz > 0 ? String(format: "%.0f MHz", t.freqMHz) : "n/a", t.cores.count))
        }
        print(String(format: "GPU: %.0f%% util @ %.0f MHz | mem %.2f in use / %.2f alloc GB",
                     s.gpu.utilization * 100, soc.gpuFreqMHz,
                     Double(s.gpu.memInUse) / 1_073_741_824, Double(s.gpu.memAlloc) / 1_073_741_824))
        print(String(format: "power: %@ | die %@",
                     soc.powerAvailable
                        ? String(format: "cpu %.2f gpu %.2f ane %.2f dram %.2f total %.2f W", soc.power.cpu, soc.power.gpu, soc.power.ane, soc.power.dram, soc.power.total)
                        : "unavailable on this Mac",
                     s.dieTemp.map { String(format: "%.1f°C", $0) } ?? "n/a"))
    } else {
        print("IOReport sample unavailable")
    }
    print("--- diagnostics (include this when reporting a problem on another Mac)")
    for line in monitor.diagnostics { print("  " + line) }
    for p in ProcessReader.topByMemory(limit: 3) {
        print(String(format: "top: %@ ×%d %.2f GB", p.name, p.count, Double(p.bytes) / 1_073_741_824))
    }
}



/// `MemoryWidget --selftest` checks the chip-detection logic against the channel naming used by each Apple-silicon
/// generation (names taken from the open-source monitors macmon and SocPowerBuddy, plus this Mac's own dump).
func runSelfTest() -> Int32 {
    var failures = 0
    func check(_ ok: Bool, _ what: String) {
        if !ok { failures += 1 }
        print((ok ? "  ok   " : "  FAIL ") + what)
    }
    func table(_ key: String, count: Int, from: Double, step: Double) -> DVFSTable {
        let number = Int(key.dropFirst("voltage-states".count).prefix { $0.isNumber }) ?? 0
        return DVFSTable(key: key, number: number, sram: key.hasSuffix("-sram"), mhz: (0..<count).map { from + Double($0) * step })
    }

    print("core channel names")
    let names: [(String, CoreKind?)] = [
        ("ECPU0", .e), ("PCPU12", .p), ("MCPU1_3", .m), ("EACC_ECPU0", .e), ("PACC0_MCPU2", .m),
        ("PACC0_PCPU0", .p), ("DIE_0_PCPU1_CPU0", .p), ("DIE_1_ECPU0_CPU2", .e), ("MCPM0", nil), ("PCPM", nil), ("GPUPH", nil),
    ]
    for (name, kind) in names { check(CoreKind(channel: name) == kind, "\(name) → \(kind.map { "\($0)" } ?? "ignored")") }

    print("tier labels")
    func labels(_ kinds: [CoreKind], _ perf: [String]) -> [String] {
        let l = CPUTopology.tierLabels(kinds: kinds, perfLevels: perf)
        return kinds.sorted().map { l[$0] ?? "?" }
    }
    check(labels([.e, .p], ["E", "P"]) == ["E", "P"], "M1–M4: Efficiency + Performance → E, P")
    check(labels([.e, .p], ["E", "S"]) == ["E", "S"], "M5: Efficiency + Super → E, S")
    check(labels([.m, .p], ["P", "S"]) == ["P", "S"], "M5 Pro/Max: Performance + Super → P, S")
    check(labels([.e, .m, .p], ["E", "P", "S"]) == ["E", "P", "S"], "M6: three tiers → E, P, S")
    check(labels([.e, .p], []) == ["E", "P"], "no OS tier names: E + P")
    check(labels([.m, .p], []) == ["P", "S"], "no OS tier names: M + P → P, S")
    check(labels([.p], []) == ["P"], "single tier")

    print("acc-clusters (this Mac's bytes)")
    let accData = Data([0x16,0,0,0,0,0,0,0, 0x17,1,0,0,0,0,0,0, 0x05,2,0,0,0,0,0,0])
    let acc = CPUTopology.accClusterKeys(accData)
    check(acc == ["voltage-states22-sram", "voltage-states23-sram", "voltage-states5-sram"], "parsed \(acc)")

    print("frequency tables")
    let m5 = [table("voltage-states22-sram", count: 15, from: 1344, step: 200), table("voltage-states23-sram", count: 15, from: 1344, step: 200),
              table("voltage-states5-sram", count: 20, from: 1308, step: 170)]
    check(CPUTopology.chooseTable(kind: .p, fromTop: 0, states: 20, accKeys: acc, tables: m5, claimed: [])?.key == "voltage-states5-sram", "M5 Pro super tier → voltage-states5-sram")
    check(CPUTopology.chooseTable(kind: .m, fromTop: 1, states: 15, accKeys: acc, tables: m5, claimed: [])?.key == "voltage-states23-sram", "M5 Pro performance tier → acc-clusters entry")
    let m1 = [table("voltage-states1-sram", count: 5, from: 600, step: 400), table("voltage-states5-sram", count: 15, from: 600, step: 200),
              table("voltage-states9", count: 10, from: 0, step: 100)]
    check(CPUTopology.chooseTable(kind: .e, fromTop: 1, states: 5, accKeys: [], tables: m1, claimed: [])?.key == "voltage-states1-sram", "M1 efficiency tier → voltage-states1-sram")
    check(CPUTopology.chooseTable(kind: .p, fromTop: 0, states: 15, accKeys: [], tables: m1, claimed: [])?.key == "voltage-states5-sram", "M1 performance tier → voltage-states5-sram")
    let a = table("voltage-states1-sram", count: 12, from: 972, step: 200), b = table("voltage-states5-sram", count: 20, from: 1440, step: 170)
    let m6acc = ["voltage-states1-sram", "voltage-states5-sram"]
    check(CPUTopology.chooseTable(kind: .p, fromTop: 0, states: 20, accKeys: m6acc, tables: [a, b], claimed: [])?.key == "voltage-states5-sram", "M6 super tier → PACC table")
    check(CPUTopology.chooseTable(kind: .m, fromTop: 1, states: 20, accKeys: m6acc, tables: [a, b], claimed: ["voltage-states5-sram"])?.key == "voltage-states5-sram", "M6 performance tier shares the PACC table (cluster entry rejected on length)")
    check(CPUTopology.chooseTable(kind: .e, fromTop: 2, states: 12, accKeys: m6acc, tables: [a, b], claimed: [])?.key == "voltage-states1-sram", "M6 efficiency tier → EACC table")
    check(CPUTopology.chooseTable(kind: .p, fromTop: 0, states: 9, accKeys: acc, tables: m5, claimed: []) == nil, "no table of the right length → nil, not a wrong guess")
    let unit = [table("voltage-states5-sram", count: 12, from: 600, step: 100), table("voltage-states30-sram", count: 20, from: 800, step: 100)]
    check(CPUTopology.chooseTable(kind: .p, fromTop: 0, states: 20, accKeys: [], tables: unit, claimed: [])?.key == "voltage-states30-sram", "known key with the wrong length is rejected; matching table found by length")

    print("energy channels")
    let energy: [(String, String)] = [
        ("CPU Energy", "cpu"), ("DIE_0_CPU Energy", "cpu"), ("DIE_1_CPU Energy", "cpu"), ("GPU Energy", "gpu"),
        ("ANE", "ane"), ("ANE0", "ane"), ("ANE0_1", "ane"), ("DRAM", "dram"), ("DRAM0", "dram"),
        ("GPU SRAM Energy", "-"), ("PCIe Port 0 Energy", "-"), ("MCPU0", "-"), ("DCS", "-"),
    ]
    for (name, expect) in energy {
        let got = EnergyClass(channel: name).map { "\($0)" } ?? "-"
        check(got == expect, "\(name) → \(got)")
    }

    print("this Mac, live")
    let monitor = Monitor()
    _ = monitor.collect()
    Thread.sleep(forTimeInterval: 1.0)
    let snap = monitor.collect()
    check(!(snap.soc?.tiers.isEmpty ?? true), "CPU tiers detected: \(snap.soc?.tiers.map { "\($0.label)×\($0.cores.count)" }.joined(separator: " ") ?? "none")")
    if monitor.sampler != nil {
        check(snap.soc?.tiers.allSatisfy { $0.freqMHz > 0 } ?? false, "every tier has a frequency table")
        check(snap.soc?.powerAvailable ?? false, "energy counters are updating")
    }
    check(snap.memory.total > 0 && snap.memory.used > 0, "memory read")

    print(failures == 0 ? "\nall checks passed" : "\n\(failures) check(s) FAILED")
    return failures == 0 ? 0 : 1
}

/// `MemoryWidget --render <dir>` writes PNGs of the dashboard (light + dark) and the menu bar strip.
@MainActor func runRender(into dir: String) {
    let monitor = Monitor()
    monitor.start()
    monitor.setDetailVisible(true)
    RunLoop.main.run(until: Date().addingTimeInterval(8))   // let history and the process list fill in
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

    func write(_ image: NSImage?, _ name: String) {
        guard let tiff = image?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }
    for (scheme, name) in [(ColorScheme.light, "light"), (ColorScheme.dark, "dark")] {
        let view = DashboardView(monitor: monitor)
            .background(scheme == .dark ? Color(white: 0.16) : Color(white: 0.96))
            .environment(\.colorScheme, scheme)
        let r = ImageRenderer(content: view)
        r.scale = 2
        write(r.nsImage, "dashboard-\(name)")

        // Menu bar strip: template image drawn in the bar's foreground colour.
        let strip = BarRenderer.image(stats: [.cpu, .gpu, .mem, .swap, .power, .ane], snapshot: monitor.snapshot)
        let tint = scheme == .dark ? Color.white : Color.black
        let bar = HStack { Image(nsImage: strip).renderingMode(.template).foregroundStyle(tint) }
            .padding(.horizontal, 12).frame(height: 30)
            .background(scheme == .dark ? Color(white: 0.2) : Color(white: 0.85))
        let rb = ImageRenderer(content: bar)
        rb.scale = 3
        write(rb.nsImage, "menubar-\(name)")
    }
}

if let i = CommandLine.arguments.firstIndex(of: "--render"), i + 1 < CommandLine.arguments.count {
    MainActor.assumeIsolated { runRender(into: CommandLine.arguments[i + 1]) }
    exit(0)
}

if CommandLine.arguments.contains("--selftest") {
    exit(runSelfTest())
}

if CommandLine.arguments.contains("--dump") {
    runDump()
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
