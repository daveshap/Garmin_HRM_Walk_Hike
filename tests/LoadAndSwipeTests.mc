import Toybox.Lang;
import Toybox.Test;

(:test)
function sessionHrStatsStrictlyMatchRecordedFitSessionValues(logger as Test.Logger) as Boolean {
    // When Garmin's .FIT session provides averageHeartRate (109) and maxHeartRate (124),
    // resolveSessionHrStats MUST return [109, 124] even if fallbackMaxHr saw a higher local sample (139).
    var fitBacked = WorkoutSession.resolveSessionHrStats(109, 124, 11500, 100, 139);
    Test.assertEqual(fitBacked[0], 109);
    Test.assertEqual(fitBacked[1], 124);

    // When .FIT session HR is null (e.g., unit-test harness without ActivityRecording), falls back cleanly.
    var fallbackOnly = WorkoutSession.resolveSessionHrStats(null, null, 11000, 100, 128);
    Test.assertEqual(fallbackOnly[0], 110);
    Test.assertEqual(fallbackOnly[1], 128);

    return true;
}

(:test)
function nativeTrainingEffectBandsAndNullPlaceholdersHold(logger as Test.Logger) as Boolean {
    Test.assertEqual(WorkoutSession.teBenefitLabel(-1.0f).equals("UNAVAILABLE"), true);
    Test.assertEqual(WorkoutSession.teBenefitLabel(0.5f).equals("RECOVERY"), true);
    Test.assertEqual(WorkoutSession.teBenefitLabel(1.6f).equals("MINOR"), true);
    Test.assertEqual(WorkoutSession.teBenefitLabel(2.4f).equals("MAINTAINING"), true);
    Test.assertEqual(WorkoutSession.teBenefitLabel(3.5f).equals("IMPROVING"), true);
    Test.assertEqual(WorkoutSession.teBenefitLabel(4.4f).equals("HIGH IMPACT"), true);
    Test.assertEqual(WorkoutSession.teBenefitLabel(5.0f).equals("OVERREACH"), true);

    // Before an active session provides real Activity.Info.calories, liveCaloriesValue() MUST be null ("--"), NEVER fake 0
    var sess = new WorkoutSession();
    Test.assert(sess.liveCaloriesValue() == null);

    // Saved summary defaults unavailable fields to null / -1 ("--"), NEVER fake 0
    var initSum = sess.savedSummary();
    Test.assert(initSum[:distM] == null);
    Test.assert(initSum[:steps] == null);
    Test.assertEqual(initSum[:calories] as Number, -1);
    Test.assertEqual(initSum[:ascentM] as Number, -1);
    Test.assertEqual(initSum[:descentM] as Number, -1);
    Test.assertEqual((initSum[:te] as Float) < 0.0f, true);
    Test.assertEqual(initSum[:recHrs] as Number, -1);

    return true;
}

(:test)
function touchPageStepperNavigatesAllWorkoutAndSavedSummaryPagesBidirectionally(logger as Test.Logger) as Boolean {
    var sess = new WorkoutSession();
    var del = new WalkHikeDelegate(sess);

    // 1. Lobby swipe toggles WALK <-> HIKE
    sess.setMode(WorkoutSession.MODE_WALK);
    Test.assertEqual(del.stepPageByDirection(1), true);
    Test.assertEqual(sess.mode(), WorkoutSession.MODE_HIKE);
    Test.assertEqual(del.stepPageByDirection(-1), true);
    Test.assertEqual(sess.mode(), WorkoutSession.MODE_WALK);

    // 2. Active 8-page workout rotation works identically across Walk and Hike
    Test.assertEqual(WorkoutSession.PAGE_COUNT, 8);
    sess.setPage(WorkoutSession.PAGE_RESP_HRV);
    Test.assertEqual(sess.page(), 6);
    sess.nextPage();
    Test.assertEqual(sess.page(), WorkoutSession.PAGE_HILL_IMPACT);

    // 3. Saved After-Action Report 3-page native-only carousel wraps cleanly forward and backward
    Test.assertEqual(WorkoutSession.SUMMARY_PAGE_COUNT, 3);
    sess.setSummaryPage(WorkoutSession.SUMMARY_TOTALS);
    Test.assertEqual(sess.summaryPage(), 0);
    sess.nextSummaryPage();
    Test.assertEqual(sess.summaryPage(), WorkoutSession.SUMMARY_EFFORT);
    sess.nextSummaryPage();
    Test.assertEqual(sess.summaryPage(), WorkoutSession.SUMMARY_CARDIO_ELEV);
    sess.nextSummaryPage();
    Test.assertEqual(sess.summaryPage(), WorkoutSession.SUMMARY_TOTALS);
    sess.prevSummaryPage();
    Test.assertEqual(sess.summaryPage(), WorkoutSession.SUMMARY_CARDIO_ELEV);

    return true;
}

