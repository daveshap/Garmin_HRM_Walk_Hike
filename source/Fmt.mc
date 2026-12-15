import Toybox.Lang;
import Toybox.Math;

// High-contrast pure-black AMOLED palette calibrated for Forerunner 965 (454x454).
// Small labels stay bright warm off-white; never dark grey on black.
module Pal {
    const BG = 0x000000;
    const CARD_BG = 0x10141B;
    const CARD_BORDER = 0x2A3240;

    const INK = 0xF1EBDF;
    const DIM = 0xE2DDD4;
    const SUBTLE = 0xABA59C;
    const TRACK = 0x262932;

    // External HRM connection state accents
    const HRM_OK = 0x19F08C;       // Packet-verified external strap active
    const HRM_OK_BG = 0x08291A;
    const HRM_SEARCH = 0xFFB830;   // Initial search or active 15s reconnect sweep
    const HRM_SEARCH_BG = 0x2B1E06;
    const HRM_DROP = 0xFF384C;     // Disconnected / dropped alert banner
    const HRM_DROP_BG = 0x330A10;

    // Domain accents
    const CORAL = 0xFF7B6B;
    const MINT = 0x5FD6A4;
    const SKY = 0x7CB6FF;
    const GOLD = 0xFFC46B;
    const SUN = 0xFFF000;
    const SET_ICON = 0x7CB6FF;
    const RISE_ICON = 0xFF995C;
    const LAVENDER = 0xC9B8FF;

    // Personal 5-Zone HR palette (high outdoor contrast on AMOLED black)
    const Z0 = 0x8A94A6;   // Below Zone 1
    const Z1 = 0xA6B4CC;   // Zone 1: Warm Up (bright cool silver-blue)
    const Z2 = 0x2D96FF;   // Zone 2: Easy / Endurance (vivid blue)
    const Z3 = 0x19E68C;   // Zone 3: Aerobic (vivid emerald)
    const Z4 = 0xFF9422;   // Zone 4: Threshold (vivid orange)
    const Z5 = 0xFF384C;   // Zone 5: Maximum (vivid crimson)

    function zoneColor(zone as Number) as Number {
        if (zone <= 0) { return Z0; }
        if (zone == 1) { return Z1; }
        if (zone == 2) { return Z2; }
        if (zone == 3) { return Z3; }
        if (zone == 4) { return Z4; }
        return Z5;
    }

    function lerp(c1 as Number, c2 as Number, f as Float) as Number {
        var r1 = (c1 >> 16) & 0xFF;
        var g1 = (c1 >> 8) & 0xFF;
        var b1 = c1 & 0xFF;
        var r = (r1 + (((c2 >> 16) & 0xFF) - r1) * f + 0.5f).toNumber();
        var g = (g1 + (((c2 >> 8) & 0xFF) - g1) * f + 0.5f).toNumber();
        var b = (b1 + ((c2 & 0xFF) - b1) * f + 0.5f).toNumber();
        return (r << 16) | (g << 8) | b;
    }
}

module Fmt {
    const COMPASS_16 = [
        "N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE",
        "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"
    ];
    const DOW_3 = ["SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"];
    const MON_3 = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"];

    function round(x as Numeric) as Number {
        var f = x.toFloat();
        return (f < 0.0f) ? (f - 0.5f).toNumber() : (f + 0.5f).toNumber();
    }

    // True 32-bit signed wraparound-safe elapsed milliseconds between two System.getTimer() ticks.
    // CRITICAL GARMIN HARDWARE FACT: `System.getTimer()` returns a signed 32-bit `Number` that
    // wraps into NEGATIVE values (-2147483648..-1) after 24.85 days of watch uptime!
    // Never treat negative `startMs` values as "unset" — always use `null` (`Number?`) for unset.
    function elapsedMs(nowMs as Number, startMs as Number?) as Number {
        if (startMs == null) {
            return -1;
        }
        var diff32 = (nowMs.toLong() - (startMs as Number).toLong()) & 0xFFFFFFFFL;
        if (diff32 >= 0x80000000L) {
            // `nowMs` is slightly behind `startMs`; clamp conservatively to 0.
            return 0;
        }
        return diff32.toNumber();
    }

