# Display, Touch, and Button Guide

Every element on **Walk / Hike HRM** (`454 × 454` pure-black AMOLED) follows strict avionics deduplication: each piece of telemetry appears **once**, in oversized `RobotoCondensedBold` numerals (`up to 134 px`), with zero microscopic footers or redundant readouts, and explicit missing-data rules (`--`, never fabricated zero).

---

## 1. Persistent Top Annunciator Tiles (`[ STRAP ]` + `[ GPS ]`)

Across all **8 active workout pages** (shared identically across both **Walk** and **Hike** modes), two independent status tiles sit symmetrically beneath the 8-dot page indicator (`y = 38..76`):

| Tile & State | Visual Indicator | Meaning |
| --- | --- | --- |
| **Left Tile — `STRAP` (Nominal)** | Dark-emerald tile + `#19F08C` border + chest-strap icon + **`STRAP`** | External HRM 600 packets/beacons verified live. |
| **Left Tile — `RETRY 15s` (Reconnecting)** | Solid amber master-caution tile (`#FFB830`) + **`RETRY 15s`** countdown | Active 15-second dual-radio + native Garmin OS `Sensor` reset sweep in progress. |
| **Left Tile — `↻ NO STRAP` (Dropped)** | Solid pulsing vivid-red master-warning tile (`#FF2A40`) + **`↻ NO STRAP`** | External strap dropped (`> 6.5s` active stream or `> 22s` passive beacon) or workout started on wrist HR. Tap to trigger 15s reconnect. |
| **Right Tile — `GPS` / `2D` / `WAIT`** | Independent green **`GPS`** (`>= QUALITY_USABLE`), amber **`2D`**, or coral **`WAIT`** | Live GPS fix quality—never merged into the HRM tile so a strap drop never masks GPS state. |

---

## 2. Touchscreen Tap Zones & Physical Buttons (Forerunner 965)

### Touchscreen Taps
- **Top Status Header (`y <= 96` during workout; `y = 36..158` in Lobby):** Triggers **`reconnectNow()`** when searching or dropped—cycling Garmin's native OS `Sensor.SENSOR_HEARTRATE` stack + BLE `0x180D` + ANT+ `120` without pausing or exiting the workout. (When already green/connected during a hike, sleeve brushes on the top banner are ignored; use **Hold UP / MENU → Reconnect HRM Now** to force a hard cycle anytime.)
- **Lobby `WALK | HIKE` Switcher (`y = 162..236`):** Tap left half for **WALK** (`Activity.SPORT_WALKING`) or right half for **HIKE** (`Activity.SPORT_HIKING`). Gives a crisp 35ms haptic tick and **stays in the Lobby** until you tap `START` or press the physical top-right `START` button.
- **Lobby Bottom `START` Pill (`y = 312..428, x = 92..362`):** Starts recording (with a two-press confirmation guard if the HRM 600 is not yet connected).
- **Swipe Up / Swipe Down:** Cycles seamlessly across **Pages 1 ↔ 2 ↔ 3 ↔ 4 ↔ 5 ↔ 6 ↔ 7 ↔ 8** (pressing **UP** on Page 1 jumps directly to Page 8 Hill Impact & Page 7 Breathing/HRV).

### Physical 5-Button Layout
| FR965 Button | In Pre-Start Lobby | During Active Workout | While Paused |
| --- | --- | --- | --- |
| **START / STOP** (top-right) | Start activity (1st press warns if no HRM; 2nd press starts on Wrist HR) | Pause timer & open Pause Menu (`Resume`, `Save Activity`, `[Reconnect HRM if disconnected]`, `Discard`) | Open Pause Menu |
| **UP** (middle-left) | Toggle `WALK` ↔ `HIKE` | Previous Page (`1 ← 2 ← ... ← 6`) | Previous Page |
| **Hold UP / MENU** | Open Options (`Reconnect HRM`, `Mode`, `Forget Saved Strap`) | Open Options (`Reconnect HRM`, `Mark Lap`, `Forget Saved Strap`) | Open Options |
| **DOWN** (bottom-left) | Toggle `WALK` ↔ `HIKE` | Next Page (`1 → 2 → ... → 6`) | Next Page |
| **BACK / LAP** (bottom-right) | Exit app | Mark Lap (`session.addLap()` + `LAP #` pill; physical button only, never accidental swipe) | Open Pause Menu |

---

## 3. View-by-View Breakdown

