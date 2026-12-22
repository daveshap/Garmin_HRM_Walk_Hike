import Toybox.Lang;
import Toybox.Test;

(:test)
function hrmNameMatcherRecognizesHrm600Variants(logger as Test.Logger) as Boolean {
    Test.assertEqual(HrmManager.isHrmDeviceName("HRM 600:12345"), true);
    Test.assertEqual(HrmManager.isHrmDeviceName("Garmin HRM-Pro"), true);
    Test.assertEqual(HrmManager.isHrmDeviceName("Headphones"), false);
    Test.assertEqual(HrmManager.isHrmDeviceName(null), false);
    return true;
}

(:test)
function hrmManagerDebouncesDropsAndRequiresStableRecovery(logger as Test.Logger) as Boolean {
    var mgr = new HrmManager();
    // Initial lock in Lobby at t = 1000ms
    mgr.onExternalHrPacket(74, "ANT+", 12345, 1000);
    Test.assertEqual(mgr.isConnected(), true);
    Test.assertEqual(mgr.strapBpm(), 74);

    // 4 seconds later during active workout: brief gap (< 6500ms) MUST NOT drop
    mgr.onSecondTickWithHr(5000, true, 75);
    Test.assertEqual(mgr.isConnected(), true);

    // 8 seconds without packet (> 6500ms): cleanly drops once
    mgr.onSecondTickWithHr(9000, true, 75);
    Test.assertEqual(mgr.isConnected(), false);
    Test.assertEqual(mgr.state(), HrmManager.STATE_DROPPED);

    // Single transient 0.2s packet during active workout MUST NOT prematurely declare LOCKED
    mgr.onExternalHrPacket(130, "BLE", 0, 10000);
    Test.assertEqual(mgr.isConnected(), false);
    mgr.onExternalHrPacket(131, "BLE", 0, 10200);
    Test.assertEqual(mgr.isConnected(), false);

    // Sustained packet >= 600ms after first recovery packet locks cleanly
    mgr.onExternalHrPacket(132, "BLE", 0, 10900);
    Test.assertEqual(mgr.isConnected(), true);
    Test.assertEqual(mgr.strapBpm(), 132);
    return true;
}

(:test)
function passiveBleBeaconModePreventsFalseDropsAcrossMultiSecondGaps(logger as Test.Logger) as Boolean {
    var mgr = new HrmManager();
    mgr.setPassiveBleModeForTest(true);

    mgr.onExternalHrPacket(78, "BLE", 0, 1000);
    Test.assertEqual(mgr.isConnected(), true);
    Test.assertEqual(mgr.effectiveTimeoutMs(), HrmManager.PASSIVE_BLE_TIMEOUT_MS);

    // 14 seconds later: remains connected within 22s multi-pulse window while tracking native .FIT HR
    mgr.onSecondTickWithHr(15000, true, 84);
    Test.assertEqual(mgr.isConnected(), true);
    Test.assertEqual(mgr.strapBpm(), 84);

    // Seamless switch to ANT+ RunningDynamics restores 6.5s active stream watchdog
    mgr.onExternalHrPacket(86, "ANT+", 44210, 16000);
    Test.assertEqual(mgr.protocol().equals("ANT+"), true);
    Test.assertEqual(mgr.effectiveTimeoutMs(), HrmManager.PACKET_TIMEOUT_MS);
    return true;
}

(:test)
function lobbyModeSwitchNeverStartsSessionAndOnSelectDefersToTap(logger as Test.Logger) as Boolean {
    var session = new WorkoutSession();
    var delegate = new WalkHikeDelegate(session);

    Test.assertEqual(session.phase(), WorkoutSession.PHASE_LOBBY);
    Test.assertEqual(delegate.onSelect(), false);
    Test.assertEqual(session.phase(), WorkoutSession.PHASE_LOBBY);

    session.setMode(WorkoutSession.MODE_HIKE);
    Test.assertEqual(session.mode(), WorkoutSession.MODE_HIKE);
    Test.assertEqual(session.phase(), WorkoutSession.PHASE_LOBBY);

    session.setMode(WorkoutSession.MODE_WALK);
    Test.assertEqual(session.mode(), WorkoutSession.MODE_WALK);
    Test.assertEqual(session.phase(), WorkoutSession.PHASE_LOBBY);
    return true;
}

