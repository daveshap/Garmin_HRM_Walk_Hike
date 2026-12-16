import Toybox.Activity;
import Toybox.ActivityMonitor;
import Toybox.Application;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Time;
import Toybox.UserProfile;

// Real-time Firstbeat/Banister EPOC-calibrated Exercise Load integrator + 28-day rolling
// Acute Load (7d EWMA), Chronic Load (28d EWMA), and Acute:Chronic Workload Ratio (ACWR).
//
// Automatically backfills unrecorded past days (up to 28 days) from the watch's native
// `UserProfile.getUserActivityHistory()` and `ActivityMonitor.getHistory()` on first run,
// and persists exact HR-integrated daily loads in `Application.Storage` ("loadHistV1").
class LoadHistoryEngine {
    private static const STORAGE_KEY = "loadHistV1";
    private static const MAX_STORED_DAYS = 35;

    public static const STATUS_LOW = 0;
    public static const STATUS_OPTIMAL = 1;
    public static const STATUS_HIGH = 2;
    public static const STATUS_OVERREACH = 3;

    private var mRestHr as Float = 58.0f;
    private var mMaxHr as Float = 185.0f;
    private var mIsFemale as Boolean = false;

    private var mAccumLoad as Float = 0.0f;
    private var mActiveTicks as Number = 0;
    private var mStrapTicks as Number = 0;

    // Alternating [dayKey0, load0, dayKey1, load1, ...] persisted in Application.Storage
    private var mStoredPairs as Array<Number>;

    public function initialize() {
        mStoredPairs = [] as Array<Number>;
        loadFromStorage();
    }

    private function loadFromStorage() as Void {
        try {
            var raw = Application.Storage.getValue(STORAGE_KEY);
            if (raw instanceof Array) {
                var arr = raw as Array;
                var clean = [] as Array<Number>;
                var n = arr.size();
                var pairEnd = n - (n % 2);
                for (var i = 0; i < pairEnd; i += 2) {
                    if ((arr[i] instanceof Number) && (arr[i + 1] instanceof Number)) {
                        var dk = arr[i] as Number;
                        var ld = arr[i + 1] as Number;
                        if (dk > 15000 && ld >= 0 && ld <= 5000) {
                            clean.add(dk);
                            clean.add(ld);
                        }
                    }
                }
                mStoredPairs = clean;
            }
        } catch (e) {
        }
    }

    private function saveToStorage() as Void {
        try {
            Application.Storage.setValue(STORAGE_KEY, mStoredPairs);
        } catch (e) {
        }
    }

    // Allows unit tests to inject deterministic multi-week load history without touching device storage.
    public function setStoredHistoryForTest(pairs as Array<Number>) as Void {
        mStoredPairs = pairs;
    }

    public static function localDayKey(epochSec as Number, tzOffsetSec as Number) as Number {
        return ((epochSec + tzOffsetSec) / 86400).toNumber();
    }

    public function resetForNewWorkout(z1FloorBpm as Number, maxHrBpm as Number) as Void {
        mAccumLoad = 0.0f;
        mActiveTicks = 0;
        mStrapTicks = 0;

        var fallbackRest = (z1FloorBpm >= 80 && z1FloorBpm <= 145) ? (z1FloorBpm - 36) : 58;
        if (fallbackRest < 46) { fallbackRest = 46; }
        if (fallbackRest > 76) { fallbackRest = 76; }
        mRestHr = fallbackRest.toFloat();
        mMaxHr = (maxHrBpm >= 135 && maxHrBpm <= 225) ? maxHrBpm.toFloat() : 185.0f;
        mIsFemale = false;

        try {
            if (Toybox has :UserProfile) {
                var prof = UserProfile.getProfile();
                if (prof != null) {
                    if (prof.restingHeartRate != null && (prof.restingHeartRate as Number) >= 35 && (prof.restingHeartRate as Number) <= 95) {
                        mRestHr = (prof.restingHeartRate as Number).toFloat();
                    } else if ((prof has :averageRestingHeartRate) && prof.averageRestingHeartRate != null
                        && (prof.averageRestingHeartRate as Number) >= 35 && (prof.averageRestingHeartRate as Number) <= 95) {
                        mRestHr = (prof.averageRestingHeartRate as Number).toFloat();
                    }
                    if (prof.gender != null && prof.gender == UserProfile.GENDER_FEMALE) {
                        mIsFemale = true;
                    }
                }
            }
        } catch (e) {
        }

        if (mMaxHr - mRestHr < 45.0f) {
            mMaxHr = mRestHr + 85.0f;
        }
    }

