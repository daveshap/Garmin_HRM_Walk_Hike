import Toybox.Activity;
import Toybox.ActivityMonitor;
import Toybox.ActivityRecording;
import Toybox.Application;
import Toybox.Attention;
import Toybox.FitContributor;
import Toybox.Lang;
import Toybox.Position;
import Toybox.Sensor;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;
import Toybox.Weather;

// Coordinates Walk vs. Hike ActivityRecording sessions, 1-Hz sampling, zero-hijack HRM status,
// personal UserProfile HR zones, full-activity HR & elevation time series, activity steps,
// kinematic grade/vertical-speed, native Firstbeat respiration/TE/recovery/calories,
// GPS lock, solar/sunset telemetry, and non-redundant FitContributor developer fields.
//
// STRICT ZERO-GUESSWORK POLICY:
//   Every displayed and saved metric comes strictly from a real hardware sensor stream or
//   Garmin's native Toybox / .FIT engine. Whenever a sensor or Garmin field is unavailable
//   (`null`), it remains `null` / `-1` and renders `--`—never a placeholder or imputed guess.
class WorkoutSession {
    public static const MODE_WALK = 0;
    public static const MODE_HIKE = 1;

    public static const PHASE_LOBBY = 0;
    public static const PHASE_ACTIVE = 1;
    public static const PHASE_PAUSED = 2;
    public static const PHASE_SAVED = 3;

    public static const PAGE_HR_TREND = 0;       // Page 1: Giant HR/Zone + Full HR Trend
    public static const PAGE_PROGRESS = 1;       // Page 2: Giant Distance + Timer & Steps
    public static const PAGE_ZONES = 2;          // Page 3: Cumulative Zone Minutes (Z5..Z1)
    public static const PAGE_ALTITUDE = 3;       // Page 4: Elevation Trend (integrated current alt) + Ascent/Descent
    public static const PAGE_VECTOR = 4;         // Page 5: Avionics Compass Tape/Heading + Giant Pace
    public static const PAGE_CLOCK_SUNSET = 5;   // Page 6: Giant Clock + Day/Date + Sunset Countdown
    public static const PAGE_RESP_HRV = 6;       // Page 7: Native Respiration, Steps/Breath, Beat-to-Beat HRV & Calories
    public static const PAGE_HILL_IMPACT = 7;    // Page 8: Kinematic Grade % & Vertical Speed + Measured-Flat HR/BR/HRV Deltas
    public static const PAGE_COUNT = 8;

    public static const SUMMARY_TOTALS = 0;      // AAR Page 1/3: Native Distance, Timer, Avg Pace & Steps
    public static const SUMMARY_EFFORT = 1;      // AAR Page 2/3: Native Firstbeat Training Effect + Recovery Time & Calories
    public static const SUMMARY_CARDIO_ELEV = 2; // AAR Page 3/3: Recorded HR Curve + Native Avg/Max HR, Ascent & Descent
    public static const SUMMARY_PAGE_COUNT = 3;

    // AMOLED display power states (mirrors Toybox.System.DISPLAY_MODE_* values 0, 1, 2)
    public static const DISPLAY_HIGH_POWER = 0;
    public static const DISPLAY_LOW_POWER = 1;
    public static const DISPLAY_OFF = 2;
    public static const LOW_POWER_REDRAW_PERIOD_SEC = 5;

    // Onboard wrist OHR suppression watchdog timings while external HRM strap is connected
    public static const ONBOARD_SUPPRESS_WATCHDOG_MS = 3500;
    public static const ONBOARD_SUPPRESS_PROVE_WINDOW_MS = 10000;
    public static const POST_SAVE_SETTLE_DELAY_MS = 2500;

    private const FIT_FIELD_STEPS_ID = 0;
    private const FIT_FIELD_HRV_ID = 2;

    public var hrm as HrmManager;
    public var zones as ZoneTracker;
    public var hrSeries as FullSeriesBuffer;
    public var elevSeries as FullSeriesBuffer;
    public var stepTracker as StepSegmentTracker;
    public var cardio as CardioRespEngine;

    private var mUiTimer as Timer.Timer;
    private var mPostSaveTimer as Timer.Timer;
    private var mServicesRunning as Boolean = false;
    private var mUiTimerRunning as Boolean = false;
    private var mPostSaveTimerRunning as Boolean = false;
    private var mGpsEnabled as Boolean = false;
    private var mHrSensorEnabled as Boolean = false;
    private var mOnboardHrSuppressed as Boolean = false;
    private var mOnboardSuppressedAtMs as Number? = null;
    private var mOnboardSuppressionBlocked as Boolean = false;
    private var mMode as Number = MODE_WALK;
    private var mPhase as Number = PHASE_LOBBY;
    private var mPage as Number = PAGE_HR_TREND;
    private var mSummaryPage as Number = SUMMARY_TOTALS;
    private var mDisplayTickCount as Number = 0;
    private var mLastDisplayMode as Number = DISPLAY_HIGH_POWER;
    private var mLastHrmState as Number = HrmManager.STATE_SEARCHING;

    // Pre-start missing-strap warning gate: first press warns, second press confirms wrist HR.
    // Stored as nullable start timestamp (NEVER -1, because System.getTimer() is negative after 24.85d uptime!).
    private var mArmWristStartAtMs as Number? = null;

    private var mSession as ActivityRecording.Session? = null;
    private var mFitStepsField as FitContributor.Field? = null;
    private var mFitHrvField as FitContributor.Field? = null;
    private var mHighRateListenerActive as Boolean = false;

    // Live GPS & Location state
    private var mGpsQuality as Position.Quality = Position.QUALITY_NOT_AVAILABLE;
    private var mLatDeg as Float? = null;
    private var mLonDeg as Float? = null;

    // Cached solar readout (recomputed once per minute)
    private var mSolarCache as Dictionary? = null;
    private var mSolarMinuteKey as Number = -1;

    // Live workout counters & summary snapshot (strictly nullable / -1 when unavailable, NEVER fake 0!)
    private var mActiveSeconds as Number = 0;
    private var mSystemHr as Number? = null;
    private var mLastSystemHrMs as Number? = null;
    private var mAvgHrSum as Number = 0;
    private var mAvgHrCount as Number = 0;
    private var mMaxHr as Number = 0;
    private var mLapCount as Number = 0;
    private var mLapBannerAtMs as Number? = null;

