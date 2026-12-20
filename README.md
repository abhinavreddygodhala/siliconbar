# Memory Widget

A native macOS menu bar monitor for CPU, GPU, memory, swap, power, Neural Engine and temperature, in the spirit of [macmon](https://github.com/vladkens/macmon), but a self-contained SwiftUI/AppKit app. Click the menu bar item for a full dashboard.

It reads Apple's hardware counters itself. It does **not** shell out to `powermetrics` or macmon, needs **no sudo**, and never touches the network.

<p align="center">
  <img src="docs/dashboard-light.png" width="300" alt="Dashboard, light mode">
  <img src="docs/dashboard-dark.png" width="300" alt="Dashboard, dark mode">
</p>
<p align="center">
  <img src="docs/menubar-dark.png" width="520" alt="Menu bar item">
</p>

> Screenshots are rendered by the app itself (`--render`, see [Command-line flags](#command-line-flags)). The live popover uses native Liquid Glass / system controls, which that offscreen renderer can't draw, so it looks slightly different on screen.

## Contents

- [Features](#features)
- [Requirements](#requirements)
- [Install](#install)
- [Using it](#using-it)
- [Compatibility](#compatibility)
- [How it works](#how-it-works)
- [Command-line flags](#command-line-flags)
- [Troubleshooting](#troubleshooting)
- [Uninstall](#uninstall)
- [Project layout](#project-layout)
- [Limitations](#limitations)
- [Credits](#credits)

## Features

**Menu bar.** One compact item with fixed-width columns (label above value) so it never jitters. Pick any of:

| Column | Shows |
| --- | --- |
| `CPU` | Average busy ratio across all cores |
| `GPU` | GPU utilization |
| `MEM` | Memory used (App + Wired + Compressed) as a share of RAM |
| `SWAP` | Swap in use |
| `PWR` | Total SoC power (CPU + GPU + ANE + DRAM), in watts |
| `ANE` | Estimated Neural Engine load, in % |
| `TEMP` | Average SoC die temperature |

**Dashboard (click the item).**

- **Memory**: used GB, 60-second history, a stacked bar (App / Wired / Compressed / Cached), swap, and the macOS memory-pressure state. Definitions match Activity Monitor.
- **Processors**: one row per CPU tier with per-tier usage, core count, effective frequency and history (for example `P-CPU` and `S-CPU` on an M5 Pro), plus GPU (utilization, frequency, GPU memory) and ANE.
- **Power & Thermals**: CPU / GPU / ANE / DRAM watts, total, and die temperature.
- **Top Memory Users**: top three apps, with helper processes rolled up into their `.app` bundle (a browser and its renderers count as one).

**Customization.** Right-click the menu bar item to choose which columns appear. The menu stays open while you tick several. The slider button in the dashboard header hides or shows whole dashboard sections.

**Adapts to the machine.** Core tiers, labels and frequency tables are detected at runtime rather than hardcoded, and anything a Mac can't report is hidden instead of shown as a fake zero. See [Compatibility](#compatibility).

**Light on resources.** About 1% CPU and ~45 MB RAM while running. The process list is only computed while the dashboard is open.

## Requirements

- macOS 14 (Sonoma) or later
- Apple silicon or Intel Mac (the build is universal), but see [Compatibility](#compatibility) for what is verified
- To build: Xcode 15+ or the Command Line Tools with Swift 5.9+ (developed with Xcode 26.1 / Swift 6.2)

## Install

There is no packaged release yet, so you build it from source. It takes about a minute.

### 1. Get the toolchain (skip if you have Xcode)

```sh
xcode-select --install
```

### 2. Clone and build

```sh
git clone https://github.com/abhinavreddygodhala/memory-widget.git
cd memory-widget
./build.sh
```

`build.sh` compiles a **universal binary** (arm64 + x86_64) in release mode and assembles `MemoryWidget.app` next to the script. The bundle is a menu bar agent (`LSUIElement`, so no Dock icon) and is ad-hoc code signed.

Confirm the architectures if you like:

```sh
lipo -info MemoryWidget.app/Contents/MacOS/MemoryWidget
# Architectures in the fat file: ... are: x86_64 arm64
```

### 3. Run it

```sh
open MemoryWidget.app
```

The item appears in the menu bar. To keep it permanently, drag `MemoryWidget.app` to `/Applications`, or:

```sh
cp -R MemoryWidget.app /Applications/
open /Applications/MemoryWidget.app
```

### 4. Start at login (optional)

Right-click the menu bar item and tick **Launch at Login**. (macOS may show a notification the first time; you can review it under System Settings → General → Login Items.)

### Gatekeeper note

An app you build yourself runs without prompts. If you build on one Mac and copy the app to another (AirDrop, download), macOS quarantines it and, because it is ad-hoc signed rather than notarized, may refuse to open it. Either right-click → **Open** once, or clear the quarantine flag:

```sh
xattr -dr com.apple.quarantine /Applications/MemoryWidget.app
```

### Rebuilding after changes

Quit the running copy first, then build and relaunch:

```sh
pkill -f "MemoryWidget.app/Contents/MacOS/MemoryWidget"
./build.sh && open MemoryWidget.app
```

## Using it

| Action | Result |
| --- | --- |
| **Click** the menu bar item | Opens or closes the dashboard. Clicking elsewhere dismisses it. |
| **Right-click** the item | Menu: choose menu bar columns, toggle **Launch at Login**, **Quit**. The menu stays open while you toggle columns and closes when you click outside it. |
| **Slider button** in the dashboard header | Choose which dashboard sections are shown (Memory, CPU, GPU, ANE, Power, Processes). At least one always stays on. |

Your choices are stored in `UserDefaults` under the bundle id `dev.local.MemoryWidget` (`barStats`, `hiddenSections`). With nothing saved, the bar shows CPU, GPU, MEM, SWAP, PWR and ANE.

Columns a Mac can't supply (for example power on an Intel Mac) are dropped from the menu bar automatically, but remain listed in the right-click menu.

### About the ANE percentage

macOS exposes **no utilization counter for the Neural Engine**, only its energy use. The ANE figure is therefore an **estimate**: ANE watts divided by an assumed ~8 W full load (the same convention asitop uses), capped at 100%. The real wattage is always shown next to it in the dashboard. Expect `0%` unless something is actually running on the Neural Engine (Core ML models, Apple Intelligence features, and so on).

## Compatibility

> **Honest status:** this has only been run on an **Apple M5 Pro** (macOS 26). Everything else below is based on reading how other open-source monitors handle each chip generation, and on a self-test against those naming patterns. If you try it on another Mac, please open an issue with the output of `--dump` (see [Troubleshooting](#troubleshooting)).

| Hardware | Status | Notes |
| --- | --- | --- |
| M5 Pro | ✅ **Verified** | 12 P + 6 S cores, GPU, ANE, power, temperature. |
| M1–M4 (base, Pro, Max) | 🟡 Expected | Core names `ECPU*`/`PCPU*`; frequency tables from `voltage-states1/5-sram`. Covered by `--selftest`, not by real hardware. |
| M5 base / M5 Max | 🟡 Expected | `ECPU` + `PCPU` (Super), or `MCPU` + `PCPU`. |
| M6 and later | 🟡 Expected | `EACC_`/`PACC0_` names and tables on `pmgr-child`. |
| Ultra (two dies) | 🟡 Expected | `DIE_n_` prefixes; per-die energy channels are summed. |
| Intel Mac | 🟡 Partly | Memory, swap, pressure, processes and per-core CPU usage work. No frequency, power, ANE. GPU/temperature only if macOS exposes them. Runs the x86_64 slice, which was smoke-tested under Rosetta on Apple silicon, not on real Intel hardware. |
| Virtual machines | 🟡 Partly | Same fallback path as Intel. |

Things degrade rather than break:

- A CPU tier whose frequency table can't be matched shows `—` for MHz (usage still works).
- No energy counters, or counters that stop updating (macmon documents this on macOS 27 for tools without a private entitlement), shows "Power readings aren't available", hides the ANE row, and drops the `PWR`/`ANE` columns.
- No readable temperature sensor hides the die temperature.
- No hardware counters at all falls back to the kernel's per-core CPU load, labelled just `CPU`.

## How it works

Everything is read in-process, once per second, on a background queue.

| Data | Source |
| --- | --- |
| Memory breakdown | `host_statistics64`. App = internal − purgeable, Wired, Compressed, Cached = external + purgeable (Activity Monitor's definitions). |
| Swap, pressure | `sysctl vm.swapusage`, `kern.memorystatus_vm_pressure_level`, `kern.memorystatus_level` |
| Top processes | `proc_listallpids` + `proc_pid_rusage` (`ri_phys_footprint`), grouped by owning `.app` |
| CPU usage per tier, GPU residency | **IOReport** (`libIOReport.dylib`) "CPU Stats" and "GPU Stats" state-residency channels |
| CPU/GPU frequency | IOReport residency weighted by the DVFS (P-state) tables in the IORegistry (`pmgr` / `pmgr-child` `voltage-states*`, `acc-clusters`). Idle time counts at the lowest P-state, so quiet clusters read their floor. |
| Power (CPU/GPU/ANE/DRAM) | IOReport "Energy Model" channels, scaled from mJ/µJ/nJ to watts |
| GPU utilization, GPU memory | IORegistry `IOAccelerator` → `PerformanceStatistics` |
| Die temperature | IOHID temperature sensors (`PMU tdie*`, else `*MTR Temp Sensor*`) |
| CPU fallback | `host_processor_info` tick counters |
| Chip name and tiers | `sysctl machdep.cpu.brand_string`, `hw.perflevel*.name` / `.logicalcpu` |

### Detection, not hardcoding

- **Core tiers.** Channel names are classified by substring: `ECPU` (efficiency), `MCPU` (performance, M5 Pro/Max and later), `PCPU` (top tier: performance on M1–M4, "super" on M5+). The full channel name is the unique key, so the different numbering schemes (`PCPU3`, `MCPU1_3`, `PACC0_MCPU2`, `DIE_0_PCPU1_CPU0`) all work.
- **Labels.** Tier letters (E / P / S) come from the OS's own performance-level names, falling back to conventional naming.
- **Frequency tables.** Candidates come from `acc-clusters` (M5 and later), then the known M1–M4 keys, then any plausible ascending table. **A candidate is only accepted if its length equals the tier's real number of P-states**, so a wrong guess is rejected (shown as `—`) instead of displaying wrong numbers.
- **Stale counters.** If energy channels exist but read zero for five consecutive seconds, power is treated as unavailable rather than shown as 0 W.

### Private APIs

IOReport and the IOHID event-system functions are **undocumented Apple interfaces**, loaded with `dlopen`/`dlsym`. They are read-only and need no entitlement or elevated privileges, but they can change between macOS releases, and they make the app unsuitable for the Mac App Store.

## Command-line flags

Run the binary inside the bundle:

```sh
M=MemoryWidget.app/Contents/MacOS/MemoryWidget
```

| Flag | What it does |
| --- | --- |
| `$M --dump` | Prints one reading (chip, memory, per-tier CPU, GPU, power, temperature, top processes) followed by a **diagnostics** block: IOReport groups found, DVFS tables, which table was chosen for each tier, and the sensor family. Include this in bug reports. |
| `$M --selftest` | Runs ~40 checks of the chip-detection logic against channel names and table layouts from each generation, plus a live check of this Mac. Exits non-zero on failure. |
| `$M --render <dir>` | Writes `dashboard-light/dark.png` and `menubar-light/dark.png` for the current machine. |
| `MW_NO_IOREPORT=1 $M --dump` | Forces the no-counters fallback path (as on Intel or VMs), useful for testing. |

To check the Intel slice from an Apple silicon Mac (needs Rosetta):

```sh
arch -x86_64 MemoryWidget.app/Contents/MacOS/MemoryWidget --dump
```

## Troubleshooting

**The menu bar item doesn't appear.** On a notched MacBook with a crowded menu bar, macOS can hide items that don't fit. Quit another menu bar app, or hide some of its items, then relaunch. Choosing fewer columns (right-click) also makes the item narrower.

**A value shows `—` or is missing.** Run `--dump` and read the diagnostics block. A line like `tier P (m): 15 states → no matching table` means the frequency table couldn't be matched on your chip (usage still works, only MHz is blank). Please open an issue and paste the block.

**PWR / ANE are missing.** Your Mac or macOS version isn't reporting energy counters. The widget detects this and hides them. Check `--dump`: it prints `power: unavailable on this Mac`.

**ANE always reads 0%.** That's normal when nothing is using the Neural Engine. See [About the ANE percentage](#about-the-ane-percentage).

**"MemoryWidget can't be opened."** See the [Gatekeeper note](#gatekeeper-note).

**Launch at Login doesn't stick.** The toggle uses `SMAppService`, which tracks the app's path. Move the app to `/Applications` first, then toggle it again. Manage it under System Settings → General → Login Items.

**It uses more CPU than ~1%.** Keep the dashboard closed when not needed (the process list is only refreshed while it's visible). If it persists, run `--dump` and include it in an issue.

## Uninstall

1. Right-click the menu bar item, untick **Launch at Login**, and choose **Quit**.
2. Delete the app:
   ```sh
   rm -rf /Applications/MemoryWidget.app
   ```
3. Remove saved preferences (optional):
   ```sh
   defaults delete dev.local.MemoryWidget
   ```

## Project layout

```
Package.swift                      SwiftPM manifest (one executable target, macOS 14, links IOKit)
build.sh                           Builds a universal binary and assembles + ad-hoc signs MemoryWidget.app
Sources/MemoryWidget/
  main.swift                       Entry point and the --dump / --selftest / --render modes
  App.swift                        NSStatusItem, popover, right-click menu, menu bar image renderer, Launch at Login
  UI.swift                         SwiftUI dashboard: cards, sparklines, section picker, formatting
  Telemetry.swift                  All data collection: memory, processes, IOReport, DVFS tables,
                                   temperature, tick fallback, chip topology logic, Monitor (1 s timer)
docs/                              Screenshots used in this README
```

`Telemetry.swift` keeps the hardware-specific logic in small pure types (`CoreKind`, `CPUTopology`, `EnergyClass`, `DVFSTable`) so it can be tested without hardware; `--selftest` exercises them.

## Limitations

- Verified on one machine (M5 Pro). See [Compatibility](#compatibility).
- Relies on undocumented IOReport/IOHID interfaces, so a future macOS release can break parts of it. The widget is designed to hide what it can't read, but it can't predict every change.
- The ANE percentage is an estimate (power ÷ ~8 W), not a measured utilization.
- Not notarized; ad-hoc signed. Build it yourself, or clear quarantine as described above.
- The top-processes list shows memory footprint by app, not per-process CPU.
- The popover is a fixed 348 pt wide, with no always-on-top or floating mode by design.

## Credits

Research for chip-generation differences (channel names, frequency tables, the macOS 27 counter behavior) came from reading these open-source projects and write-ups. No code from them is used, and macmon is neither bundled nor run:

- [macmon](https://github.com/vladkens/macmon) by vladkens, including its [`sources.rs`](https://github.com/vladkens/macmon/blob/main/src/sources.rs), [`metrics.rs`](https://github.com/vladkens/macmon/blob/main/src/metrics.rs) and [readme](https://github.com/vladkens/macmon/blob/main/readme.md)
- [vladkens: powermetrics notes](https://github.com/vladkens/blog/blob/main/content/2024-08-13-powermetrics.md)
- [SocPowerBuddy](https://github.com/BitesPotatoBacks/SocPowerBuddy) and [M1-CPU-Frequency](https://github.com/BitesPotatoBacks/M1-CPU-Frequency) by BitesPotatoBacks
- [How to discover what Apple silicon CPU cores are doing](https://eclecticlight.co/2024/07/02/how-to-discover-what-apple-silicon-cpu-cores-are-doing/) (The Eclectic Light Company)

## License

[MIT](LICENSE)
