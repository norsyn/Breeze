![Breeze app icon and title. Mac temperatures and fan speeds in your menu bar.](docs/banner.png)

# Breeze

See which component is heating up, check fan speed and decide how quickly your Mac cools down. Breeze first opens in **System** mode so you can watch the readings while macOS runs the fans.

**[Try the interactive demo](https://breezemac.app/)** — Switch to Full Blast, simulate a heavy workload or adjust cooling thresholds in your browser. No download required. The demo never touches your Mac’s fans.

**0.4.8 beta · Build 17** · Experimental single-fan support for the M4 Pro Mac mini. [Build 6 test results](#what-we-measured-on-this-mac) · [Compatibility](#built-and-tested-on) · [Get started](#get-started)

## 01 · Fan speed and temperature

Click the wind icon to open Breeze. Each gauge shows the measured RPM against that fan’s own maximum. Click a fan legend to hide its line, or hover over a chart to inspect a past reading while the gauges keep moving.

Temperatures default to whole degrees. Enable **Show one decimal place for temperatures** in Settings for finer readings in Celsius or Fahrenheit. This only changes the display.

Charts and hover labels show local clock time down to the second. The charts, fan gauges and Overview temperatures run two seconds behind, filling in the motion between readings. Normal monitoring still polls every two seconds. The menu bar, warnings and fan controls use the latest measurements. Reduce Motion switches the panel back to discrete updates.

![Hiding and restoring Fan 2, then isolating CPU and GPU temperature history on Overview](docs/overview.gif)

Click a temperature to see its **Start** and **Full** lines. Gray dots mark Start and red dashes mark Full. Click the same temperature again to compare all components.

## 02 · Cooling thresholds

A battery and a CPU need different cooling settings. On **Cooling**, select a component to see its history and edit its two thresholds. The current reading turns **orange at Start** and **red at Full**. Below Start it uses the normal text color. The same colors appear on Overview and in the panel header.

![Build 6 CPU readings cross Start and stay below Full while the GPU, SSD and battery stay below Start](docs/cooling.gif)

## 03 · Adaptive cooling

Breeze takes the hottest probe in each group and compares it with that group’s thresholds. The component asking for the most cooling sets the pace for each fan. As temperatures fall, Breeze eases the fans down before handing control back to macOS.

![Recorded M5 Pro workload at ten times speed showing both fans starting, accelerating and slowing to a stop](docs/adaptive.gif)

*All four demos use [Build 6 readings](#what-we-measured-on-this-mac) from the same M5 Pro run. Overview and Cooling play at 4×, Adaptive at 10× and Settings at 1×. The demos replay those samples in the Build 8 interface. The chart clocks use an illustrative start time because the recording stores elapsed seconds. The pointer, captions and settings changes illustrate how to use Breeze. They did not change the recorded workload.*

## 04 · Menu bar and fan response

Show the hottest temperature, the fastest fan speed or both. Choose Celsius or Fahrenheit, see 1, 5 or 10 minutes of history and optionally launch Breeze at login. To respond quickly to spikes without hearing the fans slow down after every dip, keep **Ramp Up** short and increase **Ramp Down**.

![Switching from whole degrees to tenths and back, changing menu bar readings and units, and adjusting Ramp Down in Settings](docs/settings.gif)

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

### Mac mini

On the M4 Pro Mac mini (Mac16,11), Breeze expects one fan rated at 1,000–4,900 RPM. Overview shows a single gauge and chart. Adaptive uses CPU, GPU and SSD temperatures. There is no battery curve. A 50% request corresponds to 2,950 RPM before smoothing and takeover limits.

Build 15 marks the minimum speed on the gauge. Click **Min 1,000 · Max 4,900 RPM ⓘ** for an explanation. On this model, the fan normally keeps spinning while awake. **Start** determines when Adaptive adds cooling. The MacBook Pro keeps its two maximum-only gauges.

<img src="docs/mac-mini.png" width="320" alt="Mac mini gauge at 1,000 RPM with a minimum speed tick and the idle fan explanation">

The illustration uses the Build 15 gauge and help text with a sample idle reading. On the M4 Pro mini, Build 14 completed two Adaptive cycles with measured peaks of 1,341 and 1,132 RPM. The same helper session stayed connected through both returns to automatic control.

Breeze checks the mini’s case-sensitive `F0Md` mode and `F0Tg` target. Only mode 0 permits takeover. Quit competing fan apps and verify automatic mode before testing. An unavailable mode, unexpected range or failed readback blocks or ends control. Breeze does not change firmware unlock settings. Build 9 could read a stale automatic mode immediately after a manual request. Build 10 waits for manual acknowledgement, explicitly requests automatic on recovery and requires a sustained automatic reading before disarming the watchdog.

In an attended Build 10 check on Mac16,11, independent sampling measured 2,116 RPM in Adaptive with a temporary 40°C CPU Start. Full Blast requested 4,900 RPM, briefly reached 5,172 RPM and settled near 4,900 RPM. The independent monitor caught an overshoot above the helper’s 5% cutoff between helper samples. The cutoff remains in place. The fan returned to automatic after both phases. The runner reported a disconnect after the final automatic acknowledgement. Build 11 defers the next System poll to allow clean shutdown.

For an attended mini check, quit other fan utilities and Breeze, then run `/Applications/Breeze.app/Contents/MacOS/Breeze --validate-mini`. The test uses temporary default curves with CPU Start at 40°C. It requests Adaptive for about 12 seconds, checks the return to automatic, then requests Full Blast for about 12 seconds and checks automatic again. A quiet machine may fail to reach 1,100 RPM during Adaptive. Full Blast requires 4,410 RPM. No thresholds are saved. Verify automatic mode independently afterward. Keep the test attended and stop workloads if the fan does not respond.

**Control is experimental and limited to these two model identifiers and their exact fan ranges.** Monitoring on other Macs is unverified. The macOS 14 deployment target does not establish hardware compatibility. Breeze uses an undocumented SMC interface that may change across macOS updates.

### What we measured on this Mac

**Build 6 · December 20, 2026** — After warming up, we ran a sustained CPU workload for 45 seconds. The hottest CPU probe reached **74.7°C**. macOS reported nominal thermal pressure throughout the run.

| Build 6 check | Fan 1 | Fan 2 |
| --- | ---: | ---: |
| Adaptive peak under sustained load | 6,304 RPM | 6,756 RPM |
| Just before automatic handoff | 2,066 RPM | 2,072 RPM |
| Full Blast peak | 8,413 RPM | 9,083 RPM |
| 15-second test peak | 8,426 RPM | 9,112 RPM |
| Final check | Automatic · 0 RPM | Automatic · 0 RPM |

macOS took over about **46 seconds** after the load ended. Once the fan targets started falling, neither rose again before handoff. No downward target step exceeded 250 RPM. The test used CPU and GPU Start values of 58°C and 55°C, Full at 82°C for both, and 1 second up, 2 seconds of hold and 10 seconds down.

**One macOS authorization** covered Adaptive → System → Full Blast → System → Adaptive → System → 15-second test. The same helper session stayed connected until the timed test ended it. Independent readings confirmed both fans returned to automatic.

A temporary runner exercised the Build 6 controller code and installed helper separately from the menu bar buttons. The timed-test peaks come from the helper. The other readings come from an independent monitor sampling about twice a second. Sampling times differ, and measured speeds can briefly exceed the requested maximum. These results describe one Mac and one workload.

## Get started

Build from source with Swift and the macOS SDK. The beta ZIP is ad hoc signed and has no Developer ID signature or Apple notarization. macOS may block a downloaded build. Keep system security protections enabled.

```sh
git clone https://github.com/norsyn/Breeze.git
cd Breeze
swift test
scripts/build.sh
open "$TMPDIR/Breeze-build"
```

Quit any existing copy. Drag Breeze.app into Applications and launch it from Finder or Spotlight. Look for the wind icon. Monitoring needs no administrator password. Open the gear for Settings or right-click the menu bar icon to quit.

### Launch at login and mode restoration

In Settings, **Launch at login** registers Breeze for your macOS user account. **Remember System or Adaptive on launch** applies to both login and manual launches. It defaults on for Mac16,11 and off for Mac17,13. The MacBook Pro continues to start in System unless you opt in.

Breeze stores the last explicit System choice or confirmed Adaptive selection in local preferences. Full Blast and timed tests are temporary. They never resume or replace the saved choice. To start in System next time, select System before quitting or turn off mode restoration.

Adaptive requires fresh sensor readings, automatic fan mode and no competing controller. If the initial check fails, Breeze stays in System. By default the first control session after launch requires administrator approval.

### Optional automatic fan control

To restore Adaptive after login, enable **Launch at login**, **Remember System or Adaptive on launch** and **Allow automatic fan control**. Approve the installation in macOS and select **Adaptive**. After a confirmed selection Breeze remembers it. The menu app starts at user login. Until the app connects, the service never takes over cooling. Below Start, an active Adaptive session can leave the fan in automatic mode.

This locally signed build uses an administrator-installed launchd service. It is restricted to the installing account and the exact app signature. The app also checks the service signature. A changed build needs fresh approval. If the service is unavailable, Breeze reports the failure and leaves control with macOS. Command-line hardware tests still require separate interactive authorization.

To revoke automatic access, choose **System**, end the authorized session if one is open, then clear **Allow automatic fan control** and approve removal. Do this before replacing the app. The service uses the following two root-owned files.

- `/Library/LaunchDaemons/io.github.norsyn.Breeze.FanService.plist`
- `/Library/PrivilegedHelperTools/io.github.norsyn.Breeze.FanService`

The service starts on demand and can remain idle. Its only XPC request opens a session using a UUID and the caller identity from macOS. The existing supervisor and worker enforce all fan bounds, thermal checks, session timeouts and automatic recovery. No credentials are stored.

## Who’s running the fans?

- **System** gives macOS control. A fan can stop, idle or spin up below your Start temperatures. A zero means stopped. A dash means the reading is unavailable.
- **Adaptive** compares each component with its own Start and Full values. The greatest demand wins. The status tells you which component is driving the fans, when Breeze is cooling down and when macOS is in charge. Changes to thresholds and timing apply live.
- **Full Blast** requests the maximum speed for each fan for up to 60 seconds. Select Cancel or System to release early. The gauges show measured RPM, which can lag the target.
- **Sensors** shows the probe keys with estimated names and a search field. Other probes appear here only and never drive cooling.

Quit other fan utilities before enabling control. Without automatic access, approve the macOS prompt for the first control session. You can switch through System, Adaptive and Full Blast with that approval. System returns the fans to macOS while the helper stays available. To end the current session, select System and choose **End authorized session** in Settings. Quitting, sleep, a control fault or completing the separate 15-second test ends the session. Breeze never saves your password.

## Adaptive status

The selected mode stays **Adaptive** while the status underneath changes.

- **System Idle** means macOS controls fan speed while Breeze watches the sensors. On the M4 Pro mini, macOS usually requests about 1,000 RPM at idle. Start controls when Breeze takes over.
- **Adaptive Cooling** shows the component requesting the most cooling and the current demand.
- **Cooling Down** shows remaining demand while the fan slows. Breeze confirms automatic control before showing System Idle.
- **Checking sensors…** means the Mac mini is waiting for complete temperature readings. macOS controls the fan during this check.

### GPU sensor interruptions on the M4 Pro Mac mini

Build 17 keeps Adaptive selected when one or both readings from a single GPU pair disappear briefly on Mac16,11. The supported pairs are `Tg1c` / `Tg1d` and `Tg1k` / `Tg1l`. Losing required readings from both pairs in one sample ends the session. All other required sensors and at least 20 GPU readings must be available. Breeze immediately returns the fan to macOS and needs two consecutive complete samples within 10 seconds of the first gap to resume. It never substitutes an old temperature. Another gap restarts the sample count without extending the deadline.

**Sensor unavailable · macOS in control** means Adaptive stopped and Breeze verified automatic mode. If Breeze instead says **Check fan control**, verify automatic mode before continuing. The last sensor fault is available through `--diagnostics`. Startup, Full Blast and MacBook Pro sensor checks remain unchanged.

**Build 17 verification** included 40 automated tests. A simulated loss of `Tg1c` and `Tg1d` kept Adaptive selected through the handoff and resumed cooling after two complete readings. A silent helper still triggered the timeout.

**Build 16 verification** covered 39 automated tests and two live Adaptive cycles on Mac16,11. The fan reached 2,337 and 1,308 RPM and returned to automatic control after both cycles. The two affected readings were present in all 90 samples during those cycles. A separate simulation verified that the controller stayed in Adaptive through a drop in `Tg1k` and `Tg1l` and resumed cooling after two complete samples.

Build 14 uses a timed poll for the mini's mode checks so background sleep delays do not accumulate across 31 readings. The three-second response timeout, watchdog and sustained confirmation requirement remain in place. A genuine control fault still ends Adaptive.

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

The worker checks sensor coverage, thermal pressure, each fan’s mode, speed and target range. Missing required readings outside the [brief Mac mini recovery window](#gpu-sensor-interruptions-on-the-m4-pro-mac-mini), serious thermal pressure, conflicting control or lost communication end the session. A separate supervisor attempts to restore automatic control if the worker fails. No software can guarantee recovery after every interruption. **If automatic mode is unconfirmed, stop the workload and restart the Mac before continuing.** Use System for unattended operation.

Breeze sends no telemetry and makes no network connections. Preferences stay in macOS user defaults. Only the optional launch-at-login setting registers the app at login. Control uses a local socket under `/tmp` and an exclusive lock under `/private/var/run`. Temporary sessions run a verified copy under `/private/var/tmp`. Breeze checks the bundle signature and the helper’s build-time SHA-256 digest before prompting for access. The privileged launcher checks the copied helper again. These checks detect changes to the local build. Ad hoc signing does not establish publisher identity. Interrupted sessions can leave temporary files.

For a local read-only report, run `/Applications/Breeze.app/Contents/MacOS/Breeze --diagnostics`. It lists the OS build, model identifier, sensor counts, fan limits and modes. It omits serial numbers, user names and sensor history.

## Contact

Questions or feedback? Email [hello@breezemac.app](mailto:hello@breezemac.app).

## Development and credit

See [Contributing](CONTRIBUTING.md) for testing and compatibility reports. The optional **Test · 15s** in Settings runs a short attended hardware check. Expect loud fans. Verify measured RPM and automatic mode afterward. Never run it in CI.

Breeze is [MIT licensed](LICENSE). SMC access and sensor grouping are adapted from [FanCurve](https://github.com/GeneralWaffels/FanCurve/tree/c5b3a3a0802dfacf1e1f37b2a56262620205dc00/Sources/SMCKit) by Thijs De Clerck. The [original MIT notice](LICENSE-FanCurve) ships with the app.
