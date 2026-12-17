import Toybox.Lang;
import Toybox.Math;

// Zero-Guesswork Real-Time Chest-Strap R-R HRV (O(1) textbook rMSSD), Native Garmin Firstbeat
// Respiration Rate passthrough, Locomotor-Respiratory Coupling (Steps / Breath), and
// Measured-Only Personal Flat-Walking Baseline Comparison Engine.
//
// STRICT DATA-INTEGRITY INVARIANTS:
//   1. Wrist optical R-R intervals are strictly rejected (`strapConnected == true` required).
//   2. Respiration rate comes 100% unmodified from Garmin's native `ActivityMonitor.Info.respirationRate`
//      when the chest strap is connected (zero synthetic RSA zero-crossing wave-counter guesswork).
//   3. `rMSSD` is exact textbook `sqrt(mean((RR_i - RR_{i-1})^2))` over consecutive artifact-free
//      beat pairs (`[260..2000] ms`, `<= 24%` deviation from 5-beat median), expiring to `null` (`--`)
//      if no fresh R-R beats arrive within 10 seconds.
//   4. Flat-walking baselines (`HR`, `BR`, `HRV`) start strictly `null` (`--`, zero `106 bpm` / `18 br`
//      / `32 ms` / `standing + 18` seeds) and unlock ONLY after >= 15 active seconds of measured
//      flat-ground walking (`speed >= 0.50 m/s` and `|measuredGradePct| <= 2.5%`) in this workout.
class CardioRespEngine {
    public static const MIN_FLAT_CAL_TICKS = 15;
    public static const RR_FRESH_TIMEOUT_MS = 10000;
    private static const DIFF_CAP = 24;

    // O(1) sliding squared-difference ring buffer for exact zero-loop textbook rMSSD
    private var mDiffSqRing as Array<Float>;
    private var mDiffHead as Number = 0;
    private var mDiffCount as Number = 0;
    private var mDiffSqSum as Float = 0.0f;
    private var mConsecutivePairs as Boolean = false;
    private var mCleanCount as Number = 0;

    // Pre-allocated 5-slot median scratch buffers for ectopic / dry-pad spike rejection
    private var mRecent5 as Array<Number>;
    private var mSort5 as Array<Number>;
    private var mRecent5Count as Number = 0;
    private var mRecent5Pos as Number = 0;
    private var mConsecRejected as Number = 0;

    // Nullable System.getTimer() timestamps (wraparound-safe via Fmt.elapsedMs)
    private var mLastAnyRrAtMs as Number? = null;
    private var mLatestTickMs as Number? = null;

    // Live HRV, native Respiration, and Cadence state
    private var mPrevCleanRr as Number = 0;
    private var mRmssdVal as Float? = null;
    private var mLiveBrpm as Number? = null;
    private var mLiveCadenceSpm as Number = 0;
    private var mLiveHr as Number? = null;
    private var mStrapActive as Boolean = false;

    // Measured-only Flat-Walking Baselines (strictly null until >= 15s of real flat walking!)
    private var mFlatHrMean as Float? = null;
    private var mFlatHrTicks as Number = 0;
    private var mFlatBrMean as Float? = null;
    private var mFlatBrTicks as Number = 0;
    private var mFlatHrvMean as Float? = null;
    private var mFlatHrvTicks as Number = 0;

    public function initialize() {
        mDiffSqRing = new Array<Float>[DIFF_CAP];
        for (var d = 0; d < DIFF_CAP; d++) {
            mDiffSqRing[d] = 0.0f;
        }
        mRecent5 = [0, 0, 0, 0, 0] as Array<Number>;
        mSort5 = [0, 0, 0, 0, 0] as Array<Number>;
    }

