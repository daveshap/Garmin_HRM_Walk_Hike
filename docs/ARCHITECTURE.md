# Architecture and Maintenance

## Design Intent

**Walk / Hike HRM** (`Garmin_HRM_Walk_Hike`) is a personal **Forerunner 965 (`fr965`)** workout application (`type="watch-app"`, 454 × 454 AMOLED) built to solve one primary operational problem—**unmistakable, packet-verified external HRM 600 connection visibility and one-tap in-activity reconnection without ever exiting the workout**—while providing clean, uncrowded multi-page views for both **Walk** (`Activity.SPORT_WALKING`) and **Hike** (`Activity.SPORT_HIKING`).

It inherits the visual and runtime discipline established in `SkyRingGarmin`:
- Pure-black (`#000000`) AMOLED canvas with bright warm off-white labels (`#E2DDD4`, `#ABA59C`, never dark grey).
- Native Garmin vector typography (`RobotoCondensedRegular` with `RobotoRegular` and built-in fallbacks) calibrated for physical FR965 cell-height metrics (`0.815x` of desktop em-size).
- Halo-free 8-bit grayscale white-on-black (`mode="L"`, `alphaChnl=1`, `16x` integer box-filtered `.reduce(16)`) BMFont icon atlas (`icons24`), avoiding Garmin `monkeyc`'s RGBA-alpha luminance quantization and Lanczos sinc-ringing halo bug.
- Explicit missing-data semantics (`--` and `FullSeriesBuffer.MISSING = -999999`), strict `String.equals()` content comparisons, wraparound-safe `System.getTimer()` deltas, and zero compiler warnings under `-r -O 2p -w`.

---

## Source Map

| File | Responsibility |
| --- | --- |
| `source/WalkHikeApp.mc` | `Application.AppBase` entry point; owns `WorkoutSession` lifecycle (`startAppServices` / `stopAppServices`). |
| `source/WorkoutSession.mc` | Unified `ActivityRecording` session manager (`SPORT_WALKING` vs. `SPORT_HIKING`), 1-Hz timer loop, GPS `Position` listener, `Sensor` HR fallback, minute-cached solar calculations, lap state, and `FitContributor` developer fields (`activity_steps`, `strap_bpm`). |
| `source/HrmManager.mc` | Dual-protocol external HRM radio engine (`HrmBleDelegate` on BLE `0x180D`/`0x2A37` + `HrmAntReceiver` on `Ant.GenericChannel` `NETWORK_PLUS` Device Type `120`), 4.5-second packet watchdog, haptic/tone drop & lock alerts, and interactive `reconnectNow()` power-cycling. |
| `source/FullSeriesBuffer.mc` | `O(1)` 180-slot full-activity (`0:00` to `now`) time-series buffer using exact in-place pairwise decimation (`1s → 2s → 4s → ...`) so every committed bucket has identical width `stepSeconds` and start-of-hike history is never lost to a sliding window. |
| `source/ZoneTracker.mc` | Reads and validates personal 5-zone HR thresholds from `UserProfile.getHeartRateZones(HR_ZONE_SPORT_GENERIC)`; accumulates both **cumulative active time** and **cumulative distance** per zone (`Z1..Z5`). |
| `source/StepSegmentTracker.mc` | Pause-aware activity step accumulator (deltaing `ActivityMonitor.getInfo().steps` across active segments only, with midnight rollover protection) plus a 16-point rolling window for smoothed trail grade (`%`) and vertical speed (`ft/h` or `m/h`). |
| `source/SolarHelper.mc` | Double-precision USNO solar elevation and sunrise/sunset countdown calculator with `(0,0)` coordinate rejection and rounded `>= 1m` pre-crossing horizon countdowns. |
| `source/Fmt.mc` | High-contrast `Pal` color constants (including HRM status and 5-zone colors) and unit-aware formatters (`timerHMS`, `pace`, `distance`, `elevation`, `headingStr`, `clock`, `monotonicDeltaMs`). |
| `source/WalkHikeView.mc` | Circular-chord-safe 454 × 454 AMOLED renderer for Pre-Start Lobby, shared persistent tappable HRM header, Page 1 (Current Snapshot), Page 2 (Full HR Time-Series & Zone Min/Dist), Page 3 (Trail, Elevation & Sky), and Saved Summary. |
| `source/WalkHikeDelegate.mc` | FR965 touchscreen (`onTap` hit zones) + 5-button `BehaviorDelegate`, Pause `Menu2`, Action `Menu2`, and Discard `ConfirmationDelegate`. |
| `resources/fonts/` | `icons24.fnt` + `icons24.png` 8-bit grayscale icon atlas (`26 × 26` px). No bitmap text fonts. |
| `tools/gen_icons.py` | Pure Python + Pillow 16× supersampled box-filter grayscale BMFont generator. |
| `tools/check_walk_hike.js` | Host-side static `String.equals()` audit, compiled `.mbc` 4-level AA verification, and 8-hour (`28,800s`) `FullSeriesBuffer` invariant test. |
| `tests/` | 10 native Monkey C `(:test)` unit tests covering BLE 8/16-bit + skin-contact decoding, ANT+ Device Type `120` decoding, `FullSeriesBuffer` pairwise folding and negative elevations, `ZoneTracker` time + distance, `StepSegmentTracker` pause/midnight rules, and `SolarHelper`. |

