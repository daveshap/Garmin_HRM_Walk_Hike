import Toybox.Lang;

// Tracks active-only workout steps (excluding paused intervals and handling
// midnight daily-step rollovers) plus purely kinematic trail grade (%) and
// vertical climb/descent speed (ft/hr or m/hr) from measured distance & altitude.
// Never fabricates "0" steps when step telemetry is null, and never reports "0%"
// grade when standing still or before >= 10 m of horizontal travel has been measured.
class StepSegmentTracker {
    private const RING_SIZE = 16;

    private var mTotalSteps as Number = 0;
    private var mHasSteps as Boolean = false;
    private var mPrevDailySteps as Number? = null;
    private var mActive as Boolean = false;

    private var mPrevDistM as Float = 0.0f;

    // Circular buffer for kinematic grade (%) and vertical speed (m/h)
    private var mHistDist as Array<Float>;
    private var mHistAlt as Array<Float>;
    private var mHistSec as Array<Number>;
    private var mHistHead as Number = 0;
    private var mHistCount as Number = 0;

    private var mGradePct as Float? = null;
    private var mVertSpeedMph as Float? = null; // meters per hour

    public function initialize() {
        mHistDist = new Array<Float>[RING_SIZE];
        mHistAlt = new Array<Float>[RING_SIZE];
        mHistSec = new Array<Number>[RING_SIZE];
        reset();
    }

    public function reset() as Void {
        mTotalSteps = 0;
        mHasSteps = false;
        mPrevDailySteps = null;
        mActive = false;
        mPrevDistM = 0.0f;
        for (var i = 0; i < RING_SIZE; i++) {
            mHistDist[i] = 0.0f;
            mHistAlt[i] = 0.0f;
            mHistSec[i] = 0;
        }
        mHistHead = 0;
        mHistCount = 0;
        mGradePct = null;
        mVertSpeedMph = null;
    }

    public function onStartOrResume(rawDailySteps as Number?, currentDistM as Float?) as Void {
        mActive = true;
        if (rawDailySteps != null && rawDailySteps >= 0) {
            mHasSteps = true;
            mPrevDailySteps = rawDailySteps;
        } else {
            mPrevDailySteps = null;
        }
        if (currentDistM != null && currentDistM >= 0.0f) {
            mPrevDistM = currentDistM;
        }
    }

    public function onPause() as Void {
        mActive = false;
        mPrevDailySteps = null;
        mGradePct = null;
        mVertSpeedMph = null;
    }

    // Returns positive distance delta in meters for this active tick (for ZoneTracker).
    public function onActiveTick(
        rawDailySteps as Number?,
        elapsedDistM as Float?,
        altitudeM as Float?,
        activeSec as Number
    ) as Float {
        if (!mActive) {
            return 0.0f;
        }

        // 1. Pause-aware activity steps with midnight-reset protection
        if (rawDailySteps != null && rawDailySteps >= 0) {
            mHasSteps = true;
            if (mPrevDailySteps != null) {
                if (rawDailySteps >= mPrevDailySteps) {
                    mTotalSteps += (rawDailySteps - mPrevDailySteps);
                } else {
                    // Daily step counter rolled over at local midnight
                    mTotalSteps += rawDailySteps;
                }
            }
            mPrevDailySteps = rawDailySteps;
        }

        // 2. Positive distance delta
        var dDist = 0.0f;
        if (elapsedDistM != null && elapsedDistM >= mPrevDistM) {
            dDist = elapsedDistM - mPrevDistM;
            mPrevDistM = elapsedDistM;
        }

        // 3. Purely kinematic trail grade (rise / run %) & vertical speed (rise / time) over ~15s window
        if (altitudeM != null && elapsedDistM != null) {
            if (mHistCount > 0) {
                var oldestIdx = (mHistCount < RING_SIZE)
                    ? 0
                    : (mHistHead % RING_SIZE);
                var dt = activeSec - mHistSec[oldestIdx];
                var dAlt = altitudeM - mHistAlt[oldestIdx];
                var dHoriz = elapsedDistM - mHistDist[oldestIdx];

                if (dt >= 5) {
                    mVertSpeedMph = (dAlt / dt.toFloat()) * 3600.0f;
                } else {
                    mVertSpeedMph = null;
                }

                if (dHoriz >= 10.0f) {
                    var pct = (dAlt / dHoriz) * 100.0f;
                    if (pct > 99.0f) { pct = 99.0f; }
                    if (pct < -99.0f) { pct = -99.0f; }
                    mGradePct = pct;
                } else if (dt >= 15 && dHoriz < 3.0f) {
                    // Standing still: horizontal run ~0 makes rise/run undefined -> report null ("--"), NEVER fake 0%!
                    mGradePct = null;
                }
            }

            var writeIdx = mHistHead % RING_SIZE;
            mHistDist[writeIdx] = elapsedDistM;
            mHistAlt[writeIdx] = altitudeM;
            mHistSec[writeIdx] = activeSec;
            mHistHead += 1;
            if (mHistCount < RING_SIZE) {
                mHistCount += 1;
            }
        } else {
            mGradePct = null;
            mVertSpeedMph = null;
        }

        return dDist;
    }

    public function hasSteps() as Boolean {
        return mHasSteps;
    }

    public function totalSteps() as Number {
        return mTotalSteps;
    }

    public function stepsOrNull() as Number? {
        return mHasSteps ? mTotalSteps : null;
    }

    public function gradePercent() as Float? {
        return mGradePct;
    }

    public function gradePercentRounded() as Number? {
        if (mGradePct == null) {
            return null;
        }
        return Fmt.round(mGradePct as Float);
    }

    // Vertical speed in ft/hr or m/hr (null until >= 5s of valid barometric altitude observations).
    public function verticalSpeed(isMetricElev as Boolean) as Number? {
        if (mVertSpeedMph == null) {
            return null;
        }
        var v = isMetricElev ? (mVertSpeedMph as Float) : ((mVertSpeedMph as Float) * 3.28084f);
        return Fmt.round(v);
    }
}
