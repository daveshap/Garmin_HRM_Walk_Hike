import Toybox.Lang;
import Toybox.Test;

(:test)
function zoneTrackerAccumulatesCumulativeMinutesAndDistance(logger as Test.Logger) as Boolean {
    // Thresholds: Z1=100..118, Z2=119..136, Z3=137..154, Z4=155..172, Z5=173..190
    var zt = new ZoneTracker([100, 118, 136, 154, 172, 190]);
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
    return true;
}

(:test)
function stepTrackerExcludesPausedStepsAndHandlesMidnightReset(logger as Test.Logger) as Boolean {
    var st = new StepSegmentTracker();
    st.onStartOrResume(5000, 0.0f);
    st.onActiveTick(5020, 15.0f, 100.0f, 10);
    st.onActiveTick(5055, 42.0f, 104.0f, 20);
    Test.assertEqual(st.totalSteps(), 55);

    // User pauses and walks 200 steps around rest stop -> excluded!
    st.onPause();
    st.onActiveTick(5255, 42.0f, 104.0f, 25);
    Test.assertEqual(st.totalSteps(), 55);

    // Resume at 5255, walk 30 more steps
    st.onStartOrResume(5255, 42.0f);
    st.onActiveTick(5285, 65.0f, 106.0f, 35);
    Test.assertEqual(st.totalSteps(), 85);

    // Midnight rollover resets watch daily steps from 5285 -> 12
    st.onActiveTick(12, 74.0f, 107.0f, 45);
    Test.assertEqual(st.totalSteps(), 97);
    return true;
}

(:test)
function pauseMenuHidesReconnectWhenStrapConnectedAndBelowZ1UsesZ0Palette(logger as Test.Logger) as Boolean {
    var session = new WorkoutSession();
    var nowMs = 50000;
    Test.assertEqual(session.hrm.isConnected(), false);
    Test.assertEqual(WalkHikeDelegate.shouldShowPauseReconnect(session.hrm.isConnected()), true);

    // Strap connects at resting/warmup 74 BPM (<Z1, zone == 0):
    session.hrm.onExternalHrPacket(74, "ANT+", 33112, nowMs);
    Test.assertEqual(session.hrm.isConnected(), true);
    Test.assertEqual(session.zones.zoneForBpm(session.effectiveHeartRate()), 0);
    Test.assertEqual(Pal.zoneColor(0), Pal.Z0);
    Test.assertEqual(WalkHikeDelegate.shouldShowPauseReconnect(session.hrm.isConnected()), false);
    return true;
}
