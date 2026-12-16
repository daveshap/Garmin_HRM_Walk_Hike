import Toybox.Lang;
import Toybox.Math;
import Toybox.Test;

(:test)
function antAndBleRrParsersDecode1024thSecondBeatsWraparoundAndPage4Recovery(logger as Test.Logger) as Boolean {
    var ce = new CardioRespEngine();

    // 1. ANT+ Page 7 packet at beatCount=10, beatTime=65000 (0xFDE8), strap battery=86%
    ce.onAntHrPayload([0x07, 86, 0xFF, 0xFF, 0xE8, 0xFD, 10, 74], 1000);
    Test.assertEqual(ce.strapBatteryPct(), 86);
    Test.assertEqual(ce.cleanBeatCount(), 0);

    // Duplicate 4.06 Hz broadcast with identical beatCount=10 MUST NOT add a beat
    ce.onAntHrPayload([0x00, 0xFF, 0xFF, 0xFF, 0xE8, 0xFD, 10, 74], 1246);
    Test.assertEqual(ce.cleanBeatCount(), 0);

    // Next beat across 16-bit wraparound: 65000 + 819 (800 ms) = 65819 & 0xFFFF = 283 (0x011B), beatCount=11
    ce.onAntHrPayload([0x00, 0xFF, 0xFF, 0xFF, 0x1B, 0x01, 11, 75], 1800);
    Test.assertEqual(ce.cleanBeatCount(), 1);

    // Page 4 dual-beat recovery (beatCount jumps 11 -> 13):
    //   midBeat = 283 + 819 = 1102 (0x044E), curBeat = 1102 + 799 (780 ms) = 1901 (0x076D)
    ce.onAntHrPayload([0x84, 0xFF, 0x4E, 0x04, 0x6D, 0x07, 13, 76], 3400);
    Test.assertEqual(ce.cleanBeatCount(), 3);

    // 2. BLE GATT 0x2A37 notification with 8-bit HR + 2 R-R intervals (flags = 0x16):
    //   820/1024s = 801ms (0x0334), 840/1024s = 820ms (0x0348)
    ce.onBleHrPayload([0x16, 75, 0x34, 0x03, 0x48, 0x03], 5000);
    Test.assertEqual(ce.cleanBeatCount(), 5);

    // 3. Ectopic dry-pad spike (e.g. 1550ms amidst ~800ms median) MUST be rejected!
    ce.ingestRawRr(1550, 6000);
    Test.assertEqual(ce.cleanBeatCount(), 5);

    return true;
}

(:test)
function rsaRespirationDfaAlpha1AndWristQuarantineBehaveAccurately(logger as Test.Logger) as Boolean {
    var ce = new CardioRespEngine();

    // Wrist OHR intervals MUST be quarantined when strapConnected == false
    ce.onSystemRrIntervals([800, 810, 795, 805, 800, 790], false, 1000);
    Test.assertEqual(ce.cleanBeatCount(), 0);

    // Feed 60 beats (~45s) of realistic aerobic R-R stream with ~20 BR/min RSA modulation (4 beats/breath @ 80 bpm = 750ms)
    // plus slow correlated drift so DFA alpha-1 > 0.75 (aerobic regime)
    var tMs = 2000;
    for (var i = 0; i < 60; i++) {
        var slowDrift = (Math.sin(i.toFloat() * 0.14f) * 32.0f).toFloat();
        var rsaWave = (Math.sin(i.toFloat() * 1.5708f) * 14.0f).toFloat(); // period = 4 beats * 750ms = 3000ms -> 20 BR/min
        var rr = Fmt.round(750.0f + slowDrift + rsaWave);
        tMs += rr;
        ce.ingestRawRr(rr, tMs);
    }

    // Activate tick with strap connected and cadence = 100 spm (sysResp = null to prove pure R-R RSA fallback!)
    for (var s = 0; s < 6; s++) {
        ce.onSecondTick(tMs + s * 1000, false, true, true, 80, null, 100, (s * 1.3f), 200.0f, 1.3f);
    }

    var br = ce.breathingRateBrpm();
    Test.assert(br != null);
    Test.assertEqual((br as Number) >= 16 && (br as Number) <= 25, true);

    var hrv = ce.hrvRmssd();
    Test.assert(hrv != null);
    Test.assertEqual((hrv as Number) >= 12 && (hrv as Number) <= 45, true);

    var a1 = ce.dfaAlpha1();
    Test.assert(a1 != null);
    Test.assertEqual((a1 as Float) >= 0.70f, true);

    // Steps-per-breath coupling at ~100 spm / ~20 brpm -> ~4.0..6.0 ("4.8", "5.0", etc.)
    var coupleRatio = ce.stepsPerBreathRatio();
    Test.assert(coupleRatio != null);
    Test.assertEqual((coupleRatio as Float) >= 3.8f && (coupleRatio as Float) <= 6.3f, true);
    var couple = ce.stepsPerBreathLabel();
    Test.assertEqual(couple.equals("--") || couple.equals("REST"), false);

    // If strap drops mid-hike, R-R / Breathing / DFA getters MUST suppress rather than leak stale/wrist values!
    ce.onSecondTick(tMs + 10000, false, true, false, 82, 20, 100, 12.0f, 200.0f, 1.3f);
    Test.assert(ce.breathingRateBrpm() == null);
    Test.assert(ce.hrvRmssd() == null);
    Test.assert(ce.dfaAlpha1() == null);

    return true;
}

