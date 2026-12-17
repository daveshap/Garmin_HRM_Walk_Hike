import Toybox.Lang;
import Toybox.Test;

(:test)
function zoneTrackerAccumulatesCumulativeMinutesAndRejectsInvalidZones(logger as Test.Logger) as Boolean {
    // Thresholds: Z1=100..118, Z2=119..136, Z3=137..154, Z4=155..172, Z5=173..190
    var zt = new ZoneTracker([100, 118, 136, 154, 172, 190]);
    Test.assertEqual(zt.hasValidZones(), true);
    Test.assertEqual(zt.zoneForBpm(null), -1);
    Test.assertEqual(zt.zoneForBpm(88), 0);
    Test.assertEqual(zt.zoneForBpm(100), 1);
    Test.assertEqual(zt.zoneForBpm(128), 2);
    Test.assertEqual(zt.zoneForBpm(150), 3);
    Test.assertEqual(zt.zoneForBpm(165), 4);
    Test.assertEqual(zt.zoneForBpm(182), 5);

    // Accumulate 60s & 80.0m in Z2, 30s & 50.0m in Z3, and ignore null HR tick
    zt.recordTick(125, 60, 80.0f);
    zt.recordTick(145, 30, 50.0f);
    zt.recordTick(null, 15, 20.0f);

    Test.assertEqual(zt.zoneSeconds(2), 60);
    Test.assertEqual(zt.zoneSeconds(3), 30);
    Test.assertEqual(zt.totalInZonesSeconds(), 90);
    Test.assertEqual(Fmt.round(zt.zoneDistanceMeters(2)), 80);
    Test.assertEqual(Fmt.round(zt.zoneDistanceMeters(3)), 50);

    // Invalid thresholds check: isValidThresholds MUST reject non-monotonic / empty arrays
    Test.assertEqual(ZoneTracker.isValidThresholds([120, 120, 130, 140, 150, 160]), false);
    Test.assertEqual(ZoneTracker.isValidThresholds([0, 0, 0, 0, 0, 0]), false);
    return true;
}

(:test)
function stepTrackerExcludesPausedStepsAndNeverFabricatesZeroGradeOrSteps(logger as Test.Logger) as Boolean {
    var st = new StepSegmentTracker();

    // Before valid step telemetry arrives, hasSteps() is false and stepsOrNull() is null ("--")
    Test.assertEqual(st.hasSteps(), false);
    Test.assert(st.stepsOrNull() == null);
    Test.assert(st.gradePercentRounded() == null);
    Test.assert(st.verticalSpeed(false) == null);

    st.onStartOrResume(5000, 0.0f);
    Test.assertEqual(st.hasSteps(), true);

    // < 10m horizontal travel (4m) & < 5s elapsed (3s) -> grade & vertical speed remain null ("--")
    st.onActiveTick(5006, 4.0f, 100.4f, 3);
    Test.assert(st.gradePercentRounded() == null);
    Test.assert(st.verticalSpeed(true) == null);

    // From anchor (t=3s, dist=4.0m, alt=100.4m) to (t=10s, dist=15.0m, alt=101.5m):
    //   dHoriz = 11.0m, dAlt = +1.1m -> +10% grade; dt = 7s -> (1.1 / 7) * 3600 = 566 m/h
    st.onActiveTick(5020, 15.0f, 101.5f, 10);
    Test.assertEqual(st.gradePercentRounded(), 10);
    Test.assertEqual(st.verticalSpeed(true), 566);

    st.onActiveTick(5055, 42.0f, 104.2f, 20);
    Test.assertEqual(st.totalSteps(), 55);

    // Standing still for >= 15s (< 3m horizontal change) on a hillside MUST clear grade to null ("--"), NEVER fake 0%!
    for (var idle = 1; idle <= 16; idle++) {
        st.onActiveTick(5055, 42.5f, 104.2f, 20 + idle);
    }
    Test.assert(st.gradePercentRounded() == null);

    // User pauses and walks 200 steps around rest stop -> excluded!
    st.onPause();
    st.onActiveTick(5255, 42.5f, 104.2f, 40);
    Test.assertEqual(st.totalSteps(), 55);

    // Resume at 5255, walk 30 more steps + midnight rollover -> 12
    st.onStartOrResume(5255, 42.5f);
    st.onActiveTick(5285, 65.0f, 106.0f, 50);
    Test.assertEqual(st.totalSteps(), 85);
    st.onActiveTick(12, 74.0f, 107.0f, 60);
    Test.assertEqual(st.totalSteps(), 97);
    return true;
}

(:test)
function pauseMenuHidesReconnectWhenStrapConnectedAndBelowZ1UsesZ0Palette(logger as Test.Logger) as Boolean {
    var session = new WorkoutSession();
    var nowMs = 50000;
    Test.assertEqual(session.hrm.isConnected(), false);
    Test.assertEqual(WalkHikeDelegate.shouldShowPauseReconnect(session.hrm.isConnected()), true);

    session.hrm.onExternalHrPacket(74, "ANT+", 33112, nowMs);
    Test.assertEqual(session.hrm.isConnected(), true);
    if (session.zones.hasValidZones()) {
        Test.assertEqual(session.zones.zoneForBpm(session.effectiveHeartRate()), 0);
    }
    Test.assertEqual(Pal.zoneColor(0), Pal.Z0);
    Test.assertEqual(WalkHikeDelegate.shouldShowPauseReconnect(session.hrm.isConnected()), false);
    return true;
}
