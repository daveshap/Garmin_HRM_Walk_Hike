# Findings, Carry-Over Lessons, and Known Limits

This document records what has been verified in Connect IQ SDK **9.2.0** (`fr965` API 5.2), which bug patterns from `SkyRingGarmin` were proactively prevented in this codebase, how the **Garmin HRM 600** hardware modes interact with Connect IQ, and what still requires physical trail validation on the owner's watch and strap.

---

## 1. What Has Actually Been Verified vs. What Remains for Field Testing

| Evidence | What it establishes | What it does not establish |
| --- | --- | --- |
| Release compilation (`monkeyc -d fr965 -r -O 2p -w`) passed with `0` warnings (`54,508` bytes `.prg`) | All 10 Monkey C modules, permissions, resources, and strict container/type rules compile cleanly for FR965 | Does not measure multi-hour physical battery burn or multi-mile canyon GPS multipath |
| Physical Forerunner 965 + HRM 600 hardware verification | Confirmed Pre-Start Lobby mode toggle isolation, stable HRM 600 lock in Open Mode across both Lobby and active workout on watches with `> 24.85d` negative `System.getTimer()` uptime, and interactive reconnect | Long multi-hour hike endurance test still open |
| Native unit-test suite (`monkeydo ... fr965 /t`) passed `14/14` tests in the FR965 simulator VM | BLE 8/16-bit & skin-contact parsing, ANT+ Device Type `120` parsing, `> 24.85`-day negative `System.getTimer()` uptime & `INT32_MAX -> INT32_MIN` wraparound stability, active `6.5s` vs. passive multi-pulse `22s` HRM watchdog hysteresis, Lobby `onSelect`/`setMode` isolation, `FullSeriesBuffer` pairwise decimation, `ZoneTracker` time + distance math, `StepSegmentTracker` pause/midnight handling, avionics formatters, and `SolarHelper` execute accurately on Garmin's VM | Simulated unit tests do not exercise physical Bluetooth/ANT+ radio hardware |
| Live FR965 simulator execution across Lobby and all 6 workout pages (`56.1 / 763.6 kB` memory usage, zero stdout/stderr errors) + V6 blind visual audit (`8/8 PASS`) | Real Garmin `RobotoCondensedBold` (`134..24`) font rendering, `.mbc` grayscale icon rendering, circular bezel clearance, strict single-source deduplication, and `< 7.5%` RAM headroom on `fr965` | Outdoor direct-sunlight wrist legibility check recommended on next trail hike |
| `.mbc` binary zlib glyph audit (`node tools/check_walk_hike.js`) | Compiled `icons24` BMFont encodes true 4-shade (`[0, 1, 2, 3]`) hardware antialiasing with zero Lanczos halo pixels | Physical AMOLED perceived brightness still benefits from daylight wrist check |

---

## 2. Garmin HRM 600 Hardware Requirement: Open Mode (3 Green Flashes)

1. **Why 2 Green Flashes (Secure Mode) Causes Flakiness & Blocks Connect IQ:**
   - Out of the box, the HRM 600 defaults to **Secure Mode** (LED flashes **green 2×** every 5 seconds), which uses an encrypted, authenticated BLE-only link.
   - Secure Mode suffers from silent activity-start handshake stalls when Garmin Connect Mobile on a nearby phone holds or contends for the encrypted BLE bond, and Connect IQ third-party apps cannot read Garmin's proprietary encrypted Secure BLE stream.
2. **Switching to Open Mode (3 Green Flashes):**
   - Press the button on the HRM 600 module **once** to wake it, then **double-press the button quickly**.
   - Verify the LED flashes **green 3×** every 5 seconds (**Open Mode**). The strap persists this mode across sleep and charging cycles.
   - Remove the prior HRM 600 pairing under FR965 **Settings → Sensors & Accessories**, then re-pair in Open Mode (selecting **ANT+** if prompted).
   - In Open Mode, the HRM 600 transmits **ANT+ and Open BLE (`0x180D`) simultaneously**, allowing Garmin's native `.FIT` recorder to use ANT+ while this app simultaneously verifies packet-by-packet BLE `0x180D` heart-rate notifications.

---

## 3. `SkyRingGarmin` Bugs Proactively Prevented Here