(:test)
function amoledDisplayModeThrottleAndSavedPhaseHardwareShutdown(logger as Test.Logger) as Boolean {
    // 1. DISPLAY_OFF never schedules screen redraws (0 Hz UI redraws while screen off)
    Test.assertEqual(
        WorkoutSession.shouldRequestDisplayUpdate(WorkoutSession.DISPLAY_OFF, 5, WorkoutSession.DISPLAY_HIGH_POWER, true),
        false
    );

    // 2. DISPLAY_LOW_POWER redraws immediately on entry into AOD, throttles to 0.2 Hz (every 5s),
    //    and wakes immediately on HRM state change
    Test.assertEqual(
        WorkoutSession.shouldRequestDisplayUpdate(WorkoutSession.DISPLAY_LOW_POWER, 1, WorkoutSession.DISPLAY_HIGH_POWER, false),
        true
    );
    Test.assertEqual(
        WorkoutSession.shouldRequestDisplayUpdate(WorkoutSession.DISPLAY_LOW_POWER, 2, WorkoutSession.DISPLAY_LOW_POWER, false),
        false
    );
    Test.assertEqual(
        WorkoutSession.shouldRequestDisplayUpdate(WorkoutSession.DISPLAY_LOW_POWER, 4, WorkoutSession.DISPLAY_LOW_POWER, false),
        false
    );
    Test.assertEqual(
        WorkoutSession.shouldRequestDisplayUpdate(WorkoutSession.DISPLAY_LOW_POWER, 5, WorkoutSession.DISPLAY_LOW_POWER, false),
        true
    );
    Test.assertEqual(
        WorkoutSession.shouldRequestDisplayUpdate(WorkoutSession.DISPLAY_LOW_POWER, 3, WorkoutSession.DISPLAY_LOW_POWER, true),
        true
    );

    // 3. DISPLAY_HIGH_POWER updates at responsive 1 Hz
    Test.assertEqual(
        WorkoutSession.shouldRequestDisplayUpdate(WorkoutSession.DISPLAY_HIGH_POWER, 2, WorkoutSession.DISPLAY_HIGH_POWER, false),
        true
    );

    // 4. Lifecycle hardware shutdown in PHASE_SAVED and clean re-enable on returnToLobby() / teardown on stopAppServices()
    var sess = new WorkoutSession();
    sess.startAppServices();
    Test.assertEqual(sess.areRuntimeServicesActive(), true);
    Test.assertEqual(sess.isGpsHardwareEnabled(), true);
    Test.assertEqual(sess.isBeatIntervalListenerActive(), false); // R-R listener strictly OFF in Lobby!
    Test.assertEqual(sess.hrm.isRadioActive(), true);

    sess.saveSession();
    Test.assertEqual(sess.phase(), WorkoutSession.PHASE_SAVED);
    Test.assertEqual(sess.areRuntimeServicesActive(), false);
    Test.assertEqual(sess.isGpsHardwareEnabled(), false);
    Test.assertEqual(sess.isBeatIntervalListenerActive(), false);
    Test.assertEqual(sess.hrm.isRadioActive(), false);
    Test.assertEqual(sess.hrm.isBleScanning(), false);
    Test.assertEqual(sess.hrm.isAntSearchActive(), false);
    Test.assertEqual(sess.isPostSaveSettlePending(), true);

    sess.onPostSaveSettle();
    Test.assertEqual(sess.isPostSaveSettlePending(), false);

    sess.returnToLobby();
    Test.assertEqual(sess.phase(), WorkoutSession.PHASE_LOBBY);
    Test.assertEqual(sess.areRuntimeServicesActive(), true);
    Test.assertEqual(sess.isGpsHardwareEnabled(), true);
    Test.assertEqual(sess.isBeatIntervalListenerActive(), false);
    Test.assertEqual(sess.hrm.isRadioActive(), true);

    sess.stopAppServices();
    Test.assertEqual(sess.areRuntimeServicesActive(), false);
    Test.assertEqual(sess.isGpsHardwareEnabled(), false);
    Test.assertEqual(sess.isBeatIntervalListenerActive(), false);
    Test.assertEqual(sess.hrm.isRadioActive(), false);
    Test.assertEqual(sess.isPostSaveSettlePending(), false);

    return true;
}

