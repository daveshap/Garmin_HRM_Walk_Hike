import Toybox.Lang;
import Toybox.Math;

// Lightweight USNO solar elevation & sunrise/sunset countdown helper for Page 3
// (Trail & Sky). Preserves SkyRing's double-precision day count, validDeg coordinate
// guard, and rounded >=1m horizon countdown fix without carrying lunar ephemeris tables.
module SolarHelper {
    const RAD = 0.017453292519943295d;

    function validDeg(lat, lon) as Boolean {
        if (!(lat instanceof Float || lat instanceof Double || lat instanceof Number)) {
            return false;
        }
        if (!(lon instanceof Float || lon instanceof Double || lon instanceof Number)) {
            return false;
        }
        var la = lat.toFloat();
        var lo = lon.toFloat();
        if (la != la || lo != lo) { return false; }
        if (la.abs() < 0.001f && lo.abs() < 0.001f) { return false; }
        if (la > 89.5f || la < -89.5f || lo > 180.0f || lo < -180.0f) { return false; }
        return true;
    }

    function w360(x as Numeric) as Double {
        var v = x.toDouble();
        var n = (v / 360.0d).toLong();
        var r = v - n * 360.0d;
        if (r < 0.0d) { r += 360.0d; }
        return r;
    }

    function w180(x as Numeric) as Double {
        var r = w360(x);
        return (r > 180.0d) ? (r - 360.0d) : r;
    }

    function sind(x as Numeric) as Double {
        return Math.sin(x.toDouble() * RAD).toDouble();
    }

    function cosd(x as Numeric) as Double {
        return Math.cos(x.toDouble() * RAD).toDouble();
    }

    function asind(x as Numeric) as Double {
        var v = x.toDouble();
        if (v > 1.0d) { v = 1.0d; }
        if (v < -1.0d) { v = -1.0d; }
        return (Math.asin(v) / RAD).toDouble();
    }

    function atan2d(y as Numeric, x as Numeric) as Double {
        return (Math.atan2(y.toDouble(), x.toDouble()) / RAD).toDouble();
    }

    function hourAngle(h0 as Numeric, lat as Numeric, dec as Numeric) as Double {
        var c = (sind(h0) - sind(lat) * sind(dec)) / (cosd(lat) * cosd(dec));
        if (c <= -1.0d) { return 180.0d; }
        if (c >= 1.0d) { return 0.0d; }
        return (Math.acos(c) / RAD).toDouble();
    }

    function compute(unix as Number, lat as Float, lon as Float, tzSec as Number) as Dictionary {
        var d = unix.toDouble() / 86400.0d - 10957.5d;
        var g = w360(357.529d + 0.98560028d * d);
        var q = w360(280.459d + 0.98564736d * d);
        var sunLon = w360(q + 1.915d * sind(g) + 0.020d * sind(2.0d * g));
        var eps = 23.439d - 0.00000036d * d;
        var sunRa = w360(atan2d(cosd(eps) * sind(sunLon), cosd(sunLon)));
        var sunDec = asind(sind(eps) * sind(sunLon));
        var eqtMin = w180(q - sunRa) * 4.0d;

        var utcH = (unix % 86400).toDouble() / 3600.0d;
        var trueH = w360((utcH + lon / 15.0d + eqtMin / 60.0d) * 15.0d) / 15.0d;
        var sunH = (trueH - 12.0d) * 15.0d;
        var sunAlt = asind(sind(lat) * sind(sunDec) + cosd(lat) * cosd(sunDec) * cosd(sunH));

        var hRise = hourAngle(-0.833d, lat, sunDec);
        var noonLocalMin = (12.0d - lon / 15.0d - eqtMin / 60.0d) * 60.0d + tzSec.toDouble() / 60.0d;
        var riseSpanMin = hRise * 4.0d;
        var riseMin = -1;
        var setMin = -1;
        if (hRise > 0.0d && hRise < 180.0d) {
            var rm = Fmt.round(noonLocalMin - riseSpanMin);
            var sm = Fmt.round(noonLocalMin + riseSpanMin);
            riseMin = ((rm % 1440) + 1440) % 1440;
            setMin = ((sm % 1440) + 1440) % 1440;
        }

        var up = (sunH > -hRise) && (sunH < hRise);
        var toNext;
        if (up) {
            toNext = hRise - sunH;
        } else if (sunH >= hRise) {
            toNext = 360.0d - sunH - hRise;
        } else {
            toNext = -hRise - sunH;
        }
        var nextMin = (toNext * 4.0d + 0.5d).toNumber();
        if (nextMin < 1 && toNext > 0.0d) {
            nextMin = 1;
        }

        return {
            :alt => Fmt.round(sunAlt),
            :riseMin => riseMin,
            :setMin => setMin,
            :sunUp => up,
            :nextMin => nextMin
        };
    }
}