    public function resetForNewWorkout() as Void {
        for (var d = 0; d < DIFF_CAP; d++) {
            mDiffSqRing[d] = 0.0f;
        }
        mDiffHead = 0;
        mDiffCount = 0;
        mDiffSqSum = 0.0f;
        mConsecutivePairs = false;
        mCleanCount = 0;

        mRecent5Count = 0;
        mRecent5Pos = 0;
        mConsecRejected = 0;
        mPrevCleanRr = 0;
        mRmssdVal = null;
        mLastAnyRrAtMs = null;
        mLiveBrpm = null;
        mLiveCadenceSpm = 0;

        mFlatHrMean = null;
        mFlatHrTicks = 0;
        mFlatBrMean = null;
        mFlatBrTicks = 0;
        mFlatHrvMean = null;
        mFlatHrvTicks = 0;
    }

    // ------------------------------------------------------------------ 1. Native Beat-to-Beat R-R Ingestion

    public function onSystemRrIntervals(intervals as Array<Number>, strapConnected as Boolean, nowMs as Number) as Void {
        if (!strapConnected) {
            mConsecutivePairs = false;
            return;
        }
        for (var i = 0; i < intervals.size(); i++) {
            var rr = intervals[i];
            if (rr != null && rr > 0) {
                ingestRawRr(rr, nowMs);
            }
        }
    }

    public function ingestRawRr(rr as Number, nowMs as Number) as Void {
        // Physiological human heartbeat interval bounds: 260 ms (230 bpm) .. 2000 ms (30 bpm)
        if (rr < 260 || rr > 2000) {
            mConsecutivePairs = false;
            return;
        }

        // Standard local 5-beat median artifact filter (rejects > 24% single ectopic/contact spikes
        // and breaks consecutive-pair adjacency so non-adjacent beats are NEVER differenced).
        if (mRecent5Count >= 5) {
            var med = median5InPlace();
            var diff = (rr - med).abs();
            var limit = (med * 24) / 100;
            if (diff > limit && mConsecRejected < 3) {
                mConsecRejected += 1;
                mConsecutivePairs = false;
                return;
            }
        }

        mConsecRejected = 0;
        mRecent5[mRecent5Pos] = rr;
        mRecent5Pos = (mRecent5Pos + 1) % 5;
        if (mRecent5Count < 5) {
            mRecent5Count += 1;
        }

        mLastAnyRrAtMs = nowMs;
        mLatestTickMs = nowMs;
        mCleanCount += 1;

        // Exact textbook O(1) sliding rMSSD over consecutive clean beat pairs (zero arbitrary 150ms cap
        // and zero extra IIR lag filter).
        if (mConsecutivePairs && mPrevCleanRr > 0) {
            var d = (rr - mPrevCleanRr).toFloat();
            var dsq = d * d;
            if (mDiffCount >= DIFF_CAP) {
                mDiffSqSum -= mDiffSqRing[mDiffHead];
            } else {
                mDiffCount += 1;
            }
            mDiffSqRing[mDiffHead] = dsq;
            mDiffHead = (mDiffHead + 1) % DIFF_CAP;
            mDiffSqSum += dsq;
            if (mDiffSqSum < 0.0f) {
                mDiffSqSum = 0.0f;
            }

            if (mDiffCount >= 4) {
                mRmssdVal = Math.sqrt(mDiffSqSum / mDiffCount.toFloat()).toFloat();
            }
        }
        mPrevCleanRr = rr;
        mConsecutivePairs = true;
    }

    private function median5InPlace() as Number {
        mSort5[0] = mRecent5[0];
        mSort5[1] = mRecent5[1];
        mSort5[2] = mRecent5[2];
        mSort5[3] = mRecent5[3];
        mSort5[4] = mRecent5[4];
        for (var i = 1; i < 5; i++) {
            var key = mSort5[i];
            var j = i - 1;
            while (j >= 0 && mSort5[j] > key) {
                mSort5[j + 1] = mSort5[j];
                j -= 1;
            }
            mSort5[j + 1] = key;
        }
        return mSort5[2];
    }

    // ------------------------------------------------------------------ 2. 1-Hz Native Respiration & Flat Calibration