(:test)
function hrmManagerHandlesNegativeUptimeAnd32BitWraparoundWithoutThrashOrFreeze(logger as Test.Logger) as Boolean {
    var mgr = new HrmManager();
    var t0 = -800000000; // ~34 days watch uptime (negative signed 32-bit System.getTimer())

    mgr.onExternalHrPacket(74, "ANT+", 33112, t0);
    Test.assertEqual(mgr.isConnected(), true);
    mgr.onSecondTickWithHr(t0 + 1000, false, 74);
    Test.assertEqual(mgr.isConnected(), true);
    mgr.onSecondTickWithHr(t0 + 2000, true, 75);
    Test.assertEqual(mgr.isConnected(), true);

    mgr.onSecondTickWithHr(t0 + 10000, true, 76);
    Test.assertEqual(mgr.isConnected(), false);
    Test.assertEqual(mgr.state(), HrmManager.STATE_DROPPED);

    var rStart = t0 + 11000;
    mgr.reconnectNowAt(rStart, false);
    Test.assertEqual(mgr.state(), HrmManager.STATE_RECONNECTING);
    Test.assertEqual(mgr.reconnectSecondsLeft(rStart), 15);
    Test.assertEqual(mgr.reconnectSecondsLeft(rStart + 4000), 11);

    mgr.onExternalHrPacket(118, "ANT+", 33112, rStart + 5000);
    Test.assertEqual(mgr.isConnected(), false);
    mgr.onExternalHrPacket(119, "ANT+", 33112, rStart + 5750);
    Test.assertEqual(mgr.isConnected(), true);
    Test.assertEqual(mgr.strapBpm(), 119);

    var rStart2 = t0 + 30000;
    mgr.reconnectNowAt(rStart2, false);
    Test.assertEqual(mgr.state(), HrmManager.STATE_RECONNECTING);
    mgr.onSecondTickWithHr(rStart2 + 15000, true, 80);
    Test.assertEqual(mgr.state(), HrmManager.STATE_DROPPED);

    mgr.onExternalHrPacket(124, "ANT+", 33112, 2147482200);
    mgr.onExternalHrPacket(125, "ANT+", 33112, 2147483000);
    Test.assertEqual(mgr.isConnected(), true);
    mgr.onSecondTickWithHr(-2147482796, true, 125);
    Test.assertEqual(mgr.isConnected(), true);
    return true;
}

(:test)
function zeroHijackNativeModeDropsIfNativeFitHrStreamStopsAndCyclesBeatListener(logger as Test.Logger) as Boolean {
    var mgr = new HrmManager();
    Test.assertEqual(mgr.isPassiveBleMode(), true);

    mgr.onSecondTickWithHr(2000, true, 112);
    mgr.onExternalHrPacket(112, "BLE", 0, 2000);
    Test.assertEqual(mgr.isConnected(), true);
    Test.assertEqual(mgr.strapBpm(), 112);

    mgr.onSecondTickWithHr(5000, true, 118);
    Test.assertEqual(mgr.isConnected(), true);
    Test.assertEqual(mgr.strapBpm(), 118);

    mgr.onSecondTickWithHr(14500, true, null);
    Test.assertEqual(mgr.isConnected(), false);
    Test.assertEqual(mgr.state(), HrmManager.STATE_DROPPED);

    mgr.reconnectNowAt(15000, false);
    Test.assertEqual(mgr.consumeBeatListenerRefreshNeeded(), false);
    mgr.onSecondTickWithHr(16000, true, 116);
    Test.assertEqual(mgr.consumeBeatListenerRefreshNeeded(), true);
    Test.assertEqual(mgr.consumeBeatListenerRefreshNeeded(), false);
    return true;
}

