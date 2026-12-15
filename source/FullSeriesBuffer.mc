import Toybox.Lang;

// Full-activity auto-compressing time-series buffer (0:00 to now, O(1) RAM).
// Never discards early workout history like a sliding window: when all 180 slots
// fill, adjacent pairs fold in-place to 90 points and stepSeconds doubles (1s -> 2s -> 4s...).
// Missing observations remain MISSING (-999999), never fabricated as zero, so 0 and
// negative values (e.g. below-sea-level elevation) remain distinct valid measurements.
class FullSeriesBuffer {
    public static const CAPACITY = 180;
    public static const MISSING = -999999;

    private var mValues as Array<Number>;
    private var mCount as Number = 0;
    private var mStepSec as Number = 1;
    private var mTotalSec as Number = 0;

    private var mPendingSum as Number = 0;
    private var mPendingValid as Number = 0;
    private var mPendingTicks as Number = 0;

    private var mMinVal as Number = 999999;
    private var mMaxVal as Number = -999999;
    private var mHasValid as Boolean = false;

    public function initialize() {
        mValues = new Array<Number>[CAPACITY];
        reset();
    }

    public function reset() as Void {
        for (var i = 0; i < CAPACITY; i++) {
            mValues[i] = MISSING;
        }
        mCount = 0;
        mStepSec = 1;
        mTotalSec = 0;
        mPendingSum = 0;
        mPendingValid = 0;
        mPendingTicks = 0;
        mMinVal = 999999;
        mMaxVal = -999999;
        mHasValid = false;
    }

    // Push one 1-Hz active-timer observation (null if sensor reading is unavailable).
    public function pushSecond(sample as Number?) as Void {
        // Fold as soon as a new second arrives past a full 180-point window so every
        // committed bucket in mValues has identical time width mStepSec.
        if (mCount >= CAPACITY) {
            foldInPlace();
        }

        mTotalSec += 1;
        if (sample != null && sample != MISSING) {
            mPendingSum += sample;
            mPendingValid += 1;
        }
        mPendingTicks += 1;

        if (mPendingTicks >= mStepSec) {
            var bucketVal = MISSING;
            if (mPendingValid > 0) {
                bucketVal = Fmt.round(mPendingSum.toFloat() / mPendingValid.toFloat());
            }
            mPendingSum = 0;
            mPendingValid = 0;
            mPendingTicks = 0;
            appendBucket(bucketVal);
        }
    }

    private function appendBucket(val as Number) as Void {
        mValues[mCount] = val;
        mCount += 1;
        if (val != MISSING) {
            if (!mHasValid || val < mMinVal) { mMinVal = val; }
            if (!mHasValid || val > mMaxVal) { mMaxVal = val; }
            mHasValid = true;
        }
    }

    private function foldInPlace() as Void {
        var half = (CAPACITY / 2).toNumber();
        mMinVal = 999999;
        mMaxVal = -999999;
        mHasValid = false;

        for (var i = 0; i < half; i++) {
            var a = mValues[2 * i];
            var b = mValues[2 * i + 1];
            var merged = MISSING;
            if (a != MISSING && b != MISSING) {
                merged = Fmt.round((a + b).toFloat() / 2.0f);
            } else if (a != MISSING) {
                merged = a;
            } else if (b != MISSING) {
                merged = b;
            }
            mValues[i] = merged;
            if (merged != MISSING) {
                if (!mHasValid || merged < mMinVal) { mMinVal = merged; }
                if (!mHasValid || merged > mMaxVal) { mMaxVal = merged; }
                mHasValid = true;
            }
        }
        for (var j = half; j < CAPACITY; j++) {
            mValues[j] = MISSING;
        }
        mCount = half;
        mStepSec = mStepSec * 2;

        // If any partial pending ticks existed before the fold, they remain valid
        // toward the newly doubled mStepSec window without losing observations.
    }

    public function count() as Number {
        return mCount;
    }

    public function stepSeconds() as Number {
        return mStepSec;
    }

    public function totalSeconds() as Number {
        return mTotalSec;
    }

    public function values() as Array<Number> {
        return mValues;
    }

    public function hasValidData() as Boolean {
        return mHasValid;
    }

    public function minValue() as Number? {
        return mHasValid ? mMinVal : null;
    }

    public function maxValue() as Number? {
        return mHasValid ? mMaxVal : null;
    }
}