    // Integrates 1 second of Firstbeat-EPOC-calibrated Banister exponential HR Reserve load.
    public function recordActiveSecond(hrBpm as Number?, strapConnected as Boolean, slopeCostMult as Float) as Void {
        mActiveTicks += 1;
        if (strapConnected) {
            mStrapTicks += 1;
        }
        if (hrBpm == null || (hrBpm as Number) <= 0) {
            return;
        }

        var span = mMaxHr - mRestHr;
        if (span < 40.0f) { span = 40.0f; }
        var hrr = ((hrBpm as Number).toFloat() - mRestHr) / span;
        if (hrr < 0.05f) { hrr = 0.05f; }
        if (hrr > 1.05f) { hrr = 1.05f; }

        var coeffA = mIsFemale ? 0.86f : 0.64f;
        var coeffB = mIsFemale ? 1.67f : 1.92f;
        var trimpPerMin = coeffA * hrr * Math.pow(2.7182818f, coeffB * hrr).toFloat();

        // Subtle muscular load credit on steep uphill climbs (>1.5x Minetti cost) before HR lag catches up
        var terrainBoost = 1.0f;
        if (slopeCostMult > 1.5f) {
            terrainBoost = 1.0f + ((slopeCostMult - 1.5f) * 0.06f);
            if (terrainBoost > 1.15f) { terrainBoost = 1.15f; }
        }

        // 1.45x scales Banister TRIMP directly onto Garmin Firstbeat's Exercise Load scale
        // (e.g., 45m Z2 walk ~ 36 load; 60m Z3 hike ~ 128 load; 2h mountain climb ~ 290 load)
        mAccumLoad += (trimpPerMin * 1.45f * terrainBoost) / 60.0f;
    }

    public function strapLockPercent() as Number {
        if (mActiveTicks <= 0) {
            return 100;
        }
        var pct = Fmt.round((mStrapTicks.toFloat() / mActiveTicks.toFloat()) * 100.0f);
        if (pct < 0) { pct = 0; }
        if (pct > 100) { pct = 100; }
        return pct;
    }

    public function liveExerciseLoad(nativeTe as Float?) as Number {
        return computeBlendedWorkoutLoad(mAccumLoad, nativeTe, mActiveTicks);
    }

    public static function computeBlendedWorkoutLoad(rawTrimpScaled as Float, nativeTe as Float?, activeSec as Number) as Number {
        var base = rawTrimpScaled;
        if (base < 1.0f && activeSec >= 30) {
            base = (activeSec.toFloat() / 60.0f) * 0.65f;
        }
        if (nativeTe != null && (nativeTe as Float) >= 1.0f) {
            var te = nativeTe as Float;
            if (te > 5.0f) { te = 5.0f; }
            var teAnchor = 10.0f * Math.pow(te, 2.25f).toFloat();
            if (base > 1.0f) {
                base = base * 0.75f + teAnchor * 0.25f;
            } else {
                base = teAnchor;
            }
        }
        var rounded = Fmt.round(base);
        if (activeSec >= 30 && rounded < 1) {
            rounded = 1;
        }
        if (rounded < 0) { rounded = 0; }
        return rounded;
    }

    // Finalizes today's workout load, merges native device history for any unrecorded prior days,
    // persists the updated 35-day rolling table, and returns a complete load report dictionary:
    //   :workoutLoad (Number), :acuteLoad (Number), :chronicLoad (Number),
    //   :acwr (Float), :status (Number), :strapPct (Number)
    public function finalizeAndRecordWorkout(
        nowEpochSec as Number,
        tzOffsetSec as Number,
        nativeTe as Float?,
        activeDurationSec as Number,
         persistToStorage as Boolean
    ) as Dictionary {
        var workoutLoad = computeBlendedWorkoutLoad(mAccumLoad, nativeTe, activeDurationSec);
        var todayKey = localDayKey(nowEpochSec, tzOffsetSec);

        // Build 28-day window: index 0 = todayKey - 27 ... index 27 = todayKey
        var daily = new Array<Number>[28];
        var hasStored = new Array<Boolean>[28];
        for (var i = 0; i < 28; i++) {
            daily[i] = 0;
            hasStored[i] = false;
        }

        // 1. Populate from our persisted HR-integrated storage table
        var nPairs = mStoredPairs.size();
        for (var p = 0; p + 1 < nPairs; p += 2) {
            var dk = mStoredPairs[p];
            var ld = mStoredPairs[p + 1];
            var idx = 27 - (todayKey - dk);
            if (idx >= 0 && idx < 28) {
                daily[idx] += ld;
                hasStored[idx] = true;
            }
        }

        // 2. Backfill unrecorded historical days from watch OS history (UserProfile + ActivityMonitor)
        if (persistToStorage) {
            backfillDeviceHistory(todayKey, tzOffsetSec, nowEpochSec - activeDurationSec - 120, daily, hasStored);
        }

        // 3. Add this just-completed workout to today (index 27) and persist
        daily[27] += workoutLoad;
        addLoadToStoredDay(todayKey, workoutLoad);
        pruneOldStoredDays(todayKey - MAX_STORED_DAYS);
        if (persistToStorage) {
            saveToStorage();
        }

        return computeAcwrReport(workoutLoad, daily, strapLockPercent());
    }

