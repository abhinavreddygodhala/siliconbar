import SwiftUI

// MARK: - Formatting

enum Fmt {
    static func gb(_ bytes: UInt64, digits: Int = 1) -> String {
        String(format: "%.\(digits)f", Double(bytes) / 1_073_741_824)
    }
    static func size(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824
        return gb >= 1 ? String(format: "%.1f GB", gb) : String(format: "%.0f MB", Double(bytes) / 1_048_576)
    }
    static func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
    static func mhz(_ v: Double) -> String { v > 0 ? "\(Int(v.rounded())) MHz" : "—" }
    static func watts(_ v: Double) -> String { String(format: v >= 10 ? "%.1f" : "%.2f", v) }
}

extension MemoryPressure {
    var color: Color {
        switch self {
        case .normal: .green
        case .warning: .orange
        case .critical: .red
        }
    }
}

// MARK: - What the widget shows

enum DisplaySection: String, CaseIterable, Identifiable {
    case memory, cpu, gpu, ane, power, processes
    var id: String { rawValue }

    var title: String {
        switch self {
        case .memory: "Memory"
        case .cpu: "CPU Cores"
        case .gpu: "GPU"
        case .ane: "Neural Engine"
        case .power: "Power & Thermals"
        case .processes: "Top Memory Users"
        }
    }

    var symbol: String {
        switch self {
        case .memory: "memorychip"
        case .cpu: "cpu"
        case .gpu: "display"
        case .ane: "brain"
        case .power: "bolt.fill"
        case .processes: "list.number"
        }
    }
}

/// Which sections the dashboard shows. Remembered across launches.
final class DisplayOptions: ObservableObject {
    static let shared = DisplayOptions()
    @Published private(set) var hidden: Set<DisplaySection>

    private init() {
        let raw = UserDefaults.standard.stringArray(forKey: "hiddenSections") ?? []
        hidden = Set(raw.compactMap(DisplaySection.init(rawValue:)))
    }

    func shows(_ section: DisplaySection) -> Bool { !hidden.contains(section) }
    var visibleCount: Int { DisplaySection.allCases.count - hidden.count }

    func set(_ section: DisplaySection, visible: Bool) {
        if visible { hidden.remove(section) }
        else if visibleCount > 1 { hidden.insert(section) }      // never hide everything
        UserDefaults.standard.set(hidden.map(\.rawValue), forKey: "hiddenSections")
    }
}

// MARK: - Dashboard

struct DashboardView: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject private var options = DisplayOptions.shared
    @State private var editing = ProcessInfo.processInfo.environment["SB_EDITING"] != nil   // test hook

    var body: some View {
        let s = monitor.snapshot
        VStack(spacing: 10) {
            header
            ZStack(alignment: .top) {
                VStack(spacing: 10) {
                    if options.shows(.memory) {
                        MemoryCard(memory: s.memory, history: monitor.history.memory)
                    }
                    if options.shows(.cpu) || options.shows(.gpu) || options.shows(.ane) {
                        ProcessingCard(snapshot: s, history: monitor.history, available: monitor.countersAvailable,
                                       showCPU: options.shows(.cpu), showGPU: options.shows(.gpu), showANE: options.shows(.ane))
                    }
                    if options.shows(.power), s.soc?.powerAvailable != false || s.dieTemp != nil {
                        PowerCard(snapshot: s, history: monitor.history.power, available: monitor.countersAvailable)
                    }
                    if options.shows(.processes) {
                        ProcessesCard(processes: monitor.topProcesses)
                    }
                }
                .opacity(editing ? 0 : 1)
                .allowsHitTesting(!editing)
                .accessibilityHidden(editing)

                if editing {
                    MetricPicker(options: options, monitor: monitor)
                        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }
            }
            .frame(minHeight: 300, alignment: .top)   // room for the picker even when few sections are shown
        }
        .padding(14)
        .frame(width: 348)
        .animation(.smooth(duration: 0.25), value: options.hidden)
        .animation(.smooth(duration: 0.25), value: editing)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(monitor.chip.name).font(.headline)
                Text(monitor.chip.subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            HeaderButton(symbol: editing ? "checkmark" : "slider.horizontal.3",
                         active: editing,
                         help: editing ? "Done" : "Choose what the widget shows",
                         label: editing ? "Done choosing metrics" : "Choose metrics") { editing.toggle() }
        }
        .padding(.horizontal, 4)
    }
}

