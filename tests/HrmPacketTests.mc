import Toybox.Lang;
import Toybox.Test;

(:test)
function bleHrDecodes8BitAnd16BitAndRejectsZero(logger as Test.Logger) as Boolean {
    // 8-bit format (flags bit 0 == 0), HR = 134 bpm
    Test.assertEqual(HrmManager.parseBleHrPayload([0x06, 134]), 134);

    // 16-bit format (flags bit 0 == 1), HR = 178 bpm (0x00B2 little-endian)
    Test.assertEqual(HrmManager.parseBleHrPayload([0x01, 0xB2, 0x00]), 178);

    // Reject 0, >=250, and truncated payloads
    Test.assertEqual(HrmManager.parseBleHrPayload([0x00, 0]), 0);
    Test.assertEqual(HrmManager.parseBleHrPayload([0x00, 255]), 0);
    Test.assertEqual(HrmManager.parseBleHrPayload([0x01, 120]), 0);
    Test.assertEqual(HrmManager.parseBleHrPayload([]), 0);
    return true;
}

(:test)
function bleSkinContactFlagsDistinguishOffSkinFromOnSkin(logger as Test.Logger) as Boolean {
    // Bits 1..2 == 2 (0x04) -> supported, NOT on skin
    Test.assertEqual(HrmManager.parseBleSkinContact([0x04, 72]), false);
    // Bits 1..2 == 3 (0x06) -> supported, ON skin
    Test.assertEqual(HrmManager.parseBleSkinContact([0x06, 72]), true);
    // Bits 1..2 == 0 -> not supported -> default true (no false warning)
    Test.assertEqual(HrmManager.parseBleSkinContact([0x00, 72]), true);
    return true;
}

(:test)
function antPlusDevice120ExtractsByte7Bpm(logger as Test.Logger) as Boolean {
    Test.assertEqual(HrmManager.parseAntHrPayload([0x04, 0xFF, 0x12, 0x34, 0x56, 0x78, 42, 141]), 141);
    Test.assertEqual(HrmManager.parseAntHrPayload([0x00, 0, 0, 0, 0, 0, 1, 0]), 0);
    Test.assertEqual(HrmManager.parseAntHrPayload([0x00, 1, 2]), 0);
    return true;
}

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

    // 4 seconds later during active workout: brief gap (< 6500ms) MUST NOT drop!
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

    // Sustained packet >= 800ms after first recovery packet locks cleanly
    mgr.onExternalHrPacket(132, "BLE", 0, 10900);
    Test.assertEqual(mgr.isConnected(), true);
    Test.assertEqual(mgr.strapBpm(), 132);
    return true;
}