    private function backfillDeviceHistory(
        todayKey as Number,
        tzOffsetSec as Number,
        workoutStartCutoffSec as Number,
        daily as Array<Number>,
        hasStored as Array<Boolean>
    ) as Void {
        // 2a. Past 28 days of recorded Garmin activities (Runs, Walks, Hikes, Rides, etc.)
        var osActDaily = new Array<Number>[28];
        for (var z = 0; z < 28; z++) { osActDaily[z] = 0; }

        try {
            if ((Toybox has :UserProfile) && (UserProfile has :getUserActivityHistory)) {
                var iter = UserProfile.getUserActivityHistory();
                if (iter != null) {
                    var safety = 0;
                    var act = iter.next();
                    while (act != null && safety < 120) {
                        safety += 1;
                        if (act.startTime != null && act.duration != null) {
                            var stSec = (act.startTime as Time.Moment).value();
                            var durSec = (act.duration as Time.Duration).value();
                            if (durSec > 60) {
                                var dk = localDayKey(stSec, tzOffsetSec);
                                var idx = 27 - (todayKey - dk);
                                // Only backfill prior days, OR activities earlier today before this session started
                                if (idx >= 0 && idx < 27 && !hasStored[idx]) {
                                    osActDaily[idx] += estimateHistoryActivityLoad(act.type, durSec, act.distance);
                                } else if (idx == 27 && !hasStored[27] && (stSec + durSec) < workoutStartCutoffSec) {
                                    osActDaily[27] += estimateHistoryActivityLoad(act.type, durSec, act.distance);
                                }
                            }
                        }
                        act = iter.next();
                    }
                }
            }
        } catch (e) {
        }

        // 2b. Past 7 days of Garmin Firstbeat Intensity Minutes from ActivityMonitor.getHistory()
        try {
            if ((Toybox has :ActivityMonitor) && (ActivityMonitor has :getHistory)) {
                var hist = ActivityMonitor.getHistory();
                if (hist != null) {
                    for (var h = 0; h < hist.size(); h++) {
                        var item = hist[h];
                        if (item != null && item.startOfDay != null && item.activeMinutes != null) {
                            var dkH = localDayKey((item.startOfDay as Time.Moment).value() + 43200, tzOffsetSec);
                            var idxH = 27 - (todayKey - dkH);
                            if (idxH >= 0 && idxH < 27 && !hasStored[idxH]) {
                                var am = item.activeMinutes as ActivityMonitor.ActiveMinutes;
                                var modMin = (am.moderate != null) ? (am.moderate as Number) : 0;
                                var vigMin = (am.vigorous != null) ? (am.vigorous as Number) : 0;
                                var amLoad = Fmt.round(modMin.toFloat() * 0.75f + vigMin.toFloat() * 1.85f);
                                if (amLoad > osActDaily[idxH]) {
                                    osActDaily[idxH] = amLoad;
                                }
                            }
                        }
                    }
                }
            }
        } catch (e) {
        }

        for (var d = 0; d < 28; d++) {
            if (!hasStored[d] && osActDaily[d] > 0) {
                daily[d] += osActDaily[d];
            }
        }
    }

    public static function estimateHistoryActivityLoad(sport as Activity.Sport?, durSec as Number, distMeters as Number?) as Number {
        var mins = durSec.toFloat() / 60.0f;
        var spd = (distMeters != null && durSec > 0) ? ((distMeters as Number).toFloat() / durSec.toFloat()) : 0.0f;
        var ratePerMin = 1.45f; // Default moderate aerobic workout

        if (sport != null) {
            if (sport == Activity.SPORT_RUNNING) {
                ratePerMin = (spd > 0.5f) ? (2.35f * (spd / 2.75f)) : 2.35f;
                if (ratePerMin < 1.70f) { ratePerMin = 1.70f; }
                if (ratePerMin > 3.60f) { ratePerMin = 3.60f; }
            } else if (sport == Activity.SPORT_HIKING) {
                ratePerMin = 1.65f;
            } else if (sport == Activity.SPORT_WALKING) {
                ratePerMin = (spd > 0.4f) ? (0.85f * (spd / 1.35f)) : 0.85f;
                if (ratePerMin < 0.55f) { ratePerMin = 0.55f; }
                if (ratePerMin > 1.55f) { ratePerMin = 1.55f; }
            } else if (sport == Activity.SPORT_CYCLING) {
                ratePerMin = 1.80f;
            }
        }
        var est = Fmt.round(mins * ratePerMin);
        return (est < 1) ? 1 : est;
    }