    private var mSavedSummaryDistM as Float? = null;
    private var mSavedSummaryTimerMs as Number = 0;
    private var mSavedSummaryAvgSpd as Float = 0.0f;
    private var mSavedSummarySteps as Number? = null;
    private var mSavedSummaryCalories as Number = -1;
    private var mSavedSummaryAvgHr as Number = 0;
    private var mSavedSummaryMaxHr as Number = 0;
    private var mSavedSummaryAscentM as Number = -1;
    private var mSavedSummaryDescentM as Number = -1;
    private var mSavedSummaryTe as Float = -1.0f;
    private var mSavedSummaryRecHrs as Number = -1;

    public function initialize() {
        hrm = new HrmManager();
        zones = new ZoneTracker(null);
        hrSeries = new FullSeriesBuffer();
        elevSeries = new FullSeriesBuffer();
        stepTracker = new StepSegmentTracker();
        cardio = new CardioRespEngine();
        mUiTimer = new Timer.Timer();
        mPostSaveTimer = new Timer.Timer();

        loadPreferences();
    }

    private function loadPreferences() as Void {
        // Purge legacy estimated load-history tables from device storage permanently.
        try {
            Application.Storage.deleteValue("loadHistV1");
            Application.Storage.deleteValue("loadHistV2");
        } catch (ePurge) {
        }
        try {
            var savedMode = Application.Storage.getValue("sportMode");
            if (savedMode instanceof Number && (savedMode == MODE_WALK || savedMode == MODE_HIKE)) {
                mMode = savedMode;
            }
            var savedLoc = Application.Storage.getValue("lastLoc");
            if (savedLoc instanceof Array && savedLoc.size() >= 2) {
                if (SolarHelper.validDeg(savedLoc[0], savedLoc[1])) {
                    mLatDeg = (savedLoc[0] as Numeric).toFloat();
                    mLonDeg = (savedLoc[1] as Numeric).toFloat();
                }
            }
        } catch (e) {
        }
    }

    // Standard Garmin Firstbeat Aerobic Training Effect (0.0 .. 5.0) band labels.
    public static function teBenefitLabel(teVal as Float) as String {
        if (teVal < 0.0f) { return "UNAVAILABLE"; }
        if (teVal < 1.0f) { return "RECOVERY"; }
        if (teVal < 2.0f) { return "MINOR"; }
        if (teVal < 3.0f) { return "MAINTAINING"; }
        if (teVal < 4.0f) { return "IMPROVING"; }
        if (teVal < 4.95f) { return "HIGH IMPACT"; }
        return "OVERREACH";
    }

    // Pure AMOLED display-mode redraw gate:
    //   - DISPLAY_OFF (2):       0 Hz redraws (telemetry still records at 1 Hz in background)
    //   - DISPLAY_LOW_POWER (1): Immediate redraw on transition into AOD or HRM state change,
    //                            then throttled to 0.2 Hz (once every 5s)
    //   - DISPLAY_HIGH_POWER (0): Full 1 Hz responsive redraws while wrist is raised
    public static function shouldRequestDisplayUpdate(
        displayMode as Number,
        tickCounter as Number,
        prevDisplayMode as Number,
        hrmStateChanged as Boolean
    ) as Boolean {
        if (displayMode == DISPLAY_OFF) {
            return false;
        }
        if (displayMode == DISPLAY_LOW_POWER) {
            if (prevDisplayMode != DISPLAY_LOW_POWER || hrmStateChanged) {
                return true;
            }
            return (tickCounter % LOW_POWER_REDRAW_PERIOD_SEC) == 0;
        }
        return true;
    }

    public static function currentSystemDisplayMode() as Number {
        if (System has :getDisplayMode) {
            var mode = System.getDisplayMode();
            if (mode == System.DISPLAY_MODE_OFF) {
                return DISPLAY_OFF;
            }
            if (mode == System.DISPLAY_MODE_LOW_POWER) {
                return DISPLAY_LOW_POWER;
            }
        }
        return DISPLAY_HIGH_POWER;
    }

    public function displayMode() as Number {
        return currentSystemDisplayMode();
    }

    public function startAppServices() as Void {
        if (mPhase == PHASE_SAVED) {
            return;
        }
        enableHeartRateSensor();
        enableSatIqGps();
        hrm.setWorkoutPaused(mPhase == PHASE_PAUSED);
        hrm.startListening();
        syncBeatIntervalListener();
        if (!mUiTimerRunning) {
            mUiTimer.start(method(:onSecondTimer), 1000, true);
            mUiTimerRunning = true;
        }
        mServicesRunning = true;
    }

    // Complete hardware power-down used both on app exit (`onStop`) and immediately upon saving
    // an activity (`PHASE_SAVED` After-Action Report runs at 0 Hz with GPS, BLE, ANT+ & Sensors OFF).
    private function shutdownRuntimeHardware() as Void {
        if (mUiTimerRunning) {
            mUiTimer.stop();
            mUiTimerRunning = false;
        }
        stopPostSaveTimer();
        unregisterBeatIntervalListener();
        disableHeartRateSensor();
        disableGps();
        hrm.stopListening();
        mServicesRunning = false;
    }

    private function stopPostSaveTimer() as Void {
        if (mPostSaveTimerRunning) {
            try {
                mPostSaveTimer.stop();
            } catch (e) {
            }
            mPostSaveTimerRunning = false;
        }
    }

    public function stopAppServices() as Void {
        // Guarantee any active or paused recording is cleanly closed and persisted (or discarded if 0s)
        // even if the user exits directly to the watch face via a system hotkey without opening Pause -> Save.
        if (mSession != null) {
            try {
                if (mSession.isRecording()) {
                    mSession.stop();
                }
                if (mActiveSeconds > 0) {
                    if (mFitStepsField != null && stepTracker.hasSteps()) {
                        try {
                            mFitStepsField.setData(stepTracker.totalSteps());
                        } catch (eFit) {
                        }
                    }
                    mSession.save();
                } else {
                    mSession.discard();
                }
            } catch (e) {
            }
            mSession = null;
            mFitStepsField = null;
            mFitHrvField = null;
        }
        shutdownRuntimeHardware();
    }