### View 0 — Pre-Start Lobby
- **Top HRM Gate Card:** Shows live lock status (`HRM 600 · ANT+` or `BLE`), live `74 BPM`, and skin-contact warning (`WET STRAP PADS` if off-skin).
- **Mode Switcher:** **`WALK`** (`SPORT_WALKING`) vs. **`HIKE`** (`SPORT_HIKING`); persists across launches.
- **Readiness & Battery:** **`GPS READY`** (`2D` / `WAIT`), wrist OHR fallback preview when strap isn't locked yet, local clock + **`BAT %`**, and bottom **`START WALK` / `START HIKE`** pill.

### Page 1 — Current HR, Zone & Full Trend (`PAGE_HR_TREND`)
- **Nominal Strap State:** Massive `134 px` BPM colored by your personal FR965 HR Zone (`UserProfile.getHeartRateZones`), solid Zone pill (`Z1..Z5`) + `BPM`, and a tall full-activity (`0:00 → NOW`) zone-colored HR trend curve with true observed `[min..max]` scaling and live white-core endpoint beacon.
- **Degraded Wrist Fallback State:** Zone colors remain strictly reserved for HR Zones—on strap drop, BPM shifts to neutral off-white, the Zone badge switches to a hollow outline in its true Zone color (matching the chart dot below), and a crimson-bordered **`WRIST`** pill lights up beneath the Zone badge alongside **`↻ NO STRAP`**.

### Page 2 — Distance, Time & Steps (`PAGE_PROGRESS`)
- **Upper Hero:** **`DISTANCE · MI`** (or `KM`) above `134 px` mint-green total distance (`3.42`).
- **Lower 2-Up Split:** **`TIME`** (`42:18` in warm gold) and pause-aware **`STEPS`** (`6,840` in crisp off-white), with automatic multi-hour / 5-digit step width scaling (`fB76 → fB56 → fB44`).

### Page 3 — Cumulative Zone Minutes (`PAGE_ZONES`)
- **5 Full-Span Rows (`Z5` down to `Z1`):** Color-coded by personal HR zones (`Z5` Crimson, `Z4` Orange, `Z3` Emerald, `Z2` Blue, `Z1` Cool Silver-Blue).
- **Active Zone Pill:** Currently active HR zone wears an inverted solid Zone pill on the left.
- **Tabular Colon-Pinned Durations:** `186 px` proportional bars lead into colon-pinned bold `MM:SS` (`XhYYm` past 1 hour) totals.

### Page 4 — Altitude Profile, Ascent & Descent (`PAGE_ALTITUDE`)
- **Integrated Terrain Profile + Live Altitude Bug:** Full-activity shaded elevation profile (`0:00 → NOW`) whose live endpoint connects directly into a PFD-style **`[ 1,842 / FT ]`** (or `M`) altitude callout box—showing current altitude once without a redundant data field.
- **Lower 2-Up Split:** Giant **`↑ ASCENT · FT`** (`938` in emerald) and **`↓ DESCENT · FT`** (`610` in sky-blue).

### Page 5 — Velocity Vector: Direction & Pace (`PAGE_VECTOR`)
- **Open HUD Sliding Heading Tape:** `±65°` true geometric sliding compass tape (`15°` ticks, bold cardinal/intercardinal marks, coral-red North `N`, and top-center gold lubber triangle) above giant **`NW 318°`**.
- **Current Pace:** **`PACE / MI`** (or `PACE / KM`) above `112 px` colon-formatted pace (`15:17`, or `--:--` when `< 0.22 m/s`).

### Page 6 — Clock, Date & Sunrise/Sunset (`PAGE_CLOCK_SUNSET`)
- **Date & Civil Clock:** Bold sky-blue **`TUE · DEC 15`** above optically centered `134 px` **`5:41`** + **`PM`** (or 24-hour `17:41`).
- **Daylight Budget:** **`TO SUNSET`** (while sun is up) or **`TO SUNRISE`** (after sunset / pre-dawn) above giant `96 px` warm-gold countdown (`13h 39m`).

