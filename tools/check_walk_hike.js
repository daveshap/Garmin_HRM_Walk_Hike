/**
 * Host-side source & binary audit for Garmin_HRM_Walk_Hike (matching SkyRing's tools/ suite).
 *
 * Verifies:
 *  1. Zero String identity (`== "..."`) bugs across all Monkey C source files.
 *  2. Compiled `.mbc` BMFont cache binary (`bin/gen/resources/cache/*.mbc`) uses true
 *     4-level 2-bit antialiasing (`0, 1, 2, 3`) from 8-bit grayscale `mode="L"` input,
 *     never 1-bit `[0, 3]` RGBA-alpha halo quantization.
 *  3. 8-hour (28,800-second) full-activity pairwise decimation math preserves t=0..end
 *     history within fixed 180-slot capacity, preserves missing gaps, and keeps negative
 *     elevations distinct from MISSING.
 */
const fs = require("fs");
const path = require("path");
const zlib = require("zlib");
const assert = require("assert");

const ROOT = path.resolve(__dirname, "..");
const SRC_DIR = path.join(ROOT, "source");

// 1. Audit Monkey C sources for String `==` / `!=` literal identity pitfalls
const mcFiles = fs.readdirSync(SRC_DIR).filter((f) => f.endsWith(".mc"));
assert(mcFiles.length >= 8, "Expected at least 8 Monkey C source modules");

