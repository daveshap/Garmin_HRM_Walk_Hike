import Toybox.Activity;
import Toybox.Lang;
import Toybox.Test;

(:test)
function exerciseLoadScalesRealisticallyFromModerateWalkToSteepHike(logger as Test.Logger) as Boolean {
    var eng = new LoadHistoryEngine();

    // 1. 45-minute moderate walk (HR ~108 bpm, Z1 floor 100, Max HR 186, flat 1.0x slope)
    eng.resetForNewWorkout(100, 186);
    for (var s = 0; s < 2700; s++) {
        eng.recordActiveSecond(108, true, 1.0f);
    }
    var walkLoad = eng.liveExerciseLoad(2.1f);
    Test.assertEqual(walkLoad >= 28 && walkLoad <= 65, true);
    Test.assertEqual(eng.strapLockPercent(), 100);

    // 2. 60-minute brisk uphill Zone 3 hike (HR ~144 bpm, +15% grade 2.5x slope, TE 3.4)
    eng.resetForNewWorkout(100, 186);
    for (var k = 0; k < 3600; k++) {
        eng.recordActiveSecond(144, (k < 3240), 2.5f);
    }
    var hikeLoad = eng.liveExerciseLoad(3.4f);
    Test.assertEqual(hikeLoad >= 115 && hikeLoad <= 185, true);
    Test.assertEqual(hikeLoad > walkLoad * 2, true);
    Test.assertEqual(eng.strapLockPercent(), 90);

    return true;
}

(:test)
function acuteChronicLoadRatioClassifiesOptimalHighLowAndColdStartSafely(logger as Test.Logger) as Boolean {
    // 1. Steady 28-day routine (~50 load/day -> ~350/wk) + normal 60-load walk today -> OPTIMAL (0.80..1.30)
    var steady = new Array<Number>[28];
    for (var i = 0; i < 27; i++) {
        steady[i] = (i % 2 == 0) ? 65 : 35; // avg 50/day
    }
    steady[27] = 60;
    var repOpt = LoadHistoryEngine.computeAcwrReport(60, steady, 100);
    var acwrOpt = repOpt[:acwr] as Float;
    Test.assertEqual(acwrOpt >= 0.85f && acwrOpt <= 1.25f, true);
    Test.assertEqual(repOpt[:status] as Number, LoadHistoryEngine.STATUS_OPTIMAL);

    // 2. Sudden heavy 3-day alpine volume spike after moderate month -> HIGH / OVERREACH (> 1.30)
    var spike = new Array<Number>[28];
    for (var j = 0; j < 25; j++) {
        spike[j] = 35;
    }
    spike[25] = 190;
    spike[26] = 210;
    spike[27] = 240;
    var repHigh = LoadHistoryEngine.computeAcwrReport(240, spike, 98);
    var acwrHigh = repHigh[:acwr] as Float;
    Test.assertEqual(acwrHigh > 1.35f, true);
    var stHigh = repHigh[:status] as Number;
    Test.assertEqual(stHigh == LoadHistoryEngine.STATUS_HIGH || stHigh == LoadHistoryEngine.STATUS_OVERREACH, true);

    // 3. Recovery taper week after heavy training block -> LOW (< 0.80)
    var taper = new Array<Number>[28];
    for (var m = 0; m < 21; m++) {
        taper[m] = 95;
    }
    for (var n = 21; n < 28; n++) {
        taper[n] = 12;
    }
    var repLow = LoadHistoryEngine.computeAcwrReport(12, taper, 100);
    Test.assertEqual((repLow[:acwr] as Float) < 0.80f, true);
    Test.assertEqual(repLow[:status] as Number, LoadHistoryEngine.STATUS_LOW);

    // 4. Cold-start first workout on unseeded watch MUST NOT throw a bogus 3.6x divide-by-near-zero spike
    var cold = new Array<Number>[28];
    for (var c = 0; c < 27; c++) { cold[c] = 0; }
    cold[27] = 72;
    var repCold = LoadHistoryEngine.computeAcwrReport(72, cold, 100);
    var acwrCold = repCold[:acwr] as Float;
    Test.assertEqual(acwrCold >= 0.80f && acwrCold <= 1.45f, true);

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

    // 2. Saved After-Action Report 4-page carousel wraps cleanly forward and backward
    Test.assertEqual(WorkoutSession.SUMMARY_PAGE_COUNT, 4);
    sess.setSummaryPage(WorkoutSession.SUMMARY_TOTALS);
    Test.assertEqual(sess.summaryPage(), 0);
    sess.nextSummaryPage();
    Test.assertEqual(sess.summaryPage(), WorkoutSession.SUMMARY_LOAD_RATIO);
    sess.nextSummaryPage();
    Test.assertEqual(sess.summaryPage(), WorkoutSession.SUMMARY_LOAD_RECOVERY);
    sess.nextSummaryPage();
    Test.assertEqual(sess.summaryPage(), WorkoutSession.SUMMARY_CARDIO_ELEV);
    sess.nextSummaryPage();
    Test.assertEqual(sess.summaryPage(), WorkoutSession.SUMMARY_TOTALS);
    sess.prevSummaryPage();
    Test.assertEqual(sess.summaryPage(), WorkoutSession.SUMMARY_CARDIO_ELEV);

    return true;
}