    // Backwards-compatible non-null 2-arg alias (wraparound-safe for both positive & negative uptimes).
    function monotonicDeltaMs(nowMs as Number, prevMs as Number) as Number {
        return elapsedMs(nowMs, prevMs);
    }

    // Wraparound-safe 1-Hz visual pulse toggle from `System.getTimer()`.
    function pulseSecondOn(nowMs as Number) as Boolean {
        return (((nowMs.toLong() & 0xFFFFFFFFL) / 1000L) % 2L) == 0L;
    }

    // 12450 -> "12,450"
    function thousands(n as Number) as String {
        var neg = n < 0;
        var chars = (neg ? -n : n).format("%d").toCharArray();
        var len = chars.size();
        var out = "";
        for (var i = 0; i < len; i++) {
            if (i > 0 && (len - i) % 3 == 0) {
                out += ",";
            }
            out += chars[i];
        }
        return neg ? "-" + out : out;
    }

    // Elapsed timer in ms -> "42:18" (< 1h) or "1:14:09" (>= 1h).
    function timerHMS(ms as Number?) as String {
        if (ms == null || ms < 0) {
            return "0:00";
        }
        var totalSec = (ms / 1000).toNumber();
        var h = (totalSec / 3600).toNumber();
        var m = ((totalSec % 3600) / 60).toNumber();
        var s = totalSec % 60;
        if (h > 0) {
            return h.format("%d") + ":" + m.format("%02d") + ":" + s.format("%02d");
        }
        return m.format("%d") + ":" + s.format("%02d");
    }

    // Speed in m/s -> "15:24" per mi or km. Suppresses noisy near-zero speeds (< 0.22 m/s).
    function pace(speedMps as Float?, isMetric as Boolean) as String {
        if (speedMps == null || speedMps < 0.22f) {
            return "--:--";
        }
        var unitMeters = isMetric ? 1000.0f : 1609.344f;
        var secPerUnit = round(unitMeters / speedMps);
        if (secPerUnit <= 0 || secPerUnit >= 5999) {
            return "--:--";
        }
        var m = (secPerUnit / 60).toNumber();
        var s = secPerUnit % 60;
        return m.format("%d") + ":" + s.format("%02d");
    }

    // Distance in meters -> "3.42" (< 100) or "102.4" (>= 100).
    function distance(meters as Float?, isMetric as Boolean) as String {
        if (meters == null || meters < 0.0f) {
            return "0.00";
        }
        var units = meters / (isMetric ? 1000.0f : 1609.344f);
        if (units >= 100.0f) {
            return units.format("%.1f");
        }
        return units.format("%.2f");
    }

    // Compact zone distance -> "1.42mi" or "2.28km"
    function distanceCompact(meters as Float, isMetric as Boolean) as String {
        var u = (meters < 0.0f) ? 0.0f : (meters / (isMetric ? 1000.0f : 1609.344f));
        var suffix = isMetric ? "km" : "mi";
        if (u >= 10.0f) {
            return u.format("%.1f") + suffix;
        }
        return u.format("%.2f") + suffix;
    }

    // Compact cumulative zone time -> "0:00", "0:45", "18:20", "1h04m"
    function zoneTimeCompact(sec as Number) as String {
        if (sec <= 0) {
            return "0:00";
        }
        if (sec >= 3600) {
            var h = (sec / 3600).toNumber();
            var m = ((sec % 3600) / 60).toNumber();
            return h.format("%d") + "h" + m.format("%02d") + "m";
        }
        var mm = (sec / 60).toNumber();
        var ss = sec % 60;
        return mm.format("%d") + ":" + ss.format("%02d");
    }