    public function onSecondTick(
        nowMs as Number,
        isActive as Boolean,
        strapConnected as Boolean,
        hrBpm as Number?,
        sysRespBrpm as Number?,
        cadenceSpm as Number?,
        measuredGradePct as Float?,
        speedMps as Float?
    ) as Void {
        mLatestTickMs = nowMs;
        mStrapActive = strapConnected;
        mLiveHr = hrBpm;
        mLiveCadenceSpm = (cadenceSpm != null && cadenceSpm > 0) ? cadenceSpm : 0;

        if (!strapConnected) {
            mConsecutivePairs = false;
            mLiveBrpm = null;
        } else if (sysRespBrpm != null && (sysRespBrpm as Number) > 0) {
            // Unmodified native Garmin Firstbeat chest-strap respiration rate (breaths/min)
            mLiveBrpm = sysRespBrpm as Number;
        } else {
            mLiveBrpm = null;
        }

        if (!isActive) {
            return;
        }

        // Accumulate personal flat-walking baseline ONLY during real measured flat-ground movement
        // (speed >= 0.50 m/s and measured kinematic grade within +/- 2.5%).
        var isMeasuredFlatWalk = (speedMps != null && (speedMps as Float) >= 0.50f)
            && (measuredGradePct != null && (measuredGradePct as Float).abs() <= 2.5f);
        if (!isMeasuredFlatWalk) {
            return;
        }

        if (hrBpm != null && (hrBpm as Number) > 0) {
            var hf = (hrBpm as Number).toFloat();
            mFlatHrTicks += 1;
            if (mFlatHrMean == null || mFlatHrTicks == 1) {
                mFlatHrMean = hf;
            } else if (mFlatHrTicks <= 60) {
                var prevH = mFlatHrMean as Float;
                mFlatHrMean = prevH + ((hf - prevH) / mFlatHrTicks.toFloat());
            } else {
                mFlatHrMean = (mFlatHrMean as Float) * 0.97f + hf * 0.03f;
            }
        }

        if (mLiveBrpm != null && (mLiveBrpm as Number) > 0) {
            var bf = (mLiveBrpm as Number).toFloat();
            mFlatBrTicks += 1;
            if (mFlatBrMean == null || mFlatBrTicks == 1) {
                mFlatBrMean = bf;
            } else if (mFlatBrTicks <= 60) {
                var prevB = mFlatBrMean as Float;
                mFlatBrMean = prevB + ((bf - prevB) / mFlatBrTicks.toFloat());
            } else {
                mFlatBrMean = (mFlatBrMean as Float) * 0.97f + bf * 0.03f;
            }
        }

        var liveHrv = hrvRmssd();
        if (liveHrv != null && (liveHrv as Number) > 0) {
            var vf = (liveHrv as Number).toFloat();
            mFlatHrvTicks += 1;
            if (mFlatHrvMean == null || mFlatHrvTicks == 1) {
                mFlatHrvMean = vf;
            } else if (mFlatHrvTicks <= 60) {
                var prevV = mFlatHrvMean as Float;
                mFlatHrvMean = prevV + ((vf - prevV) / mFlatHrvTicks.toFloat());
            } else {
                mFlatHrvMean = (mFlatHrvMean as Float) * 0.97f + vf * 0.03f;
            }
        }
    }

    // ------------------------------------------------------------------ 3. Public Avionics View Getters

    public function hasStrapTelemetry() as Boolean {
        return mStrapActive;
    }

    public function cleanBeatCount() as Number {
        return mCleanCount;
    }

    public function breathingRateBrpm() as Number? {
        if (!mStrapActive || mLiveBrpm == null || (mLiveBrpm as Number) <= 0) {
            return null;
        }
        return mLiveBrpm;
    }

    // Exact arithmetic steps-per-breath ratio when both cadence and native strap respiration are live;
    // returns null ("--") whenever either sensor stream is absent (zero "REST"/"SYNC" guesswork).
    public function stepsPerBreathRatio() as Float? {
        var br = breathingRateBrpm();
        if (br == null || (br as Number) <= 0 || mLiveCadenceSpm <= 0) {
            return null;
        }
        return mLiveCadenceSpm.toFloat() / (br as Number).toFloat();
    }