    public function areRuntimeServicesActive() as Boolean {
        return mServicesRunning;
    }

    public function isGpsHardwareEnabled() as Boolean {
        return mGpsEnabled;
    }

    public function isBeatIntervalListenerActive() as Boolean {
        return mHighRateListenerActive;
    }

    public function isOnboardOpticalHrSuppressed() as Boolean {
        return mOnboardHrSuppressed;
    }

    public function isPostSaveSettlePending() as Boolean {
        return mPostSaveTimerRunning;
    }

    public function setSystemHrSampleForTest(hr as Number?, sampleAtMs as Number?) as Void {
        mSystemHr = hr;
        mLastSystemHrMs = sampleAtMs;
    }

    private function enableHeartRateSensor() as Void {
        if (mHrSensorEnabled) {
            return;
        }
        try {
            // Enable SENSOR_HEARTRATE AND register enableSensorEvents(method(:onSensorEvent)) so Garmin's
            // native OS external HRM stream wakes and pushes 1-Hz HR events immediately in PHASE_LOBBY
            // (before ActivityRecording.Session.start()), then tears down cleanly in PHASE_SAVED / onStop.
            Sensor.setEnabledSensors([Sensor.SENSOR_HEARTRATE] as Array<Sensor.SensorType>);
            Sensor.enableSensorEvents(method(:onSensorEvent));
            mHrSensorEnabled = true;
        } catch (e) {
            mHrSensorEnabled = false;
        }
    }

    public function onSensorEvent(info as Sensor.Info) as Void {
        if (info.heartRate != null && (info.heartRate as Number) > 0) {
            mSystemHr = info.heartRate;
            mLastSystemHrMs = System.getTimer();
        }
    }

    private function disableHeartRateSensor() as Void {
        try {
            Sensor.enableSensorEvents(null);
        } catch (e) {
        }
        try {
            Sensor.setEnabledSensors([] as Array<Sensor.SensorType>);
        } catch (e2) {
        }
        mHrSensorEnabled = false;
        mOnboardHrSuppressed = false;
        mOnboardSuppressedAtMs = null;
    }

    // Explicitly disables Connect IQ's `SENSOR_ONBOARD_HEARTRATE` (wrist optical Elevate PPG) whenever
    // the external HRM 600 chest strap is verified connected—preventing wrist optical HR blending in
    // the app's sensor pipeline while keeping a 3.5s hardware watchdog that restores onboard HR well
    // inside the 8.0s drop window if any firmware build ever starves remote HR upon onboard disable.
    public function syncOnboardOpticalHrState(nowMs as Number) as Void {
        if (!mServicesRunning || !mHrSensorEnabled) {
            mOnboardHrSuppressed = false;
            mOnboardSuppressedAtMs = null;
            return;
        }
        if (!(Sensor has :disableSensorType) || !(Sensor has :enableSensorType) || !(Sensor has :SENSOR_ONBOARD_HEARTRATE)) {
            return;
        }

        var strapConnected = hrm.isConnected();
        var reconnecting = (hrm.state() == HrmManager.STATE_RECONNECTING);

        // Zero-regression hardware watchdog during the initial 10s proof window after disabling wrist OHR:
        if (mOnboardHrSuppressed && strapConnected && mOnboardSuppressedAtMs != null) {
            var sinceSuppressMs = Fmt.elapsedMs(nowMs, mOnboardSuppressedAtMs);
            var hrStale = (mLastSystemHrMs == null)
                || (Fmt.elapsedMs(nowMs, mLastSystemHrMs) >= ONBOARD_SUPPRESS_WATCHDOG_MS);
            if (sinceSuppressMs >= ONBOARD_SUPPRESS_WATCHDOG_MS
                && sinceSuppressMs <= ONBOARD_SUPPRESS_PROVE_WINDOW_MS
                && hrStale) {
                mOnboardSuppressionBlocked = true;
                restoreOnboardOpticalHr();
                return;
            }
        }

        var wantSuppress = !mOnboardSuppressionBlocked
            && !hrm.isWristOnlyConfirmed()
            && (strapConnected || (mOnboardHrSuppressed && reconnecting));

        if (wantSuppress && !mOnboardHrSuppressed) {
            try {
                Sensor.enableSensorType(Sensor.SENSOR_HEARTRATE);
                Sensor.disableSensorType(Sensor.SENSOR_ONBOARD_HEARTRATE);
                mOnboardHrSuppressed = true;
                mOnboardSuppressedAtMs = nowMs;
            } catch (e) {
                mOnboardHrSuppressed = false;
                mOnboardSuppressedAtMs = null;
            }
        } else if (!wantSuppress && mOnboardHrSuppressed) {
            restoreOnboardOpticalHr();
        }
    }

    private function restoreOnboardOpticalHr() as Void {
        try {
            if ((Sensor has :enableSensorType) && (Sensor has :SENSOR_ONBOARD_HEARTRATE)) {
                Sensor.enableSensorType(Sensor.SENSOR_HEARTRATE);
                Sensor.enableSensorType(Sensor.SENSOR_ONBOARD_HEARTRATE);
            } else {
                Sensor.setEnabledSensors([Sensor.SENSOR_HEARTRATE] as Array<Sensor.SensorType>);
            }
        } catch (e) {
        }
        mOnboardHrSuppressed = false;
        mOnboardSuppressedAtMs = null;
    }

    private function enableSatIqGps() as Void {
        if (mGpsEnabled) {
            return;
        }
        try {
            if ((Position has :hasConfigurationSupport)
                && (Position has :CONFIGURATION_SAT_IQ)
                && Position.hasConfigurationSupport(Position.CONFIGURATION_SAT_IQ)) {
                Position.enableLocationEvents({
                    :acquisitionType => Position.LOCATION_CONTINUOUS,
                    :configuration => Position.CONFIGURATION_SAT_IQ
                }, method(:onPositionEvent));
            } else {
                Position.enableLocationEvents(Position.LOCATION_CONTINUOUS, method(:onPositionEvent));
            }
            mGpsEnabled = true;
        } catch (e) {
            try {
                Position.enableLocationEvents(Position.LOCATION_CONTINUOUS, method(:onPositionEvent));
                mGpsEnabled = true;
            } catch (e2) {
                mGpsEnabled = false;
            }
        }
    }

