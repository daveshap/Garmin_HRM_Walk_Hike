# Validation — Release Baseline and Verification Record

## December 15, 2026 — Hardware-Verified 6-Page Avionics Release (`Garmin_HRM_Walk_Hike.prg`)

### 1. Compiler, Binary, and Static Audit Results
- **Connect IQ SDK 9.2.0 (`fr965`, API 5.2) Release Build:**
  `monkeyc.bat -f .\monkey.jungle -d fr965 -y C:\Users\daves\developer_key -r -O 2p -w -o .\bin\Garmin_HRM_Walk_Hike.prg` → **`BUILD SUCCESSFUL`**, **`0` warnings**, **`54,508` bytes `.prg`** (copied identically to both `bin\Garmin_HRM_Walk_Hike.prg` and `source\Garmin_HRM_Walk_Hike.prg`).
- **Connect IQ SDK 9.2.0 (`fr965`) Unit-Test Build:**
  `monkeyc.bat -f .\monkey-tests.jungle -d fr965 -y C:\Users\daves\developer_key --unit-test -w -o .\bin\Garmin_HRM_Walk_Hike_test.prg` → **`BUILD SUCCESSFUL`**, **`0` warnings**, 15 native `(:test)` functions compiled.
- **Host Static & Binary Audit (`node .\tools\check_walk_hike.js`):**
  - **PASS** — `String.equals()` enforcement and 32-bit signed `System.getTimer()` negative-sentinel ban across all 10 Monkey C modules (`0` identity `== "..."` hazards, `0` `-1` / `< 0` / `>= 0` timestamp sentinels).
  - **PASS** — Compiled `.mbc` BMFont binary cache verified via `zlib` glyph stream inflation to contain true 4-shade (`[0, 1, 2, 3]`) grayscale antialiasing with zero Lanczos/RGBA-alpha halo inflation.
  - **PASS** — 8-hour (`28,800`-second) `FullSeriesBuffer` pairwise decimation invariant (`112` committed `256s` buckets, preserving `t = 0` start-of-hike reading through hour 8 in fixed 180-slot `O(1)` memory).

---

### 2. Garmin FR965 Simulator VM Execution & Native Unit Tests
Executed inside the official Connect IQ 9.2.0 **Forerunner 965 (`006-B4315-00`, CIQ 5.2.0)** simulator VM (`monkeydo.bat .\bin\Garmin_HRM_Walk_Hike_test.prg fr965 /t`):

1. `formattingAndMonotonicTimerGuardsHold` — **PASS** *(includes negative `System.getTimer()` uptimes `> 24.85d`, `INT32_MAX -> INT32_MIN` and `-1 -> 0` wraparound, colon pace `20:00` / `--:--`, compass `318° NW`, clock/date split, and `PAGE_COUNT == 6`)*
2. `solarHelperRejectsNullIslandAndComputesSunset` — **PASS**
3. `fullSeriesFoldsPairsWithoutSlidingWindowLoss` — **PASS**
4. `fullSeriesPreservesMissingGapsAndNegativeElevations` — **PASS**
5. `bleHrDecodes8BitAnd16BitAndRejectsZero` — **PASS**
6. `bleSkinContactFlagsDistinguishOffSkinFromOnSkin` — **PASS**
7. `antPlusDevice120ExtractsByte7Bpm` — **PASS**
8. `hrmNameMatcherRecognizesHrm600Variants` — **PASS**
9. `hrmManagerDebouncesDropsAndRequiresStableRecovery` — **PASS**
10. `passiveBleBeaconModePreventsFalseDropsAcrossMultiSecondGaps` — **PASS**
11. `lobbyModeSwitchNeverStartsSessionAndOnSelectDefersToTap` — **PASS**
12. `hrmManagerHandlesNegativeUptimeAnd32BitWraparoundWithoutThrashOrFreeze` — **PASS**
13. `zoneTrackerAccumulatesCumulativeMinutesAndDistance` — **PASS**
14. `stepTrackerExcludesPausedStepsAndHandlesMidnightReset` — **PASS**
15. `pauseMenuHidesReconnectWhenStrapConnectedAndBelowZ1UsesZ0Palette` — **PASS**

**Total: `15 / 15 PASSED` (`failed=0, errors=0`).**

Live foreground execution in the FR965 simulator across Pre-Start Lobby and all 6 workout pages measured **`56.1 / 763.6 kB` (`7.3%`)** total memory usage with zero stdout/stderr VM errors.

---

### 3. Physical Hardware Validation & Blind Visual Audits
1. **Physical Forerunner 965 + Garmin HRM 600 Hardware Verification:**
   - Confirmed live on physical FR965 + HRM 600 in Open Mode: clean Pre-Start Lobby mode toggling (`WALK` ↔ `HIKE`) without premature start, stable HRM 600 lock across both Lobby and active recording on watches with `> 24.85` days continuous uptime (`System.getTimer() < 0`), and interactive `RECONNECT 15s` countdown recovery.
2. **6-Page Avionics UI Redesign (`V4 → V5 → V6` Blind Visual Critique Loop):**
   - **V4 → V5 Fixes:** Split single status pill into independent `[ STRAP ]` and `[ GPS ]` annunciators; scaled Page 1 HR Y-axis strictly to observed `[min..max]`; widened Page 3 Zone bars; removed duplicate corner numbers on Page 4 elevation curve; opened Page 5 compass tape to `68 px` height with zero pointer/text overlap; optically centered Page 6 clock and removed redundant 3rd solar timestamp & download-like glyph.
   - **V5 → V6 Fixes:** Eliminated Zone-color collision on Page 1 dropped-strap state (BPM desaturates to neutral off-white instead of Zone-4-like amber, `Z2` stays hollow in true Zone-2 Blue matching the curve dot, and a crimson `WRIST` badge + `↻ NO STRAP` tile carry the warning); removed `r = 8` `Pal.BG` cutout circles that clipped steep curve endpoints; pinned Page 3 Zone colons vertically (`TEXT_JUSTIFY_LEFT` from exact glyph widths); upgraded Page 4 altitude bug sub-label to bold `fB24` `FT`/`M`; standardized Page 5 to `PACE / MI` + `15:17` colon format; and labeled Lobby battery `BAT 50%`.
   - **V6 Result:** **8 / 8 screens PASS (`Overall Verdict: PASS`)** on uncontaminated blind visual audit.