    public function stepsPerBreathLabel() as String {
        var ratio = stepsPerBreathRatio();
        if (ratio == null) {
            return "--";
        }
        return (ratio as Float).format("%.1f");
    }

    public function hrvRmssd() as Number? {
        if (!mStrapActive || mRmssdVal == null || mLastAnyRrAtMs == null) {
            return null;
        }
        if (mLatestTickMs != null && Fmt.elapsedMs(mLatestTickMs as Number, mLastAnyRrAtMs) > RR_FRESH_TIMEOUT_MS) {
            return null;
        }
        return Fmt.round(mRmssdVal as Float);
    }

    public function hasFlatBaseline() as Boolean {
        return mFlatHrTicks >= MIN_FLAT_CAL_TICKS && mFlatHrMean != null;
    }

    public function flatBaselineHr() as Number? {
        if (mFlatHrTicks < MIN_FLAT_CAL_TICKS || mFlatHrMean == null) {
            return null;
        }
        return Fmt.round(mFlatHrMean as Float);
    }

    public function flatBaselineBrpm() as Number? {
        if (mFlatBrTicks < MIN_FLAT_CAL_TICKS || mFlatBrMean == null) {
            return null;
        }
        return Fmt.round(mFlatBrMean as Float);
    }

    public function flatBaselineRmssd() as Number? {
        if (mFlatHrvTicks < MIN_FLAT_CAL_TICKS || mFlatHrvMean == null) {
            return null;
        }
        return Fmt.round(mFlatHrvMean as Float);
    }

    public function hrDeltaFromFlat() as Number? {
        if (mLiveHr == null || (mLiveHr as Number) <= 0 || mFlatHrTicks < MIN_FLAT_CAL_TICKS || mFlatHrMean == null) {
            return null;
        }
        return (mLiveHr as Number) - Fmt.round(mFlatHrMean as Float);
    }

    public function brDeltaFromFlat() as Number? {
        var br = breathingRateBrpm();
        if (br == null || mFlatBrTicks < MIN_FLAT_CAL_TICKS || mFlatBrMean == null) {
            return null;
        }
        return (br as Number) - Fmt.round(mFlatBrMean as Float);
    }

    public function hrvPctChangeFromFlat() as Number? {
        var curHrv = hrvRmssd();
        if (curHrv == null || mFlatHrvTicks < MIN_FLAT_CAL_TICKS || mFlatHrvMean == null || (mFlatHrvMean as Float) < 1.0f) {
            return null;
        }
        var baseF = mFlatHrvMean as Float;
        var pct = (((curHrv as Number).toFloat() - baseF) / baseF) * 100.0f;
        return Fmt.round(pct);
    }

    // Transparent fixed-scale visual bar deflections in [-1.0 .. +1.0] (+/-45 bpm, +/-24 br/min, +/-90% HRV):
    public function hrSignedDeviation() as Float {
        var d = hrDeltaFromFlat();
        if (d == null) {
            return 0.0f;
        }
        var dev = (d as Number).toFloat() / 45.0f;
        if (dev < -1.0f) { dev = -1.0f; }
        if (dev > 1.0f) { dev = 1.0f; }
        return dev;
    }

    public function brSignedDeviation() as Float {
        var d = brDeltaFromFlat();
        if (d == null) {
            return 0.0f;
        }
        var dev = (d as Number).toFloat() / 24.0f;
        if (dev < -1.0f) { dev = -1.0f; }
        if (dev > 1.0f) { dev = 1.0f; }
        return dev;
    }

    public function hrvSignedDeviation() as Float {
        var pct = hrvPctChangeFromFlat();
        if (pct == null) {
            return 0.0f;
        }
        var dev = (pct as Number).toFloat() / 90.0f;
        if (dev < -1.0f) { dev = -1.0f; }
        if (dev > 1.0f) { dev = 1.0f; }
        return dev;
    }
}
