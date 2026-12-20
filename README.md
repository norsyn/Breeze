![Breeze app icon and title. Mac temperatures and fan speeds in your menu bar.](docs/banner.png)

# Breeze

See which component is heating up, check both fan speeds and decide how quickly your Mac cools down. Breeze starts in **System** mode so you can watch the readings while macOS runs the fans.

**0.4.0 beta · Build 6** · Built and tested on a 15-core M5 Pro MacBook Pro. [Check compatibility](#built-and-tested-on) · [Get started](#get-started)

## 01 · Fan speed and temperature

Click the wind icon to open Breeze. Each gauge shows the measured RPM against that fan’s own maximum. Click a fan legend to hide its line, or hover over a chart to inspect a past reading while the gauges stay live.

![Hiding and restoring Fan 2, then isolating CPU and GPU temperature history on Overview](docs/overview.gif)

Click a temperature to see its **Start** and **Full** lines. Gray dots mark Start and red dashes mark Full. Click the same temperature again to compare all four components.

## 02 · Cooling thresholds

A battery and a CPU need different cooling settings. On **Cooling**, select a component to see its history and edit its two thresholds. The current reading turns **orange at Start** and **red at Full**. Below Start it uses the normal text color. The same colors appear on Overview and in the panel header.

![Switching among four live histories as the CPU drops below Full and the GPU cools toward Start](docs/cooling.gif)

## 03 · Adaptive cooling

Breeze takes the hottest probe in each group and compares it with that group’s thresholds. The component asking for the most cooling sets the pace for both fans. As temperatures fall, Breeze eases the fans down before handing control back to macOS.

![Recorded M5 Pro workload at ten times speed showing both fans starting, accelerating and slowing to a stop](docs/adaptive.gif)

*Adaptive replays a [recorded CPU workload](#what-we-measured-on-this-mac) at 10× speed. Overview and Cooling replay an earlier run at 4×. Settings uses readings from the System baseline of that run. The native panels and menu bar values share the same samples. The desktop, pointer, captions and menu interactions are staged.*

## 04 · Menu bar and fan response

Show the hottest temperature, the fastest fan speed or both. Choose Celsius or Fahrenheit, see 1, 5 or 10 minutes of history and optionally launch Breeze at login. To respond quickly to spikes without hearing the fans slow down after every dip, keep **Ramp Up** short and increase **Ramp Down**.

![Changing the menu bar display, switching temperature units and adjusting Ramp Down in Settings](docs/settings.gif)

## Light and dark mode

<p><img src="docs/light.png" alt="Overview in light mode with both fan gauges and live histories" width="32%"> <img src="docs/dark.png" alt="Cooling in dark mode showing CPU thresholds" width="32%"> <img src="docs/sensors.png" alt="Sensors in light mode showing estimated probe names and SMC keys" width="32%"></p>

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

Build 6 passed local tests and read-only diagnostics on this Mac. Both fans reported automatic after installation. The earlier workload results do not verify privileged control in Build 6.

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

Breeze sends no telemetry and makes no network connections. Preferences stay in macOS user defaults. Only the optional launch-at-login setting registers the app at login. The control session uses a local socket under `/tmp`, a temporary hash-checked helper copy under `/private/var/tmp` and an exclusive lock under `/private/var/run`. Breeze checks the bundle signature and the helper’s build-time SHA-256 digest before prompting for access. The privileged launcher checks the copied helper again. These checks detect changes to the local build. Ad hoc signing does not establish publisher identity. There is no always-on daemon. Interrupted sessions can leave temporary files.

For a local read-only report, run `/Applications/Breeze.app/Contents/MacOS/Breeze --diagnostics`. It lists the OS build, model identifier, sensor counts, fan limits and modes. It omits serial numbers, user names and sensor history.

## Development and credit

See [Contributing](CONTRIBUTING.md) for testing and compatibility reports. The optional **Test · 15s** in Settings runs a short attended hardware check. Expect loud fans. Verify both speeds and automatic mode afterward. Never run it in CI.

Breeze is [MIT licensed](LICENSE). SMC access and sensor grouping are adapted from [FanCurve](https://github.com/GeneralWaffels/FanCurve/tree/c5b3a3a0802dfacf1e1f37b2a56262620205dc00/Sources/SMCKit) by Thijs De Clerck. The [original MIT notice](LICENSE-FanCurve) ships with the app.