    // Elevation in meters -> formatted whole feet or meters ("1,842" or "--").
    function elevation(meters as Float?, isMetricElev as Boolean) as String {
        if (meters == null) {
            return "--";
        }
        var val = isMetricElev ? round(meters) : round(meters * 3.28084f);
        return thousands(val);
    }

    // Total ascent/descent in meters -> whole feet or meters ("940" or "--").
    function ascentValue(meters as Number?, isMetricElev as Boolean) as String {
        if (meters == null || meters < 0) {
            return "--";
        }
        var val = isMetricElev ? meters : round(meters.toFloat() * 3.28084f);
        return thousands(val);
    }

    // Heading in radians -> integer degrees 0..359 (or null if unavailable)
    function headingDeg(rad as Float?) as Number? {
        if (rad == null) {
            return null;
        }
        var deg = (rad * 57.2957795f);
        while (deg < 0.0f) { deg += 360.0f; }
        while (deg >= 360.0f) { deg -= 360.0f; }
        return round(deg) % 360;
    }

    // Integer degrees 0..359 -> 16-point cardinal ("N", "NW", "SSE", or "--")
    function headingCardinal(deg as Number?) as String {
        if (deg == null) {
            return "--";
        }
        var norm = ((deg % 360) + 360) % 360;
        var idx = ((norm + 11.25f) / 22.5f).toNumber() % 16;
        return COMPASS_16[idx];
    }

    // Heading in radians -> "NW 318°"
    function headingStr(rad as Float?) as String {
        var whole = headingDeg(rad);
        if (whole == null) {
            return "--";
        }
        return headingCardinal(whole) + " " + whole.format("%d") + "°";
    }

    // Minutes since midnight -> "3:42" or "15:42" (main hero digits without AM/PM suffix)
    function clockMain(mins as Number, is24 as Boolean) as String {
        var m = ((mins % 1440) + 1440) % 1440;
        var h = (m / 60).toNumber();
        var mm = m % 60;
        if (is24) {
            return h.format("%02d") + ":" + mm.format("%02d");
        }
        var h12 = h % 12;
        if (h12 == 0) { h12 = 12; }
        return h12.format("%d") + ":" + mm.format("%02d");
    }

    // Minutes since midnight -> "AM" / "PM" (or "" in 24-hour mode)
    function clockAmPm(mins as Number, is24 as Boolean) as String {
        if (is24) {
            return "";
        }
        var m = ((mins % 1440) + 1440) % 1440;
        var h = (m / 60).toNumber();
        return (h >= 12) ? "PM" : "AM";
    }

    // Gregorian numeric fields (dow 1=SUN..7=SAT, month 1..12, day 1..31) -> "TUE · DEC 15"
    function shortDateUpper(dow as Number, month as Number, day as Number) as String {
        var dIdx = (dow >= 1 && dow <= 7) ? (dow - 1) : 0;
        var mIdx = (month >= 1 && month <= 12) ? (month - 1) : 0;
        return DOW_3[dIdx] + " · " + MON_3[mIdx] + " " + day.format("%d");
    }

    // Minutes since midnight -> "3:42 PM" or "15:42"
    function clock(mins as Number, is24 as Boolean) as String {
        var m = ((mins % 1440) + 1440) % 1440;
        var h = (m / 60).toNumber();
        var mm = m % 60;
        if (is24) {
            return h.format("%02d") + ":" + mm.format("%02d");
        }
        var ampm = (h >= 12) ? "PM" : "AM";
        var h12 = h % 12;
        if (h12 == 0) { h12 = 12; }
        return h12.format("%d") + ":" + mm.format("%02d") + " " + ampm;
    }

    // Countdown minutes -> "48m" or "1h 48m"
    function durationMins(mins as Number) as String {
        if (mins < 60) {
            return mins.format("%d") + "m";
        }
        var h = (mins / 60).toNumber();
        var m = mins % 60;
        return h.format("%d") + "h " + m.format("%02d") + "m";
    }
}