---

## Dual-Radio External HRM Verification & Interactive Reconnect

### Why Standard Garmin APIs Cannot Prove Strap Connection
 Garmin's `Activity.Info.currentHeartRate` and `Sensor.Info.heartRate` merge wrist optical HR (OHR) and external chest straps into one opaque BPM integer without exposing which sensor won. Furthermore, Forerunner 965's *Dynamic Source Switching* keeps the green wrist optical LEDs illuminated even while a chest strap is actively connected.

### How `HrmManager` Proves Hardware Connection Without Channel Collisions
When the **Garmin HRM 600** is toggled into **Open Mode** (3 green LED flashes), it broadcasts **ANT+** (unlimited receivers) and **Open BLE (`0x180D` Heart Rate Service)** (up to 3 simultaneous connections) concurrently:

1. **Native FIT Recording + Direct App Verification:**
   - The FR965 pairs natively to the HRM 600 over **ANT+** in *Settings → Sensors & Accessories*, feeding Garmin's native `.FIT` recording engine (HR, HRV, calories, Training Effect, Recovery Time).
   - Simultaneously, `HrmManager` scans and connects via **`Toybox.BluetoothLowEnergy`** directly to the HRM 600's BLE Heart Rate Service (`0x180D` / Characteristic `0x2A37`, enabling CCCD `[0x01, 0x00]b`), verifying live packet arrival every second and remembering the strap's identity (`hrmBleName` in `Application.Storage`).
2. **Automatic ANT+ Fallback (`HrmAntReceiver`):**
   - If the wearer instead paired the strap natively over BLE (or left it unpaired in system settings) so BLE `0x180D` is not advertising openly after 6 seconds, `HrmManager` automatically opens a passive RX `Ant.GenericChannel` (`Ant.NETWORK_PLUS`, Device Type `120`, RF `57`, Period `8070`). Once BLE delivers live packets, any open ANT+ `GenericChannel` is closed immediately to avoid redundant radio draw.
3. **Interactive One-Tap `reconnectNow()`:**
   - Triggered anytime—without pausing or leaving the activity—by **tapping the top HRM pill/banner (`y <= 96`)** on any page, or via **long-press UP (MENU) → Reconnect HRM Now**.
   - Performs a coordinated three-part reset:
     1. Calls `Sensor.disableSensorType(Sensor.SENSOR_HEARTRATE)` on tick `0` and `Sensor.enableSensorType(Sensor.SENSOR_HEARTRATE)` `1` second later, forcing Garmin's native OS sensor manager to drop wedged searches and re-acquire.
     2. Unpairs any stale `BluetoothLowEnergy.Device` handle and restarts active `SCAN_STATE_SCANNING` for a visible 15-second countdown (`RECONNECT 15s...`).
     3. Cycles the fallback `Ant.GenericChannel` search.

---

## Circular Bezel Chord Geometry (`454 × 454`, `R = 227`)

Every rounded card, status capsule, chart frame, and multi-column row is sized so its outer corner arc (`sqrt(dx² + dy²) + cornerRadius`) stays within `R <= 217 px` (`>= 10 px` inside the physical 227 px circular display edge):
- **Pre-Start Lobby top HRM card:** `y = 46..152`, `w = 256`, `r = 24` (`outermost corner radius = 212.3 px`).
- **Shared persistent top HRM capsule (Pages 1–3):** `y = 34..76`, `w = 228`, `r = 21` (`outermost corner radius = 216.5 px`), with 3 page indicator dots above at `y = 18`.
- **Page 2 & Page 3 full-activity chart frames:** `x = 56..398` (`w = 342`), `y = 104..202` (`outermost corner radius = 206.7 px`).
- **Page 2 Zone table (`Z5..Z1`):** Progressive horizontal chord insets (`54 px` at `y = 232..300`, `68 px` at `y = 334`, `88 px` at `y = 368`) so lower rows follow the curvature of the round AMOLED screen cleanly.
