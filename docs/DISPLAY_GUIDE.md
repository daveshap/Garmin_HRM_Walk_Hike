# Display, Touch, and Button Guide

Every element on **Walk / Hike HRM** (`454 × 454` AMOLED) uses explicit colors, distinct icons, and predictable missing-data rules (`--`, never fabricated zero).

---

## 1. HRM 600 Status Vocabulary (Shared Across All Views)

| State | Visual Indicator | Icon | Meaning |
| --- | --- | --- | --- |
| **Connected** | Emerald-green capsule (`#19F08C`) + `HRM 600 · BLE` (or `ANT+`) + pulsing right heartbeat dot | Chest-strap pod (`C`) | Live heart-rate packets arrived directly from the external strap within the last `4.5s`. |
| **Searching** | Amber gate card (`#FFB830`) + `HRM 600 SEARCHING` | Chest-strap pod (`C`) | App just opened and is actively scanning BLE (`0x180D`) + ANT+ (`120`). |
| **Reconnecting** | Amber capsule (`#FFB830`) + `RECONNECT 15s` countdown | Circular arrow (`R`) | Active 15-second dual-radio + native Garmin OS `Sensor` power-cycle triggered by tap or menu. |
| **Dropped / Missing** | Persistent pulsing crimson capsule (`#FF384C`) + `NO HRM · RECONNECT` + double-buzz/tone alert | Circular arrow (`R`) + amber Wrist Watch (`W`) next to BPM | External strap stopped transmitting (`> 4.5s`) or workout started on wrist HR. Hero BPM switches label from `STRAP` to `WRIST`. |

---

## 2. Touchscreen Tap Zones & Physical Buttons (Forerunner 965)

### Touchscreen Taps
- **Top HRM Banner / Lobby HRM Card (`y <= 96` in workout; `y = 24..158` in Lobby):** Immediately triggers **`reconnectNow()`** (cycles Garmin's native OS `Sensor.SENSOR_HEARTRATE` channel + resets BLE `0x180D` scan/pair + resets ANT+ `120` fallback) with a tactile confirmation buzz—without pausing or exiting your activity.
- **Lobby `WALK | HIKE` Switcher (`y = 164..236`):** Tap left half for **WALK** (`Activity.SPORT_WALKING`) or right half for **HIKE** (`Activity.SPORT_HIKING`).
- **Lobby Bottom `START` Pill (`y = 312..424`):** Starts recording (with a two-press confirmation guard if the HRM 600 is not yet connected).
- **Swipe Up / Swipe Down:** Cycles through **Page 1 ↔ Page 2 ↔ Page 3** during an activity.

### Physical 5-Button Layout
| FR965 Button | In Pre-Start Lobby | During Active Workout | While Paused |
| --- | --- | --- | --- |
| **START / STOP** (top-right) | Start activity (1st press warns if no HRM; 2nd press starts on Wrist HR) | Pause timer & open Pause Menu (`Resume`, `Reconnect HRM`, `Save`, `Discard`) | Open Pause Menu |
| **UP** (middle-left) | Toggle `WALK` ↔ `HIKE` | Previous Page (`1 ← 2 ← 3`) | Previous Page |
| **Hold UP / MENU** | Open Options (`Reconnect HRM`, `Mode`, `Forget Saved Strap`) | Open Options (`Reconnect HRM`, `Mark Lap`, `Forget Saved Strap`) | Open Options |
| **DOWN** (bottom-left) | Toggle `WALK` ↔ `HIKE` | Next Page (`1 → 2 → 3`) | Next Page |
| **BACK / LAP** (bottom-right) | Exit app | Mark Lap (`session.addLap()` + `LAP #` pill) | Open Pause Menu |

---

## 3. Page-by-Page Breakdown

### View 0 — Pre-Start Lobby
- **Top HRM Gate Card:** Shows live lock status, protocol (`BLE` or `ANT+`), live strap BPM, and skin-contact warning (`WET PADS` if BLE flags report off-skin). Tap to force reconnect.
- **Mode Switcher:** Selects **WALK** (green accent; logs `SPORT_WALKING` for Garmin walking badges/VO₂ max) or **HIKE** (sky-blue accent; logs `SPORT_HIKING` with trail METs and VO₂ max protection). Remembers your last choice.
- **GPS & Wrist OHR Preview:** Shows `GPS READY` (3D fix), `GPS 2D`, or `GPS WAIT`, alongside Garmin's underlying system `OHR ###` reading, local clock, and battery `%`.

### Page 1 — Home / Current Snapshot (Default Active View)
- **Hero BPM + Zone Pill + Source Tag:** Large BPM colored by your personal FR965 HR Zones (`UserProfile.getHeartRateZones`), paired with `Z1`..`Z5` pill and explicit **`STRAP`** (chest-strap icon) vs. **`WRIST`** (watch icon) indicator.
- **5-Zone Gauge Bar:** Five proportional zone segments with a live white-core pointer tracking exact position within your personal thresholds.
- **Pace & Timer Row:** Current pace (`/mi` or `/km`, suppressing stopped jitter `< 0.22 m/s` as `--'--"`) with `AVG` pace below (or smoothed **`GRADE %`** in Hike mode), paired with active workout `TIMER` and `AVG ### BPM`.
- **Distance & Steps Row:** GPS `DIST` (`mi` or `km`) side-by-side with pause-aware **`STEPS`** accumulated exclusively while the workout timer is running.
- **Footer:** Civil clock + live cadence (`spm` in Walk mode) or total ascent (`+ft`/`+m` in Hike mode).

### Page 2 — Full HR Time-Series & Cumulative Zone Minutes + Distance
- **Summary Strip:** `NOW ### · AVG ### · MAX ###`.
- **Full-Activity HR Chart (`0:00 → NOW`):** Plots the entire walk/hike from start to present (never a sliding window) via `FullSeriesBuffer` pairwise decimation, color-coded by personal HR zones with horizontal zone threshold guides and min/max scale bounds.
- **5-Zone Cumulative Breakdown (`Z5`..`Z1`):** Proportional time bars with **both cumulative zone time (`MM:SS` / `XhYYm`) and cumulative zone distance (`X.XXmi` / `X.XXkm`)** on every row.

### Page 3 — Trail, Elevation & Sky (Hiking / Mountaineering View)
- **Climb Strip:** Live zone-colored `### BPM` + smoothed trail **`GRD +X.X%`** + vertical speed (`+ft/h` or `+m/h`).
- **Elevation & Full Terrain Profile:** Current barometric/GPS elevation (`ft` or `m`) overlaid above a shaded full-activity (`0:00 → NOW`) elevation profile.
- **Ascent / Descent Split:** Cumulative `ASCENT` (`↑`) and `DESCENT` (`↓`).
- **Navigation & Solar Split:** 16-point compass `HEADING` (`NW 318°`) paired with **`TO SUNSET`** (or `TO SUNRISE`) countdown and exact local crossing clock (`SET 5:03 PM`).
- **Footer:** Mean sea-level / ambient barometric pressure (`hPa`) + local civil clock.