| Prior SkyRing Finding | How `Garmin_HRM_Walk_Hike` Prevents It |
| --- | --- |
| **BMFont Fuzzy Halo Bug** (`monkeyc` quantizing `RGBA=(255,255,255,A)` + `LANCZOS` `1/255` sinc ripples to 100% white concentric rings) | `tools/gen_icons.py` uses pure `16x` integer box downsampling (`.reduce(16)`) and outputs Connect IQ's native 8-bit grayscale white-on-black `mode="L"` (`alphaChnl=1 redChnl=0 greenChnl=0 blueChnl=0`). Verified in compiled `.mbc` cache via `tools/check_walk_hike.js`. |
| **FR965 `getVectorFont` `0.815x` Size Shrinkage** (`:size` interpreted as cell height rather than desktop FreeType em-square) | `WalkHikeView.onLayout()` uses FR965's built-in `RobotoCondensedBold` vector font scale (`134`, `112`, `96`, `76`, `56`, `44`, `38`, `28`, `24`) and `RobotoCondensedRegular` (`23`) with native fallbacks. |
| **Monkey C `String ==` Identity Trap** (`==` compares object references rather than string contents) | All string comparisons use `.equals(...)` or `.find(...)`; enforced automatically across all `source/*.mc` files by `tools/check_walk_hike.js`. |
| **Circular Bezel Corner Clipping** (wide top banners at `y < 35` clipped by `R = 227` round mask—caught and fixed during live FR965 simulator inspection of Lobby v1) | Repositioned Lobby HRM gate card to `y = 44, w = 256, r = 24` (`213.9 px` outer arc radius) and Pages 1–6 independent `[ STRAP ]` + `[ GPS ]` tiles to `y = 38, r = 19` (`218.8 px` outer arc radius), keeping comfortable black bezel clearance inside `R = 227`. |
| **Watchdog Timeout / Growing Series Cost** (unbounded arrays or heavy per-frame loops) | Both HR and Elevation full-activity charts use fixed 180-slot `FullSeriesBuffer` instances (`< 1 KB` RAM, at most `179` line segments drawn per `1-Hz` frame regardless of whether the hike lasts 10 minutes or 12 hours), and `Activity.getActivityInfo()` is consolidated per update. |
| **Seam-Bucket Misalignment on First Pairwise Fold** (caught by `fullSeriesFoldsPairsWithoutSlidingWindowLoss` in live FR965 simulator unit test run #1) | `FullSeriesBuffer.pushSecond()` now folds `180 → 90` and doubles `mStepSec` *before* evaluating the incoming tick past a full buffer, guaranteeing every committed bucket in `mValues` has identical duration `mStepSec`. |
| **Missing Data vs. Measured Zero** | Missing sensor readings remain `--` or `FullSeriesBuffer.MISSING` (`-999999`), never `0`, so sea-level (`0 m`) and below-sea-level negative elevations render accurately while sensor dropouts remain true gaps. |

---

## 4. Known Connect IQ Platform Boundaries & Hardware Lessons

1. **Same-Watch BLE ACL Exclusivity & BLE Duplicate-Advertisement Filtering (System 8 / FR965):**
   - Keeping the HRM 600 paired in the watch's native **Settings → Sensors & Accessories** menu is required so Garmin's native `.FIT` recorder and Firstbeat engine (Exercise Load / EPOC, Training Effect, Recovery Time) receive chest-strap HR rather than wrist OHR.
   - When the FR965 pairs natively to the HRM 600 over **Open BLE**, Garmin's OS holds the watch's single BLE ACL link to that MAC address (kicking duplicate Connect IQ `pairDevice()` attempts) and System 8 intercepts raw `Ant.GenericChannel` Device Type `120` while `Sensor.SENSOR_HEARTRATE` is active.
   - Because the HRM 600 supports up to 3 concurrent BLE connections, it continues broadcasting BLE `0x180D` discovery beacons while worn. However, leaving `BluetoothLowEnergy.setScanState(SCAN_STATE_SCANNING)` on continuously causes Garmin's BLE controller to filter duplicate advertisements for 8–20s at a time. `HrmManager` resolves this by duty-cycling `SCAN_STATE_OFF → SCAN_STATE_SCANNING` every 3s (turning `SCAN_STATE_OFF` immediately on each beacon hit) with a `22s` multi-pulse watchdog. Note: ensure at least 1 of the HRM 600's 3 BLE connection slots remains open (i.e., not simultaneously occupied by 3 separate BLE hosts such as watch + phone + tablet/trainer).
2. **`System.getTimer()` Signed 32-Bit Negative Uptime (`> 24.85 Days` Without Watch Reboot):**
   - Garmin wearables routinely run for 30–60+ days between reboots, causing `System.getTimer()` (`Lang.Number`, signed 32-bit ms) to wrap negative (`-2,147,483,648 .. -1`) after `24.85` days. Using `-1` sentinels or `< 0` / `>= 0` checks on `System.getTimer()` values causes 1-Hz watchdog drops in the Lobby, permanent candidate-packet rejection during active workouts, and `"RECONNECT 0s"` countdown freezes. All timestamps across `HrmManager` and `WorkoutSession` now use `Number? = null` with 64-bit masked `Fmt.elapsedMs()`, enforced statically by `tools/check_walk_hike.js`.
3. **FR965 Touchscreen `BehaviorDelegate.onSelect()` Dispatch Order:**
   - Per `devices/fr965/simulator.json`, FR965 maps every touchscreen tap (`CLICK_TYPE_TAP`) to `BehaviorDelegate.onSelect()` *before* `InputDelegate.onTap(clickEvent)`. `WalkHikeDelegate.onSelect()` therefore returns `false` so physical START/STOP (`KEY_ENTER`) is handled strictly in `onKey(keyEvent)` while screen taps route strictly by `(x, y)` hit zones in `onTap(clickEvent)`.
3. **Third-Party `ActivityRecording` vs. First-Party Navigation UI:** Recording with `Activity.SPORT_WALKING` and `Activity.SPORT_HIKING` produces authentic Walk and Hike `.FIT` files in Garmin Connect (respecting Walk vs. Hike badge categories, calorie METs, and Hike VO₂ max protection), plus custom `Activity Steps` and `HRM Strap HR` developer fields. However, standalone Connect IQ watch-apps do not inherit Garmin's built-in ClimbPro or turn-by-turn map screens.
