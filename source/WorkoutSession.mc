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

// Coordinates Walk vs. Hike ActivityRecording sessions, 1-Hz sampling, HRM status,
// personal HR zones, full-activity HR & elevation time series, activity steps,
// GPS lock, solar/sunset telemetry, and FitContributor developer fields.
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
    public static const PAGE_RESP_HRV = 6;       // Page 7: Live Respiration, Steps:Breath & Beat-to-Beat HRV / DFA a1
    public static const PAGE_HILL_IMPACT = 7;    // Page 8: Unified Hill & Effort Impact (Grade/Cost + HR/BR/HRV Surge)
    public static const PAGE_COUNT = 8;

    public static const SUMMARY_TOTALS = 0;        // AAR Page 1: Distance, Time, Avg Pace & Steps
    public static const SUMMARY_LOAD_RATIO = 1;    // AAR Page 2: Acute:Chronic Load Ratio + 0.8..1.3 Gauge + Acute/Chronic
    public static const SUMMARY_LOAD_RECOVERY = 2; // AAR Page 3: Exercise Load, Training Effect, Recovery & Calories
    public static const SUMMARY_CARDIO_ELEV = 3;   // AAR Page 4: Avg HR, Max HR, Ascent & Descent
    public static const SUMMARY_PAGE_COUNT = 4;

    private const FIT_FIELD_STEPS_ID = 0;
    private const FIT_FIELD_STRAP_HR_ID = 1;
    private const FIT_FIELD_HRV_ID = 2;
    private const FIT_FIELD_RESP_ID = 3;

    public var hrm as HrmManager;
    public var zones as ZoneTracker;
    public var hrSeries as FullSeriesBuffer;
    public var elevSeries as FullSeriesBuffer;
    public var stepTracker as StepSegmentTracker;
    public var cardio as CardioRespEngine;
    public var loadEngine as LoadHistoryEngine;

    private var mUiTimer as Timer.Timer;
    private var mMode as Number = MODE_WALK;
    private var mPhase as Number = PHASE_LOBBY;
    private var mPage as Number = PAGE_HR_TREND;
    private var mSummaryPage as Number = SUMMARY_TOTALS;

    // Pre-start missing-strap warning gate: first press warns, second press confirms wrist HR.
    // Stored as nullable start timestamp (NEVER -1, because System.getTimer() is negative after 24.85d uptime!).
    private var mArmWristStartAtMs as Number? = null;

    private var mSession as ActivityRecording.Session? = null;
    private var mFitStepsField as FitContributor.Field? = null;
    private var mFitStrapHrField as FitContributor.Field? = null;
    private var mFitHrvField as FitContributor.Field? = null;
    private var mFitRespField as FitContributor.Field? = null;
    private var mHighRateListenerActive as Boolean = false;

    // Live GPS & Location state
    private var mGpsQuality as Position.Quality = Position.QUALITY_NOT_AVAILABLE;
    private var mLatDeg as Float? = null;
    private var mLonDeg as Float? = null;

    // Cached solar readout (recomputed once per minute)
    private var mSolarCache as Dictionary? = null;
    private var mSolarMinuteKey as Number = -1;

    // Live workout counters & summary snapshot
    private var mActiveSeconds as Number = 0;
    private var mSystemHr as Number? = null;
    private var mLastSystemHrMs as Number? = null;
    private var mAvgHrSum as Number = 0;
    private var mAvgHrCount as Number = 0;
    private var mMaxHr as Number = 0;
    private var mLapCount as Number = 0;
    private var mLapBannerAtMs as Number? = null;

    private var mSavedSummaryDistM as Float = 0.0f;
    private var mSavedSummaryTimerMs as Number = 0;
    private var mSavedSummaryAvgSpd as Float = 0.0f;
    private var mSavedSummarySteps as Number = 0;
    private var mSavedSummaryCalories as Number = 0;
    private var mSavedSummaryAvgHr as Number = 0;
    private var mSavedSummaryMaxHr as Number = 0;
    private var mSavedSummaryAscentM as Number = 0;
    private var mSavedSummaryDescentM as Number = 0;
    private var mSavedSummaryTe as Float = -1.0f;
    private var mSavedSummaryRecHrs as Number = -1;
    private var mSavedWorkoutLoad as Number = 0;
    private var mSavedAcuteLoad as Number = 0;
    private var mSavedChronicLoad as Number = 0;
    private var mSavedAcwr as Float = 1.0f;
    private var mSavedLoadStatus as Number = LoadHistoryEngine.STATUS_OPTIMAL;
    private var mSavedStrapPct as Number = 100;

    public function initialize() {
        hrm = new HrmManager();
        zones = new ZoneTracker(null);
        hrSeries = new FullSeriesBuffer();
        elevSeries = new FullSeriesBuffer();
        stepTracker = new StepSegmentTracker();
        cardio = new CardioRespEngine();
        loadEngine = new LoadHistoryEngine();
        hrm.attachCardioEngine(cardio);
        mUiTimer = new Timer.Timer();

        loadPreferences();
    }

    private function loadPreferences() as Void {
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

    public function startAppServices() as Void {
        try {
            Sensor.setEnabledSensors([Sensor.SENSOR_HEARTRATE]);
            Sensor.enableSensorEvents(method(:onSensorEvent));
        } catch (e) {
        }
        registerBeatIntervalListener();
        try {
            Position.enableLocationEvents(Position.LOCATION_CONTINUOUS, method(:onPositionEvent));
        } catch (e) {
        }
        hrm.startListening();
        mUiTimer.start(method(:onSecondTimer), 1000, true);
    }

    public function stopAppServices() as Void {
        mUiTimer.stop();
        if (mSession != null && mSession.isRecording()) {
            try {
                mSession.stop();
            } catch (e) {
            }
        }
        try {
            Sensor.enableSensorEvents(null);
        } catch (e) {
        }
        unregisterBeatIntervalListener();
        try {
            Position.enableLocationEvents(Position.LOCATION_DISABLE, method(:onPositionEvent));
        } catch (e) {
        }
        hrm.stopListening();
    }

    private function registerBeatIntervalListener() as Void {
        if (mHighRateListenerActive || !(Sensor has :registerSensorDataListener)) {
            return;
        }
        try {
            Sensor.registerSensorDataListener(method(:onHighRateSensorData), {
                :period => 1,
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
        if ((data has :heartRateData) && data.heartRateData != null) {
            var hrData = data.heartRateData as Sensor.HeartRateData;
            if ((hrData has :heartBeatIntervals) && hrData.heartBeatIntervals != null) {
                var bbi = hrData.heartBeatIntervals;
                if (bbi.size() > 0) {
                    cardio.onSystemRrIntervals(bbi, hrm.isConnected(), System.getTimer());
                }
            }
        }
    }

    public function onSensorEvent(info as Sensor.Info) as Void {
        if (info.heartRate != null && info.heartRate > 0) {
            mSystemHr = info.heartRate;
            mLastSystemHrMs = System.getTimer();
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
        var nowMs = System.getTimer();
        var ai = Activity.getActivityInfo();

        if (ai != null) {
            if (ai.currentHeartRate != null && ai.currentHeartRate > 0) {
                mSystemHr = ai.currentHeartRate;
                mLastSystemHrMs = nowMs;
            }
            if (ai.currentLocationAccuracy != null && ai.currentLocationAccuracy > mGpsQuality) {
                mGpsQuality = ai.currentLocationAccuracy;
            }
            if (mLatDeg == null && ai.currentLocation != null) {
                var deg = ai.currentLocation.toDegrees();
                if (deg.size() >= 2 && SolarHelper.validDeg(deg[0], deg[1])) {
                    mLatDeg = deg[0].toFloat();
                    mLonDeg = deg[1].toFloat();
                }
            }
        }

        // Also poll Sensor.getInfo() directly so Pre-Start Lobby immediately reflects Garmin's
        // native Sensor HR even before ActivityRecording.createSession() is started, and expire
        // stale samples after 6s so off-skin null readings never freeze on an old BPM.
        if (mLastSystemHrMs == null || Fmt.elapsedMs(nowMs, mLastSystemHrMs) > 1500) {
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
        hrm.onSecondTickWithHr(nowMs, isWorkoutActive || mPhase == PHASE_PAUSED, mSystemHr);
        if (hrm.consumeBeatListenerRefreshNeeded()) {
            unregisterBeatIntervalListener();
            registerBeatIntervalListener();
        }

        if (mArmWristStartAtMs != null && Fmt.elapsedMs(nowMs, mArmWristStartAtMs) > 10000) {
            mArmWristStartAtMs = null;
        }

        var effHr = effectiveHeartRate();
        var sysResp = readRawRespirationBrpm();
        var cadSpm = (ai != null && ai.currentCadence != null) ? ai.currentCadence : null;
        var curDistM = (ai != null) ? ai.elapsedDistance : null;
        var curAltM = (ai != null) ? ai.altitude : null;
        var curSpdMps = (ai != null) ? ai.currentSpeed : null;

        cardio.onSecondTick(
            nowMs,
            mPhase == PHASE_LOBBY,
            mPhase == PHASE_ACTIVE,
            hrm.isConnected(),
            effHr,
            sysResp,
            cadSpm,
            curDistM,
            curAltM,
            curSpdMps
        );

        if (mPhase == PHASE_ACTIVE) {
            mActiveSeconds += 1;
            var hr = effHr;
            var rawSteps = readRawDailySteps();
            var distM = curDistM;
            var altM = curAltM;

            var deltaDistM = stepTracker.onActiveTick(rawSteps, distM, altM, mActiveSeconds);
            zones.recordTick(hr, 1, deltaDistM);
            loadEngine.recordActiveSecond(hr, hrm.isConnected(), cardio.slopeMultiplier());
            hrSeries.pushSecond(hr);
            elevSeries.pushSecond((altM != null) ? Fmt.round(altM) : null);

            if (hr != null && hr > 0) {
                mAvgHrSum += hr;
                mAvgHrCount += 1;
                if (hr > mMaxHr) {
                    mMaxHr = hr;
                }
            }

            // Write live FIT developer fields
            if (mFitStepsField != null) {
                try {
                    mFitStepsField.setData(stepTracker.totalSteps());
                } catch (e) {
                }
            }
            var strapOnly = hrm.strapBpm();
            if (mFitStrapHrField != null && strapOnly != null) {
                try {
                    mFitStrapHrField.setData(strapOnly);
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
            var liveBr = cardio.breathingRateBrpm();
            if (mFitRespField != null && liveBr != null) {
                try {
                    mFitRespField.setData(liveBr);
                } catch (e) {
                }
            }
        }

        refreshSolarIfNeeded();
        WatchUi.requestUpdate();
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

    private function readRawRespirationBrpm() as Number? {
        try {
            var ami = ActivityMonitor.getInfo();
            if (ami != null && (ami has :respirationRate) && ami.respirationRate != null) {
                return ami.respirationRate;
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

    // Handles pressing START in the Pre-Start Lobby:
    //   - If HRM 600 is connected: starts recording immediately.
    //   - If HRM 600 is NOT connected: first press vibrates and arms a 10s confirmation
    //     banner ("NO HRM STRAP — Press START again for Wrist HR, or Tap Top to Reconnect").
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
        var zThresh = zones.thresholds();
        cardio.resetForNewWorkout(zThresh[0], zThresh[5]);
        loadEngine.resetForNewWorkout(zThresh[0], zThresh[5]);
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
        var initDist = (ai != null) ? ai.elapsedDistance : 0.0f;
        stepTracker.onStartOrResume(readRawDailySteps(), initDist);
        mPhase = PHASE_ACTIVE;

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
        mFitStrapHrField = null;
        mFitHrvField = null;
        mFitRespField = null;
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
            mFitStrapHrField = session.createField(
                WatchUi.loadResource(Rez.Strings.FitStrapHrLabel) as String,
                FIT_FIELD_STRAP_HR_ID,
                FitContributor.DATA_TYPE_UINT8,
                {
                    :mesgType => FitContributor.MESG_TYPE_RECORD,
                    :units => WatchUi.loadResource(Rez.Strings.FitStrapHrUnits) as String
                }
            );
        } catch (e) {
            mFitStrapHrField = null;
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
        try {
            mFitRespField = session.createField(
                WatchUi.loadResource(Rez.Strings.FitRespLabel) as String,
                FIT_FIELD_RESP_ID,
                FitContributor.DATA_TYPE_UINT8,
                {
                    :mesgType => FitContributor.MESG_TYPE_RECORD,
                    :units => WatchUi.loadResource(Rez.Strings.FitRespUnits) as String
                }
            );
        } catch (e) {
            mFitRespField = null;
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
        mSavedSummarySteps = stepTracker.totalSteps();

        if (mFitStepsField != null) {
            try {
                mFitStepsField.setData(mSavedSummarySteps);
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
        mSavedSummaryDistM = (rawDist != null) ? (rawDist as Float) : 0.0f;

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
        } else if (durSec > 0 && mSavedSummaryDistM > 0.0f) {
            mSavedSummaryAvgSpd = mSavedSummaryDistM / durSec.toFloat();
        } else {
            mSavedSummaryAvgSpd = 0.0f;
        }

        var rawCal = (stopAi != null && stopAi.calories != null)
            ? stopAi.calories
            : ((preAi != null) ? preAi.calories : null);
        mSavedSummaryCalories = (rawCal != null) ? (rawCal as Number) : 0;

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
        mSavedSummaryAscentM = (rawAsc != null) ? Fmt.round((rawAsc as Numeric).toFloat()) : 0;
        mSavedSummaryDescentM = (rawDesc != null) ? Fmt.round((rawDesc as Numeric).toFloat()) : 0;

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

        // Re-check post-save Firstbeat Training Effect and Recovery Time hours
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

        var loadRep = loadEngine.finalizeAndRecordWorkout(
            Time.now().value(),
            System.getClockTime().timeZoneOffset,
            (mSavedSummaryTe >= 0.0f) ? mSavedSummaryTe : null,
            durSec,
            true
        );
        mSavedWorkoutLoad = loadRep[:workoutLoad] as Number;
        mSavedAcuteLoad = loadRep[:acuteLoad] as Number;
        mSavedChronicLoad = loadRep[:chronicLoad] as Number;
        mSavedAcwr = loadRep[:acwr] as Float;
        mSavedLoadStatus = loadRep[:status] as Number;
        mSavedStrapPct = loadRep[:strapPct] as Number;

        mFitStepsField = null;
        mFitStrapHrField = null;
        mFitHrvField = null;
        mFitRespField = null;
        stepTracker.onPause();
        mSummaryPage = SUMMARY_TOTALS;
        mPhase = PHASE_SAVED;
        WatchUi.requestUpdate();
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
        mFitStrapHrField = null;
        mFitHrvField = null;
        mFitRespField = null;
        returnToLobby();
    }

    public function returnToLobby() as Void {
        zones.reset();
        hrSeries.reset();
        elevSeries.reset();
        stepTracker.reset();
        mActiveSeconds = 0;
        mArmWristStartAtMs = null;
        mLapBannerAtMs = null;
        mPhase = PHASE_LOBBY;
        mPage = PAGE_HR_TREND;
        WatchUi.requestUpdate();
    }

    // --- Telemetry Getters for Rendering ---

    public function activityInfo() as Activity.Info? {
        return Activity.getActivityInfo();
    }

    // Single-source-of-truth live BPM matching Garmin's native ActivityRecording .FIT stream.
    // Falls back to HrmManager's direct packet BPM only in unit-test environments without Activity.Info.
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

    public function liveCaloriesValue() as Number? {
        var ai = activityInfo();
        if (ai != null && ai.calories != null && (ai.calories as Number) >= 0) {
            return ai.calories as Number;
        }
        return (mPhase == PHASE_ACTIVE || mPhase == PHASE_PAUSED) ? 0 : null;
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
            :recHrs => mSavedSummaryRecHrs,
            :workoutLoad => mSavedWorkoutLoad,
            :acuteLoad => mSavedAcuteLoad,
            :chronicLoad => mSavedChronicLoad,
            :acwr => mSavedAcwr,
            :loadStatus => mSavedLoadStatus,
            :strapPct => mSavedStrapPct
        };
    }
}