struct HeaderButton: View {
    var symbol: String
    var active: Bool
    var help: String
    var label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(active ? Color.accentColor : Color.secondary)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.primary.opacity(active ? 0.10 : 0.06)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(label)
    }
}

struct MetricPicker: View {
    @ObservedObject var options: DisplayOptions
    @ObservedObject var monitor: Monitor

    var body: some View {
        Card {
            Text("Show in widget").font(.subheadline.weight(.semibold))
            Text("Hide what you don't need. The rest gets more room, so everything is larger at the same window size.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                ForEach(DisplaySection.allCases) { section in
                    let isOn = options.shows(section)
                    HStack {
                        HStack(spacing: 8) {
                            Image(systemName: section.symbol).frame(width: 20).foregroundStyle(.secondary)
                            Text(section.title)
                        }
                        .font(.subheadline)
                        Spacer()
                        Toggle(section.title, isOn: Binding(get: { isOn }, set: { options.set(section, visible: $0) }))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .disabled(isOn && options.visibleCount == 1)
                    }
                }
            }
            .padding(.top, 2)

            Divider().opacity(0.5)

            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "timer").frame(width: 20).foregroundStyle(.secondary)
                    Text("Refresh every")
                }
                .font(.subheadline)
                Spacer()
                Picker("Refresh every", selection: Binding(get: { monitor.refreshInterval },
                                                          set: { monitor.setRefreshInterval($0) })) {
                    ForEach(Monitor.intervalChoices, id: \.self) { Text(Self.label($0)).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
            }
            Text("Longer intervals use less power.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private static func label(_ seconds: Double) -> String {
        seconds == 1 ? "1 second" : "\(Int(seconds)) seconds"
    }
}

// MARK: - Cards

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 9) { content }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.primary.opacity(0.055))
            )
    }
}

struct CardTitle: View {
    var title: String
    var symbol: String
    var body: some View {
        Label(title, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
    }
}

struct MemoryCard: View {
    var memory: MemorySnapshot
    var history: [Double]

    private var segments: [(String, UInt64, Color)] {
        [("App", memory.app, .blue),
         ("Wired", memory.wired, .orange),
         ("Compressed", memory.compressed, .purple),
         ("Cached", memory.cached, .teal)]
    }

