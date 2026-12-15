# Walk / Hike HRM (`Garmin_HRM_Walk_Hike`)

A personal **Garmin Forerunner 965 (`fr965`)** Walk and Hike workout application (`454 × 454` pure-black AMOLED, Connect IQ / Monkey C) built around one primary guarantee: **real, packet-verified external Garmin HRM 600 connection visibility and one-tap in-activity reconnection without ever exiting the workout**—while preserving Garmin's full native Firstbeat analytics (**Exercise Load / EPOC, Aerobic & Anaerobic Training Effect, Acute Load, Calories, and Recovery Time**).

<p align="center">
  <img src="docs/images/screens-preview.png" alt="Walk / Hike HRM Forerunner 965 screens: Pre-Start Lobby, Page 1 Connected Snapshot, Page 1 Disconnected Reconnect Banner, Page 2 Full HR Time-Series & Zone Minutes/Distance, and Page 3 Trail/Elevation/Sky" width="840">
</p>

Captured directly from the Connect IQ 9.2.0 Forerunner 965 VM (`49.7 / 763.6 kB` memory usage).

---

## Core Capabilities

| Area | Behavior |
| --- | --- |
| **Live External HRM 600 Proof** | Connects directly to your HRM 600's **Open BLE (`0x180D` / `0x2A37`)** stream (with automatic **ANT+ Device Type `120`** fallback) while your FR965 simultaneously records the strap's native **ANT+** stream into Garmin's `.FIT` / Firstbeat engine. Displays an emerald **`HRM 600 · BLE`** capsule + **`STRAP`** icon when live packets arrive, and switches within `4.5s` of a dropout to a persistent crimson **`NO HRM · RECONNECT`** banner + **`WRIST`** watch icon + double buzz & ordinary single beep. |
| **One-Tap In-Activity Reconnect** | Tap the top HRM capsule (`y <= 96`) on **any** screen—or choose **Menu → Reconnect HRM Now**—without pausing or exiting. Cycles **both** Garmin's native OS `Sensor.SENSOR_HEARTRATE` stack and our direct BLE + ANT+ search for a visible 15-second sweep (`RECONNECT 15s`). |
| **Pre-Start Lobby & Missing-Strap Gate** | Toggle **`WALK`** (`Activity.SPORT_WALKING`) vs. **`HIKE`** (`Activity.SPORT_HIKING`), confirm **`HRM 600 LOCKED`** + live BPM and **`GPS READY`**, and never start blind by accident: pressing START without a connected strap vibrates and warns first (`START AGAIN = WRIST HR`). |
| **Page 1 — Home Snapshot** | Zone-colored live BPM (`UserProfile.getHeartRateZones`) + `Z1..Z5` pill + explicit `STRAP`/`WRIST` badge + 5-zone gauge bar; **Current Pace** (with Avg Pace in Walk mode or Trail Grade `%` in Hike mode) + **Active Timer**; **GPS Distance** + pause-aware **Activity Steps** side-by-side. |
| **Page 2 — Full HR Series & Zones** | Full-activity (`0:00 → NOW`, never a sliding window) zone-colored HR time-series chart (`FullSeriesBuffer` exact pairwise decimation) + **5-zone cumulative bars showing BOTH Zone Time (`MM:SS`) and Zone Distance (`mi`/`km`)**. |
| **Page 3 — Trail, Elevation & Sky** | Live BPM + smoothed **Grade `%`** + **Vertical Speed** (`ft/h` or `m/h`), current **Elevation** over a shaded full-activity terrain profile, **Total Ascent & Descent**, 16-point **Compass Heading**, **To-Sunset / To-Sunrise countdown** + local crossing time, and **Barometric Pressure** (`hPa`). |
| **Firstbeat & Garmin Connect `.FIT`** | Records native `SPORT_WALKING` or `SPORT_HIKING` sessions so Garmin's onboard Firstbeat engine computes full **Exercise Load (EPOC), Training Effect, Acute Load, Calories, Walk/Hike badges, Hike VO₂ Max protection, and Recovery Time**, plus writes `Activity Steps` and `HRM Strap HR` developer fields via `FitContributor`. |

---

## Setting Your Garmin HRM 600 to Open Mode (One-Time 10-Second Setup)

Out of the box, the HRM 600 defaults to **Secure Mode** (**2 green LED flashes** every 5 seconds—encrypted BLE only, which blocks Connect IQ verification and causes frequent BLE bond stalls). Switch it once to **Open Mode** (**3 green LED flashes**):

1. Press the button on the HRM 600 module **once** to wake it.
2. Quickly **double-press the button** so the LED flashes **green 3×** every 5 seconds (**Open Mode**; remembered permanently).
3. On your FR965, go to **Settings → Sensors & Accessories**, remove the old HRM 600 entry, and **Add New → Heart Rate** in Open Mode (selecting **ANT+** if prompted).

---

## Build and Install on Windows

Open `C:\Garmin_HRM_Walk_Hike` in VS Code with Garmin's Monkey C extension, run **Monkey C: Build for Device** for **Forerunner 965 (`fr965`)** (Release), and copy `WalkHikeHRM.prg` into `GARMIN\APPS` on the watch over USB. Full CLI commands, simulator unit-test instructions (`/t`), and key-handling rules are in [BUILD_WINDOWS.md](docs/BUILD_WINDOWS.md).

---

## Documentation & Engineering Logs

| Document | Contents |
| --- | --- |
| [Daily Engineering Changelog](changelog/changelog_2026-12-15.log) | Carry-over SkyRing bug prevention, dual-radio HRM design, V1→V2 visual fixes, ordinary-beep audio fix, and build/test metrics. |
| [Architecture](docs/ARCHITECTURE.md) | Module map, dual-radio BLE/ANT+ + native OS reconnect mechanics, pairwise decimation, and circular bezel chord geometry. |
| [Display & Input Guide](docs/DISPLAY_GUIDE.md) | Every screen, icon, color, tap zone, physical button action, and missing-data rule. |
| [Findings & Limitations](docs/FINDINGS_AND_LIMITATIONS.md) | What is verified vs. pending physical trail tests, HRM 600 Open vs. Secure hardware behavior, and SkyRing carry-over preventions. |
| [Build on Windows](docs/BUILD_WINDOWS.md) | VS Code & PowerShell compilation, unit test execution, and USB sideloading. |
| [Validation Record](docs/VALIDATION.md) | SDK 9.2.0 compiler verification, `.mbc` 4-level grayscale AA audit, `10/10` FR965 VM unit tests, and Firstbeat integration notes. |