    // Always pass `null` (NEVER a callback method reference!) with LOCATION_DISABLE so Garmin's
    // native GNSS manager releases the hardware GPS lock completely upon save and app exit.
    private function disableGps() as Void {
        try {
            Position.enableLocationEvents(Position.LOCATION_DISABLE, null);
        } catch (e) {
        }
        mGpsEnabled = false;
    }

    // Strictly gates beat-to-beat R-R listener to active recording with a verified chest strap,
    // and batches samples in 2-second periods (cutting high-rate VM callbacks by 50% while active
    // and by 100% in Lobby, Paused, Saved, and Wrist-only sessions).
    private function syncBeatIntervalListener() as Void {
        var shouldListen = mServicesRunning && (mPhase == PHASE_ACTIVE) && hrm.isConnected();
        if (shouldListen) {
            registerBeatIntervalListener();
        } else {
            unregisterBeatIntervalListener();
        }
    }

    private function registerBeatIntervalListener() as Void {
        if (mHighRateListenerActive || !(Sensor has :registerSensorDataListener)) {
            return;
        }
        try {
            Sensor.registerSensorDataListener(method(:onHighRateSensorData), {
                :period => 2,
                :heartBeatIntervals => { :enabled => true }
            });
            mHighRateListenerActive = true;
        } catch (e) {
            mHighRateListenerActive = false;
        }
    }

    private function unregisterBeatIntervalListener() as Void {
        if (!mHighRateListenerActive || !(Sensor has :unregisterSensorDataListener)) {
            return;
        }
        try {
            Sensor.unregisterSensorDataListener();
        } catch (e) {
        }
        mHighRateListenerActive = false;
    }

    public function onHighRateSensorData(data as Sensor.SensorData) as Void {
        if (mPhase != PHASE_ACTIVE || !hrm.isConnected()) {
            return;
        }
        if ((data has :heartRateData) && data.heartRateData != null) {
            var hrData = data.heartRateData as Sensor.HeartRateData;
            if ((hrData has :heartBeatIntervals) && hrData.heartBeatIntervals != null) {
                var bbi = hrData.heartBeatIntervals;
                if (bbi.size() > 0) {
                    cardio.onSystemRrIntervals(bbi, true, System.getTimer());
                }
            }
        }
    }

    public function onPositionEvent(info as Position.Info) as Void {
        if (info.accuracy != null) {
            mGpsQuality = info.accuracy;
        }
        if (info.position != null) {
            var deg = info.position.toDegrees();
            if (deg.size() >= 2 && SolarHelper.validDeg(deg[0], deg[1])) {
                var la = deg[0].toFloat();
                var lo = deg[1].toFloat();
                var changed = (mLatDeg == null || mLonDeg == null
                    || (la - mLatDeg).abs() > 0.08f
                    || (lo - mLonDeg).abs() > 0.08f);
                mLatDeg = la;
                mLonDeg = lo;
                if (changed) {
                    mSolarMinuteKey = -1;
                    try {
                        Application.Storage.setValue("lastLoc", [la, lo]);
                    } catch (e) {
                    }
                }
            }
        }
    }

