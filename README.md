# Walk / Hike HRM (`Garmin_HRM_Walk_Hike`)

A personal **Garmin Forerunner 965 (`fr965`)** Walk and Hike workout application (`454 × 454` pure-black AMOLED, Connect IQ / Monkey C) built around two core principles:
1. **Hardware-verified external Garmin HRM 600 connection visibility + one-tap in-activity reconnection** without ever leaving or pausing the workout—while preserving Garmin's full native Firstbeat `.FIT` analytics (**Exercise Load / EPOC, Aerobic & Anaerobic Training Effect, Acute Load, Calories, and Recovery Time**).
2. **Fighter-pilot avionics glanceability:** 6 thematic, strictly deduplicated screens with oversized `RobotoCondensedBold` readouts (`up to 134 px`), zero microscopic clutter, and persistent independent **`[ STRAP ]`** and **`[ GPS ]`** status annunciators at the top of every active workout page.

<p align="center">
  <img src="docs/images/screens-preview.png" alt="Walk / Hike HRM Forerunner 965 8-screen suite: Pre-Start Lobby, Page 1 HR & Trend (Strap Connected & Dropped/Wrist Fallback), Page 2 Distance/Time/Steps, Page 3 Cumulative Zone Minutes, Page 4 Elevation Profile & Ascent/Descent, Page 5 Heading Tape & Pace, and Page 6 Clock/Date/Solar Countdown" width="900">
</p>

Captured directly from the Connect IQ 9.2.0 Forerunner 965 VM (`56.1 / 763.6 kB` memory usage, `14 / 14` native simulator unit tests passing).

---

## Screen Roster

| Screen | Focus (Strictly Deduplicated) |
| --- | --- |
| **View 0 — Pre-Start Lobby** | Tappable **`HRM 600`** lock gate card with live BPM, **`WALK` \| `HIKE`** mode selector (toggles mode cleanly without auto-starting), **`GPS READY`** status, clock + battery (`BAT %`), and guarded **`START WALK` / `START HIKE`** pill. |
| **Page 1 — HR & Full Trend** | Giant zone-colored BPM (`134 px`) + `Z1..Z5` pill + full-activity (`0:00 → NOW`) zone-colored HR trend curve (**and nothing else**). On strap dropout, top-left flips to solid crimson **`↻ NO STRAP`**, BPM desaturates to neutral white, Zone pill turns hollow in its true Zone color, and a crimson **`WRIST`** caution pill lights up. |
| **Page 2 — Distance, Time & Steps** | Massive GPS **Distance** (`mi` or `km`) above big **Active Time** and pause-aware **Activity Steps**. |
| **Page 3 — Cumulative Zone Minutes** | Five full-span zone rows (`Z5` down to `Z1`) with thick proportional bars, active zone highlighted in a solid badge, and tabular colon-aligned cumulative times (`MM:SS` / `XhYYm`). |
| **Page 4 — Altitude Profile & Climb** | Shaded full-activity elevation profile with **current altitude rolled directly into the live curve endpoint** as an avionics altitude bug (`1,842 FT`), paired with giant **`↑ ASCENT`** and **`↓ DESCENT`**. |
| **Page 5 — Velocity Vector (Heading & Pace)** | Open HUD sliding compass tape (`W · NW · N` with red North and gold lubber pointer) + giant **`NW 318°`** digital bearing + massive **`PACE / MI`** (`15:17`). |
| **Page 6 — Clock, Date & Daylight** | Bold **`TUE · DEC 15`**, optically centered giant **Time of Day** (`5:41 PM`), and big **`TO SUNSET` / `TO SUNRISE`** countdown (`13h 39m`). |

---

## Setting Your Garmin HRM 600 to Open Mode (One-Time 10-Second Setup)

Out of the box, the HRM 600 defaults to **Secure Mode** (**2 green LED flashes** every 5 seconds—encrypted BLE only, which blocks Connect IQ verification and causes frequent BLE bond stalls). Switch it once to **Open Mode** (**3 green LED flashes**):

1. Press the button on the HRM 600 module **once** to wake it.
2. Quickly **double-press the button** so the LED flashes **green 3×** every 5 seconds (**Open Mode**; remembered permanently).
3. On your FR965, go to **Settings → Sensors & Accessories**, remove the old HRM 600 entry, and **Add New → Heart Rate** in Open Mode (selecting **ANT+** if prompted; if paired over Open BLE, `HrmManager`'s duty-cycled BLE beacon verifier automatically tracks it without dropping).

---

## Sideloading onto Forerunner 965

Plug your FR965 into Windows over USB and copy **`Garmin_HRM_Walk_Hike.prg`** (ready-built in both `bin\Garmin_HRM_Walk_Hike.prg` and `source\Garmin_HRM_Walk_Hike.prg`) into **`Internal Storage\GARMIN\APPS`**. Full VS Code & CLI rebuild and unit-test commands are in [BUILD_WINDOWS.md](docs/BUILD_WINDOWS.md).

---

## Documentation & Engineering Logs

| Document | Contents |
| --- | --- |
| [Daily Engineering Changelog](changelog/changelog_2026-12-15.log) | Hardware root-cause fixes (`>24.85d` signed 32-bit `System.getTimer()` negative uptime, duty-cycled BLE duplicate-filter clearing, `onSelect()` tap routing) and 6-page V4→V6 avionics UI redesign. |
| [Architecture](docs/ARCHITECTURE.md) | Module map, 3-tier ANT+/BLE/Passive-Beacon HRM engine, wraparound-safe 64-bit masked elapsed timer math, pairwise decimation, and circular bezel chord geometry. |
| [Display & Input Guide](docs/DISPLAY_GUIDE.md) | All 6 active pages + Lobby, status annunciators, tap zones, and physical FR965 5-button layout. |
| [Findings & Limitations](docs/FINDINGS_AND_LIMITATIONS.md) | Verified hardware & simulator facts, `SkyRingGarmin` carry-over preventions, and System 8 BLE/timer lessons. |
| [Build on Windows](docs/BUILD_WINDOWS.md) | VS Code & PowerShell compilation, simulator unit test execution (`/t`), and USB sideloading. |
| [Validation Record](docs/VALIDATION.md) | SDK 9.2.0 release build (`54,508` bytes, `0` warnings), `.mbc` grayscale AA audit, `14/14` FR965 VM unit tests, and blind visual audits. |
