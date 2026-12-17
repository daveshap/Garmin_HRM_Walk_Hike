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