    public function onSecondTimer() as Void {
        if (mPhase == PHASE_SAVED) {
            shutdownRuntimeHardware();
            return;
        }

        var nowMs = System.getTimer();
        var ai = Activity.getActivityInfo();
        var gotFreshHrThisTick = false;

        if (ai != null) {
            if (ai.currentHeartRate != null && ai.currentHeartRate > 0) {
                mSystemHr = ai.currentHeartRate;
                mLastSystemHrMs = nowMs;
                gotFreshHrThisTick = true;
            }
            if ((!mGpsEnabled || mGpsQuality == Position.QUALITY_NOT_AVAILABLE)
                && ai.currentLocationAccuracy != null) {
                mGpsQuality = ai.currentLocationAccuracy as Position.Quality;
            }
            if (mLatDeg == null && ai.currentLocation != null) {
                var deg = ai.currentLocation.toDegrees();
                if (deg.size() >= 2 && SolarHelper.validDeg(deg[0], deg[1])) {
                    mLatDeg = deg[0].toFloat();
                    mLonDeg = deg[1].toFloat();
                }
            }
        }

        if (!gotFreshHrThisTick && (mLastSystemHrMs == null || Fmt.elapsedMs(nowMs, mLastSystemHrMs) > 1500)) {
            try {
                var si = Sensor.getInfo();
                if (si != null && si.heartRate != null && (si.heartRate as Number) > 0) {
                    mSystemHr = si.heartRate;
                    mLastSystemHrMs = nowMs;
                }
            } catch (e) {
            }
        }
        if (mLastSystemHrMs == null || Fmt.elapsedMs(nowMs, mLastSystemHrMs) > 6000) {
            mSystemHr = null;
        }

        var isWorkoutActive = (mPhase == PHASE_ACTIVE);
        hrm.setWorkoutPaused(mPhase == PHASE_PAUSED);
        hrm.onSecondTickWithHr(nowMs, isWorkoutActive || mPhase == PHASE_PAUSED, mSystemHr);
        if (hrm.consumeBeatListenerRefreshNeeded()) {
            try {
                Sensor.enableSensorEvents(method(:onSensorEvent));
            } catch (e) {
            }
            unregisterBeatIntervalListener();
        }
        syncOnboardOpticalHrState(nowMs);
        syncBeatIntervalListener();

        if (mArmWristStartAtMs != null && Fmt.elapsedMs(nowMs, mArmWristStartAtMs) > 10000) {
            mArmWristStartAtMs = null;
        }

        var effHr = effectiveHeartRate();
        var cadSpm = (ai != null && ai.currentCadence != null) ? ai.currentCadence : null;
        var curDistM = (ai != null) ? ai.elapsedDistance : null;
        var curAltM = (ai != null) ? ai.altitude : null;
        var curSpdMps = (ai != null) ? ai.currentSpeed : null;

        if (mPhase == PHASE_ACTIVE) {
            mActiveSeconds += 1;

            // Single ActivityMonitor.getInfo() read per active tick for both steps and respiration
            var rawSteps = null as Number?;
            var sysResp = null as Number?;
            try {
                var ami = ActivityMonitor.getInfo();
                if (ami != null) {
                    if (ami.steps != null) {
                        rawSteps = ami.steps;
                    }
                    if ((ami has :respirationRate) && ami.respirationRate != null) {
                        sysResp = ami.respirationRate;
                    }
                }
            } catch (eAmi) {
            }

            var deltaDistM = stepTracker.onActiveTick(rawSteps, curDistM, curAltM, mActiveSeconds);

            cardio.onSecondTick(
                nowMs,
                true,
                hrm.isConnected(),
                effHr,
                sysResp,
                cadSpm,
                stepTracker.gradePercent(),
                curSpdMps
            );

            zones.recordTick(effHr, 1, deltaDistM);
            hrSeries.pushSecond(effHr);
            elevSeries.pushSecond((curAltM != null) ? Fmt.round(curAltM) : null);

            if (effHr != null && effHr > 0) {
                mAvgHrSum += effHr;
                mAvgHrCount += 1;
                if (effHr > mMaxHr) {
                    mMaxHr = effHr;
                }
            }

            // Write only real, non-redundant FIT developer fields when genuinely observed
            if (mFitStepsField != null && stepTracker.hasSteps()) {
                try {
                    mFitStepsField.setData(stepTracker.totalSteps());
                } catch (e) {
                }
            }
            var liveHrv = cardio.hrvRmssd();
            if (mFitHrvField != null && liveHrv != null) {
                try {
                    mFitHrvField.setData(liveHrv);
                } catch (e) {
                }
            }
        } else {
            cardio.onSecondTick(
                nowMs,
                false,
                hrm.isConnected(),
                effHr,
                null,
                cadSpm,
                null,
                curSpdMps
            );
        }

        refreshSolarIfNeeded();

        mDisplayTickCount += 1;
        var dispMode = currentSystemDisplayMode();
        var curHrmState = hrm.state();
        var hrmChanged = (curHrmState != mLastHrmState);
        var shouldDraw = shouldRequestDisplayUpdate(dispMode, mDisplayTickCount, mLastDisplayMode, hrmChanged);
        mLastDisplayMode = dispMode;
        mLastHrmState = curHrmState;

        if (shouldDraw) {
            WatchUi.requestUpdate();
        }
    }

    private function readRawDailySteps() as Number? {
        try {
            var ami = ActivityMonitor.getInfo();
            if (ami != null && ami.steps != null) {
                return ami.steps;
            }
        } catch (e) {
        }
        return null;
    }

    private function refreshSolarIfNeeded() as Void {
        var nowSec = Time.now().value();
        var minKey = (nowSec / 60).toNumber();
        if (minKey == mSolarMinuteKey && mSolarCache != null) {
            return;
        }

        if (mLatDeg == null || mLonDeg == null) {
            try {
                if (Toybox has :Weather) {
                    var wx = Weather.getCurrentConditions();
                    if (wx != null && wx.observationLocationPosition != null) {
                        var wdeg = wx.observationLocationPosition.toDegrees();
                        if (wdeg.size() >= 2 && SolarHelper.validDeg(wdeg[0], wdeg[1])) {
                            mLatDeg = wdeg[0].toFloat();
                            mLonDeg = wdeg[1].toFloat();
                        }
                    }
                }
            } catch (e) {
            }
        }

        if (mLatDeg != null && mLonDeg != null) {
            var tzSec = System.getClockTime().timeZoneOffset;
            mSolarCache = SolarHelper.compute(nowSec, mLatDeg, mLonDeg, tzSec);
            mSolarMinuteKey = minKey;
        }
    }

    // --- Sport Mode & Navigation ---

    public function mode() as Number {
        return mMode;
    }

    public function modeName() as String {
        return (mMode == MODE_HIKE) ? "HIKE" : "WALK";
    }

    public function toggleMode() as Void {
        if (mPhase != PHASE_LOBBY) {
            return;
        }
        setMode((mMode == MODE_WALK) ? MODE_HIKE : MODE_WALK);
    }

    public function setMode(newMode as Number) as Void {
        if (mPhase != PHASE_LOBBY) {
            return;
        }
        var target = (newMode == MODE_HIKE) ? MODE_HIKE : MODE_WALK;
        var changed = (target != mMode);
        mMode = target;
        mArmWristStartAtMs = null;
        try {
            Application.Storage.setValue("sportMode", mMode);
        } catch (e) {
        }
        if (changed) {
            hrm.feedbackTick();
        }
        WatchUi.requestUpdate();
    }

    public function phase() as Number {
        return mPhase;
    }

    public function page() as Number {
        return mPage;
    }

    public function setPage(p as Number) as Void {
        if (p >= 0 && p < PAGE_COUNT) {
            mPage = p;
            WatchUi.requestUpdate();
        }
    }

    public function nextPage() as Void {
        mPage = (mPage + 1) % PAGE_COUNT;
        WatchUi.requestUpdate();
    }

    public function prevPage() as Void {
        mPage = (mPage + PAGE_COUNT - 1) % PAGE_COUNT;
        WatchUi.requestUpdate();
    }

    public function summaryPage() as Number {
        return mSummaryPage;
    }

    public function setSummaryPage(p as Number) as Void {
        if (p >= 0 && p < SUMMARY_PAGE_COUNT) {
            mSummaryPage = p;
            WatchUi.requestUpdate();
        }
    }

    public function nextSummaryPage() as Void {
        mSummaryPage = (mSummaryPage + 1) % SUMMARY_PAGE_COUNT;
        WatchUi.requestUpdate();
    }

    public function prevSummaryPage() as Void {
        mSummaryPage = (mSummaryPage + SUMMARY_PAGE_COUNT - 1) % SUMMARY_PAGE_COUNT;
        WatchUi.requestUpdate();
    }

