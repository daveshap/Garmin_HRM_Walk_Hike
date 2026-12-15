# Build, Test, and Install on Windows

**Walk / Hike HRM** targets **Garmin Forerunner 965 (`fr965`)** (`454 × 454` AMOLED, minimum Connect IQ API `4.2.0`) and is verified with **Connect IQ SDK 9.2.0** and **Java 21** (any 64-bit JDK 11+ works).

---

## 1. Prerequisites

1. **Visual Studio Code** + official **Garmin Monkey C** extension (`garmin.monkey-c`).
2. **Connect IQ SDK Manager** with **SDK 9.2.0** (or newer) active and the **Forerunner 965** device profile installed.
3. **64-bit Java 11+** (`java -version`).
4. **Your personal Connect IQ developer signing key (`.der`)** stored **outside** this repository (for example, the same private key used to sign `SkyRingGarmin`). Never commit `.der` or `.pem` keys into git.

---

## 2. Build for Forerunner 965 (VS Code or PowerShell)

### Option A — VS Code
1. Open `C:\Garmin_HRM_Walk_Hike` in VS Code (**File → Open Folder**).
2. Press **Ctrl+Shift+P** → **Monkey C: Build for Device**.
3. Choose **Forerunner 965 (`fr965`)** and **Release**, and output `Garmin_HRM_Walk_Hike.prg` into `bin\` (or `source\`).

### Option B — PowerShell CLI
Replace `$myKey` with your real signing key path outside the repo:

```powershell
$sdkBin = "$env:APPDATA\Garmin\ConnectIQ\Sdks\connectiq-sdk-win-9.2.0-2026-06-09-92a1605b2\bin"
$myKey  = "C:\Users\YOUR_NAME\developer_key"

Set-Location "C:\Garmin_HRM_Walk_Hike"
New-Item -ItemType Directory -Force .\bin | Out-Null
& "$sdkBin\monkeyc.bat" -f .\monkey.jungle -d fr965 -o .\bin\Garmin_HRM_Walk_Hike.prg -y $myKey -r -O 2p -w
Copy-Item .\bin\Garmin_HRM_Walk_Hike.prg .\source\Garmin_HRM_Walk_Hike.prg -Force
```

Confirm the output ends with **`BUILD SUCCESSFUL`** and zero warnings.

---

## 3. Sideload onto Your Forerunner 965

1. Plug your Forerunner 965 into Windows over USB.
2. Open File Explorer → **Forerunner 965 → Internal Storage → `GARMIN\APPS`**.
3. Copy **`Garmin_HRM_Walk_Hike.prg`** into **`GARMIN\APPS`** (safe alongside `SkyRing.prg`—they have distinct manifest UUIDs and filenames).
4. Unplug the watch.
5. Press the top-right **START** button on your FR965 to open your Activities & Apps list; scroll down (or pin to Favorites) to launch **Walk / Hike HRM**.

---

## 4. Run Automated Checks & Simulator Unit Tests

### Host Source & `.mbc` Grayscale BMFont Audit (Node.js)
```powershell
Set-Location "C:\Garmin_HRM_Walk_Hike"
node .\tools\check_walk_hike.js
```

### Native Monkey C Unit Tests in the FR965 Simulator
```powershell
$sdkBin = "$env:APPDATA\Garmin\ConnectIQ\Sdks\connectiq-sdk-win-9.2.0-2026-06-09-92a1605b2\bin"
$myKey  = "C:\Users\YOUR_NAME\Documents\GarminKeys\developer_key.der"

Set-Location "C:\Garmin_HRM_Walk_Hike"
& "$sdkBin\monkeyc.bat" -f .\monkey-tests.jungle -d fr965 -o .\bin\Garmin_HRM_Walk_Hike_test.prg -y $myKey --unit-test -w
Start-Process "$sdkBin\simulator.exe"
Start-Sleep -Seconds 4
& "$sdkBin\monkeydo.bat" .\bin\Garmin_HRM_Walk_Hike_test.prg fr965 /t
Remove-Item .\bin\Garmin_HRM_Walk_Hike_test.prg* -Force -ErrorAction SilentlyContinue
```
*(Note: On Windows, `monkeyc.bat` takes `-t`, whereas `monkeydo.bat` takes `/t`.)*

### Regenerating Icons (Optional)
Committed icon atlases (`resources/fonts/icons24.{fnt,png}`) are already built. If you edit `tools/gen_icons.py`, regenerate with Python 3 + Pillow:
```powershell
py .\tools\gen_icons.py
```
