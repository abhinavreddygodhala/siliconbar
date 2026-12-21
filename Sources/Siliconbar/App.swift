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

    // What the bar currently shows, so identical text isn't re-rendered every second.
    private var renderedKey = ""
    // Reasons the menu bar item can't be seen; any of them pauses sampling.
    private var screenAsleep = false
    private var systemAsleep = false
    private var sessionInactive = false
    private var barActive = true
    private var outsideClickMonitor: Any?          // installed only while the dashboard is open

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
        popover.delegate = self      // the dashboard view is created on open and released on close

        monitor.$snapshot
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.refresh($0) }
            .store(in: &cancellables)

        refresh(monitor.snapshot)
        observeVisibility()
    }

    // MARK: visibility

    /// Sampling is paused whenever the menu bar item can't be seen: hidden or covered (full-screen app, menu bar
    /// auto-hidden), display asleep, system asleep, or another user's session in front.
    private func observeVisibility() {
        // The status item's window moves when the menu bar auto-hides or the item is pushed off screen.
        // (Its occlusionState is no use here: it never reports .visible for status bar windows.)
        let nc = NotificationCenter.default
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification,
                     NSWindow.didChangeOcclusionStateNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let self, let window = note.object as? NSWindow, window === self.statusItem.button?.window else { return }
                self.updateActivity()
            }
        }
        let ws = NSWorkspace.shared.notificationCenter
        let flags: [(NSNotification.Name, ReferenceWritableKeyPath<StatusItemController, Bool>, Bool)] = [
            (NSWorkspace.screensDidSleepNotification, \.screenAsleep, true),
            (NSWorkspace.screensDidWakeNotification, \.screenAsleep, false),
            (NSWorkspace.willSleepNotification, \.systemAsleep, true),
            (NSWorkspace.didWakeNotification, \.systemAsleep, false),
            (NSWorkspace.sessionDidResignActiveNotification, \.sessionInactive, true),
            (NSWorkspace.sessionDidBecomeActiveNotification, \.sessionInactive, false),
        ]
        for (name, key, value) in flags {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self[keyPath: key] = value
                if value { self.popover.close() }      // an open dashboard would keep sampling behind a dark screen
                self.updateActivity()
            }
        }
        // Switching Space doesn't deactivate the app, so .transient alone would leave the dashboard up.
        ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.popover.close()
        }
        updateActivity()
    }

    /// Whether the item is actually drawn on a display. When unsure (not laid out yet) this says yes: a wrong
    /// "yes" costs a little power, a wrong "no" would freeze the numbers.
    private var itemOnScreen: Bool {
        guard statusItem.isVisible else { return false }
        guard let window = statusItem.button?.window, window.frame.height > 0 else { return true }
        return window.isVisible && NSScreen.screens.contains { $0.frame.intersects(window.frame) }
    }

    private func updateActivity() {
        let active = itemOnScreen && !screenAsleep && !systemAsleep && !sessionInactive
        guard active != barActive else { return }
        barActive = active
        monitor.setBarVisible(active)
    }

    // MARK: status item

    private func refresh(_ snapshot: Snapshot) {
        guard let button = statusItem.button else { return }
        let shown = stats.filter { $0.isSupported(snapshot) }
        let visible = shown.isEmpty ? stats : shown
        // Most ticks don't change a single printed digit; skip drawing and layout when nothing would differ.
        let key = visible.map { "\($0.rawValue)=\($0.value(snapshot))" }.joined(separator: "|")
        guard key != renderedKey else { return }
        renderedKey = key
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
        monitor.setDetailVisible(true)
        let host = NSHostingController(rootView: DashboardView(monitor: monitor))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
        // Clicks in other apps and other menu bar items don't always dismiss a .transient popover.
        // A global monitor only sees events sent elsewhere, so clicks in the dashboard or on our icon don't count.
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.popover.close()
        }
    }

    // Animate opening and closing, but resize instantly: an animated resize makes the header slide.
    func popoverDidShow(_ notification: Notification) { popover.animates = false }
    func popoverWillClose(_ notification: Notification) { popover.animates = true }

    func popoverDidClose(_ notification: Notification) {
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
        // Drop the SwiftUI tree: a hidden dashboard would otherwise keep re-rendering on every sample.
        popover.contentViewController = nil
        monitor.setDetailVisible(false)
    }

    // MARK: context menu

    private func showMenu() {
        popover.close()      // a right-click on our own icon doesn't count as "outside", so close it ourselves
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
        let quit = NSMenuItem(title: "Quit Siliconbar", action: #selector(quit), keyEquivalent: "q")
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

