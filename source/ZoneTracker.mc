import Toybox.Lang;
import Toybox.UserProfile;

// Personal 5-Zone HR calculator and cumulative time + distance accumulator.
// Reads the wearer's configured FR965 HR zone thresholds via UserProfile;
// validates monotonicity before accepting so corrupt/empty simulator profiles
// fall back cleanly to standard thresholds.
class ZoneTracker {
    // [minZ1, maxZ1, maxZ2, maxZ3, maxZ4, maxZ5]
    private var mThresholds as Array<Number>;
    private var mZoneSec as Array<Number>;
    private var mZoneDistM as Array<Float>;
    private var mBelowSec as Number = 0;
    private var mBelowDistM as Float = 0.0f;
    private var mTrackedSec as Number = 0;

    public function initialize(customThresholds as Array<Number>?) {
        mThresholds = [95, 114, 133, 152, 171, 190];
        mZoneSec = [0, 0, 0, 0, 0, 0];
        mZoneDistM = [0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f];

        if (customThresholds != null && isValidThresholds(customThresholds)) {
            copyThresholds(customThresholds);
        } else {
            loadFromProfile();
        }
        reset();
    }

    public static function isValidThresholds(arr as Array<Number>?) as Boolean {
        if (arr == null || arr.size() < 6) {
            return false;
        }
        if (arr[0] < 30 || arr[5] > 240) {
            return false;
        }
        for (var i = 1; i < 6; i++) {
            if (arr[i] <= arr[i - 1]) {
                return false;
            }
        }
        return true;
    }

    private function copyThresholds(src as Array<Number>) as Void {
        for (var i = 0; i < 6; i++) {
            mThresholds[i] = src[i];
        }
    }

    public function loadFromProfile() as Void {
        try {
            if (Toybox has :UserProfile) {
                var z = UserProfile.getHeartRateZones(UserProfile.HR_ZONE_SPORT_GENERIC);
                if (isValidThresholds(z)) {
                    copyThresholds(z);
                }
            }
        } catch (e) {
            // Retain validated fallback thresholds.
        }
    }

    public function reset() as Void {
        for (var i = 0; i < 6; i++) {
            mZoneSec[i] = 0;
            mZoneDistM[i] = 0.0f;
        }
        mBelowSec = 0;
        mBelowDistM = 0.0f;
        mTrackedSec = 0;
    }

    public function thresholds() as Array<Number> {
        return mThresholds;
    }

    // Returns -1 when HR is missing/invalid, 0 when below Z1, or 1..5 for Zones 1..5.
    public function zoneForBpm(bpm as Number?) as Number {
        if (bpm == null || bpm <= 0) {
            return -1;
        }
        if (bpm < mThresholds[0]) { return 0; }
        if (bpm <= mThresholds[1]) { return 1; }
        if (bpm <= mThresholds[2]) { return 2; }
        if (bpm <= mThresholds[3]) { return 3; }
        if (bpm <= mThresholds[4]) { return 4; }
        return 5;
    }

    // Fractional position across the 5-zone gauge [0.0 .. 5.0] for pointer rendering.
    public function gaugeFraction(bpm as Number?) as Float {
        if (bpm == null || bpm <= 0) {
            return -1.0f;
        }
        if (bpm <= mThresholds[0]) {
            return 0.0f;
        }
        for (var z = 1; z <= 5; z++) {
            var lo = mThresholds[z - 1];
            var hi = mThresholds[z];
            if (bpm <= hi) {
                var span = (hi - lo).toFloat();
                var frac = (span > 0.0f) ? ((bpm - lo).toFloat() / span) : 0.0f;
                return (z - 1).toFloat() + frac;
            }
        }
        return 5.0f;
    }

    // Accumulate active workout seconds and distance delta into the active HR zone.
    public function recordTick(bpm as Number?, dtSec as Number, deltaDistM as Float) as Void {
        if (dtSec <= 0) {
            return;
        }
        var dM = (deltaDistM > 0.0f) ? deltaDistM : 0.0f;
        var z = zoneForBpm(bpm);
        if (z < 0) {
            // Missing HR sample: do not fabricate zone time or distance.
            return;
        }
        mTrackedSec += dtSec;
        if (z == 0) {
            mBelowSec += dtSec;
            mBelowDistM += dM;
        } else {
            mZoneSec[z] += dtSec;
            mZoneDistM[z] += dM;
        }
    }

    public function zoneSeconds(zone as Number) as Number {
        if (zone == 0) { return mBelowSec; }
        if (zone < 1 || zone > 5) { return 0; }
        return mZoneSec[zone];
    }

    public function zoneDistanceMeters(zone as Number) as Float {
        if (zone == 0) { return mBelowDistM; }
        if (zone < 1 || zone > 5) { return 0.0f; }
        return mZoneDistM[zone];
    }

    public function totalInZonesSeconds() as Number {
        var sum = 0;
        for (var z = 1; z <= 5; z++) {
            sum += mZoneSec[z];
        }
        return sum;
    }

    public function maxZoneSeconds() as Number {
        var mx = 0;
        for (var z = 1; z <= 5; z++) {
            if (mZoneSec[z] > mx) {
                mx = mZoneSec[z];
            }
        }
        return mx;
    }
}
