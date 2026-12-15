# Display, Touch, and Button Guide

Every element on **Walk / Hike HRM** (`454 × 454` pure-black AMOLED) follows strict avionics deduplication: each piece of telemetry appears **once**, in oversized `RobotoCondensedBold` numerals (`up to 134 px`), with zero microscopic footers or redundant readouts, and explicit missing-data rules (`--`, never fabricated zero).

---

## 1. Persistent Top Annunciator Tiles (`[ STRAP ]` + `[ GPS ]`)

Across all **6 active workout pages**, two independent status tiles sit symmetrically beneath the 6-dot page indicator (`y = 38..76`):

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
- **Swipe Up / Swipe Down:** Cycles seamlessly across **Pages 1 ↔ 2 ↔ 3 ↔ 4 ↔ 5 ↔ 6**.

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
