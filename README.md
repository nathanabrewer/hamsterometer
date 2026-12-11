# Hamsterometer

A free macOS menu bar monitor that answers one question: **how much of this Mac
am I actually using?** It charts CPU, every core, GPU, memory pressure, disk and
network, keeps up to 30 days of history, and tells you in plain words what is
limiting the machine right now.

![Popover](docs/popover.png)

## What it shows

- **Menu bar**: one thin bar per core, grouped by core type (on an M5 Ultra:
  12 Super cores and 24 Performance cores), plus CPU, GPU and memory
  percentages. Alternative styles are a history graph or plain percentages,
  and network rates can be added. It is drawn as a template image, so it
  matches light, dark and tinted menu bars.
- **Verdict**: a one-line diagnosis from the last five seconds, such as
  *Plenty of headroom*, *Moderate load*, *Busy*, *CPU maxed out*,
  *Single-thread bound* ("1 core pegged, 35 mostly idle"),
  *Super cores saturated* ("Performance cores at 22% — work isn't spreading to
  them"), *GPU maxed out*, *Memory-bound* (pressure or swapping) or
  *Running hot* (thermal throttling).
- **Cores over time**: a cores × time heatmap. A solid block of color means
  every core was busy; a few bright rows mean the work isn't parallel.
- **Time at load**: how much of the selected window the CPU spent in each 10%
  band, plus the share of time saturated (≥90%) and idle (<10%).
- **Sessions**: press Record before a build, render or test run and Stop
  after. You get the average and peak CPU, average cores busy, time
  saturated, per-core-type averages, GPU and peak memory pressure for that
  run, so you can compare `-j` settings or tools.
- **Memory**: used vs. pressure history, and App / Wired / Compressed /
  Cached / Free composition, as Activity Monitor defines them. Also swap
  used and swap-out rate.
- **GPU** utilization and GPU memory in use, **disk** read/write and
  **network** in/out rates, **load average** and **thermal state**.
- **Top processes** by CPU, in the locally installed build (see below).
- **Desktop widget** in small, medium and large sizes, showing the last hour.
- **Save Image…** in the dashboard exports the whole dashboard as a PNG.

History tiers: every sample for 15 minutes, per-minute for 48 hours, and
per-15-minutes for 30 days. History is kept across restarts.

![Dashboard](docs/dashboard.png)

![Widgets](docs/widgets.png)

## Build and install

Requirements: macOS 14+, Xcode 16+ (built with Xcode 27.2), and
[XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
make test      # unit tests for sampling math, core-type mapping, history, verdicts
make install   # build, sign, copy to /Applications and launch
```

`make install` signs with the personal team's (`2T95U247C9`) Developer ID
Application certificate. Override with `make install SIGN_ID=<sha1 or name>`.

Click the menu bar item for the popover. Right-click it for the menu
(Dashboard, Record Session, Settings, Quit). Opening the app again from
Finder or Spotlight shows the dashboard.

To add the widget, right-click the desktop, choose **Edit Widgets…**, and
search for Hamsterometer. Widgets are snapshots that macOS refreshes every few
minutes; the menu bar and the popover are live.

## Two variants

| | `make install` (this Mac) | `make appstore` / Xcode Archive |
|---|---|---|
| App Sandbox | off | on |
| Top processes list | yes | hidden (the sandbox forbids reading other processes); offers Activity Monitor |
| Everything else | same | same |

Both variants share history, sessions and settings through the app-group
container `2T95U247C9.com.nathanabrewer.hamsterometer`.

Every metric except per-process CPU works inside the App Sandbox; this was
checked directly. Sources: `host_processor_info` (per-core ticks),
`host_statistics64` and `vm.swapusage` (memory), the
`kern.memorystatus_*` sysctls (pressure), IOAccelerator `PerformanceStatistics`
(GPU), `IOBlockStorageDriver` statistics (disk), `NET_RT_IFLIST2` (network),
and the IODeviceTree `cpus` node (core types). No private APIs are used, so
there is no CPU frequency, power draw or temperature: those need private
IOReport/SMC access that the App Store does not allow.

## Publishing to the Mac App Store

1. In Xcode → Settings → Accounts, sign in with the personal Apple ID
   (team `2T95U247C9`).
2. Run `make project`, open `Hamsterometer.xcodeproj`, choose the **Hamsterometer**
   scheme, then **Product → Archive**. Automatic signing will create the
   App IDs `com.nathanabrewer.hamsterometer` and `com.nathanabrewer.hamsterometer.widget`
   and an Apple Distribution profile.
3. In App Store Connect, create the app as Free in the Utilities category.
   Under App Privacy, choose **Data Not Collected**; the privacy manifest
   declares only UserDefaults and elapsed-time APIs. Use the dashboard's
   **Save Image…** for screenshots.
4. No app named Hamsterometer was on the store when the name was chosen
   (December 2026), but App Store Connect makes the final call. The display
   name is `CFBundleDisplayName` in `project.yml`.

## Project layout

```
HamsterometerKit/  Swift package: samplers, history tiers, verdicts (tested with `swift test`)
App/               Menu bar app: status item renderer, popover, dashboard, settings
Widget/            WidgetKit extension
Shared/            Palette, sparkline and widget views used by both targets
scripts/           Icon generator and signing script
project.yml        XcodeGen spec; Hamsterometer.xcodeproj is generated from it
```

`open /Applications/Hamsterometer.app --args --snapshot 30 [--appearance dark|light]`
captures the menu bar item, popover, dashboard, settings and widgets as PNGs
into the app-group container's `Snapshots` folder after 30 seconds of
sampling. This is how the images above were made.
