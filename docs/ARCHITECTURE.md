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
| `source/WorkoutSession.mc` | Unified `ActivityRecording` session manager (`SPORT_WALKING` vs. `SPORT_HIKING`), 8-page active cycle (`PAGE_COUNT = 8`), 3-page native-only After-Action Report (`SUMMARY_PAGE_COUNT = 3`, `0 Hz` hardware power-down in `PHASE_SAVED` + single `2.5s` one-shot `timeToRecovery` settle check and hotkey-exit `.FIT` auto-save protection in `stopAppServices`), AMOLED `System.getDisplayMode()` redraw gate (`0 Hz` off / `0.2 Hz` low-power AOD / `1 Hz` high-power), `1 Hz` `Sensor.enableSensorEvents(method(:onSensorEvent))` Lobby/Active external-HR activation (`null` teardown on save/exit), automatic `Sensor.disableSensorType(Sensor.SENSOR_ONBOARD_HEARTRATE)` wrist-optical suppression while HRM 600 is locked (with a `3.5s` safety watchdog + drop auto-restore), gated `Sensor.registerSensorDataListener` (`:period => 2, :heartBeatIntervals` only when `PHASE_ACTIVE && hrm.isConnected()`), SatIQ AutoGNSS (`Position.CONFIGURATION_SAT_IQ`) with leak-free `Position.enableLocationEvents(Position.LOCATION_DISABLE, null)` teardown, minute-cached USNO solar calculations, lap state, and non-redundant `FitContributor` developer fields (`activity_steps`, `hrv_rmssd`). |
| `source/CardioRespEngine.mc` | Zero-guesswork chest-strap R-R HRV (`O(1)` textbook `rMSSD` with 5-beat median spike rejection and `10s` freshness expiry), unmodified native Garmin Firstbeat `ActivityMonitor.Info.respirationRate` passthrough, arithmetic `Steps / Breath` ratio, and measured-only personal flat-walking baseline engine (`null` / `--` until `>= 15s` of real flat walking at `>= 0.50 m/s` and `|grade| <= 2.5%` is measured in the active session). |
| `source/HrmManager.mc` | Zero-hijack, low-power external HRM 600 verifier: never calls `BluetoothLowEnergy.pairDevice()` or opens raw `Ant.GenericChannel` (`120`), keeps `AntPlus.RunningDynamics` active during Lobby search / reconnect / drop recovery and ANT+ connections while releasing it (`null`) once locked over BLE or during confirmed wrist-only walks, verifies BLE strap presence via `<= 3.5s` max ON (stopping immediately in `< 1s` on the first matching packet) / `15.0s OFF` connected (`20s` paused, `0%` on confirmed wrist-only walks) passive advertisement pulses paired with `< 8s` native `Sensor` BPM freshness, detaches `BleDelegate` cleanly on stop/save, and gives native OS a `2.0s` uncontested radio head-start on launch and manual `reconnectNow()`. |
| `source/FullSeriesBuffer.mc` | `O(1)` 180-slot full-activity (`0:00` to `now`) time-series buffer using exact in-place pairwise decimation (`1s → 2s → 4s → ...`) so every committed bucket has identical width `stepSeconds` and start-of-hike history is never lost. |
| `source/ZoneTracker.mc` | Reads and validates personal 5-zone HR thresholds from `UserProfile.getHeartRateZones(HR_ZONE_SPORT_GENERIC)`; accumulates cumulative active time and distance per zone (`Z1..Z5`). |
| `source/StepSegmentTracker.mc` | Pause-aware activity step accumulator (deltaing `ActivityMonitor.getInfo().steps` across active timer segments with midnight rollover protection) plus rolling grade/vertical-speed tracking. |
| `source/SolarHelper.mc` | Double-precision USNO solar elevation and sunrise/sunset countdown calculator with `(0,0)` Null-Island rejection and rounded `>= 1m` pre-crossing horizon countdowns. |
| `source/Fmt.mc` | High-contrast `Pal` color constants, 32-bit signed wraparound-safe `elapsedMs` / `pulseSecondOn`, and unit-aware formatters (`timerHMS`, colon `pace`, `distance`, `elevation`, `ascentValue`, `headingDeg`, `headingCardinal`, `clockMain`, `clockAmPm`, `shortDateUpper`). |
| `source/WalkHikeView.mc` | Circular-chord-safe `454 × 454` AMOLED renderer with `System.getDisplayMode()` power gating (`DISPLAY_MODE_OFF` zero-draw early exit; `DISPLAY_MODE_LOW_POWER` `<3%` lit-pixel non-antialiased burn-in-orbiting AOD HUD; `DISPLAY_MODE_HIGH_POWER` Pre-Start Lobby, symmetric `122 + 122 px` `[ STRAP ]` + `[ GPS ]` tiles, Pages 1–8, Pause/Lap overlays, and 3 native-only Swipable After-Action Report views). |
| `source/WalkHikeDelegate.mc` | FR965 touchscreen (`onSelect() => false`, `onBack() => false`, omnidirectional `onSwipe` + `onDrag` + `onFlick` vertical/horizontal touch page swiping, coordinate-checked `onTap`) and 5-button `BehaviorDelegate`, Pause `Menu2`, Action `Menu2`, and Discard `ConfirmationDelegate`. |
| `resources/fonts/` | `icons24.fnt` + `icons24.png` 8-bit grayscale icon atlas (`26 × 26` px). |
| `tools/gen_icons.py` | Pure Python + Pillow `16x` supersampled box-filter grayscale BMFont generator. |
| `tools/check_walk_hike.js` | Host-side static `String.equals()`, 32-bit timer-sentinel, zero-hijack native `.FIT` radio, zombie `LOCATION_DISABLE` GPS leak, broken `getRegisteredSensors()` native-strap gate, `enableSensorEvents` Lobby/teardown pairing, and AMOLED `getDisplayMode()` audit; compiled `.mbc` 4-level AA verification; and 8-hour (`28,800s`) `FullSeriesBuffer` invariant test. |
| `tests/` | 22 native Monkey C `(:test)` unit tests executed in the FR965 simulator VM (`monkeydo ... fr965 /t`). |

