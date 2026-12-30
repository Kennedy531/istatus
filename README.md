# iStatus

[![Build](https://github.com/Kennedy531/istatus/actions/workflows/build.yml/badge.svg)](https://github.com/Kennedy531/istatus/actions/workflows/build.yml)

A macOS menu bar system monitor. It sits in the top bar showing live readouts,
and clicking it opens a panel with detailed CPU, GPU, thermal, memory, power,
storage and network information.

Native Swift and SwiftUI. No kernel extension, no helper daemon, no network
access. Every reading is pulled read-only from the SMC and IOKit. The one thing
it ever writes to hardware is fan speed, only when you ask for it, and only
from a separate privileged process — see [Fan control](#fan-control).

![Menu bar readouts](docs/menubar.png)

![The dashboard: processor, graphics and memory](docs/dashboard.png)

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
- **Thermals** — fan speeds against their own min/max range with a manual
  speed control, a summary of CPU, GPU, storage and battery temperatures, then
  every discovered sensor grouped by subsystem, plus power draw, voltage and
  current rails.
- **Processes** — top processes by CPU and by resident memory.
- **System** — machine identity, core counts, uptime and which sensor sources
  are live.

Settings (gear icon, or right-click → Settings) control which readouts appear
in the menu bar, the refresh interval, Celsius or Fahrenheit, whether to list
every sensor or just the hottest few, and launch at login.

## Fan control

The Thermals tab has a fan speed selector above the fan readouts: **Automatic**,
**50%**, **75%** and **Max**. Automatic is the default and means what it always
meant — macOS decides.

Picking a manual preset asks for administrator approval, then holds every fan at
that fraction of its own reported range. The presets are relative, not fixed
RPMs: 50% on a fan that reports a 1,200–4,600 RPM range is about 2,900 RPM.

This is the only place the app writes to hardware, and it is deliberately fenced
in:

- **The menu bar app never gains privileges.** Selecting a manual preset
  launches a small worker (the same binary, re-run with `--fan-control-worker`)
  through the standard macOS administrator prompt. Every SMC write happens in
  that root process; the app process only reads, as it always has.
- **Automatic control is always given back.** The worker returns every fan it
  touched to automatic mode before exiting: when you pick Automatic, when the
  app quits, when approval is cancelled, and on any error. It also watches the
  app's process ID, so it restores and exits even if iStatus is force-quit or
  crashes, and if its command file disappears.
- **A temperature fail-safe outranks the preset.** If any sensor hits 90 °C the
  worker runs the fans at maximum no matter what is selected, and returns to
  your preset once things drop back under 85 °C. The dashboard says so while
  that is happening.
- **Manual presets start at 50%** of a fan's range. A preset can still be slower
  than what macOS would have chosen under sustained load — that is what the
  fail-safe is there for.

Not every Mac cooperates. On some machines macOS keeps the fans under system
control and refuses to hand them over; when that happens the preset resets to
Automatic and the dashboard shows the reason rather than failing silently. Macs
with no controllable fan (most Apple silicon MacBook Airs) report that too.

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

Launch at login is normally a checkbox in Settings, but it can also be read and
set from the command line, which is handy when scripting a fresh install:

```bash
/Applications/iStatus.app/Contents/MacOS/iStatus --login-item status
/Applications/iStatus.app/Contents/MacOS/iStatus --login-item on
/Applications/iStatus.app/Contents/MacOS/iStatus --login-item off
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
| Network | 64-bit counters from the interface MIB, `SCDynamicStore` for the primary interface |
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
  requires root, and the monitoring side of this app deliberately runs
  unprivileged. Total system draw is shown instead, from the SMC's `PSTR` rail.

## Cost

While the panel is closed only the readouts in the menu bar are sampled. Disk
capacity and the process table — the two expensive samplers — run only while
the dashboard is open. The default interval is 2 seconds and is configurable
from 0.5 to 10.

Sampling is tiered by what is actually on screen. While the panel is closed only
the sensors the menu bar draws are read; opening it switches to the full sweep of
every discovered sensor plus the disk and process tables. On a machine exposing a
few hundred SMC keys that difference is roughly 10% of a CPU core versus 1%, so
the tiering is what makes it reasonable to leave running all day.

## Layout

```
Sources/iStatus/
  main.swift              entry point; also handles --selftest, --login-item
                          and the --fan-control-worker relaunch
  AppDelegate.swift       status item, popover, settings window
  SystemMonitor.swift     owns every monitor, publishes one snapshot per tick
  Preferences.swift       settings, persisted to UserDefaults
  SelfTest.swift          diagnostic report and offscreen rendering
  FanControl.swift        fan speed presets and the privileged fan worker
  Core/
    SMC.swift             System Management Controller client; the app only
                          reads, the fan worker is the sole writer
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
