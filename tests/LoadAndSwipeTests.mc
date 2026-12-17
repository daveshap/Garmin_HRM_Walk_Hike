import Toybox.Activity;
import Toybox.Lang;
import Toybox.Test;

(:test)
function exerciseLoadScalesRealisticallyFromModerateWalkToSteepHike(logger as Test.Logger) as Boolean {
    var eng = new LoadHistoryEngine();

    // 0a. 1-mile neighborhood walk (~18.5 min = 1110s, chest-strap HR ~110 bpm, flat 1.0x):
    //     MUST match Garmin Firstbeat's real-world Exercise Load (~8), NEVER 15+!
    eng.resetForNewWorkout(100, 186);
    for (var w = 0; w < 1110; w++) {
        eng.recordActiveSecond(110, true, 1.0f);
    }
    var oneMilePureLoad = eng.liveExerciseLoad(null);
    var oneMileBlendedLoad = eng.liveExerciseLoad(1.30f);
    Test.assertEqual(oneMilePureLoad >= 6 && oneMilePureLoad <= 10, true);
    Test.assertEqual(oneMileBlendedLoad >= 6 && oneMileBlendedLoad <= 10, true);

    // 0b. 30-minute morning walk (1800s @ 113 bpm, TE ~1.6, Chronic baseline ~100):
    //     MUST match Garmin Firstbeat's real-world Exercise Load (~12), NEVER 25!
    eng.resetForNewWorkout(100, 186);
    for (var m = 0; m < 1800; m++) {
        eng.recordActiveSecond(113, true, 1.0f);
    }
    var morningPureLoad = eng.liveExerciseLoad(null);
    var morningBlendedLoad = LoadHistoryEngine.computeBlendedWorkoutLoadWithBaseline(
        morningPureLoad.toFloat(), 1.60f, 1800, 100.0f
    );
    Test.assertEqual(morningPureLoad >= 10 && morningPureLoad <= 15, true);
    Test.assertEqual(morningBlendedLoad >= 10 && morningBlendedLoad <= 15, true);

    // 0c. Degraded low-HR 1-mile stroll (18 min @ 88 bpm, TE 0.6) -> ~2 Exercise Load
    eng.resetForNewWorkout(100, 186);
    for (var d = 0; d < 1080; d++) {
        eng.recordActiveSecond(88, false, 1.0f);
    }
    var lowHrLoad = eng.liveExerciseLoad(0.6f);
    Test.assertEqual(lowHrLoad >= 1 && lowHrLoad <= 4, true);

    // 1. 45-minute brisk Zone 2 fitness walk (HR ~122 bpm, flat 1.0x slope, TE 2.1) -> ~18..28
    eng.resetForNewWorkout(100, 186);
    for (var s = 0; s < 2700; s++) {
        eng.recordActiveSecond(122, true, 1.0f);
    }
    var walkLoad = eng.liveExerciseLoad(2.1f);
    Test.assertEqual(walkLoad >= 17 && walkLoad <= 30, true);
    Test.assertEqual(eng.strapLockPercent(), 100);

    // 2. 60-minute brisk uphill Zone 3 hike (HR ~144 bpm, +15% grade 2.5x slope, TE 3.4) -> ~125..160
    eng.resetForNewWorkout(100, 186);
    for (var k = 0; k < 3600; k++) {
        eng.recordActiveSecond(144, (k < 3240), 2.5f);
    }
    var hikeLoad = eng.liveExerciseLoad(3.4f);
    Test.assertEqual(hikeLoad >= 115 && hikeLoad <= 165, true);
    Test.assertEqual(hikeLoad > walkLoad * 3, true);
    Test.assertEqual(eng.strapLockPercent(), 90);

    return true;
}

(:test)
function tenDayAcuteDecayAddsTodayAtOneToOneWeightAndMatchesGarminRatio(logger as Test.Logger) as Boolean {
    // Baseline ~100/wk (~14/day for days 0..20, slightly more active recent week + today's 12-load walk):
    var baseDays = new Array<Number>[28];
    for (var i = 0; i < 21; i++) {
        baseDays[i] = (i % 2 == 0) ? 16 : 12; // avg 14/day = 98/wk
    }
    for (var j = 21; j < 27; j++) {
        baseDays[j] = 18; // ~126/wk recent week
    }
    baseDays[27] = 0;
    var beforeToday = LoadHistoryEngine.computeAcwrReport(0, baseDays, 100);

    // Adding today's 12-load walk MUST increase Acute Load by +12 (1.00x weight, NEVER 1.75x = +21!)
    baseDays[27] = 12;
    var afterToday = LoadHistoryEngine.computeAcwrReport(12, baseDays, 100);
    var deltaAcute = (afterToday[:acuteLoad] as Number) - (beforeToday[:acuteLoad] as Number);
    Test.assertEqual(deltaAcute, 12);

    var ac = afterToday[:acuteLoad] as Number;
    var ch = afterToday[:chronicLoad] as Number;
    var ratio = afterToday[:acwr] as Float;
    Test.assertEqual(ac >= 112 && ac <= 128, true);
    Test.assertEqual(ch >= 95 && ch <= 112, true);
    Test.assertEqual(ratio >= 1.08f && ratio <= 1.28f, true);
    Test.assertEqual(afterToday[:status] as Number, LoadHistoryEngine.STATUS_OPTIMAL);

    return true;
}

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