---

## Zero-Hijack External HRM 600 Verification & Native `.FIT` Truth Architecture

1. **Why Active Connect IQ Radio Connections Are Prohibited:**
   - Garmin's `ActivityRecording.Session` and Firstbeat Analytics (Exercise Load / EPOC, Training Effect, Recovery Time, Max HR, Avg HR, and HRV) ONLY record from Garmin's native OS `Toybox.Sensor` (`SENSOR_HEARTRATE`) connection.
   - Calling `BluetoothLowEnergy.pairDevice()` or opening a raw `Ant.GenericChannel` (Device Type `120`) inside Connect IQ steals the FR965 Bluetooth/ANT controller's link to the HRM 600 whenever Connect IQ wins the connection race against Garmin's native *Sensors & Accessories* manager—causing the app UI to display chest-strap HR while Garmin silently records degraded wrist optical HR into the `.FIT` file.
2. **Zero-Connection Dual-Evidence Verification (`HrmManager.mc` + `WorkoutSession.mc`):**
   - **Important `getRegisteredSensors()` Hardware Invariant:** `Toybox.Sensor.getRegisteredSensors()` only enumerates sensors registered by a Connect IQ `SensorDelegate` (`Sensor.notifyPairComplete`)—it returns **0 entries** for external HRMs paired in Garmin's built-in system *Sensors & Accessories* menu. Therefore, `getRegisteredSensors()` is used solely for optional ranking metadata and explicit `.enabled == false` detection when entries are returned, **never** to disable BLE scanning or `AntPlus.RunningDynamics` when empty.
   - **Non-Connecting Low-Power Radio Sightings:** After giving Garmin's native `Toybox.Sensor` stack (`enableSensorEvents(method(:onSensorEvent))`) an uncontested `2.0s` radio head-start on launch and manual reconnect, verifies physical HRM 600 presence via `AntPlus.RunningDynamics` (released automatically once locked over BLE to avoid background ANT+ RF search drain) + sparse passive BLE advertisement pulses (`<= 3.5s` max ON to catch secondary `1.3–2.0s` beacons when already connected in Garmin's native system menu, stopping in `< 1s` on the first matching packet; `15.0s` OFF while connected, `20.0s` OFF while paused, `1.2s` OFF in Lobby search, `55s` 3-pulse beacon watchdog alongside `< 8s` native HR stream watchdog, and `0%` BLE + ANT+ scan on confirmed wrist-only walks).
   - **Single-Source `.FIT` HR & R-R Parity:** Requires a live, fresh (`<= 8s`) BPM sample from Garmin's native `Sensor` / `Activity.Info` stream (never fabricating placeholder BPM values) and locks live BPM, `AVG HR`, `MAX HR`, and `:heartBeatIntervals` R-R HRV to the exact native stream being written into the `.FIT` file.

---

## Circular Bezel Chord Geometry (`454 × 454`, `R = 227`)

Every rounded container is sized so its outer corner arc (`sqrt(dx² + dy²) + r`) stays comfortably inside `R = 227 px`:
- **Pre-Start Lobby top HRM card:** `y = 44..154`, `w = 256`, `r = 24` (`outer corner radius = 213.9 px`, `13.1 px` margin).
- **Persistent top `[ STRAP ]` + `[ GPS ]` tiles (Pages 1–8):** `y = 38..76`, equal-width `122 + 10 + 122 = 254 px` across all states, `r = 19` (`outer corner radius = 220.4 px`, `6.6 px` symmetric margin on both sides, center gap aligned dead-on `CX = 227` with 8 page dots above at `y = 17`).
- **Page 1 HR trend card:** `x = 71..383` (`w = 312`), `y = 228..384`, `r = 18` (`outer corner radius = 211.7 px`).
- **Page 4 elevation profile + integrated altitude bug card:** `x = 65..389` (`w = 324`), `y = 86..244`, `r = 16` (`outer corner radius = 205.2 px`).
- **Page 5 open HUD heading tape:** `x = 71..383` (`w = 312`), `y = 86..154`, `r = 16` (`outer corner radius = 201.4 px`).