    public function isWristOverrideArmed() as Boolean {
        return mArmWristStartAtMs != null
            && Fmt.elapsedMs(System.getTimer(), mArmWristStartAtMs) <= 10000;
    }

    public function requestStartFromLobby() as Void {
        if (mPhase != PHASE_LOBBY) {
            return;
        }
        if (!hrm.isConnected() && !isWristOverrideArmed()) {
            mArmWristStartAtMs = System.getTimer();
            try {
                var ds = System.getDeviceSettings();
                if (Toybox has :Attention) {
                    if (ds.vibrateOn && (Attention has :vibrate)) {
                        Attention.vibrate([new Attention.VibeProfile(90, 220)]);
                    }
                    if (ds.tonesOn && (Attention has :playTone)) {
                        Attention.playTone(Attention.TONE_LOUD_BEEP);
                    }
                }
            } catch (e) {
            }
            WatchUi.requestUpdate();
            return;
        }

        mArmWristStartAtMs = null;
        beginRecordingSession();
    }

    private function beginRecordingSession() as Void {
        zones.loadFromProfile();
        zones.reset();
        hrSeries.reset();
        elevSeries.reset();
        stepTracker.reset();
        cardio.resetForNewWorkout();
        mActiveSeconds = 0;
        mAvgHrSum = 0;
        mAvgHrCount = 0;
        mMaxHr = 0;
        mLapCount = 0;
        mPage = PAGE_HR_TREND;

        if (!hrm.isConnected()) {
            hrm.markStartedWithoutStrap();
        }

        if (Toybox has :ActivityRecording) {
            var sport = (mMode == MODE_HIKE) ? Activity.SPORT_HIKING : Activity.SPORT_WALKING;
            var label = (mMode == MODE_HIKE) ? "Hike" : "Walk";
            mSession = ActivityRecording.createSession({
                :name => label,
                :sport => sport,
                :subSport => Activity.SUB_SPORT_GENERIC
            });

            if (mSession != null) {
                setupFitFields(mSession);
                mSession.start();
            }
        }

        var ai = Activity.getActivityInfo();
        var initDist = (ai != null) ? ai.elapsedDistance : null;
        stepTracker.onStartOrResume(readRawDailySteps(), initDist);
        mPhase = PHASE_ACTIVE;
        hrm.setWorkoutPaused(false);
        syncOnboardOpticalHrState(System.getTimer());
        syncBeatIntervalListener();

        try {
            var ds = System.getDeviceSettings();
            if (Toybox has :Attention) {
                if (ds.vibrateOn && (Attention has :vibrate)) {
                    Attention.vibrate([new Attention.VibeProfile(85, 160)]);
                }
                if (ds.tonesOn && (Attention has :playTone)) {
                    Attention.playTone(Attention.TONE_START);
                }
            }
        } catch (e) {
        }
        WatchUi.requestUpdate();
    }

    private function setupFitFields(session as ActivityRecording.Session) as Void {
        mFitStepsField = null;
        mFitHrvField = null;
        if (!(Toybox has :FitContributor)) {
            return;
        }
        try {
            mFitStepsField = session.createField(
                WatchUi.loadResource(Rez.Strings.FitStepsLabel) as String,
                FIT_FIELD_STEPS_ID,
                FitContributor.DATA_TYPE_UINT32,
                {
                    :mesgType => FitContributor.MESG_TYPE_SESSION,
                    :units => WatchUi.loadResource(Rez.Strings.FitStepsUnits) as String
                }
            );
        } catch (e) {
            mFitStepsField = null;
        }
        try {
            mFitHrvField = session.createField(
                WatchUi.loadResource(Rez.Strings.FitHrvLabel) as String,
                FIT_FIELD_HRV_ID,
                FitContributor.DATA_TYPE_UINT16,
                {
                    :mesgType => FitContributor.MESG_TYPE_RECORD,
                    :units => WatchUi.loadResource(Rez.Strings.FitHrvUnits) as String
                }
            );
        } catch (e) {
            mFitHrvField = null;
        }
    }

    public function pauseSession() as Void {
        if (mPhase != PHASE_ACTIVE) {
            return;
        }
        if (mSession != null && mSession.isRecording()) {
            mSession.stop();
        }
        stepTracker.onPause();
        mPhase = PHASE_PAUSED;
        hrm.setWorkoutPaused(true);
        syncBeatIntervalListener();
        try {
            var ds = System.getDeviceSettings();
            if (Toybox has :Attention) {
                if (ds.vibrateOn && (Attention has :vibrate)) {
                    Attention.vibrate([new Attention.VibeProfile(75, 140)]);
                }
                if (ds.tonesOn && (Attention has :playTone)) {
                    Attention.playTone(Attention.TONE_STOP);
                }
            }
        } catch (e) {
        }
        WatchUi.requestUpdate();
    }

    public function resumeSession() as Void {
        if (mPhase != PHASE_PAUSED) {
            return;
        }
        if (mSession != null && !mSession.isRecording()) {
            mSession.start();
        }
        var ai = Activity.getActivityInfo();
        stepTracker.onStartOrResume(readRawDailySteps(), (ai != null) ? ai.elapsedDistance : null);
        mPhase = PHASE_ACTIVE;
        hrm.setWorkoutPaused(false);
        syncOnboardOpticalHrState(System.getTimer());
        syncBeatIntervalListener();
        try {
            var ds = System.getDeviceSettings();
            if (Toybox has :Attention) {
                if (ds.vibrateOn && (Attention has :vibrate)) {
                    Attention.vibrate([new Attention.VibeProfile(85, 140)]);
                }
                if (ds.tonesOn && (Attention has :playTone)) {
                    Attention.playTone(Attention.TONE_START);
                }
            }
        } catch (e) {
        }
        WatchUi.requestUpdate();
    }