(:test)
function onboardOpticalHrSuppressesWhenStrapLocksRestoresOnDropAndWatchdogProtectsStream(logger as Test.Logger) as Boolean {
    var sess = new WorkoutSession();
    sess.startAppServices();

    // 1. In Lobby before strap locks: onboard HR is NOT suppressed so initial acquisition is untouched
    Test.assertEqual(sess.isOnboardOpticalHrSuppressed(), false);

    // 2. Strap locks at t = 5000ms with fresh native HR -> onboard optical HR is explicitly suppressed!
    sess.setSystemHrSampleForTest(78, 5000);
    sess.hrm.onExternalHrPacket(78, "BLE", 0, 5000);
    sess.syncOnboardOpticalHrState(5000);
    Test.assertEqual(sess.hrm.isConnected(), true);
    Test.assertEqual(sess.isOnboardOpticalHrSuppressed(), true);

    // 3. Steady 1-Hz HR samples keep onboard OHR suppressed throughout the workout
    sess.setSystemHrSampleForTest(112, 12000);
    sess.hrm.onSecondTickWithHr(12000, true, 112);
    sess.syncOnboardOpticalHrState(12000);
    Test.assertEqual(sess.isOnboardOpticalHrSuppressed(), true);

    // 4. Genuine mid-workout strap drop (>55s without beacon) automatically restores onboard wrist OHR fallback
    sess.setSystemHrSampleForTest(115, 72000);
    sess.hrm.onSecondTickWithHr(72000, true, 115);
    sess.syncOnboardOpticalHrState(72000);
    Test.assertEqual(sess.hrm.state(), HrmManager.STATE_DROPPED);
    Test.assertEqual(sess.isOnboardOpticalHrSuppressed(), false);

    // 5. Strap recovery re-suppresses onboard wrist OHR again
    sess.hrm.onExternalHrPacket(118, "BLE", 0, 73000);
    sess.hrm.onExternalHrPacket(119, "BLE", 0, 73800);
    sess.setSystemHrSampleForTest(119, 73800);
    sess.syncOnboardOpticalHrState(73800);
    Test.assertEqual(sess.hrm.isConnected(), true);
    Test.assertEqual(sess.isOnboardOpticalHrSuppressed(), true);

    // 6. Safety Watchdog test: if native HR immediately stalls >= 3.5s right after suppressing onboard OHR,
    //    the watchdog restores onboard OHR well before the 8.0s drop window and latches safe mode
    sess.returnToLobby();
    var sess2 = new WorkoutSession();
    sess2.startAppServices();
    sess2.setSystemHrSampleForTest(74, 1000);
    sess2.hrm.onExternalHrPacket(74, "BLE", 0, 1000);
    sess2.syncOnboardOpticalHrState(1000);
    Test.assertEqual(sess2.isOnboardOpticalHrSuppressed(), true);

    // Simulate zero new native HR samples arriving by t = 4800ms (3.8s stale >= 3.5s watchdog)
    sess2.syncOnboardOpticalHrState(4800);
    Test.assertEqual(sess2.isOnboardOpticalHrSuppressed(), false);

    sess.stopAppServices();
    sess2.stopAppServices();
    return true;
}
