<p align="center"><img src="docs/icon.png" width="128" alt="Siliconbar icon"></p>

# Siliconbar

A native macOS menu bar monitor for CPU, GPU, memory, swap, power, Neural Engine and temperature. Click the menu bar item for a full dashboard.

It reads Apple's hardware counters itself: no `sudo`, no helper tools, no network access.

<p align="center">
  <img src="docs/dashboard-light.png" width="300" alt="Dashboard, light mode">
  <img src="docs/dashboard-dark.png" width="300" alt="Dashboard, dark mode">
</p>
<p align="center">
  <img src="docs/menubar-dark.png" width="520" alt="Menu bar item">
</p>

## Install

Requires macOS 14 (Sonoma) or later. Works on Apple silicon and Intel (universal binary); see [Compatibility](#compatibility).

### Homebrew

```sh
brew tap abhinavreddygodhala/siliconbar https://github.com/abhinavreddygodhala/siliconbar
brew install --cask siliconbar
```

> **Homebrew 7 and later** refuse casks from third-party taps until you trust them. If `brew install` reports an untrusted tap, run `brew trust abhinavreddygodhala/siliconbar` and install again.

Update or remove later:

```sh
brew upgrade --cask siliconbar
brew uninstall --cask --zap siliconbar   # --zap also deletes saved preferences
```

### Download the DMG

1. Download `Siliconbar-<version>.dmg` from the [latest release](https://github.com/abhinavreddygodhala/siliconbar/releases/latest).
2. Open it and drag **Siliconbar** to **Applications**.
3. Launch it from Applications. The item appears in the menu bar (there is no Dock icon).

### "Apple could not verify Siliconbar is free of malware"

Siliconbar is not notarized by Apple (that needs a paid Apple Developer account), so on first launch macOS shows a warning with **Done** and **Move to Trash** buttons. This is the standard dialog for any app that isn't notarized; it is not a virus detection. The full source is in this repo, and you can [build it yourself](#build-from-source) if you'd rather not trust the download.

To allow it, **click Done (not Move to Trash)**, then:

- **macOS 15 and later:** open **System Settings → Privacy & Security**, scroll down to the message saying Siliconbar was blocked, click **Open Anyway**, and authenticate.
- **macOS 14:** right-click the app and choose **Open**, then **Open** again.
- **Or in Terminal, on any version:** `xattr -dr com.apple.quarantine /Applications/Siliconbar.app`, then open the app normally.

You only need to do this once.

The Homebrew install handles this for you.

### Build from source

You need Xcode or the Command Line Tools (`xcode-select --install`) with Swift 5.9 or newer.

```sh
git clone https://github.com/abhinavreddygodhala/siliconbar.git
cd siliconbar
./build.sh                  # builds Siliconbar.app (universal: arm64 + x86_64)
open Siliconbar.app
```

To make your own DMG: `scripts/make-dmg.sh` (writes `dist/Siliconbar-<version>.dmg`).

### Start at login

Right-click the menu bar item and tick **Launch at Login**. If it doesn't stick, move the app to `/Applications` first and toggle it again. You can review it under System Settings → General → Login Items.

## Using it

| Action | Result |
| --- | --- |
| **Click** the menu bar item | Opens or closes the dashboard. It also closes when you click elsewhere, right-click the item, switch Space, or the display sleeps. |
| **Right-click** the item | Choose which columns appear in the menu bar, toggle **Launch at Login**, or **Quit**. The menu stays open while you tick several columns. |
| **Slider button** in the dashboard header | Opens settings: show or hide dashboard sections (at least one always stays on) and choose the refresh interval. Click the checkmark to return to the dashboard. |

**Menu bar columns:**

| Column | Shows |
| --- | --- |
| `CPU` | Average busy ratio across all cores |
| `GPU` | GPU utilization |
| `MEM` | Memory used (App + Wired + Compressed) as a share of RAM |
| `SWAP` | Swap in use |
| `PWR` | Total SoC power (CPU + GPU + ANE + DRAM), in watts |
| `ANE` | Estimated Neural Engine load |
| `TEMP` | Average SoC die temperature |

With nothing saved, the bar shows CPU, GPU, MEM, SWAP, PWR and ANE. Columns your Mac can't supply (for example power on an Intel Mac) are left out of the menu bar automatically.

**Dashboard:**

- **Memory**: used GB, a history of the last 60 readings (5 minutes at the default refresh), a stacked bar (App / Wired / Compressed / Cached), swap and the memory-pressure state. Definitions match Activity Monitor.
- **Processors**: one row per CPU tier (for example `P-CPU` and `S-CPU` on an M5 Pro) with usage, core count, frequency and history, plus GPU (utilization, frequency, memory) and the Neural Engine.
- **Power & Thermals**: CPU / GPU / ANE / DRAM watts, the total, and die temperature.
- **Top Memory Users**: the top three apps, with helper processes rolled up into their app (a browser and its renderers count as one).

It uses well under 1% CPU at the default 5-second refresh and ~45 MB of RAM. To keep power draw low:

- Readings are taken every 5 seconds by default. Choose 1, 3, 5 or 10 seconds under **Refresh every**: click the menu bar item, then the sliders button at the top right of the dashboard. The choice is remembered.
- Sampling pauses completely while the menu bar item can't be seen (display or Mac asleep, another user's session in front, the item hidden or the menu bar auto-hidden) and resumes when it is back.
- The dashboard is only built while it is open, and the process list is only refreshed then.

### About the ANE percentage

macOS has no utilization counter for the Neural Engine, only its energy use. The ANE percentage is an **estimate**: ANE watts divided by an assumed ~8 W full load, capped at 100%. The measured wattage is shown beside it in the dashboard. Expect 0% unless something is actually using the Neural Engine.

## Compatibility

Tested on **Apple silicon M-series** Macs; hands-on runs were on an M1 and an M5 Pro. If something looks wrong on yours, please open an issue with the output of `--dump` (see [Troubleshooting](#troubleshooting)).

| Hardware | Status |
| --- | --- |
| Apple M-series (M1 and later, including Pro, Max and Ultra) | Tested |
| Intel Macs and virtual machines | Partial: memory, swap, pressure, processes and per-core CPU usage. No frequency, power or ANE. |

The widget hides what it can't read instead of showing fake zeros:

- A CPU tier whose frequency table can't be matched shows `—` for MHz; usage still works.
- If energy counters are missing or stop updating, the power card becomes "Thermals", the ANE row disappears, and `PWR`/`ANE` leave the menu bar.
- If there is no readable temperature sensor, the die temperature is hidden.
- If no hardware counters are available at all, CPU usage falls back to the kernel's per-core load, labelled simply `CPU`.

## How it works

Everything is read in-process on a background queue, at the refresh interval you choose (5 seconds by default).

| Data | Source |
| --- | --- |
| Memory breakdown | `host_statistics64` (App = internal − purgeable; Wired; Compressed; Cached = external + purgeable) |
| Swap, pressure | `vm.swapusage`, `kern.memorystatus_vm_pressure_level`, `kern.memorystatus_level` |
| Top processes | `proc_listallpids` + `proc_pid_rusage` (`ri_phys_footprint`), grouped by app bundle |
| CPU usage per tier, GPU residency | IOReport "CPU Stats" / "GPU Stats" state-residency channels |
| CPU / GPU frequency | IOReport residency weighted by the DVFS tables in the IORegistry (`pmgr` / `pmgr-child`, `acc-clusters`). Idle time counts at the lowest P-state. |
| Power (CPU / GPU / ANE / DRAM) | IOReport "Energy Model" channels, scaled to watts |
| GPU utilization and memory | IORegistry `IOAccelerator` → `PerformanceStatistics` |
| Die temperature | IOHID temperature sensors |
| CPU fallback | `host_processor_info` tick counters |
| Chip name and tiers | `machdep.cpu.brand_string`, `hw.perflevel*` |

Nothing about the chip is hardcoded. Core tiers are recognised from channel-name patterns (`ECPU`, `MCPU`, `PCPU`), tier labels come from the OS's performance-level names, and a frequency table is only accepted if its length matches the tier's real number of P-states, so a wrong guess shows `—` rather than a wrong number. Energy counters that read zero for five readings in a row are treated as unavailable.

IOReport and the IOHID event system are **undocumented Apple interfaces**. They are read-only and need no special entitlement, but they can change between macOS releases, and they make the app unsuitable for the Mac App Store.

## Command-line flags

Run the binary inside the app bundle:

```sh
M=/Applications/Siliconbar.app/Contents/MacOS/Siliconbar
```

| Flag | What it does |
| --- | --- |
| `$M --dump` | Prints one reading (chip, memory, CPU tiers, GPU, power, temperature, top processes) and a **diagnostics** block showing which counters and frequency tables were detected. Include it in bug reports. |
| `$M --selftest` | Runs ~40 checks of the chip-detection logic plus a live check of this Mac. Exits non-zero on failure. |
| `$M --render <dir>` | Writes dashboard and menu bar PNGs (light and dark) for this machine. |
| `SB_NO_IOREPORT=1 $M --dump` | Forces the no-counters fallback path, as on Intel Macs or VMs. |

## Troubleshooting

**The menu bar item doesn't appear.** On a notched MacBook with a crowded menu bar, macOS hides items that don't fit. Quit another menu bar app or hide some of its items, then relaunch. Choosing fewer columns also makes the item narrower.

**A value shows `—`.** Run `--dump` and read the diagnostics block. A line like `tier P (m): 15 states → no matching table` means that chip's frequency table couldn't be matched (usage still works; only MHz is blank). Please open an issue and paste the block.

**`PWR` / `ANE` are missing.** Your Mac or macOS version isn't reporting energy counters, and the widget hides them. `--dump` prints `power: unavailable on this Mac`.

**ANE reads 0%.** Normal when nothing is using the Neural Engine.

**"Siliconbar can't be opened."** See the Gatekeeper steps under [Download the DMG](#download-the-dmg).

## Uninstall

Right-click the menu bar item, untick **Launch at Login**, and choose **Quit**. Then:

- **Homebrew:** `brew uninstall --cask --zap siliconbar`
- **Manual:** delete `/Applications/Siliconbar.app`, and optionally run `defaults delete io.github.abhinavreddygodhala.Siliconbar` to remove saved preferences.

## Project layout

```
Package.swift                 SwiftPM manifest (one executable target, macOS 14, links IOKit)
build.sh                      Builds the universal app bundle (ad-hoc signed)
scripts/make-dmg.sh           Builds the app and packages dist/Siliconbar-<version>.dmg
scripts/make-icon.sh           Regenerates Resources/AppIcon.icns from scripts/make-icon.swift
scripts/release.sh            Publishes a GitHub release and updates the Homebrew cask
Casks/siliconbar.rb        Homebrew cask (written by release.sh)
Sources/Siliconbar/
  main.swift                  Entry point and the --dump / --selftest / --render modes
  App.swift                   Status item, popover, right-click menu, menu bar rendering
  UI.swift                    SwiftUI dashboard
  Telemetry.swift             Data collection and chip-detection logic
Resources/AppIcon.icns         App icon (copied into the bundle by build.sh)
docs/                         README screenshots and release notes
```

## Limitations

- Intel Macs have not been verified on real hardware.
- Depends on undocumented interfaces that a future macOS release could change.
- The ANE percentage is an estimate, not a measured utilization.
- Not notarized, so downloaded copies need the one-time approval described above.
- The popover has a fixed width and no always-on-top mode, by design.

## License

[MIT](LICENSE)