(:test)
function hillImpactQuantifiesSlopeCostAndTriSystemSurgeForBothWalkAndHike(logger as Test.Logger) as Boolean {
    var ce = new CardioRespEngine();
    ce.resetForNewWorkout(95, 185);

    // Verify Minetti (2002) baseline & +15% slope cost math
    var flatMult = CardioRespEngine.computeMinettiMultiplier(0.0f);
    var hillMult = CardioRespEngine.computeMinettiMultiplier(0.15f);
    Test.assertEqual((flatMult - 1.0f).abs() < 0.02f, true);
    Test.assertEqual(hillMult >= 2.4f && hillMult <= 2.8f, true);

    // 1. Cruise 20 seconds on flat ground (0% grade: 1.4 m/s, alt 300m, HR 108, BR 18, rMSSD ~36ms)
    var nowMs = 10000;
    for (var i = 0; i < 20; i++) {
        var rrFlat = (i % 2 == 0) ? 574 : 538; // ~36 ms beat-to-beat delta
        nowMs += 1000;
        ce.ingestRawRr(rrFlat, nowMs);
        ce.onSecondTick(nowMs, false, true, true, 108, 18, 108, i.toFloat() * 1.4f, 300.0f, 1.4f);
    }

    Test.assertEqual(ce.gradePercentRounded(), 0);
    Test.assertEqual(ce.flatBaselineHr() >= 104 && ce.flatBaselineHr() <= 112, true);

    // 2. Hit a steep +15% hill for 25 seconds (~142 BPM = ~2 beats/sec ramping from 530ms down to 422ms, ~10ms clamp)
    var baseDist = 20.0f * 1.4f;
    for (var k = 1; k <= 25; k++) {
        var ramp = (k < 6) ? (530 - k * 18) : 422;
        nowMs += 500;
        ce.ingestRawRr(ramp + 5, nowMs);
        nowMs += 500;
        ce.ingestRawRr(ramp - 5, nowMs);
        var d = baseDist + k.toFloat() * 1.1f;
        var z = 300.0f + (k.toFloat() * 1.1f * 0.15f);
        ce.onSecondTick(nowMs, false, true, true, 142, 32, 114, d, z, 1.1f);
    }

    var gPct = ce.gradePercentRounded();
    Test.assert(gPct != null);
    Test.assertEqual((gPct as Number) >= 13 && (gPct as Number) <= 16, true);

    var dHr = ce.hrDeltaFromFlat();
    var dBr = ce.brDeltaFromFlat();
    var dHrv = ce.hrvPctChangeFromFlat();
    Test.assert(dHr != null);
    Test.assert(dBr != null);
    Test.assert(dHrv != null);
    Test.assertEqual((dHr as Number) >= 28, true);
    Test.assertEqual((dBr as Number) >= 10, true);
    Test.assertEqual((dHrv as Number) <= -45, true);

    // Center-zero bipolar deviations MUST match signs truthfully: +HR right (>0), +BR right (>0), -HRV left (<0)!
    Test.assertEqual(ce.hrSignedDeviation() > 0.20f, true);
    Test.assertEqual(ce.brSignedDeviation() > 0.20f, true);
    Test.assertEqual(ce.hrvSignedDeviation() < -0.35f, true);

    // Both MODE_WALK and MODE_HIKE share the full 8-page rotation including PAGE_RESP_HRV (6) & PAGE_HILL_IMPACT (7)
    var sess = new WorkoutSession();
    Test.assertEqual(WorkoutSession.PAGE_COUNT, 8);
    sess.setMode(WorkoutSession.MODE_WALK);
    sess.setPage(WorkoutSession.PAGE_RESP_HRV);
    Test.assertEqual(sess.page(), 6);
    sess.nextPage();
    Test.assertEqual(sess.page(), WorkoutSession.PAGE_HILL_IMPACT);
    sess.setMode(WorkoutSession.MODE_HIKE);
    sess.setPage(WorkoutSession.PAGE_HILL_IMPACT);
    Test.assertEqual(sess.page(), 7);

    return true;
}
