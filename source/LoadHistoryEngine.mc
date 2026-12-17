import Toybox.Activity;
import Toybox.Application;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Time;
import Toybox.UserProfile;

// Firstbeat Peak-EPOC Dynamic Exercise Load Integrator + Garmin 10-Day Decaying Acute Load,
// 28-Day Chronic Load, and Acute:Chronic Workload Ratio (ACWR) Engine.
//
// FIRST-PRINCIPLES PHYSIOLOGICAL MODEL:
//   1. Dynamic Two-Compartment Peak EPOC (NOT unbounded linear TRIMP):
//      - Below Ventilatory Threshold 1 (HRR <= 0.52, Zones 0-2 walking), fast O2-deficit EPOC
//        saturates within ~5.5 minutes toward a steady-state plateau while aerobic clearance
//        prevents runaway accumulation, leaving only gentle slow-component drift (~8 load for
//        an 18m 1-mile walk; ~12 load for a 30m walk; ~18-24 load for a 45m brisk Z2 walk).
//      - Above VT1 (HRR > 0.52, Zone 3-5 climbs), lactate/catecholamine production exceeds
//        clearance and integrates steeply (~130-155 load for a 60m steep Zone 3 hike).
//      - Session Exercise Load tracks Peak EPOC (`max_t(fastEpoc + slowEpoc)`), anchored to
//        Garmin's on-watch Firstbeat `Activity.Info.trainingEffect` scaled by the wearer's
//        actual 28-day Chronic Load / Activity Class baseline.
//   2. Garmin 10-Day Decay Acute Load & Recorded-Activity-Only 28-Day Chronic Load:
//      - Today's workout enters Acute Load at full 1.00x weight (`w_0 = 1.00`) and decays
//        exponentially over 10 days (`w_k = exp(-0.0854 * k)` for `k = 0..9`, sum = 7.000),
//        normalized directly to a 7-day weekly equivalent.
//      - Chronic Load averages the 28 daily Acute Load scores across the 28-day window,
//        backfilling unrecorded days strictly from recorded activities (`UserProfile.getUserActivityHistory()`)
//        and NEVER polluting the 7-day window with passive all-day `ActivityMonitor` step minutes.
class LoadHistoryEngine {
    private static const LEGACY_STORAGE_KEY_V1 = "loadHistV1";
    private static const STORAGE_KEY = "loadHistV2";
    private static const MAX_STORED_DAYS = 35;

    public static const STATUS_LOW = 0;
    public static const STATUS_OPTIMAL = 1;
    public static const STATUS_HIGH = 2;
    public static const STATUS_OVERREACH = 3;

    private var mRestHr as Float = 58.0f;
    private var mMaxHr as Float = 185.0f;
    private var mProfileBaselineLoad as Float = 100.0f;

    // Two-compartment dynamic EPOC state (in Garmin Exercise Load units)
    private var mFastEpoc as Float = 0.0f;
    private var mSlowEpoc as Float = 0.0f;
    private var mPeakEpoc as Float = 0.0f;
    private var mActiveTicks as Number = 0;
    private var mStrapTicks as Number = 0;

    // 10-day Garmin Acute Load decay weights: w[k] = exp(-0.0854 * k) for k = 0..9 (sum = 7.000)
    private static var sAcuteWeights as Array<Float> = [
        1.0000f, 0.9181f, 0.8430f, 0.7740f, 0.7106f,
        0.6525f, 0.5991f, 0.5500f, 0.5050f, 0.4637f
    ] as Array<Float>;

    // Alternating [dayKey0, load0, dayKey1, load1, ...] persisted in Application.Storage
    private var mStoredPairs as Array<Number>;

    public function initialize() {
        mStoredPairs = [] as Array<Number>;
        loadFromStorage();
    }