(:test)
function passiveBleBeaconModePreventsFalseDropsAcrossMultiSecondGaps(logger as Test.Logger) as Boolean {
    var mgr = new HrmManager();
    mgr.setPassiveBleModeForTest(true);

    // Initial beacon hit at t = 1000ms
    mgr.onExternalHrPacket(78, "BLE", 0, 1000);
    Test.assertEqual(mgr.isConnected(), true);
    Test.assertEqual(mgr.effectiveTimeoutMs(), HrmManager.PASSIVE_BLE_TIMEOUT_MS);

    // 14 seconds later (would have dropped under the old 6.5s active timeout!):
    // MUST remain connected and track live native strap BPM (84) without false drop!
    mgr.onSecondTickWithHr(15000, true, 84);
    Test.assertEqual(mgr.isConnected(), true);
    Test.assertEqual(mgr.strapBpm(), 84);

    // Seamless upgrade to 4-Hz ANT+ restores crisp 6.5s active stream watchdog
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
    // onSelect() MUST return false so touchscreen taps reach coordinate-checked onTap()
    Test.assertEqual(delegate.onSelect(), false);
    Test.assertEqual(session.phase(), WorkoutSession.PHASE_LOBBY);

    // Switching Walk <-> Hike updates mode and stays strictly in PHASE_LOBBY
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
    var t0 = -800000000; // ~34 days watch uptime (negative signed 32-bit System.getTimer()!)

    // 1. Lock in Lobby under negative System.getTimer() -> MUST NOT thrash on 1-Hz ticks!
    mgr.onExternalHrPacket(74, "ANT+", 33112, t0);
    Test.assertEqual(mgr.isConnected(), true);
    mgr.onSecondTickWithHr(t0 + 1000, false, 74);
    Test.assertEqual(mgr.isConnected(), true);
    mgr.onSecondTickWithHr(t0 + 2000, true, 75);
    Test.assertEqual(mgr.isConnected(), true);

    // 2. Genuine strap drop (> 6500 ms silence) during active workout
    mgr.onSecondTickWithHr(t0 + 10000, true, 76);
    Test.assertEqual(mgr.isConnected(), false);
    Test.assertEqual(mgr.state(), HrmManager.STATE_DROPPED);

    // 3. Manual Reconnect tap under negative timer -> MUST count down 15s -> 11s -> expire cleanly (never freeze on 0s!)
    var rStart = t0 + 11000;
    mgr.reconnectNowAt(rStart, false);
    Test.assertEqual(mgr.state(), HrmManager.STATE_RECONNECTING);
    Test.assertEqual(mgr.reconnectSecondsLeft(rStart), 15);
    Test.assertEqual(mgr.reconnectSecondsLeft(rStart + 4000), 11);

    // 4. Packet arrival mid-reconnect under negative timer MUST lock back to STATE_CONNECTED!
    mgr.onExternalHrPacket(118, "ANT+", 33112, rStart + 5000);
    Test.assertEqual(mgr.isConnected(), false); // candidate #1
    mgr.onExternalHrPacket(119, "ANT+", 33112, rStart + 5750); // +750ms >= 600ms -> LOCKED!
    Test.assertEqual(mgr.isConnected(), true);
    Test.assertEqual(mgr.strapBpm(), 119);

    // 5. Verify timeout expiry out of STATE_RECONNECTING when no packets arrive
    var rStart2 = t0 + 30000;
    mgr.reconnectNowAt(rStart2, false);
    Test.assertEqual(mgr.state(), HrmManager.STATE_RECONNECTING);
    mgr.onSecondTickWithHr(rStart2 + 15000, true, 80);
    Test.assertEqual(mgr.state(), HrmManager.STATE_DROPPED);

    // 6. Verify crossing INT32_MAX (+2147483000 -> -2147482796) mid-workout never false-drops
    mgr.onExternalHrPacket(124, "ANT+", 33112, 2147482200);
    mgr.onExternalHrPacket(125, "ANT+", 33112, 2147483000);
    Test.assertEqual(mgr.isConnected(), true);
    mgr.onSecondTickWithHr(-2147482796, true, 125); // +1500ms across 32-bit sign flip
    Test.assertEqual(mgr.isConnected(), true);
    return true;
}

(:test)
function zeroHijackNativeModeDropsIfNativeFitHrStreamStopsAndCyclesBeatListener(logger as Test.Logger) as Boolean {
    var mgr = new HrmManager();
    // Permanently operates in zero-hijack passive BLE mode from boot (never calls pairDevice!)
    Test.assertEqual(mgr.isPassiveBleMode(), true);

    // Lock with live native Sensor HR stream at t = 2000ms
    mgr.onSecondTickWithHr(2000, true, 112);
    mgr.onExternalHrPacket(112, "BLE", 0, 2000);
    Test.assertEqual(mgr.isConnected(), true);
    Test.assertEqual(mgr.strapBpm(), 112);

    // Native Sensor HR updates to 118 -> strapBpm tracks native .FIT HR 1-to-1
    mgr.onSecondTickWithHr(5000, true, 118);
    Test.assertEqual(mgr.isConnected(), true);
    Test.assertEqual(mgr.strapBpm(), 118);

    // If Garmin's native .FIT Sensor HR goes null for > 8s (NATIVE_HR_FRESH_MS), MUST drop
    // even inside the 22s passive BLE beacon window so a dead .FIT stream is never masked!
    mgr.onSecondTickWithHr(14500, true, null);
    Test.assertEqual(mgr.isConnected(), false);
    Test.assertEqual(mgr.state(), HrmManager.STATE_DROPPED);

    // Manual reconnect cycles native Sensor and signals WorkoutSession to refresh heartBeatIntervals
    mgr.reconnectNowAt(15000, false);
    Test.assertEqual(mgr.consumeBeatListenerRefreshNeeded(), false);
    mgr.onSecondTickWithHr(16000, true, 116);
    Test.assertEqual(mgr.consumeBeatListenerRefreshNeeded(), true);
    Test.assertEqual(mgr.consumeBeatListenerRefreshNeeded(), false);
    return true;
}
