# Breeze

Breeze puts the hottest component temperature and the fastest measured fan speed in your Mac’s menu bar. Open the wind icon to see both fans, compare four component temperatures and tune how quickly the fans respond.

**0.4.0 beta · Build 5** &nbsp; · &nbsp; Apple silicon &nbsp; · &nbsp; SwiftUI + AppKit &nbsp; · &nbsp; MIT

## Read temperatures at a glance

On **Overview** and **Cooling**, each temperature follows its own component’s thresholds. The peak reading in the panel header follows the same rule.

| Reading | Color |
| --- | --- |
| Below Start | Normal text |
| At or above Start and below Full | 🟠 Orange |
| At or above Full | 🔴 Red |

The dots and graph traces keep their component colors. Click a temperature on Overview to isolate its history. The **gray dotted line** marks Start and the **red dashed line** marks Full. Click the same temperature again to restore all four traces.

| Overview | Cooling |
| :--- | :--- |
| <img src="docs/overview.gif" width="385" alt="Hide Fan 2, then isolate CPU and GPU to see their Start and Full lines"> | <img src="docs/cooling.gif" width="385" alt="A red CPU reading and orange GPU reading in the Now column as the selected history changes"> |
| Click either fan legend to toggle its line. Hover over a graph to inspect a sample while the gauges stay live. | Select a component to compare its history with its thresholds. Edit Start and Full independently for each component. |
| **Adaptive under load** | **Settings** |
| <img src="docs/adaptive.gif" width="385" alt="Recorded M5 Pro readings at ten times speed showing fan spin-up, cooldown and automatic handoff"> | <img src="docs/settings.gif" width="385" alt="Change menu bar readings, switch between Celsius and Fahrenheit and adjust Ramp Down"> |
| Watch both fans respond to CPU load, ease down and return to macOS control at 10× speed. | Choose a menu bar layout, temperature unit and history length. Adjust Ramp Up, Hold and Ramp Down. |

These demos use native panels rendered with recorded M5 Pro readings. Overview and Cooling use an earlier, hotter sample to show both alert colors. Adaptive uses the workload described below. The click indicators and recording captions appear only in the demos.

## Built and tested on

| | Test machine |
| --- | --- |
| Mac | MacBook Pro · Mac17,13 |
| Chip | Apple M5 Pro · 15 CPU cores · 24 GB unified memory |
| Operating system | macOS 27.2.1 (26B8132) |
| Build | Swift 6.4.2 · arm64 · macOS 14 deployment target |
| Fan 1 | 2,000–8,400 RPM |
| Fan 2 | 2,000–9,072 RPM |
| Readable temperatures | 63 CPU, 42 GPU, 1 SSD, 3 battery, 149 other |

**Fan control is experimental and restricted to Mac17,13 with the exact fan ranges above.** Monitoring on other Macs is unverified. The macOS 14 deployment target does not establish hardware compatibility. Breeze uses an undocumented SMC interface that may change across macOS updates.

### What we measured on this Mac

In a 45-second sustained CPU workload, the CPU peaked at **69.7°C**. Fan 1 reached **4,987 RPM** and Fan 2 reached **5,296 RPM**. After the load ended, both targets decreased steadily for about 37 seconds. The fans reached roughly 2,080 RPM before macOS took over and stopped them. The run used CPU and GPU Full settings of 82°C, with 1 second up, 2 seconds of hold and 10 seconds down.

A temporary test runner exercised Breeze’s controller logic and the installed 0.4.0 helper before the build 5 display changes. One authorization covered Adaptive, System, Full Blast, Adaptive re-entry and the 15-second test. Independent readings confirmed automatic mode on both fans afterward. The run tested the control path separately from the menu bar buttons.

## Get started

Build from source with Swift and the macOS SDK. The beta ZIP is ad hoc signed and has no Developer ID signature or Apple notarization. macOS may block a downloaded build. Keep system security protections enabled.

```sh
git clone https://github.com/norsyn/Breeze.git
cd Breeze
swift test
scripts/build.sh
open "$TMPDIR/Breeze-build"
```

Quit any existing copy. Drag Breeze.app into Applications and launch it from Finder or Spotlight. Look for the wind icon. It starts in **System**, including at login. Monitoring needs no administrator password. Open the gear for Settings or right-click the menu bar icon to quit.