    public static function computeAcwrReport(workoutLoad as Number, daily28 as Array<Number>, strapPct as Number) as Dictionary {
        var firstActiveIdx = 27;
        var activeDays = 0;
        var sum28 = 0.0f;
        for (var i = 0; i < 28; i++) {
            var v = daily28[i];
            sum28 += v.toFloat();
            if (v > 0) {
                activeDays += 1;
                if (i < firstActiveIdx) {
                    firstActiveIdx = i;
                }
            }
        }

        var spanDays = 28 - firstActiveIdx;
        var seedDaily = sum28 / 28.0f;

        // Cold-start protection: if watch has < 7 days of historical span (e.g. simulator or brand-new watch),
        // seed pre-history EWMA baseline so workout #1 doesn't produce an artificial 3.6x divide-by-near-zero spike.
        if (spanDays < 7 || activeDays <= 1) {
            var gentleSeed = daily28[27].toFloat() * 0.35f;
            if (gentleSeed < 22.0f) { gentleSeed = 22.0f; }
            if (gentleSeed > seedDaily) {
                seedDaily = gentleSeed;
            }
        }
        if (seedDaily < 5.0f) {
            seedDaily = 5.0f;
        }

        var ewma7 = seedDaily;
        var ewma28 = seedDaily;
        var lam7 = 0.25f;       // 2 / (7 + 1)
        var lam28 = 0.0689655f; // 2 / (28 + 1)

        var startIdx = (spanDays < 7) ? firstActiveIdx : 0;
        for (var d = startIdx; d < 28; d++) {
            var x = daily28[d].toFloat();
            ewma7 = x * lam7 + ewma7 * (1.0f - lam7);
            ewma28 = x * lam28 + ewma28 * (1.0f - lam28);
        }

        // Convert daily EWMAs to Garmin 7-day weekly-equivalent Acute & Chronic Load totals
        var acuteLoad = Fmt.round(ewma7 * 7.0f);
        var chronicLoad = Fmt.round(ewma28 * 7.0f);
        if (chronicLoad < 10) { chronicLoad = 10; }
        if (acuteLoad < 0) { acuteLoad = 0; }

        var ratio = (ewma7 * 7.0f) / (ewma28 * 7.0f);
        if (ratio < 0.10f) { ratio = 0.10f; }
        if (ratio > 2.50f) { ratio = 2.50f; }

        var status = STATUS_OPTIMAL;
        if (ratio < 0.80f) {
            status = STATUS_LOW;
        } else if (ratio <= 1.30f) {
            status = STATUS_OPTIMAL;
        } else if (ratio < 1.50f) {
            status = STATUS_HIGH;
        } else {
            status = STATUS_OVERREACH;
        }

        return {
            :workoutLoad => workoutLoad,
            :acuteLoad => acuteLoad,
            :chronicLoad => chronicLoad,
            :acwr => ratio,
            :status => status,
            :strapPct => strapPct
        };
    }

    public static function statusLabel(status as Number) as String {
        if (status == STATUS_LOW) { return "LOW"; }
        if (status == STATUS_HIGH) { return "HIGH"; }
        if (status == STATUS_OVERREACH) { return "OVER"; }
        return "OPTIMAL";
    }

    private function addLoadToStoredDay(dayKey as Number, addLoad as Number) as Void {
        var n = mStoredPairs.size();
        for (var i = 0; i + 1 < n; i += 2) {
            if (mStoredPairs[i] == dayKey) {
                mStoredPairs[i + 1] = mStoredPairs[i + 1] + addLoad;
                return;
            }
        }
        mStoredPairs.add(dayKey);
        mStoredPairs.add(addLoad);
    }

    private function pruneOldStoredDays(minDayKey as Number) as Void {
        var kept = [] as Array<Number>;
        var n = mStoredPairs.size();
        for (var i = 0; i + 1 < n; i += 2) {
            if (mStoredPairs[i] >= minDayKey) {
                kept.add(mStoredPairs[i]);
                kept.add(mStoredPairs[i + 1]);
            }
        }
        mStoredPairs = kept;
    }
}