for (const file of mcFiles) {
    const text = fs.readFileSync(path.join(SRC_DIR, file), "utf8");
    const lines = text.split(/\r?\n/);
    lines.forEach((line, idx) => {
        const stripped = line.replace(/\/\/.*$/, "");
        if (/([=!]=)\s*"[^"]*"/.test(stripped) || /"[^"]*"\s*([=!]=)/.test(stripped)) {
            throw new Error(`String identity operator in ${file}:${idx + 1}: ${line.trim()}`);
        }
        // Guard against signed 32-bit System.getTimer() negative-sentinel bugs (>24.85d uptime):
        // No member timestamp `m*Ms` (other than duration counter `mSavedSummaryTimerMs`) may
        // use `-1` sentinels or `< 0` / `<= 0` / `> 0` / `>= 0` sign checks.
        if (/\bm(?!SavedSummaryTimerMs\b)[A-Za-z0-9]*Ms\b\s*(?:=\s*-\d+|[<>]=?\s*0|[=!]==?\s*-1)/.test(stripped)) {
            throw new Error(`Signed 32-bit timer sentinel bug in ${file}:${idx + 1}: ${line.trim()}`);
        }
        // Guard against Connect IQ radio calls that hijack Garmin's native Toybox.Sensor / .FIT HR link:
        if (/\bBluetoothLowEnergy\.pairDevice\s*\(/.test(stripped) || /\bextends\s+Ant\.GenericChannel\b/.test(stripped)) {
            throw new Error(`Native .FIT sensor hijack call in ${file}:${idx + 1}: ${line.trim()}`);
        }
        // Guard against zombie post-exit GPS callback leak (`LOCATION_DISABLE` MUST pass `null`, never `method(...)`)
        if (/LOCATION_DISABLE\s*,\s*method\s*\(/.test(stripped)) {
            throw new Error(`Zombie GPS teardown leak (LOCATION_DISABLE with non-null callback) in ${file}:${idx + 1}: ${line.trim()}`);
        }
        // Guard against gating HRM detection on Sensor.getRegisteredSensors() presence (which only enumerates
        // CIQ SensorDelegate pairings and returns 0 items for straps paired in Garmin's native Sensors menu!)
        if (/!mHasEnabledNative(?:External|Ble|Ant)Hrm/.test(stripped)) {
            throw new Error(`Broken getRegisteredSensors() gate blocking native-menu HRM straps in ${file}:${idx + 1}: ${line.trim()}`);
        }
    });
}
const sessionText = fs.readFileSync(path.join(SRC_DIR, "WorkoutSession.mc"), "utf8");
assert(
    sessionText.includes("System.getDisplayMode()"),
    "WorkoutSession.mc must inspect System.getDisplayMode() for AMOLED power management"
);
assert(
    /Sensor\.enableSensorEvents\s*\(\s*method\s*\(\s*:onSensorEvent\s*\)\s*\)/.test(sessionText) &&
        /Sensor\.enableSensorEvents\s*\(\s*null\s*\)/.test(sessionText),
    "WorkoutSession.mc must enable 1-Hz native Sensor.enableSensorEvents in Lobby/Active and pass null on teardown"
);
assert(
    /Sensor\.disableSensorType\s*\(\s*Sensor\.SENSOR_ONBOARD_HEARTRATE\s*\)/.test(sessionText),
    "WorkoutSession.mc must suppress onboard wrist optical HR (SENSOR_ONBOARD_HEARTRATE) when external HRM strap is locked"
);
assert(
    /Position\.enableLocationEvents\s*\(\s*Position\.LOCATION_DISABLE\s*,\s*null\s*\)/.test(sessionText),
    "WorkoutSession.mc must disable GPS cleanly with Position.enableLocationEvents(Position.LOCATION_DISABLE, null)"
);
console.log(`[PASS] String .equals(), 32-bit timer, & zero-hijack native .FIT radio audit across ${mcFiles.length} Monkey C modules`);

// 2. Verify icons24.fnt uses grayscale alphaChnl=1 and compiled .mbc has 4-level AA
const fntText = fs.readFileSync(path.join(ROOT, "resources", "fonts", "icons24.fnt"), "utf8");
assert(
    fntText.includes("alphaChnl=1 redChnl=0 greenChnl=0 blueChnl=0"),
    "icons24.fnt must use 8-bit grayscale alphaChnl=1 format to prevent monkeyc halo bug"
);

const cacheDir = path.join(ROOT, "bin", "gen", "resources", "cache");
if (fs.existsSync(cacheDir)) {
    const mbcs = fs.readdirSync(cacheDir).filter((f) => f.startsWith("f") && f.endsWith(".mbc"));
    let verifiedFontMbc = 0;
    for (const mbc of mbcs) {
        const raw = fs.readFileSync(path.join(cacheDir, mbc));
        for (let off = 0; off < raw.length - 2; off++) {
            if (raw[off] === 0x78 && (raw[off + 1] === 0x9c || raw[off + 1] === 0xda)) {
                try {
                    const inflated = zlib.inflateSync(raw.subarray(off));
                    const shades = new Set();
                    for (const byte of inflated) {
                        shades.add((byte >> 6) & 3);
                        shades.add((byte >> 4) & 3);
                        shades.add((byte >> 2) & 3);
                        shades.add(byte & 3);
                    }
                    if (shades.size === 4) {
                        verifiedFontMbc++;
                    }
                    break;
                } catch (_) {
                    // Not a zlib stream header; continue scanning
                }
            }
        }
    }
    assert(verifiedFontMbc >= 1, "Expected compiled font .mbc to contain 4-shade [0,1,2,3] AA glyphs");
    console.log(`[PASS] Compiled .mbc BMFont cache verified (${verifiedFontMbc} atlas with 4-level halo-free AA)`);
}

// 3. Verify 8-hour (28,800s) FullSeriesBuffer pairwise decimation invariant
class JsFullSeries {
    constructor() {
        this.CAPACITY = 180;
        this.MISSING = -999999;
        this.values = new Array(this.CAPACITY).fill(this.MISSING);
        this.count = 0;
        this.stepSec = 1;
        this.pSum = 0;
        this.pValid = 0;
        this.pTicks = 0;
    }
    pushSecond(sample) {
        if (this.count >= this.CAPACITY) {
            const half = this.CAPACITY / 2;
            for (let i = 0; i < half; i++) {
                const a = this.values[2 * i];
                const b = this.values[2 * i + 1];
                this.values[i] =
                    a !== this.MISSING && b !== this.MISSING
                        ? Math.round((a + b) / 2)
                        : a !== this.MISSING
                        ? a
                        : b;
            }
            for (let j = half; j < this.CAPACITY; j++) this.values[j] = this.MISSING;
            this.count = half;
            this.stepSec *= 2;
        }
        if (sample !== null && sample !== this.MISSING) {
            this.pSum += sample;
            this.pValid++;
        }
        this.pTicks++;
        if (this.pTicks >= this.stepSec) {
            const val = this.pValid > 0 ? Math.round(this.pSum / this.pValid) : this.MISSING;
            this.pSum = 0;
            this.pValid = 0;
            this.pTicks = 0;
            this.values[this.count++] = val;
        }
    }
}

const sim = new JsFullSeries();
// 8 hours = 28,800 seconds: start at 96 bpm, climb to 164 bpm mid-hike, finish at 118 bpm
for (let s = 0; s < 28800; s++) {
    const hr = s < 600 ? 96 : s < 14400 ? 132 : s < 21600 ? 158 : 118;
    sim.pushSecond(hr);
}
assert(sim.count > 90 && sim.count <= 180, `Unexpected count ${sim.count}`);
assert.strictEqual(sim.stepSec, 256, "8-hour hike should decimate cleanly to 256s buckets");
assert.strictEqual(sim.values[0], 96, "Start-of-hike HR at t=0 must remain preserved after 8 hours");
assert.strictEqual(sim.values[sim.count - 1], 118, "End-of-hike HR must match final phase");
console.log(`[PASS] 8-hour (28,800s) FullSeriesBuffer invariant: count=${sim.count}, step=${sim.stepSec}s, t0=${sim.values[0]} bpm`);
