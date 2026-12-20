import AppKit
import SwiftUI
import Combine
import ServiceManagement

// MARK: - Menu bar stats

enum BarStat: String, CaseIterable {
    case cpu, gpu, mem, swap, power, ane, temp

    var label: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .mem: "MEM"
        case .swap: "SWAP"
        case .power: "PWR"
        case .ane: "ANE"
        case .temp: "TEMP"
        }
    }

    var menuTitle: String {
        switch self {
        case .cpu: "CPU Usage"
        case .gpu: "GPU Usage"
        case .mem: "Memory Used"
        case .swap: "Swap Used"
        case .power: "SoC Power"
        case .ane: "Neural Engine Usage"
        case .temp: "Die Temperature"
        }
    }

    /// Widest value this column can show; keeps the item from jittering as numbers change.
    var widest: String {
        switch self {
        case .cpu, .gpu, .mem: "100%"
        case .swap: "88.8G"
        case .power: "88.8W"
        case .ane: "100%"
        case .temp: "100°"
        }
    }

    func value(_ s: Snapshot) -> String {
        switch self {
        case .cpu: Fmt.percent(s.cpuUsage)
        case .gpu: Fmt.percent(s.gpu.utilization)
        case .mem: Fmt.percent(s.memory.usedFraction)
        case .swap:
            s.memory.swapUsed == 0 ? "0" : String(format: "%.1fG", Double(s.memory.swapUsed) / 1_073_741_824)
        case .power:
            s.soc.map { String(format: "%.1fW", $0.power.total) } ?? "—"
        case .ane:
            s.soc.map { Fmt.percent($0.power.aneLoad) } ?? "—"
        case .temp:
            s.dieTemp.map { String(format: "%.0f°", $0) } ?? "—"
        }
    }

    /// Whether this Mac can show the stat. Unsupported columns are dropped from the menu bar rather than shown as dashes.
    func isSupported(_ s: Snapshot) -> Bool {
        guard let soc = s.soc else { return true }          // not sampled yet
        switch self {
        case .power, .ane: return soc.powerAvailable
        case .temp: return s.dieTemp != nil
        default: return true
        }
    }

    var spoken: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .mem: "memory"
        case .swap: "swap"
        case .power: "power"
        case .ane: "neural engine"
        case .temp: "temperature"
        }
    }
}

/// Renders the stat columns as one template image so macOS tints it for light/dark mode and the wallpaper.
enum BarRenderer {
    static let labelFont = NSFont.systemFont(ofSize: 7.5, weight: .semibold)
    static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
    static let spacing: CGFloat = 9
    static let height: CGFloat = 22

    static func image(stats: [BarStat], snapshot: Snapshot) -> NSImage {
        let labelAttrs: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: NSColor.black.withAlphaComponent(0.62), .kern: 0.3]
        let valueAttrs: [NSAttributedString.Key: Any] = [.font: valueFont, .foregroundColor: NSColor.black]

        struct Column { var label: String; var value: String; var width: CGFloat }
        let columns = stats.map { stat -> Column in
            let w = max((stat.label as NSString).size(withAttributes: labelAttrs).width,
                        (stat.widest as NSString).size(withAttributes: valueAttrs).width)
            return Column(label: stat.label, value: stat.value(snapshot), width: ceil(w))
        }
        let width = max(1, columns.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(columns.count - 1, 0)))

        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for c in columns {
                let l = (c.label as NSString), v = (c.value as NSString)
                let lw = l.size(withAttributes: labelAttrs).width
                let vw = v.size(withAttributes: valueAttrs).width
                l.draw(at: NSPoint(x: x + (c.width - lw) / 2, y: 12.5), withAttributes: labelAttrs)
                v.draw(at: NSPoint(x: x + (c.width - vw) / 2, y: 0.5), withAttributes: valueAttrs)
                x += c.width + spacing
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

// MARK: - Controller

final class StatusItemController: NSObject, NSPopoverDelegate {
    private let monitor: Monitor
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var cancellables = Set<AnyCancellable>()
    private let defaults = UserDefaults.standard

    private var stats: [BarStat] {
        didSet {
            defaults.set(stats.map(\.rawValue), forKey: "barStats")
            refresh(monitor.snapshot)
        }
    }

    init(monitor: Monitor) {
        self.monitor = monitor
        let saved = (defaults.stringArray(forKey: "barStats") ?? []).compactMap(BarStat.init(rawValue:))
        stats = saved.isEmpty ? [.cpu, .gpu, .mem, .swap, .power, .ane] : saved
        super.init()

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        let host = NSHostingController(rootView: DashboardView(monitor: monitor))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host

        monitor.$snapshot
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.refresh($0) }
            .store(in: &cancellables)

        refresh(monitor.snapshot)
    }

    // MARK: status item

    private func refresh(_ snapshot: Snapshot) {
        guard let button = statusItem.button else { return }
        let shown = stats.filter { $0.isSupported(snapshot) }
        let visible = shown.isEmpty ? stats : shown
        button.image = BarRenderer.image(stats: visible, snapshot: snapshot)
        button.imagePosition = .imageOnly
        button.setAccessibilityLabel(visible.map { "\($0.spoken) \($0.value(snapshot))" }.joined(separator: ", "))
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    // MARK: popover

    private func showPopover() {
        guard let button = statusItem.button else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
        monitor.setDetailVisible(true)
    }

    func popoverDidClose(_ notification: Notification) {
        monitor.setDetailVisible(false)
    }

    // MARK: context menu

    private func showMenu() {
        // Toggles are checkboxes embedded in the menu: clicking a view inside a menu doesn't dismiss it,
        // so the menu stays open until you click outside (or choose Quit).
        let menu = NSMenu()
        menu.addItem(NSMenuItem.sectionHeader(title: "Show in Menu Bar"))
        for stat in BarStat.allCases {
            menu.addItem(checkboxItem(stat.menuTitle, id: stat.rawValue, on: stats.contains(stat), action: #selector(statToggled(_:))))
        }
        menu.addItem(.separator())
        menu.addItem(checkboxItem("Launch at Login", id: "login", on: SMAppService.mainApp.status == .enabled,
                                  action: #selector(loginToggled(_:))))
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Memory Widget", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func checkboxItem(_ title: String, id: String, on: Bool, action: Selector) -> NSMenuItem {
        let width: CGFloat = 244, height: CGFloat = 22
        let button = NSButton(checkboxWithTitle: title, target: self, action: action)
        button.state = on ? .on : .off
        button.identifier = NSUserInterfaceItemIdentifier(id)
        button.font = NSFont.menuFont(ofSize: 0)
        button.frame = NSRect(x: 14, y: 1, width: width - 28, height: height - 2)   // whole row is clickable
        let row = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        row.addSubview(button)
        let item = NSMenuItem()
        item.view = row
        return item
    }

    @objc private func statToggled(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let stat = BarStat(rawValue: raw) else { return }
        if sender.state == .on {
            stats = BarStat.allCases.filter { stats.contains($0) || $0 == stat }   // keep a stable order
        } else if stats.count > 1 {
            stats.removeAll { $0 == stat }
        } else {
            sender.state = .on      // never leave the menu bar item empty
        }
    }

    @objc private func loginToggled(_ sender: NSButton) {
        do {
            if sender.state == .on { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Launch at login failed: \(error.localizedDescription)")
        }
        sender.state = SMAppService.mainApp.status == .enabled ? .on : .off   // show what actually happened
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var monitor: Monitor?
    private var controller: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let monitor = Monitor()
        self.monitor = monitor
        controller = StatusItemController(monitor: monitor)
        monitor.start()
    }
}