    public function markLap() as Void {
        if (mPhase != PHASE_ACTIVE || mSession == null) {
            return;
        }
        try {
            mSession.addLap();
            mLapCount += 1;
            mLapBannerAtMs = System.getTimer();
            var ds = System.getDeviceSettings();
            if (Toybox has :Attention) {
                if (ds.vibrateOn && (Attention has :vibrate)) {
                    Attention.vibrate([new Attention.VibeProfile(80, 150)]);
                }
                if (ds.tonesOn && (Attention has :playTone)) {
                    Attention.playTone(Attention.TONE_LAP);
                }
            }
        } catch (e) {
        }
        WatchUi.requestUpdate();
    }

    public function saveSession() as Void {
        var preAi = activityInfo();
        mSavedSummarySteps = stepTracker.stepsOrNull();

        if (mFitStepsField != null && mSavedSummarySteps != null) {
            try {
                mFitStepsField.setData(mSavedSummarySteps as Number);
            } catch (e) {
            }
        }

        // Stop recording first so Garmin's native .FIT session finalizes summary statistics
        // (averageHeartRate, maxHeartRate, trainingEffect, calories, ascent/descent) before snapshot.
        if (mSession != null && mSession.isRecording()) {
            try {
                mSession.stop();
            } catch (e) {
            }
        }

        var stopAi = activityInfo();
        var ai = (stopAi != null) ? stopAi : preAi;

        var rawDist = (stopAi != null && stopAi.elapsedDistance != null)
            ? stopAi.elapsedDistance
            : ((preAi != null) ? preAi.elapsedDistance : null);
        mSavedSummaryDistM = (rawDist != null && (rawDist as Float) >= 0.0f) ? (rawDist as Float) : null;

        var rawTimer = (stopAi != null && stopAi.timerTime != null)
            ? stopAi.timerTime
            : ((preAi != null) ? preAi.timerTime : null);
        mSavedSummaryTimerMs = (rawTimer != null) ? (rawTimer as Number) : (mActiveSeconds * 1000);

        var durSec = (mSavedSummaryTimerMs > 0) ? (mSavedSummaryTimerMs / 1000).toNumber() : mActiveSeconds;
        var rawAvgSpd = (stopAi != null && stopAi.averageSpeed != null)
            ? stopAi.averageSpeed
            : ((preAi != null) ? preAi.averageSpeed : null);
        if (rawAvgSpd != null && (rawAvgSpd as Float) > 0.05f) {
            mSavedSummaryAvgSpd = rawAvgSpd as Float;
        } else if (durSec > 0 && mSavedSummaryDistM != null && (mSavedSummaryDistM as Float) > 0.0f) {
            mSavedSummaryAvgSpd = (mSavedSummaryDistM as Float) / durSec.toFloat();
        } else {
            mSavedSummaryAvgSpd = 0.0f;
        }

        var rawCal = (stopAi != null && stopAi.calories != null)
            ? stopAi.calories
            : ((preAi != null) ? preAi.calories : null);
        mSavedSummaryCalories = (rawCal != null && (rawCal as Number) >= 0) ? (rawCal as Number) : -1;

        var fitAvgHr = (stopAi != null && stopAi.averageHeartRate != null && (stopAi.averageHeartRate as Number) > 0)
            ? stopAi.averageHeartRate
            : ((preAi != null) ? preAi.averageHeartRate : null);
        var fitMaxHr = (stopAi != null && stopAi.maxHeartRate != null && (stopAi.maxHeartRate as Number) > 0)
            ? stopAi.maxHeartRate
            : ((preAi != null) ? preAi.maxHeartRate : null);
        var hrStats = resolveSessionHrStats(fitAvgHr, fitMaxHr, mAvgHrSum, mAvgHrCount, mMaxHr);
        mSavedSummaryAvgHr = hrStats[0];
        mSavedSummaryMaxHr = hrStats[1];

        var rawAsc = (stopAi != null && stopAi.totalAscent != null)
            ? stopAi.totalAscent
            : ((preAi != null) ? preAi.totalAscent : null);
        var rawDesc = (stopAi != null && stopAi.totalDescent != null)
            ? stopAi.totalDescent
            : ((preAi != null) ? preAi.totalDescent : null);
        mSavedSummaryAscentM = (rawAsc != null && (rawAsc as Numeric).toFloat() >= 0.0f)
            ? Fmt.round((rawAsc as Numeric).toFloat())
            : -1;
        mSavedSummaryDescentM = (rawDesc != null && (rawDesc as Numeric).toFloat() >= 0.0f)
            ? Fmt.round((rawDesc as Numeric).toFloat())
            : -1;

        var rawTe = (ai != null && ai.trainingEffect != null)
            ? ai.trainingEffect
            : ((preAi != null) ? preAi.trainingEffect : null);
        mSavedSummaryTe = (rawTe != null) ? (rawTe as Float) : -1.0f;

        if (mSession != null) {
            try {
                mSession.save();
            } catch (e) {
            }
            mSession = null;
        }

        // Re-check post-save native Firstbeat Training Effect and Recovery Time hours
        var postAi = Activity.getActivityInfo();
        if (postAi != null && postAi.trainingEffect != null && (postAi.trainingEffect as Float) > mSavedSummaryTe) {
            mSavedSummaryTe = postAi.trainingEffect as Float;
        }
        mSavedSummaryRecHrs = -1;
        try {
            var ami = ActivityMonitor.getInfo();
            if (ami != null && (ami has :timeToRecovery) && ami.timeToRecovery != null) {
                mSavedSummaryRecHrs = ami.timeToRecovery as Number;
            }
        } catch (e) {
        }

        mFitStepsField = null;
        mFitHrvField = null;
        stepTracker.onPause();
        mSummaryPage = SUMMARY_TOTALS;
        mPhase = PHASE_SAVED;
        // Shut down GPS, BLE scanning, ANT+, R-R listener, and 1-Hz timer immediately once saved!
        shutdownRuntimeHardware();
        // Schedule one lightweight non-repeating 2.5s check to catch Firstbeat's asynchronous post-save
        // commit to ActivityMonitor.Info.timeToRecovery without keeping any radios or repeating timers on.
        try {
            mPostSaveTimer.start(method(:onPostSaveSettle), POST_SAVE_SETTLE_DELAY_MS, false);
            mPostSaveTimerRunning = true;
        } catch (eTimer) {
            mPostSaveTimerRunning = false;
        }
        WatchUi.requestUpdate();
    }

