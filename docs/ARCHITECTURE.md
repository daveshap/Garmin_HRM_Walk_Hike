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
| `source/LoadHistoryEngine.mc` | Firstbeat/Banister EPOC-calibrated 1-Hz Exercise Load integrator + rolling 35-day daily load store (`Application.Storage` `"loadHistV1"`) with automatic 28-day device history backfill (`UserProfile.getUserActivityHistory()` + `ActivityMonitor.getHistory()`), 7-day Acute Load EWMA, 28-day Chronic Load EWMA, and `ACWR` (Acute:Chronic Workload Ratio) classification (`LOW` / `OPTIMAL` / `HIGH` / `OVER`). |
| `source/HrmManager.mc` | 3-tier external HRM radio verifier: Tier 1 Direct ANT+ Device Type `120` (`4.06 Hz`), Tier 2 Active Connected BLE GATT `0x180D`/`0x2A37` (`1.0 Hz`), and Tier 3 Duty-Cycled Duplicate-Clearing Passive BLE Beacon Verifier (`SCAN_STATE_OFF → SCAN_STATE_SCANNING` every 3s, `22s` multi-pulse watchdog vs `6.5s` active watchdog), ordinary single-beep + vibration alerts with 30s cooldowns, and interactive `reconnectNow()`. |
| `source/FullSeriesBuffer.mc` | `O(1)` 180-slot full-activity (`0:00` to `now`) time-series buffer using exact in-place pairwise decimation (`1s → 2s → 4s → ...`) so every committed bucket has identical width `stepSeconds` and start-of-hike history is never lost. |
| `source/ZoneTracker.mc` | Reads and validates personal 5-zone HR thresholds from `UserProfile.getHeartRateZones(HR_ZONE_SPORT_GENERIC)`; accumulates cumulative active time and distance per zone (`Z1..Z5`). |
| `source/StepSegmentTracker.mc` | Pause-aware activity step accumulator (deltaing `ActivityMonitor.getInfo().steps` across active timer segments with midnight rollover protection) plus rolling grade/vertical-speed tracking. |
| `source/SolarHelper.mc` | Double-precision USNO solar elevation and sunrise/sunset countdown calculator with `(0,0)` Null-Island rejection and rounded `>= 1m` pre-crossing horizon countdowns. |
| `source/Fmt.mc` | High-contrast `Pal` color constants, 32-bit signed wraparound-safe `elapsedMs` / `pulseSecondOn`, and unit-aware formatters (`timerHMS`, colon `pace`, `distance`, `elevation`, `ascentValue`, `headingDeg`, `headingCardinal`, `clockMain`, `clockAmPm`, `shortDateUpper`). |
| `source/WalkHikeView.mc` | Circular-chord-safe `454 × 454` AMOLED renderer for Pre-Start Lobby, independent `[ STRAP ]` + `[ GPS ]` top annunciator tiles, Pages 1–8, Pause/Lap overlays, and 4-Page Swipable After-Action Report (`PHASE_SAVED`). |
| `source/WalkHikeDelegate.mc` | FR965 touchscreen (`onSelect() => false`, `onBack() => false`, omnidirectional `onSwipe` + `onDrag` + `onFlick` vertical/horizontal touch page swiping, coordinate-checked `onTap`) and 5-button `BehaviorDelegate`, Pause `Menu2`, Action `Menu2`, and Discard `ConfirmationDelegate`. |
| `resources/fonts/` | `icons24.fnt` + `icons24.png` 8-bit grayscale icon atlas (`26 × 26` px). |
| `tools/gen_icons.py` | Pure Python + Pillow `16x` supersampled box-filter grayscale BMFont generator. |
| `tools/check_walk_hike.js` | Host-side static `String.equals()` & 32-bit timer-sentinel audit, compiled `.mbc` 4-level AA verification, and 8-hour (`28,800s`) `FullSeriesBuffer` invariant test. |
| `tests/` | 21 native Monkey C `(:test)` unit tests executed in the FR965 simulator VM (`monkeydo ... fr965 /t`). |

---

## 3-Tier External HRM 600 Verification & Interactive Reconnect

1. **Tier 1 — Direct ANT+ (`Ant.GenericChannel`, `NETWORK_PLUS`, Device Type `120`):**
   - Given a 4-second head-start on launch and silently upgraded to in the background whenever available (`4.06 Hz` broadcast packets, saved ANT+ device number with automatic wildcard `0` fallback).
2. **Tier 2 — Active Connected BLE GATT (`0x180D` / `0x2A37`):**
   - Used when the HRM 600 is paired natively over ANT+ in FR965 *Sensors & Accessories*, leaving Open BLE GATT connection slots free for direct `1.0 Hz` notifications + skin-contact flag inspection.
3. **Tier 3 — Duty-Cycled Duplicate-Clearing Passive BLE Beacon Verifier (`mBlePassiveOnly`):**
   - When the wearer pairs the HRM 600 natively over **Open BLE** in FR965 *Sensors & Accessories*, Garmin's OS holds the watch's single BLE ACL link to that MAC address (kicking duplicate `pairDevice()` calls) and intercepts raw `Ant.GenericChannel` `120` while `Sensor.SENSOR_HEARTRATE` is active.
   - Because the HRM 600 supports 3 concurrent BLE connections, it continues advertising `0x180D` beacons while worn—but leaving `SCAN_STATE_SCANNING` open continuously triggers Garmin's BLE controller duplicate-advertisement filter (`8–20s` silence). `HrmManager` switches `SCAN_STATE_OFF` immediately on each beacon hit and pulses `SCAN_STATE_SCANNING` every `3.0s` (`1.0s` while searching) with a `22,000 ms` multi-pulse watchdog.

---

## Circular Bezel Chord Geometry (`454 × 454`, `R = 227`)

Every rounded container is sized so its outer corner arc (`sqrt(dx² + dy²) + r`) stays comfortably inside `R = 227 px`:
- **Pre-Start Lobby top HRM card:** `y = 44..154`, `w = 256`, `r = 24` (`outer corner radius = 213.9 px`, `13.1 px` margin).
- **Persistent top `[ STRAP ]` + `[ GPS ]` tiles (Pages 1–6):** `y = 38..76`, `pairW = 228` nominal / `248` alert, `r = 19` (`outer corner radius = 218.8 px`, `8.2 px` symmetric margin on both sides, with 6 page dots above at `y = 17`).
- **Page 1 HR trend card:** `x = 71..383` (`w = 312`), `y = 228..384`, `r = 18` (`outer corner radius = 211.7 px`).
- **Page 4 elevation profile + integrated altitude bug card:** `x = 65..389` (`w = 324`), `y = 86..244`, `r = 16` (`outer corner radius = 205.2 px`).
- **Page 5 open HUD heading tape:** `x = 71..383` (`w = 312`), `y = 86..154`, `r = 16` (`outer corner radius = 201.4 px`).
