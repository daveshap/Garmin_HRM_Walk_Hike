import Toybox.Lang;
import Toybox.Test;

(:test)
function textbookRmssdRejectsSpikesPreservesHighVagalSwingsAndExpiresCleanly(logger as Test.Logger) as Boolean {
    var ce = new CardioRespEngine();

    // 1. Wrist optical intervals MUST be strictly quarantined when strapConnected == false
    ce.onSystemRrIntervals([800, 820, 790, 810, 800, 785], false, 1000);
    Test.assertEqual(ce.cleanBeatCount(), 0);
    Test.assert(ce.hrvRmssd() == null);

    // 2. Feed 6 clean beats alternating by +/- 180 ms around 1000 ms (910, 1090, 910, 1090, 910, 1090):
    //    - Within 24% of 1000 ms median (|90| <= 240), consecutive delta = 180 ms.
    //    - Proves high-vagal resting beat swings (> 150 ms) are NOT artificially truncated
    //      and exact textbook sqrt(mean(d^2)) == 180 ms is returned with zero IIR lag fudge!
    var tMs = 2000;
    for (var i = 0; i < 6; i++) {
        var rr = (i % 2 == 0) ? 910 : 1090;
        tMs += rr;
        ce.ingestRawRr(rr, tMs);
    }
    ce.onSecondTick(tMs, true, true, 60, 14, 0, null, 0.0f);
    Test.assertEqual(ce.cleanBeatCount(), 6);
    Test.assertEqual(ce.hrvRmssd(), 180);

    // 3. Single ectopic / dry-pad spike (1650 ms vs ~1000 ms median, > 24%) MUST be rejected
    //    and MUST break consecutive-pair adjacency so non-adjacent beats are not differenced!
    ce.ingestRawRr(1650, tMs + 1650);
    Test.assertEqual(ce.cleanBeatCount(), 6);

    // 4. Stale R-R stream (> 10,000 ms without new beats) MUST expire to null ("--")
    ce.onSecondTick(tMs + 12000, true, true, 62, 14, 0, null, 0.0f);
    Test.assert(ce.hrvRmssd() == null);

    return true;
}

(:test)
function respirationUsesPureNativeFirstbeatWithoutSyntheticRsaFallback(logger as Test.Logger) as Boolean {
    var ce = new CardioRespEngine();

    // Feed rhythmic R-R beats with sysRespBrpm = null:
    // MUST return null ("--"), NEVER a synthetic home-rolled RSA zero-crossing guess!
    var tMs = 5000;
    for (var i = 0; i < 20; i++) {
        var rr = (i % 4 < 2) ? 730 : 770;
        tMs += rr;
        ce.ingestRawRr(rr, tMs);
    }
    ce.onSecondTick(tMs, true, true, 80, null, 108, 0.0f, 1.3f);
    Test.assert(ce.breathingRateBrpm() == null);
    Test.assertEqual(ce.stepsPerBreathLabel().equals("--"), true);

    // When Garmin's native Firstbeat chest-strap respirationRate provides 24 br/min:
    // MUST pass through exact 24 br/min unmodified, and compute exact 108 / 24 = 4.5 steps/breath!
    ce.onSecondTick(tMs + 1000, true, true, 80, 24, 108, 0.0f, 1.3f);
    Test.assertEqual(ce.breathingRateBrpm(), 24);
    Test.assertEqual(ce.stepsPerBreathLabel().equals("4.5"), true);

    // When cadence is 0 / null, stepsPerBreathLabel MUST return "--" (never "REST" or "SYNC" guesswork)
    ce.onSecondTick(tMs + 2000, true, true, 80, 24, 0, null, 0.0f);
    Test.assertEqual(ce.stepsPerBreathLabel().equals("--"), true);

    // When strap disconnects, both breathingRateBrpm and hrvRmssd MUST return null ("--")
    ce.onSecondTick(tMs + 3000, true, false, 82, 24, 108, 0.0f, 1.3f);
    Test.assert(ce.breathingRateBrpm() == null);
    Test.assert(ce.hrvRmssd() == null);

    return true;
}

(:test)
function hillImpactRequiresMeasuredFlatCalibrationWithZeroFakeSeeds(logger as Test.Logger) as Boolean {
    var ce = new CardioRespEngine();
    ce.resetForNewWorkout();

    // 1. At workout start (and even if immediately climbing a +12% hill with zero flat walking!):
    //    Flat baselines and deltas MUST remain strictly null ("--"), NEVER seeded to 106 bpm / 18 br / 32 ms!
    Test.assertEqual(ce.hasFlatBaseline(), false);
    Test.assert(ce.flatBaselineHr() == null);
    Test.assert(ce.flatBaselineBrpm() == null);
    Test.assert(ce.flatBaselineRmssd() == null);

    var nowMs = 10000;
    for (var u = 0; u < 20; u++) {
        nowMs += 500;
        ce.ingestRawRr(440, nowMs);
        nowMs += 500;
        ce.ingestRawRr(450, nowMs);
        ce.onSecondTick(nowMs, true, true, 136, 30, 112, 12.0f, 1.1f);
    }
    Test.assertEqual(ce.hasFlatBaseline(), false);
    Test.assert(ce.hrDeltaFromFlat() == null);
    Test.assert(ce.brDeltaFromFlat() == null);
    Test.assert(ce.hrvPctChangeFromFlat() == null);

    // 2. Now walk 16 seconds on measured flat terrain (grade +0.5%, speed 1.35 m/s, HR 108, BR 18, rMSSD 36 ms):
    for (var f = 0; f < 16; f++) {
        nowMs += 500;
        ce.ingestRawRr(537, nowMs);
        nowMs += 500;
        ce.ingestRawRr(573, nowMs); // |573 - 537| = 36 ms
        ce.onSecondTick(nowMs, true, true, 108, 18, 108, 0.5f, 1.35f);
    }

    Test.assertEqual(ce.hasFlatBaseline(), true);
    Test.assertEqual(ce.flatBaselineHr(), 108);
    Test.assertEqual(ce.flatBaselineBrpm(), 18);
    Test.assert(ce.flatBaselineRmssd() != null);

    // 3. Climb +14% grade at HR 140, BR 31, rMSSD 10 ms -> exact measured deltas vs this session's flat walk!
    for (var c = 0; c < 15; c++) {
        nowMs += 500;
        ce.ingestRawRr(424, nowMs);
        nowMs += 500;
        ce.ingestRawRr(434, nowMs); // |434 - 424| = 10 ms
        ce.onSecondTick(nowMs, true, true, 140, 31, 114, 14.0f, 1.05f);
    }

    Test.assertEqual(ce.hrDeltaFromFlat(), 32);
    Test.assertEqual(ce.brDeltaFromFlat(), 13);
    var hrvPct = ce.hrvPctChangeFromFlat();
    Test.assert(hrvPct != null);
    Test.assertEqual((hrvPct as Number) <= -45, true);
    Test.assertEqual(ce.hrSignedDeviation() > 0.50f, true);
    Test.assertEqual(ce.brSignedDeviation() > 0.40f, true);
    Test.assertEqual(ce.hrvSignedDeviation() < -0.45f, true);

    return true;
}
