# Architecture and Maintenance

## Design Intent

**Walk / Hike HRM** (`Garmin_HRM_Walk_Hike`) is a personal **Forerunner 965 (`fr965`)** workout application (`type="watch-app"`, `454 × 454` AMOLED) built to solve two operational needs:
1. **Unmistakable, packet-verified external Garmin HRM 600 connection visibility and one-tap in-activity reconnection** without pausing or exiting the workout—while preserving full native Firstbeat `.FIT` recording.
2. **Eight big-readout, strictly deduplicated "fighter-pilot avionics" pages** readable in a split-second glance while moving on trails or neighborhood hills across both **Walk** and **Hike** modes.

It inherits and extends the runtime discipline established in `SkyRingGarmin`:
- Pure-black (`#000000`) AMOLED canvas with bright warm off-white labels (`#F1EBDF`, `#E2DDD4`, `#ABA59C`, never dark grey).
- FR965 built-in `RobotoCondensedBold` (`:size => 134, 112, 96, 76, 56, 44, 38, 28, 24`) and `RobotoCondensedRegular` (`23`) vector typography (`56.1 / 763.6 kB` total runtime memory).
- Halo-free 8-bit grayscale white-on-black (`mode="L"`, `alphaChnl=1`, `16x` integer box-filtered `.reduce(16)`) BMFont icon atlas (`icons24`), avoiding Garmin `monkeyc`'s RGBA-alpha quantization and Lanczos halo bug.
- Wraparound-safe 64-bit masked `Fmt.elapsedMs(nowMs, startMs)` (`Number? = null` timestamps—never `-1` or `< 0` sentinels on signed 32-bit `System.getTimer()`, which wraps negative after `24.85` days of watch uptime).
- Strict `String.equals()` content comparisons, explicit missing-data semantics (`--` and `FullSeriesBuffer.MISSING = -999999`), and `0` compiler warnings under `-r -O 2p -w`.

---

## Source Map