    public function onPostSaveSettle() as Void {
        mPostSaveTimerRunning = false;
        if (mPhase != PHASE_SAVED) {
            return;
        }
        try {
            var ami = ActivityMonitor.getInfo();
            if (ami != null && (ami has :timeToRecovery) && ami.timeToRecovery != null) {
                var updatedRec = ami.timeToRecovery as Number;
                if (updatedRec != mSavedSummaryRecHrs) {
                    mSavedSummaryRecHrs = updatedRec;
                    WatchUi.requestUpdate();
                }
            }
        } catch (e) {
        }
    }

    public function discardSession() as Void {
        if (mSession != null) {
            try {
                if (mSession.isRecording()) {
                    mSession.stop();
                }
                mSession.discard();
            } catch (e) {
            }
            mSession = null;
        }
        mFitStepsField = null;
        mFitHrvField = null;
        returnToLobby();
    }

    public function returnToLobby() as Void {
        var wasSavedShutdown = !mServicesRunning;
        zones.reset();
        hrSeries.reset();
        elevSeries.reset();
        stepTracker.reset();
        mActiveSeconds = 0;
        mArmWristStartAtMs = null;
        mLapBannerAtMs = null;
        mGpsQuality = Position.QUALITY_NOT_AVAILABLE;
        mOnboardSuppressionBlocked = false;
        mPhase = PHASE_LOBBY;
        mPage = PAGE_HR_TREND;
        stopPostSaveTimer();
        hrm.resetForLobby();
        if (wasSavedShutdown) {
            startAppServices();
        } else {
            syncOnboardOpticalHrState(System.getTimer());
            syncBeatIntervalListener();
        }
        WatchUi.requestUpdate();
    }

    // --- Telemetry Getters for Rendering ---

    public function activityInfo() as Activity.Info? {
        return Activity.getActivityInfo();
    }

    // Single-source-of-truth live BPM matching Garmin's native ActivityRecording .FIT stream.
    public function effectiveHeartRate() as Number? {
        var ai = activityInfo();
        if (ai != null && ai.currentHeartRate != null && (ai.currentHeartRate as Number) > 0) {
            return ai.currentHeartRate;
        }
        if (mSystemHr != null && (mSystemHr as Number) > 0) {
            return mSystemHr;
        }
        var strap = hrm.strapBpm();
        if (strap != null && strap > 0) {
            return strap;
        }
        return null;
    }

    public function systemHeartRate() as Number? {
        var ai = activityInfo();
        if (ai != null && ai.currentHeartRate != null && (ai.currentHeartRate as Number) > 0) {
            return ai.currentHeartRate;
        }
        return mSystemHr;
    }

    // Resolves [avgHr, maxHr] strictly favoring Garmin's native .FIT session values whenever
    // non-zero so on-watch summary numbers match Garmin Connect 1-to-1.
    public static function resolveSessionHrStats(
        fitAvgHr as Number?,
        fitMaxHr as Number?,
        fallbackAvgSum as Number,
        fallbackAvgCount as Number,
        fallbackMaxHr as Number
    ) as Array<Number> {
        var avg = 0;
        if (fitAvgHr != null && (fitAvgHr as Number) > 0) {
            avg = fitAvgHr as Number;
        } else if (fallbackAvgCount > 0) {
            avg = Fmt.round(fallbackAvgSum.toFloat() / fallbackAvgCount.toFloat());
        }

        var mx = 0;
        if (fitMaxHr != null && (fitMaxHr as Number) > 0) {
            mx = fitMaxHr as Number;
        } else if (fallbackMaxHr > 0) {
            mx = fallbackMaxHr;
        }
        return [avg, mx] as Array<Number>;
    }

    public function averageHeartRateValue() as Number {
        var ai = activityInfo();
        var fitAvg = (ai != null) ? ai.averageHeartRate : null;
        return resolveSessionHrStats(fitAvg, null, mAvgHrSum, mAvgHrCount, mMaxHr)[0];
    }

    public function maxHeartRateValue() as Number {
        var ai = activityInfo();
        var fitMax = (ai != null) ? ai.maxHeartRate : null;
        return resolveSessionHrStats(null, fitMax, mAvgHrSum, mAvgHrCount, mMaxHr)[1];
    }

    // Strictly returns null ("--") whenever Garmin's Activity.Info.elapsedDistance is null (never fake 0!).
    public function liveDistanceMeters() as Float? {
        var ai = activityInfo();
        if (ai != null && ai.elapsedDistance != null && (ai.elapsedDistance as Float) >= 0.0f) {
            return ai.elapsedDistance as Float;
        }
        return null;
    }

    // Strictly returns null ("--") whenever Garmin's Activity.Info.calories is null (never fake 0!).
    public function liveCaloriesValue() as Number? {
        var ai = activityInfo();
        if (ai != null && ai.calories != null && (ai.calories as Number) >= 0) {
            return ai.calories as Number;
        }
        return null;
    }

    public function gpsQuality() as Position.Quality {
        return mGpsQuality;
    }

    public function solarInfo() as Dictionary? {
        return mSolarCache;
    }

    public function isLapBannerActive() as Boolean {
        return mLapBannerAtMs != null
            && Fmt.elapsedMs(System.getTimer(), mLapBannerAtMs) <= 3000;
    }

    public function lapCount() as Number {
        return mLapCount;
    }

    public function activeSeconds() as Number {
        return mActiveSeconds;
    }

    public function savedSummary() as Dictionary {
        return {
            :distM => mSavedSummaryDistM,
            :timerMs => mSavedSummaryTimerMs,
            :avgSpd => mSavedSummaryAvgSpd,
            :steps => mSavedSummarySteps,
            :calories => mSavedSummaryCalories,
            :avgHr => mSavedSummaryAvgHr,
            :maxHr => mSavedSummaryMaxHr,
            :ascentM => mSavedSummaryAscentM,
            :descentM => mSavedSummaryDescentM,
            :te => mSavedSummaryTe,
            :recHrs => mSavedSummaryRecHrs
        };
    }
}