## Who’s running the fans?

- **System** gives macOS control. A fan can stop, idle or spin up below your Start temperatures. A zero means stopped. A dash means the reading is unavailable.
- **Adaptive** compares each component with its own Start and Full values. The greatest demand wins. The status tells you which component is driving the fans, when Breeze is cooling down and when macOS is in charge. Changes to thresholds and timing apply live.
- **Full Blast** requests both maxima for up to 60 seconds. Select Cancel or System to release early. The gauges show measured RPM, which can lag the target.
- **Sensors** shows the probe keys with estimated names and a search field. Other probes appear here only and never drive cooling.

Quit other fan utilities before enabling control. Approve the macOS prompt for the first control session. You can switch through System, Adaptive and Full Blast with that approval. System returns the fans to macOS while the helper stays available. To revoke access, select System and choose **End authorized session** in Settings. Quitting, sleep, a control fault or completing the separate 15-second test ends the session. Breeze never saves your password.

## How Adaptive works

| Component | Start | Full | Probes |
| --- | ---: | ---: | --- |
| CPU | 58°C | 90°C | Tp and Tm banks |
| GPU | 55°C | 85°C | Tg bank |
| SSD | 45°C | 65°C | TH0x NAND |
| Battery | 37°C | 44°C | TB0T, TB1T and TB2T |

Each row uses its highest valid temperature. Demand rises linearly from 0% at Start to 100% at Full. For example, with the defaults, a 55°C SSD asks for 50% and a 66°C CPU asks for 25%. The SSD wins. At 50% the two fan targets are 5,200 and 5,536 RPM before smoothing and takeover limits.

Ramp Up and Ramp Down are exponential time constants. The defaults are 1 second up, a 5-second hold and 10 seconds down. Full demand takes effect immediately. Breeze preserves the higher of the measured speed and current target at takeover. During normal cooling below Start with nominal thermal pressure, that floor can ease down. Adaptive limits downward target changes to 250 RPM per sample at one-second intervals. The helper cannot see what macOS would request while in manual mode.

Adaptive starts releasing when filtered demand falls below 1% and every component is at least 3°C below Start (1°C for the battery). This margin prevents rapid switching around Start. macOS chooses the next speed when it takes over. Selecting System and safety exits skip the gradual handoff.

These defaults are experimental preferences, not manufacturer limits. Apple discusses [ambient conditions](https://support.apple.com/en-ie/102336) and [battery heat exposure](https://www.apple.com/uk/batteries/maximizing-performance/). Ambient limits do not describe the internal probes. The SSD reading measures NAND, not controller temperature. See [sensor mapping notes](docs/sensors.md) for the evidence and uncertainties.

## Recovery and privacy

The worker checks sensor coverage, thermal pressure, both fan modes, speeds and target ranges. Missing required readings, serious thermal pressure, conflicting control or lost communication end the session. A separate supervisor attempts to restore both fans to automatic if the worker fails. No software can guarantee recovery after every interruption. **If automatic mode is unconfirmed, stop the workload and restart the Mac before continuing.** Use System for unattended operation.

Breeze sends no telemetry and makes no network connections. Preferences stay in macOS user defaults. Only the optional launch-at-login setting registers the app at login. The control session uses a local socket under `/tmp`, a temporary hash-checked helper copy under `/private/var/tmp` and an exclusive lock under `/private/var/run`. There is no always-on daemon. Interrupted sessions can leave temporary files.

For a local read-only report, run `/Applications/Breeze.app/Contents/MacOS/Breeze --diagnostics`. It lists the OS build, model identifier, sensor counts, fan limits and modes. It omits serial numbers, user names and sensor history.

## Development and credit

See [Contributing](CONTRIBUTING.md) for testing and compatibility reports. The optional **Test · 15s** in Settings runs a short attended hardware check. Expect loud fans. Verify both speeds and automatic mode afterward. Never run it in CI.

Breeze is [MIT licensed](LICENSE). SMC access and sensor grouping are adapted from [FanCurve](https://github.com/GeneralWaffels/FanCurve/tree/c5b3a3a0802dfacf1e1f37b2a56262620205dc00/Sources/SMCKit) by Thijs De Clerck. The [original MIT notice](LICENSE-FanCurve) ships with the app.
