# Validation — Release Baseline and Development History

## December 15, 2026 — Initial FR965 Release Baseline (`WalkHikeHRM.prg`)

### 1. Compiler, Binary, and Static Audit Results
- **Connect IQ SDK 9.2.0 (`fr965`, API 5.2) Release Build:**
  `monkeyc.bat -f .\monkey.jungle -d fr965 -o .\bin\WalkHikeHRM.prg -r -O 2p -w` → **`BUILD SUCCESSFUL`**, **`0` warnings**, **`49,380` bytes `.prg`**.
- **Connect IQ SDK 9.2.0 (`fr965`) Unit-Test Build:**
  `monkeyc.bat -f .\monkey-tests.jungle -d fr965 -o .\bin\WalkHikeHRM-tests.prg -t -w` → **`BUILD SUCCESSFUL`**, **`0` warnings**, 10 native `(:test)` functions compiled.
- **Host Static & Binary Audit (`node .\tools\check_walk_hike.js`):**
  - **PASS** — `String.equals()` enforcement across all 10 Monkey C source modules (`0` identity `== "..."` hazards).
  - **PASS** — Compiled `.mbc` BMFont binary cache (`bin/gen/resources/cache/*.mbc`) verified via `zlib` glyph stream inflation to contain true 4-shade (`[0, 1, 2, 3]`) grayscale antialiasing with zero Lanczos/RGBA-alpha halo inflation.
  - **PASS** — 8-hour (`28,800`-second) `FullSeriesBuffer` pairwise decimation invariant (`112` committed `256s` buckets, preserving `t = 0` start-of-hike reading through hour 8 in fixed 180-slot `O(1)` memory).

---

### 2. Garmin FR965 Simulator VM Execution & Native Unit Tests
Executed inside the official Connect IQ 9.2.0 **Forerunner 965 (`006-B4315-00`, CIQ 5.2.0)** simulator VM (`monkeydo.bat .\bin\WalkHikeHRM-tests.prg fr965 /t`):

- `formattingAndMonotonicTimerGuardsHold` — **PASS**
- `solarHelperRejectsNullIslandAndComputesSunset` — **PASS**
- `fullSeriesFoldsPairsWithoutSlidingWindowLoss` — **PASS** *(after fixing first-fold seam alignment so `foldInPlace()` executes prior to evaluating tick 181)*
- `fullSeriesPreservesMissingGapsAndNegativeElevations` — **PASS**
- `bleHrDecodes8BitAnd16BitAndRejectsZero` — **PASS**
- `bleSkinContactFlagsDistinguishOffSkinFromOnSkin` — **PASS**
- `antPlusDevice120ExtractsByte7Bpm` — **PASS**
- `hrmNameMatcherRecognizesHrm600Variants` — **PASS**
- `zoneTrackerAccumulatesCumulativeMinutesAndDistance` — **PASS**
- `stepTrackerExcludesPausedStepsAndHandlesMidnightReset` — **PASS**

**Total: `10 / 10 PASSED` (`failed=0, errors=0`).**

Live foreground execution in the FR965 simulator across Pre-Start Lobby and all three workout views measured **`49.7 / 763.6 kB` (`6.5%`)** total memory usage with zero stdout/stderr VM errors.

---

### 3. Visual Inspection & Blind Visual Critique
All five primary display states (Pre-Start Lobby, Page 1 Connected Snapshot, Page 1 Disconnected Alert + Wrist Fallback, Page 2 Full HR Time-Series & Cumulative Zone Minutes/Distance, and Page 3 Trail/Elevation/Sky) were captured directly from the running Connect IQ FR965 simulator and audited against `SkyRingGarmin`'s AMOLED instrument aesthetic:

1. **V1 Simulator Finding Fixed:** Resized top Lobby card (`y = 44, w = 256, r = 24`) and Pages 1–3 persistent top HRM capsule (`y = 32, w = 224, r = 20`) so all outer rounded corners maintain `>= 11 px` black clearance inside the `R = 227` round display bezel.
2. **V1 → V3 Blind Critique Refinements Fixed:**
   - Promoted locked Strap BPM to `fN60` below a tightly centered `[C + HRM 600 LOCKED]` header inside the green Lobby gate card and suppressed redundant wrist OHR readout whenever the external strap is locked.
   - Standardized Page 2's five zone rows (`Z5..Z1`) to a uniform column and `142 px` bar track width (`x = 76..378`), split HR time-series segments at `(midX, midY)` so sharp Z4/Z5 peaks render their true peak color symmetrically on both slopes, joined the live `NOW` BPM to the chart's right endpoint dot, and synchronized the top Y-axis bound with `MAX`.
   - Centered explicit `HRM OFF · TAP RETRY` inside the crimson disconnected banner, equalized horizontal spacing flanking Page 1's hero BPM (`18 px` both sides), and paired Page 3's `↑` / `↓` glyphs directly beside the `ASCENT` / `DESCENT` numerals.

---

### 4. Firstbeat Analytics Integration (Exercise Load, EPOC, Training Effect & Recovery)
Because sessions are recorded directly on the Forerunner 965 firmware via `ActivityRecording.createSession` (`Activity.SPORT_WALKING` / `Activity.SPORT_HIKING`) with Garmin's native `Sensor.SENSOR_HEARTRATE` enabled—and because our dual-radio Open Mode design keeps the HRM 600 **natively paired via ANT+** in FR965 *Sensors & Accessories* rather than asking you to unpair it—Garmin's onboard Firstbeat engine processes the native strap HR/HRV stream directly during the workout to compute **Exercise Load (EPOC), Aerobic/Anaerobic Training Effect, Acute/Chronic Load, Calories, and Recovery Time** (updating `ActivityMonitor.getInfo().timeToRecovery` on `SkyRingGarmin` immediately after saving).

---

### 5. Remaining Physical Watch & HRM 600 Trail Checks
Simulator execution cannot test physical RF propagation. After sideloading `WalkHikeHRM.prg` to `GARMIN\APPS`:
1. Confirm the **HRM 600** is in **Open Mode** (**3 green LED flashes** every 5 seconds; double-press module button while awake to toggle from 2-flash Secure Mode) and paired natively to the FR965 via **ANT+**.
2. Open **Walk / Hike HRM** and verify the Lobby gate card turns emerald (`HRM 600 LOCKED · BLE`) with live BPM.
3. Unsnap one side of the module mid-test to confirm the `4.5s` timeout raises the red `NO HRM · RECONNECT` banner with double vibration, then snap it back on and **tap the top banner** to confirm `RECONNECT 15s` re-latches cleanly.
4. Save a short test Walk and confirm **Exercise Load, Training Effect, Recovery Time**, and the custom **Activity Steps** & **HRM Strap HR** fields appear in Garmin Connect.