### Page 7 — Live Respiration, Step-to-Breath Coupling & Beat-to-Beat R-R Engine (`PAGE_RESP_HRV`)
- **Upper 2-Up Respiratory Pair (`96 px` Oversized Numerals):** **`BR / MIN`** (`37`) on the left beside **`STEPS / BR`** (`2.8` in sky-blue, or `REST` when stationary) on the right, fusing Garmin's Firstbeat `ActivityMonitor.Info.respirationRate` with real-time Respiratory Sinus Arrhythmia (RSA) extracted directly from the HRM 600's `1/1024 s` (`0.98 ms`) R-R interval stream.
- **Lower 2-Up Split:**
  - **`HRV · MS`**: Live rolling beat-to-beat `rMSSD` (`ms`) computed via an `O(1)` zero-allocation sliding difference buffer with `24%` median-of-5 dry-pad ectopic spike rejection.
  - **`AEROBIC · α1`**: Real-time Detrended Fluctuation Analysis short-term scaling exponent (`DFA α1`, computed via an `O(N)` prefix-sum closed-form linear detrender across scales `4..16` beats)—colored emerald green (`>= 0.75` pure aerobic), amber (`0.50..0.74` heavy/threshold transition), or coral (`< 0.50` anaerobic burn).
- **Honest Degraded State:** If the external HRM 600 disconnects, wrist optical HR pulse intervals are quarantined and all four strap-dependent quadrants drop cleanly to matching `--` placeholders beneath their permanent headers (`BR / MIN`, `STEPS / BR`, `HRV · MS`, `AEROBIC · α1`) and the top `[↻ NO STRAP]` alert pill.

### Page 8 — Unified Hill & Effort Impact (`PAGE_HILL_IMPACT`, Walk & Hike)
- **Upper 2-Up Header:** Live distance-anchored **`GRADE`** (`+15%`, `0%`, `-9%`) beside **`HILL COST`** (`2.5x`, `1.0x`, `0.7x`) evaluated from Minetti's (2002) 5th-degree metabolic walking slope polynomial $C_w(i) / C_w(0)$.
- **Lower `─── VS FLAT ───` Center-Zero Bipolar Deviation Stack (`HR`, `BR`, `HRV`):** Compares your live climb/effort state against a self-calibrating personal **Flat-Cruise Baseline** (marked by a continuous vertical white centerline datum across all three `190 px` bars, with zero back-bleed across `0`):
  - **`+` deviations (`HR +32`, `BR +10`, `HRV +12%`)** strictly extend **rightward** from the center white datum (`0` renders cleanly at the white datum with no protruding bar).
  - **`-` deviations (`HRV -74%` sympathetic hill clamp, or downhill `-HR`)** strictly extend **leftward** from the center white datum, using disciplined avionics state coloring (mint nominal, gold elevated, coral high strain).

---

## Omnidirectional Touch Swiping & 4-Page After-Action Report (`PHASE_SAVED`)

- **Omnidirectional Touch Swiping:** Both **vertical swipes (`SWIPE_UP` / `SWIPE_DOWN`)** and **horizontal swipes (`SWIPE_LEFT` / `SWIPE_RIGHT`)**—as well as walking-speed thumb drags (`>= 54 px` via `onDrag`) and physical `UP` / `DOWN` buttons—navigate seamlessly across all 8 workout pages (active or paused) and across all 4 After-Action Report pages.
- **4-Page Swipable After-Action Report (post-save debrief with un-boxed avionics headers and sole `[ DONE ]` bottom action pill):**
  1. **AAR Page 1 (`WALK SAVED` / `HIKE SAVED` — Workout Totals):** 4-quadrant oversized summary of **`DIST · MI`** (`KM`), **`TIME`**, **`PACE / MI`** (`KM`), and **`STEPS`**.
  2. **AAR Page 2 (`LOAD RATIO` — Acute:Chronic Workload Ratio):** Giant **`1.14` `OPTIMAL`** (or `LOW` / `HIGH` / `OVER`) directly tethered above a horizontal **Sweet-Spot Corridor Gauge** with explicit **`0.8`** and **`1.3`** threshold markers, over standalone **`ACUTE · 7D`** and **`CHRONIC · AVG`** weekly load readouts (auto-backfilled up to 28 prior days from `UserProfile.getUserActivityHistory()` and `ActivityMonitor.getHistory()`).
  3. **AAR Page 3 (`LOAD & RECOVERY` — Exercise Load, TE, Recovery & Calories):** 4-quadrant oversized summary of **`EXER LOAD`**, **`TRAIN EFFECT`**, **`RECOVERY`**, and **`CALORIES`**.
  4. **AAR Page 4 (`CARDIO & CLIMB` — Heart Rate & Elevation Totals):** 4-quadrant oversized summary of **`AVG HR`**, **`MAX HR`**, **`ASCENT · FT`** (`M`), and **`DESCENT · FT`** (`M`).