(:test)
function bleScanDutyCycleWristOnlySuppressionAndCleanRadioTeardown(logger as Test.Logger) as Boolean {
    // 1. Verify proven 3.5s max scan window + low-power connected/paused BLE rest intervals
    Test.assertEqual(HrmManager.computeBleScanMaxOnMs(HrmManager.STATE_CONNECTED), 3500);
    Test.assertEqual(HrmManager.computeBleScanMaxOnMs(HrmManager.STATE_SEARCHING), 3500);
    Test.assertEqual(HrmManager.computeBleScanRestGapMs(HrmManager.STATE_CONNECTED, false), 15000);
    Test.assertEqual(HrmManager.computeBleScanRestGapMs(HrmManager.STATE_CONNECTED, true), 20000);
    Test.assertEqual(HrmManager.computeBleScanRestGapMs(HrmManager.STATE_DROPPED, false), 8000);
    Test.assertEqual(HrmManager.computeBleScanRestGapMs(HrmManager.STATE_SEARCHING, false), 1200);
    Test.assertEqual(HrmManager.computeBleScanRestGapMs(HrmManager.STATE_RECONNECTING, false), 1000);

    // 2. REGRESSION GUARD: On FR965 when HRM 600 is paired in Garmin's native system Sensors menu
    //    (where Sensor.getRegisteredSensors() returns 0 CIQ SensorDelegate items), startListening()
    //    MUST activate BOTH AntPlus.RunningDynamics AND passive BLE scanning after the 2.0s head-start!
    var mgr = new HrmManager();
    Test.assertEqual(mgr.isRadioActive(), false);
    Test.assertEqual(mgr.isBleScanning(), false);
    Test.assertEqual(mgr.isAntSearchActive(), false);

    mgr.startListening();
    var tStart = Toybox.System.getTimer();
    Test.assertEqual(mgr.isRadioActive(), true);
    Test.assertEqual(mgr.isAntSearchActive(), true);
    Test.assertEqual(mgr.shouldRunPassiveBleScanner(), true);

    // Advance past 2.0s native OS connect head-start -> passive BLE scanner MUST actually turn ON!
    mgr.onSecondTickWithHr(tStart + 2500, false, 72);
    Test.assertEqual(mgr.isBleScanning(), true);

    // Once locked over BLE, AntPlus.RunningDynamics search shuts down to save ANT+ RF battery,
    // and immediately re-activates if the BLE connection later drops!
    mgr.onExternalHrPacket(72, "BLE", 0, tStart + 2600);
    Test.assertEqual(mgr.isConnected(), true);
    Test.assertEqual(mgr.isAntSearchActive(), false);
    mgr.onSecondTickWithHr(tStart + 65000, true, 74); // Exceeds 55s BLE beacon timeout -> drops
    Test.assertEqual(mgr.state(), HrmManager.STATE_DROPPED);
    Test.assertEqual(mgr.isAntSearchActive(), true);

    // 3. Starting workout on Wrist HR suppresses passive BLE + ANT+ search until manual reconnect or Lobby reset
    var mgr2 = new HrmManager();
    mgr2.startListening();
    mgr2.markStartedWithoutStrap();
    Test.assertEqual(mgr2.isWristOnlyConfirmed(), true);
    Test.assertEqual(mgr2.shouldRunPassiveBleScanner(), false);
    Test.assertEqual(mgr2.isBleScanning(), false);
    Test.assertEqual(mgr2.isAntSearchActive(), false);

    mgr2.reconnectNowAt(20000, false);
    Test.assertEqual(mgr2.isWristOnlyConfirmed(), false);
    Test.assertEqual(mgr2.state(), HrmManager.STATE_RECONNECTING);
    Test.assertEqual(mgr2.shouldRunPassiveBleScanner(), true);
    Test.assertEqual(mgr2.isAntSearchActive(), true);

    mgr2.markStartedWithoutStrap();
    mgr2.resetForLobby();
    Test.assertEqual(mgr2.isWristOnlyConfirmed(), false);
    Test.assertEqual(mgr2.shouldRunPassiveBleScanner(), true);
    Test.assertEqual(mgr2.isAntSearchActive(), true);

    mgr2.stopListening();
    mgr.stopListening();
    Test.assertEqual(mgr2.isRadioActive(), false);
    Test.assertEqual(mgr2.isBleScanning(), false);
    Test.assertEqual(mgr2.isAntSearchActive(), false);
    return true;
}
