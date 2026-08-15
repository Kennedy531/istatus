# iStatus

A macOS menu bar system monitor. It sits in the top bar showing live readouts,
and clicking it opens a panel with detailed CPU, GPU, thermal, memory, power,
storage and network information.

Native Swift and SwiftUI. No kernel extension, no helper daemon, no network
access, and it never writes to hardware — every reading is pulled read-only
from the SMC and IOKit.

## Build and install

```bash
./build.sh --install
```

That compiles a release build, assembles `iStatus.app`, copies it to
`/Applications` and launches it. To build without installing:

```bash
./build.sh
```

The bundle lands in `build/iStatus.app`. Requires the Xcode Command Line Tools
(`xcode-select --install`) — full Xcode is not needed.

To remove it:

```bash
rm -rf /Applications/iStatus.app
```

## Using it

The menu bar item shows one or two rows of readouts. Click it for the
dashboard, right-click for a short menu (refresh, settings, quit).

The dashboard has four tabs:

- **Overview** — CPU load ring with per-core bars, load average and die
  temperature; GPU load and memory; the memory breakdown (app / wired /
  compressed / cached) with pressure and swap; battery charge, health, cycle
  count and power flow; disk capacity and I/O; network rates and totals.
- **Thermals** — fan speeds against their own min/max range, a summary of CPU,
  GPU, storage and battery temperatures, then every discovered sensor grouped
  by subsystem, plus power draw, voltage and current rails.
- **Processes** — top processes by CPU and by resident memory.
- **System** — machine identity, core counts, uptime and which sensor sources
  are live.

Settings (gear icon, or right-click → Settings) control which readouts appear
in the menu bar, the refresh interval, Celsius or Fahrenheit, whether to list
every sensor or just the hottest few, and launch at login.

## Diagnostics

```bash
/Applications/iStatus.app/Contents/MacOS/iStatus --selftest
```

Prints a full text report of every reading the app can take on this machine —
useful for checking sensor coverage. Pass a path to also render the dashboard
tabs and the menu bar item to PNGs:

```bash
/Applications/iStatus.app/Contents/MacOS/iStatus --selftest ~/Desktop/istatus.png
```

## How the readings are taken

| Data | Source |
| --- | --- |
| CPU load, per core | `host_processor_info` tick deltas |
| Memory | `host_statistics64`, `vm.swapusage` |
| Temperatures, fans, power rails | SMC via `AppleSMC`, with `IOHIDEventSystem` as a fallback |
| GPU load and memory | `IOAccelerator` performance statistics |
| Battery | `AppleSmartBattery` IO registry entry |
| Disk capacity and I/O | `URLResourceValues`, `IOBlockStorageDriver` statistics |
| Network | `getifaddrs` counters, `SCDynamicStore` for the primary interface |
| Processes | `ps` |

Sensors are discovered once at launch by enumerating every SMC key, reading
each one, and keeping those that return a plausible value. That means the app
adapts to whatever chip it's on rather than relying on a hardcoded key list.

A few notes on interpretation:

- **CPU and GPU temperature are reported as an average and a hotspot** across
  all die sensors. Apple exposes several sensors per core, so a single number
  would be arbitrary.
- **Readings below 20 °C are treated as offline.** Power-gated blocks (idle GPU
  clusters especially) report single-digit values that would otherwise drag the
  group average down. The last good reading is kept instead.
- **`PHP*` keys are excluded from power rails.** They report what the USB-C port
  could negotiate (200 W), not actual draw.
- **Process CPU percentages are per core**, so one saturated core reads 100%.
- **Fans stopping completely is normal** on Apple silicon laptops; that shows
  as "Off" rather than 0 RPM.
- Per-die CPU and GPU *wattage* is not shown. That needs `powermetrics`, which
  requires root, and this app deliberately runs unprivileged. Total system draw
  is shown instead, from the SMC's `PSTR` rail.

## Cost

While the panel is closed only the readouts in the menu bar are sampled. Disk
capacity and the process table — the two expensive samplers — run only while
the dashboard is open. The default interval is 2 seconds and is configurable
from 0.5 to 10.

## Layout

```
Sources/iStatus/
  main.swift              entry point; also handles --selftest
  AppDelegate.swift       status item, popover, settings window
  SystemMonitor.swift     owns every monitor, publishes one snapshot per tick
  Preferences.swift       settings, persisted to UserDefaults
  SelfTest.swift          diagnostic report and offscreen rendering
  Core/
    SMC.swift             read-only System Management Controller client
    HIDSensors.swift      IOHIDEventSystem temperature fallback
    SensorRegistry.swift  sensor discovery, naming and grouping
    Formatting.swift      byte, rate, temperature and duration formatting
  Monitors/               one file per subsystem
  UI/                     dashboard, settings, components, menu bar rendering
Tools/GenerateIcon.swift  draws the app icon at build time
build.sh                  compiles, assembles the bundle, ad-hoc signs
```

## Signing

`build.sh` ad-hoc signs the bundle, which is enough to run locally. It is not
notarised, so copying it to another Mac will trip Gatekeeper. Launch at login
uses `SMAppService`; macOS may ask you to approve iStatus under System Settings
› General › Login Items the first time you enable it.