    private function loadFromStorage() as Void {
        try {
            // Purge uncalibrated V1 storage table so prior inflated estimates never skew Acute Load.
            Application.Storage.deleteValue(LEGACY_STORAGE_KEY_V1);
        } catch (e0) {
        }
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
        mFastEpoc = 0.0f;
        mSlowEpoc = 0.0f;
        mPeakEpoc = 0.0f;
        mActiveTicks = 0;
        mStrapTicks = 0;

        var fallbackRest = (z1FloorBpm >= 80 && z1FloorBpm <= 145) ? (z1FloorBpm - 36) : 58;
        if (fallbackRest < 46) { fallbackRest = 46; }
        if (fallbackRest > 76) { fallbackRest = 76; }
        mRestHr = fallbackRest.toFloat();
        mMaxHr = (maxHrBpm >= 135 && maxHrBpm <= 225) ? maxHrBpm.toFloat() : 185.0f;
        mProfileBaselineLoad = 100.0f;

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
                    if ((prof has :activityClass) && prof.activityClass != null) {
                        // Connect IQ activityClass is 0..100 (Firstbeat AC 0.0..10.0):
                        // AC 40..50 -> ~100/wk baseline; AC 70..80 -> ~240-320/wk baseline.
                        var ac = (prof.activityClass as Number).toFloat();
                        if (ac >= 10.0f && ac <= 100.0f) {
                            mProfileBaselineLoad = 40.0f + 0.032f * (ac * ac);
                        }
                    }
                }
            }
        } catch (e) {
        }

        if (mMaxHr - mRestHr < 45.0f) {
            mMaxHr = mRestHr + 85.0f;
        }
    }

    // Maps Garmin Firstbeat's on-watch Aerobic Training Effect (0.1 .. 5.0) onto Exercise Load
    // parameterized by the wearer's 28-day Chronic Load baseline:
    //   - At Chronic = 100/wk: TE 0.6 -> ~1-2, TE 1.35 -> ~8, TE 1.6 -> ~12, TE 2.0 -> ~21, TE 2.2 -> ~26
    //   - At Chronic = 320/wk: TE 2.1 -> ~38, TE 3.4 -> ~136, TE 4.5 -> ~275
    public static function teToExerciseLoadForBaseline(teVal as Float, chronicBaseline as Float) as Float {
        var te = teVal;
        if (te < 0.10f) { te = 0.10f; }
        if (te > 5.00f) { te = 5.00f; }

        var cBase = (chronicBaseline > 35.0f) ? chronicBaseline : 100.0f;
        var fitMult = Math.sqrt(cBase / 100.0f).toFloat() * 0.85f + 0.15f;
        if (fitMult < 0.85f) { fitMult = 0.85f; }
        if (fitMult > 1.80f) { fitMult = 1.80f; }

        return 3.70f * Math.pow(te, 2.52f).toFloat() * fitMult;
    }

    public static function teBenefitLabel(teVal as Float) as String {
        if (teVal < 0.0f) { return "UNRATED"; }
        if (teVal < 1.0f) { return "RECOVERY"; }
        if (teVal < 2.0f) { return "MINOR"; }
        if (teVal < 3.0f) { return "MAINTAINING"; }
        if (teVal < 4.0f) { return "IMPROVING"; }
        if (teVal < 4.95f) { return "HIGH IMPACT"; }
        return "OVERREACH";
    }

    // Integrates 1 second of two-compartment Firstbeat Dynamic Peak EPOC.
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
        if (hrr < 0.02f) { hrr = 0.02f; }
        if (hrr > 1.05f) { hrr = 1.05f; }

        // Subtle muscular O2-demand boost on steep uphill grades (>1.5x Minetti cost)
        var terrainBoost = 1.0f;
        if (slopeCostMult > 1.5f) {
            terrainBoost = 1.0f + ((slopeCostMult - 1.5f) * 0.08f);
            if (terrainBoost > 1.18f) { terrainBoost = 1.18f; }
        }

        // 1. Fast O2-deficit compartment: saturates to steady-state plateau (~5.5m on-kinetics, 15m off-kinetics)
        var fastTarget = 34.0f * Math.pow(hrr, 2.15f).toFloat() * terrainBoost;
        if (fastTarget >= mFastEpoc) {
            mFastEpoc += (fastTarget - mFastEpoc) / 330.0f;
        } else {
            mFastEpoc += (fastTarget - mFastEpoc) / 900.0f;
        }

        // 2. Slow drift + above-VT1 (HRR > 0.52) progressive lactate/hormonal EPOC accumulation
        var slowPerMin = 1.32f * Math.pow(hrr, 2.30f).toFloat();
        if (hrr > 0.52f) {
            slowPerMin += 32.0f * Math.pow(hrr - 0.52f, 1.70f).toFloat();
        }
        if (hrr < 0.30f && mSlowEpoc > 0.0f) {
            mSlowEpoc *= (1.0f - (1.0f / 2400.0f));
        }
        mSlowEpoc += (slowPerMin * terrainBoost) / 60.0f;

        var curEpoc = mFastEpoc + mSlowEpoc;
        if (curEpoc > mPeakEpoc) {
            mPeakEpoc = curEpoc;
        }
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
        return computeBlendedWorkoutLoadWithBaseline(mPeakEpoc, nativeTe, mActiveTicks, mProfileBaselineLoad);
    }

    public static function computeBlendedWorkoutLoad(rawPeakEpoc as Float, nativeTe as Float?, activeSec as Number) as Number {
        return computeBlendedWorkoutLoadWithBaseline(rawPeakEpoc, nativeTe, activeSec, 100.0f);
    }

    public static function computeBlendedWorkoutLoadWithBaseline(
        rawPeakEpoc as Float,
        nativeTe as Float?,
        activeSec as Number,
        chronicBaseline as Float
    ) as Number {
        var base = rawPeakEpoc;
        if (base < 0.5f && activeSec >= 60 && nativeTe == null) {
            base = (activeSec.toFloat() / 60.0f) * 0.25f;
        }
        if (nativeTe != null && (nativeTe as Float) >= 0.10f) {
            // If rawPeakEpoc itself implies a high-volume mountain block (e.g. > 90 EPOC on a 60m Z3 climb),
            // allow effective baseline to reflect at least that session's aerobic capacity so TE 3.4 isn't over-compressed.
            var effBase = chronicBaseline;
            if (base * 2.2f > effBase) {
                effBase = base * 2.2f;
            }
            var teAnchor = teToExerciseLoadForBaseline(nativeTe as Float, effBase);
            if (base > 0.5f) {
                base = base * 0.50f + teAnchor * 0.50f;
            } else {
                base = teAnchor;
            }
        }
        var rounded = Fmt.round(base);
        if (activeSec >= 60 && rounded < 1) {
            rounded = 1;
        }
        if (rounded < 0) { rounded = 0; }
        return rounded;
    }

    // Finalizes today's workout load, backfills prior recorded Garmin activities (strictly excluding
    // passive all-day ActivityMonitor minutes), persists the 35-day table, and returns:
    //   :workoutLoad (Number), :acuteLoad (Number), :chronicLoad (Number),
    //   :acwr (Float), :status (Number), :strapPct (Number)
    public function finalizeAndRecordWorkout(
        nowEpochSec as Number,
        tzOffsetSec as Number,
        nativeTe as Float?,
        activeDurationSec as Number,
        persistToStorage as Boolean
    ) as Dictionary {
        var todayKey = localDayKey(nowEpochSec, tzOffsetSec);

        // Build 28-day window: index 0 = todayKey - 27 ... index 27 = todayKey
        var daily = new Array<Number>[28];
        var hasStored = new Array<Boolean>[28];
        for (var i = 0; i < 28; i++) {
            daily[i] = 0;
            hasStored[i] = false;
        }

        // 1. Populate from our persisted V2 HR-integrated storage table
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

        // 2. Backfill unrecorded historical days strictly from recorded watch activities
        if (persistToStorage) {
            backfillRecordedActivityHistory(todayKey, tzOffsetSec, nowEpochSec - activeDurationSec - 120, daily, hasStored);
        }

        // 3. Determine wearer's actual 28-day Chronic Load baseline before anchoring today's TE
        var priorSum = 0.0f;
        var priorActiveDays = 0;
        for (var q = 0; q < 27; q++) {
            priorSum += daily[q].toFloat();
            if (daily[q] > 0) {
                priorActiveDays += 1;
            }
        }
        var priorChronicWeekly = (priorActiveDays >= 3)
            ? ((priorSum / 27.0f) * 7.0f)
            : mProfileBaselineLoad;
        if (priorChronicWeekly < 45.0f) { priorChronicWeekly = 45.0f; }

        var workoutLoad = computeBlendedWorkoutLoadWithBaseline(
            mPeakEpoc,
            nativeTe,
            activeDurationSec,
            priorChronicWeekly
        );

        // 4. Add this just-completed workout to today (index 27) and persist
        daily[27] += workoutLoad;
        addLoadToStoredDay(todayKey, workoutLoad);
        pruneOldStoredDays(todayKey - MAX_STORED_DAYS);
        if (persistToStorage) {
            saveToStorage();
        }

        return computeAcwrReport(workoutLoad, daily, strapLockPercent());
    }

    private function backfillRecordedActivityHistory(
        todayKey as Number,
        tzOffsetSec as Number,
        workoutStartCutoffSec as Number,
        daily as Array<Number>,
        hasStored as Array<Boolean>
    ) as Void {
        var osActDaily = new Array<Number>[28];
        for (var z = 0; z < 28; z++) { osActDaily[z] = 0; }

        try {
            if ((Toybox has :UserProfile) && (UserProfile has :getUserActivityHistory)) {
                var iter = UserProfile.getUserActivityHistory();
                if (iter != null) {
                    var safety = 0;
                    var act = iter.next();
                    while (act != null && safety < 150) {
                        safety += 1;
                        if (act.startTime != null && act.duration != null) {
                            var stSec = (act.startTime as Time.Moment).value();
                            var durSec = (act.duration as Time.Duration).value();
                            if (durSec > 60) {
                                var dk = localDayKey(stSec, tzOffsetSec);
                                var idx = 27 - (todayKey - dk);
                                if (idx >= 0 && idx < 27) {
                                    osActDaily[idx] += estimateHistoryActivityLoad(act.type, durSec, act.distance);
                                } else if (idx == 27 && (stSec + durSec) < workoutStartCutoffSec) {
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

        // Merge prior days when unrecorded in our app, OR when user also logged native Garmin workouts
        // (e.g. a morning Run in Garmin's native Run app on the same day as an afternoon Walk).
        for (var d = 0; d < 28; d++) {
            if (!hasStored[d]) {
                daily[d] += osActDaily[d];
            } else if (osActDaily[d] > daily[d]) {
                daily[d] = osActDaily[d];
            }
        }
    }

    // Saturating Firstbeat-calibrated activity load estimator for historical recorded workouts
    // (18m 1-mile walk -> ~8; 30m walk -> ~12; 45m brisk walk -> ~18; 30m run -> ~68).
    public static function estimateHistoryActivityLoad(
        sport as Activity.Sport?,
        durSec as Number,
        distMeters as Number?
    ) as Number {
        var mins = durSec.toFloat() / 60.0f;
        var spd = (distMeters != null && durSec > 0) ? ((distMeters as Number).toFloat() / durSec.toFloat()) : 0.0f;
        var sat = 1.0f - Math.pow(2.7182818f, -mins / 6.0f).toFloat();
        var loadF = 6.0f * sat + mins * 0.52f; // Default moderate workout

        if (sport != null) {
            if (sport == Activity.SPORT_RUNNING) {
                var runRate = (spd > 0.5f) ? (2.25f * (spd / 2.75f)) : 2.25f;
                if (runRate < 1.60f) { runRate = 1.60f; }
                if (runRate > 3.50f) { runRate = 3.50f; }
                loadF = mins * runRate;
            } else if (sport == Activity.SPORT_WALKING) {
                var wMult = (spd > 0.4f) ? (spd / 1.38f) : 0.95f;
                if (wMult < 0.65f) { wMult = 0.65f; }
                if (wMult > 1.40f) { wMult = 1.40f; }
                loadF = (4.8f * sat + mins * 0.21f) * wMult;
            } else if (sport == Activity.SPORT_HIKING || sport == Activity.SPORT_MOUNTAINEERING) {
                var hMult = (spd > 0.4f) ? (spd / 1.25f) : 1.00f;
                if (hMult < 0.70f) { hMult = 0.70f; }
                if (hMult > 1.55f) { hMult = 1.55f; }
                loadF = (5.6f * sat + mins * 0.30f) * hMult;
            } else if (sport == Activity.SPORT_CYCLING) {
                loadF = mins * 1.45f;
            }
        }

        var est = Fmt.round(loadF);
        return (est < 1) ? 1 : est;
    }

    // Computes Garmin's 10-day decaying Acute Load (today = 1.00x weight, decaying over 10 days,
    // sum of weights = 7.000 weekly equivalent) and 28-day Chronic Load (28-day mean of daily Acute Loads).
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

        // Cold-start protection (< 7 days of device history, e.g., simulator or brand-new watch):
        // seed pre-history baseline proportionally so Day 1 sits in a realistic ~1.15-1.25 window.
        if (spanDays < 7 || activeDays <= 1) {
            var coldSeed = daily28[27].toFloat() / 2.6f;
            if (coldSeed < 4.5f) { coldSeed = 4.5f; }
            if (coldSeed > seedDaily) {
                seedDaily = coldSeed;
            }
        }
        if (seedDaily < 2.0f) {
            seedDaily = 2.0f;
        }

        var preCutoffIdx = (spanDays < 7 || activeDays <= 1) ? firstActiveIdx : 0;
        var acuteSeriesSum = 0.0f;
        var todayAcuteF = 0.0f;

        for (var d = 0; d < 28; d++) {
            var acD = 0.0f;
            for (var k = 0; k < 10; k++) {
                var srcIdx = d - k;
                var dayVal = (srcIdx >= preCutoffIdx) ? daily28[srcIdx].toFloat() : seedDaily;
                acD += sAcuteWeights[k] * dayVal;
            }
            acuteSeriesSum += acD;
            if (d == 27) {
                todayAcuteF = acD;
            }
        }

        var chronicF = acuteSeriesSum / 28.0f;
        if (chronicF < 10.0f) { chronicF = 10.0f; }

        var acuteLoad = Fmt.round(todayAcuteF);
        var chronicLoad = Fmt.round(chronicF);
        if (acuteLoad < 0) { acuteLoad = 0; }
        if (chronicLoad < 10) { chronicLoad = 10; }

        var ratio = todayAcuteF / chronicF;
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