| File | Responsibility |
| --- | --- |
| `source/WalkHikeApp.mc` | `Application.AppBase` entry point; owns `WorkoutSession` lifecycle (`startAppServices` / `stopAppServices`). |
| `source/WorkoutSession.mc` | Unified `ActivityRecording` session manager (`SPORT_WALKING` vs. `SPORT_HIKING`), 8-page cycle state (`PAGE_COUNT = 8`), 1-Hz timer loop, `Sensor.registerSensorDataListener` (`:heartBeatIntervals`) bridge, GPS `Position` listener, `Sensor` HR fallback, minute-cached solar calculations, lap state, and `FitContributor` developer fields (`activity_steps`, `strap_bpm`, `hrv_rmssd`, `resp_brpm`). |
| `source/CardioRespEngine.mc` | Zero-allocation `O(1)` beat-to-beat R-R HRV (`rMSSD`), `O(N)` prefix-sum closed-form `DFA α1` aerobic threshold engine, ANT+ Device Type `120` (Pages `0`/`4`/`7`) & BLE `0x2A37` `1/1024 s` R-R + strap battery % parsers, dual-source RSA + Firstbeat respiration fusion, `Steps:Breath` coupling, smoothed trail grade `%`, Minetti (2002) metabolic slope cost multiplier, and self-calibrating flat-cruise baseline comparison for unified Hill & Effort Impact. |
| `source/LoadHistoryEngine.mc` | Two-compartment Firstbeat Dynamic Peak-EPOC ODE integrator (`mFastEpoc` saturating with `330s` on-kinetics / `900s` recovery off-kinetics + `mSlowEpoc` Z1–Z2 drift & above-VT1 accumulation, anchored to `Activity.Info.trainingEffect` scaled by the wearer's actual 28-day Chronic Load / `UserProfile.activityClass`) + rolling 35-day daily load store (`Application.Storage` `"loadHistV2"`, auto-purging legacy `"loadHistV1"`) with recorded-activity-only 28-day backfill (`UserProfile.getUserActivityHistory()`), Garmin's 10-day decaying Acute Load kernel (`1.00x` Day-0 weight, sum `7.000`), 28-day Chronic Load baseline, and `ACWR` classification (`LOW` / `OPTIMAL` / `HIGH` / `OVER`). |
| `source/HrmManager.mc` | Zero-hijack native-sensor-safe external HRM 600 verifier: inspects `Sensor.getRegisteredSensors(Sensor.SENSOR_HEARTRATE)`, never calls `BluetoothLowEnergy.pairDevice()` or opens raw `Ant.GenericChannel` (`120`) so Garmin's native `Toybox.Sensor` + `ActivityRecording` owns 100% of the HRM 600 link for `.FIT` recording, verifies strap presence via duty-cycled passive BLE advertisement pulses + managed `AntPlus.RunningDynamics` paired with live native `Sensor` BPM freshness, and gives native OS a `2.0s` uncontested radio head-start on launch and manual `reconnectNow()`. |
| `source/FullSeriesBuffer.mc` | `O(1)` 180-slot full-activity (`0:00` to `now`) time-series buffer using exact in-place pairwise decimation (`1s → 2s → 4s → ...`) so every committed bucket has identical width `stepSeconds` and start-of-hike history is never lost. |
| `source/ZoneTracker.mc` | Reads and validates personal 5-zone HR thresholds from `UserProfile.getHeartRateZones(HR_ZONE_SPORT_GENERIC)`; accumulates cumulative active time and distance per zone (`Z1..Z5`). |
| `source/StepSegmentTracker.mc` | Pause-aware activity step accumulator (deltaing `ActivityMonitor.getInfo().steps` across active timer segments with midnight rollover protection) plus rolling grade/vertical-speed tracking. |
| `source/SolarHelper.mc` | Double-precision USNO solar elevation and sunrise/sunset countdown calculator with `(0,0)` Null-Island rejection and rounded `>= 1m` pre-crossing horizon countdowns. |
| `source/Fmt.mc` | High-contrast `Pal` color constants, 32-bit signed wraparound-safe `elapsedMs` / `pulseSecondOn`, and unit-aware formatters (`timerHMS`, colon `pace`, `distance`, `elevation`, `ascentValue`, `headingDeg`, `headingCardinal`, `clockMain`, `clockAmPm`, `shortDateUpper`). |
| `source/WalkHikeView.mc` | Circular-chord-safe `454 × 454` AMOLED renderer for Pre-Start Lobby, fixed-width (`146 + 92 px`) `[ STRAP ]` + `[ GPS ]` top annunciator tiles, Pages 1–8 (`CALORIES` on Page 7 lower-right), Pause/Lap overlays, and 4 bespoke Swipable After-Action Report views (`WALK/HIKE SAVED`, `LOAD RATIO`, `SESSION EFFORT`, `HEART & CLIMB`). |
| `source/WalkHikeDelegate.mc` | FR965 touchscreen (`onSelect() => false`, `onBack() => false`, omnidirectional `onSwipe` + `onDrag` + `onFlick` vertical/horizontal touch page swiping, coordinate-checked `onTap`) and 5-button `BehaviorDelegate`, Pause `Menu2`, Action `Menu2`, and Discard `ConfirmationDelegate`. |
| `resources/fonts/` | `icons24.fnt` + `icons24.png` 8-bit grayscale icon atlas (`26 × 26` px). |
| `tools/gen_icons.py` | Pure Python + Pillow `16x` supersampled box-filter grayscale BMFont generator. |
| `tools/check_walk_hike.js` | Host-side static `String.equals()`, 32-bit timer-sentinel, & zero-hijack native `.FIT` radio audit (`pairDevice` / `GenericChannel` ban), compiled `.mbc` 4-level AA verification, and 8-hour (`28,800s`) `FullSeriesBuffer` invariant test. |
| `tests/` | 24 native Monkey C `(:test)` unit tests executed in the FR965 simulator VM (`monkeydo ... fr965 /t`). |

---

## Zero-Hijack External HRM 600 Verification & Native `.FIT` Truth Architecture

1. **Why Active Connect IQ Radio Connections Are Prohibited:**
   - Garmin's `ActivityRecording.Session` and Firstbeat Analytics (Exercise Load / EPOC, Training Effect, Recovery Time, Max HR, Avg HR, and HRV) ONLY record from Garmin's native OS `Toybox.Sensor` (`SENSOR_HEARTRATE`) connection.
   - Calling `BluetoothLowEnergy.pairDevice()` or opening a raw `Ant.GenericChannel` (Device Type `120`) inside Connect IQ steals the FR965 Bluetooth/ANT controller's link to the HRM 600 whenever Connect IQ wins the connection race against Garmin's native *Sensors & Accessories* manager—causing the app UI to display chest-strap HR while Garmin silently records degraded wrist optical HR into the `.FIT` file.
2. **Zero-Connection Dual-Evidence Verification (`HrmManager.mc` + `WorkoutSession.mc`):**
   - **Native Registry Matching:** Queries `Sensor.getRegisteredSensors(Sensor.SENSOR_HEARTRATE)` to read the paired external HRM's `:bleAddress`, `:antSerialNumber`, `.name`, and `.enabled` flag (refusing to claim `STRAP` if the user disabled the external strap in native watch settings).
   - **Non-Connecting Radio Sightings:** After giving Garmin's native `Toybox.Sensor` stack an uncontested `2.0s` radio head-start on launch and manual reconnect, verifies physical HRM 600 presence via duty-cycled passive BLE advertisement pulses (`SCAN_STATE_SCANNING` `<= 3.5s` → `SCAN_STATE_OFF` to flush duplicate filtering, `22s` multi-pulse watchdog) + Garmin's shared `AntPlus.RunningDynamics` listener.
   - **Single-Source `.FIT` HR & R-R Parity:** Requires a live, fresh (`<= 8s`) BPM sample from Garmin's native `Sensor` / `Activity.Info` stream (never fabricating placeholder BPM values) and locks live BPM, `AVG HR`, `MAX HR`, and `:heartBeatIntervals` R-R HRV to the exact native stream being written into the `.FIT` file.

---

## Circular Bezel Chord Geometry (`454 × 454`, `R = 227`)

Every rounded container is sized so its outer corner arc (`sqrt(dx² + dy²) + r`) stays comfortably inside `R = 227 px`:
- **Pre-Start Lobby top HRM card:** `y = 44..154`, `w = 256`, `r = 24` (`outer corner radius = 213.9 px`, `13.1 px` margin).
- **Persistent top `[ STRAP ]` + `[ GPS ]` tiles (Pages 1–6):** `y = 38..76`, `pairW = 228` nominal / `248` alert, `r = 19` (`outer corner radius = 218.8 px`, `8.2 px` symmetric margin on both sides, with 6 page dots above at `y = 17`).
- **Page 1 HR trend card:** `x = 71..383` (`w = 312`), `y = 228..384`, `r = 18` (`outer corner radius = 211.7 px`).
- **Page 4 elevation profile + integrated altitude bug card:** `x = 65..389` (`w = 324`), `y = 86..244`, `r = 16` (`outer corner radius = 205.2 px`).
- **Page 5 open HUD heading tape:** `x = 71..383` (`w = 312`), `y = 86..154`, `r = 16` (`outer corner radius = 201.4 px`).