    var body: some View {
        Card {
            HStack {
                CardTitle(title: "Memory", symbol: "memorychip")
                Spacer()
                PressureBadge(pressure: memory.pressure, percent: memory.pressurePercent)
            }

            HStack(alignment: .bottom, spacing: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(Fmt.gb(memory.used))
                            .font(.system(size: 36, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Text("GB").font(.title3.weight(.medium)).foregroundStyle(.secondary)
                    }
                    Text("of \(Fmt.gb(memory.total, digits: 0)) GB used")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                Sparkline(values: history, color: memory.pressure.color)
                    .frame(height: 40)
                    .accessibilityHidden(true)
            }

            StackedBar(parts: segments.map { ($0.1, $0.2) }, total: memory.total)
                .frame(height: 10)
                .accessibilityHidden(true)

            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                      spacing: 6) {
                ForEach(segments, id: \.0) { name, bytes, color in
                    LegendItem(color: color, name: name, value: Fmt.size(bytes))
                }
            }

            Divider().opacity(0.5)

            HStack {
                Text("Swap").font(.subheadline)
                Spacer()
                Text("\(Fmt.gb(memory.swapUsed, digits: 2)) of \(Fmt.gb(memory.swapTotal, digits: 2)) GB")
                    .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}

struct PressureBadge: View {
    var pressure: MemoryPressure
    var percent: Int

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(pressure.color).frame(width: 7, height: 7)
            Text("Pressure \(pressure.title)").font(.caption.weight(.medium))
        }
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(Capsule().fill(pressure.color.opacity(0.16)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Memory pressure \(pressure.title), \(percent) percent")
    }
}

struct LegendItem: View {
    var color: Color
    var name: String
    var value: String

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(name).font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value).font(.caption.weight(.medium)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

struct ProcessingCard: View {
    var snapshot: Snapshot
    var history: History
    var available: Bool
    var showCPU = true
    var showGPU = true
    var showANE = true

    private func color(_ label: String) -> Color {
        switch label {
        case "E": .mint
        case "P", "CPU": .blue
        default: .indigo
        }
    }

    private var title: String {
        switch (showCPU, showGPU, showANE) {
        case (false, true, false): "Graphics"
        case (false, false, true): "Neural Engine"
        default: "Processors"
        }
    }

    var body: some View {
        Card {
            CardTitle(title: title, symbol: showCPU ? "cpu" : (showGPU ? "display" : "brain"))
            if let soc = snapshot.soc {
                if showCPU {
                    ForEach(soc.tiers) { tier in
                        MetricRow(title: tier.label == "CPU" ? "CPU" : "\(tier.label)-CPU",
                                  subtitle: "\(tier.cores.count) cores",
                                  value: Fmt.percent(tier.usage),
                                  detail: Fmt.mhz(tier.freqMHz),
                                  color: color(tier.label),
                                  values: history.tiers[tier.label] ?? [])
                    }
                }
                if showGPU {
                    MetricRow(title: "GPU",
                              subtitle: snapshot.gpu.memAlloc > 0 ? "\(Fmt.size(snapshot.gpu.memInUse)) memory" : "Graphics",
                              value: Fmt.percent(snapshot.gpu.utilization),
                              detail: Fmt.mhz(soc.gpuFreqMHz),
                              color: .green,
                              values: history.gpu)
                }
                if showANE && soc.powerAvailable {
                    MetricRow(title: "ANE",
                              subtitle: "Neural Engine",
                              value: Fmt.percent(soc.power.aneLoad),
                              detail: "\(Fmt.watts(soc.power.ane)) W",
                              color: .pink,
                              values: history.ane,
                              maxValue: PowerReading.aneFullLoadWatts)
                }
            } else if available {
                // Same rows as the live layout, so the card keeps its height once data arrives.
                let rows: [(String, String, Bool)] = [("P-CPU", "Performance", showCPU), ("S-CPU", "Super", showCPU),
                                                       ("GPU", "Graphics", showGPU), ("ANE", "Neural Engine", showANE)]
                ForEach(rows.filter(\.2), id: \.0) { t in
                    MetricRow(title: t.0, subtitle: t.1, value: "—", detail: "Measuring", color: .gray, values: [])
                }
            } else {
                Text("Hardware counters are unavailable on this Mac.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

struct MetricRow: View {
    var title: String
    var subtitle: String
    var value: String
    var detail: String
    var color: Color
    var values: [Double]
    var maxValue: Double = 1

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 96, alignment: .leading)
            Sparkline(values: values, color: color, maxValue: maxValue).frame(height: 26).accessibilityHidden(true)
            VStack(alignment: .trailing, spacing: 1) {
                Text(value)
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                Text(detail).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            .frame(width: 76, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

struct PowerCard: View {
    var snapshot: Snapshot
    var history: [Double]
    var available: Bool

    var body: some View {
        let p = snapshot.soc?.power ?? PowerReading()
        let hasPower = snapshot.soc?.powerAvailable ?? true
        let die = Stat(label: "Die", value: snapshot.dieTemp.map { String(format: "%.0f", $0) } ?? "—", unit: "°C")
        Card {
            HStack {
                CardTitle(title: hasPower ? "Power & Thermals" : "Thermals", symbol: hasPower ? "bolt.fill" : "thermometer.medium")
                Spacer()
                if available && hasPower {
                    Text("\(Fmt.watts(p.total)) W")
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                }
            }
            if hasPower {
                HStack(spacing: 0) {
                    Stat(label: "CPU", value: Fmt.watts(p.cpu), unit: "W")
                    Stat(label: "GPU", value: Fmt.watts(p.gpu), unit: "W")
                    Stat(label: "ANE", value: Fmt.watts(p.ane), unit: "W")
                    Stat(label: "DRAM", value: Fmt.watts(p.dram), unit: "W")
                    die
                }
            } else {
                HStack {
                    Text("Power readings aren't available on this Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    die.frame(width: 70)
                }
            }
        }
    }
}

struct Stat: View {
    var label: String
    var value: String
    var unit: String

    var body: some View {
        VStack(spacing: 2) {
            Text(label).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(value).font(.system(.callout, design: .rounded).weight(.semibold)).monospacedDigit()
                Text(unit).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct ProcessesCard: View {
    var processes: [ProcessMem]

    var body: some View {
        Card {
            CardTitle(title: "Top Memory Users", symbol: "list.number")
            if processes.isEmpty {
                ForEach(0..<3, id: \.self) { _ in
                    VStack(spacing: 4) {
                        HStack {
                            Text("Measuring…").font(.subheadline).foregroundStyle(.secondary)
                            Spacer()
                            Text("—").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Capsule().fill(Color.primary.opacity(0.08)).frame(height: 3)
                    }
                }
            } else {
                let maxBytes = Double(processes.first?.bytes ?? 1)
                ForEach(processes) { p in
                    VStack(spacing: 4) {
                        HStack {
                            Text(p.name).font(.subheadline).lineLimit(1)
                            if p.count > 1 {
                                Text("×\(p.count)").font(.caption).foregroundStyle(.tertiary)
                            }
                            Spacer()
                            Text(Fmt.size(p.bytes)).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                        }
                        GeometryReader { geo in
                            Capsule().fill(Color.accentColor.opacity(0.55))
                                .frame(width: max(3, geo.size.width * Double(p.bytes) / maxBytes))
                        }
                        .frame(height: 3)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

// MARK: - Charts

struct StackedBar: View {
    var parts: [(UInt64, Color)]
    var total: UInt64

    var body: some View {
        GeometryReader { geo in
            let gap: CGFloat = 1.5
            let usable = geo.size.width - gap * CGFloat(max(parts.count - 1, 0))
            HStack(spacing: gap) {
                ForEach(parts.indices, id: \.self) { i in
                    let frac = total == 0 ? 0 : Double(parts[i].0) / Double(total)
                    Rectangle().fill(parts[i].1.gradient)
                        .frame(width: max(0, usable * frac))
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.08))
            .clipShape(Capsule())
        }
    }
}

struct Sparkline: View {
    var values: [Double]
    var color: Color
    var maxValue: Double = 1

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let n = History.capacity
            let shown = Array(values.suffix(n))
            let offset = n - shown.count
            let pts: [CGPoint] = shown.enumerated().map { i, v in
                CGPoint(x: w * CGFloat(i + offset) / CGFloat(n - 1),
                        y: h - (h - 2) * CGFloat(min(max(v / maxValue, 0), 1)) - 1)
            }
            ZStack {
                Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                if pts.count > 1 {
                    Path { p in
                        p.move(to: CGPoint(x: pts[0].x, y: h))
                        pts.forEach { p.addLine(to: $0) }
                        p.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: h))
                        p.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [color.opacity(0.32), color.opacity(0.02)],
                                         startPoint: .top, endPoint: .bottom))
                    Path { p in
                        p.move(to: pts[0])
                        pts.dropFirst().forEach { p.addLine(to: $0) }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }
}
