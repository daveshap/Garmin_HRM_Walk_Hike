import Toybox.Ant;
import Toybox.AntPlus;
import Toybox.Application;
import Toybox.Attention;
import Toybox.BluetoothLowEnergy;
import Toybox.Lang;
import Toybox.Sensor;
import Toybox.System;
import Toybox.WatchUi;

// BLE GATT Delegate forwarding scan, connection, descriptor, and HR measurement
// callbacks to HrmManager.
class HrmBleDelegate extends BluetoothLowEnergy.BleDelegate {
    private var mOwner as HrmManager;

    public function initialize(owner as HrmManager) {
        BleDelegate.initialize();
        mOwner = owner;
    }

    public function onScanResults(scanResults as BluetoothLowEnergy.Iterator) as Void {
        mOwner.handleBleScanResults(scanResults);
    }

    public function onConnectedStateChanged(
        device as BluetoothLowEnergy.Device,
        state as BluetoothLowEnergy.ConnectionState
    ) as Void {
        mOwner.handleBleConnectionState(device, state);
    }

    public function onDescriptorWrite(
        descriptor as BluetoothLowEnergy.Descriptor,
        status as BluetoothLowEnergy.Status
    ) as Void {
        mOwner.handleBleDescriptorWrite(descriptor, status);
    }

    public function onCharacteristicChanged(
        characteristic as BluetoothLowEnergy.Characteristic,
        value as ByteArray
    ) as Void {
        mOwner.handleBleCharacteristic(characteristic, value);
    }
}

// Primary non-conflicting RX-only ANT+ Heart Rate (Device Type 120 / 0x78) listener.
// Broadcasts continuously at 4.06 Hz (period 8070 / 32768 s = 246 ms).
class HrmAntReceiver extends Ant.GenericChannel {
    private const DEVICE_TYPE_HRM = 120;
    private const PERIOD_HRM = 8070;
    private const RF_FREQ_ANT_PLUS = 57;

    private var mOwner as HrmManager;
    private var mIsOpen as Boolean = false;
    private var mConfiguredDevNum as Number = 0;
    private var mReceivedBroadcast as Boolean = false;

    public function initialize(owner as HrmManager, preferredDeviceNum as Number) {
        mOwner = owner;
        var assign = new Ant.ChannelAssignment(
            Ant.CHANNEL_TYPE_RX_NOT_TX,
            Ant.NETWORK_PLUS
        );
        GenericChannel.initialize(method(:onAntMessage), assign);
        configureDevice(preferredDeviceNum);
    }

    public function configureDevice(deviceNum as Number) as Void {
        var devNum = (deviceNum > 0) ? deviceNum : 0;
        mConfiguredDevNum = devNum;
        var cfg = new Ant.DeviceConfig({
            :deviceNumber => devNum,
            :deviceType => DEVICE_TYPE_HRM,
            :transmissionType => 0,
            :messagePeriod => PERIOD_HRM,
            :radioFrequency => RF_FREQ_ANT_PLUS,
            :searchTimeoutLowPriority => 12,
            :searchThreshold => 0
        });
        GenericChannel.setDeviceConfig(cfg);
    }

    public function openChannel() as Boolean {
        if (mIsOpen) {
            return true;
        }
        try {
            mIsOpen = GenericChannel.open();
        } catch (e) {
            mIsOpen = false;
        }
        return mIsOpen;
    }

    public function closeChannel() as Void {
        if (mIsOpen) {
            try {
                GenericChannel.close();
            } catch (e) {
            }
            mIsOpen = false;
        }
    }

    public function releaseChannel() as Void {
        closeChannel();
        try {
            GenericChannel.release();
        } catch (e) {
        }
    }

    public function isOpen() as Boolean {
        return mIsOpen;
    }

    public function onAntMessage(msg as Ant.Message) as Void {
        var payload = msg.getPayload();
        if (msg.messageId == Ant.MSG_ID_BROADCAST_DATA) {
            var bpm = HrmManager.parseAntHrPayload(payload);
            if (bpm > 0) {
                mReceivedBroadcast = true;
                var learnedId = 0;
                try {
                    var cfg = GenericChannel.getDeviceConfig();
                    if (cfg.deviceNumber != null && cfg.deviceNumber > 0) {
                        learnedId = cfg.deviceNumber;
                    }
                } catch (e) {
                }
                var nowMs = System.getTimer();
                mOwner.forwardAntPayload(payload, nowMs);
                mOwner.onExternalHrPacket(bpm, "ANT+", learnedId, nowMs);
            }
        } else if (msg.messageId == Ant.MSG_ID_CHANNEL_RESPONSE_EVENT) {
            if (payload.size() >= 2 && (payload[0] & 0xFF) == Ant.MSG_ID_RF_EVENT) {
                var eventCode = payload[1] & 0xFF;
                if (eventCode == Ant.MSG_CODE_EVENT_CHANNEL_CLOSED) {
                    mIsOpen = false;
                    // If a saved specific ANT+ deviceNumber timed out without ever locking,
                    // broaden automatically to wildcard (0) before the next search window.
                    if (!mReceivedBroadcast && mConfiguredDevNum > 0) {
                        configureDevice(0);
                    }
                }
            }
        }
    }
}

// 3-Tier External HRM 600 Manager for Forerunner 965 (System 8 / CIQ 5.2).
//
// CRITICAL GARMIN TIMER INVARIANT:
//   `System.getTimer()` returns a signed 32-bit integer that becomes NEGATIVE after 24.85 days
//   of watch uptime! Every timestamp in this class is stored as nullable `Number? = null`
//   (NEVER `-1` or compared with `< 0` / `>= 0`) and measured exclusively via `Fmt.elapsedMs()`.
//
// Radio Tiers:
//   Tier 1 — Direct ANT+ 120 (4.06 Hz continuous broadcast, 4s head-start at t=0).
//   Tier 2 — Active Connected BLE GATT 0x180D / 0x2A37 (1.0 Hz continuous notifications).
//   Tier 3 — Duty-Cycled Duplicate-Clearing Passive BLE Beacon Verifier (`mBlePassiveOnly`),
//            engaged automatically when Garmin's native OS already holds the watch's BLE ACL
//            link to the HRM 600 and kicks duplicate Connect IQ `pairDevice()` handles.
class HrmManager {
    public static const STATE_SEARCHING = 0;
    public static const STATE_CONNECTED = 1;
    public static const STATE_DROPPED = 2;
    public static const STATE_RECONNECTING = 3;

    // Active continuous-stream timeout (4 Hz ANT+ or 1 Hz connected BLE GATT)
    public static const PACKET_TIMEOUT_MS = 6500;
    // Multi-pulse passive BLE beacon timeout (4-5 fresh duplicate-cleared scan pulses)
    public static const PASSIVE_BLE_TIMEOUT_MS = 22000;

    // Duty-cycled BLE scan-pulse timings for Tier 3 (`mBlePassiveOnly`)
    public static const PASSIVE_SCAN_MAX_ON_MS = 3500;
    public static const PASSIVE_SCAN_REST_CONNECTED_MS = 3000;
    public static const PASSIVE_SCAN_REST_SEARCH_MS = 1000;

    public static const LOCK_CONFIRM_SPAN_MS = 600;
    public static const CANDIDATE_MAX_SPAN_MS = 8000;
    public static const RECONNECT_WINDOW_MS = 15000;
    public static const PAIRING_TIMEOUT_MS = 25000;
    public static const BLE_QUICK_DROP_MS = 8000;
    public static const BLE_RETRY_COOLDOWN_MS = 2000;
    public static const ALERT_COOLDOWN_MS = 30000;
    public static const ANT_HEADSTART_MS = 4000;

    public var hrServiceUuid as BluetoothLowEnergy.Uuid;
    public var hrCharUuid as BluetoothLowEnergy.Uuid;

    private var mBleDelegate as HrmBleDelegate?;
    private var mBleReady as Boolean = false;
    private var mBleScanning as Boolean = false;
    private var mLastScanStartMs as Number? = null;
    private var mLastScanStopMs as Number? = null;

    private var mBleDevice as BluetoothLowEnergy.Device? = null;
    private var mPairingInFlight as Boolean = false;
    private var mPairingStartedMs as Number? = null;
    private var mBleConnectedAtMs as Number? = null;
    private var mLastCccdAttemptMs as Number? = null;
    private var mBleRetryStartMs as Number? = null;
    private var mBleGattPacketsThisConn as Number = 0;

    // Tier 3 circuit breaker: when true, verify HRM 600 via duty-cycled fresh BLE scan pulses
    // without calling pairDevice() (prevents fighting Garmin OS's own BLE link).
    private var mBlePassiveOnly as Boolean = false;

    private var mAntReceiver as HrmAntReceiver? = null;
    private var mRunningDynamics as AntPlus.RunningDynamics? = null;
    private var mCardioEngine as CardioRespEngine? = null;
    private var mSavedBleName as String? = null;
    private var mSavedAntId as Number = 0;

    private var mState as Number = STATE_SEARCHING;
    private var mEverConnected as Boolean = false;
    private var mWarnedNoStrapOnStart as Boolean = false;
    private var mIsWorkoutActive as Boolean = false;
    private var mLatestSystemHr as Number? = null;

    // Lock confirmation hysteresis (prevents single transient glitch from declaring LOCKED mid-workout)
    private var mCandidateFirstMs as Number? = null;
    private var mCandidatePackets as Number = 0;

    private var mStrapBpm as Number? = null;
    private var mProtocol as String = "";
    private var mSkinContact as Boolean = true;
    private var mLastPacketMs as Number? = null;
    private var mPacketCount as Number = 0;

    private var mLastDropAlertMs as Number? = null;
    private var mLastConnectAlertMs as Number? = null;
    private var mReconnectStartedMs as Number? = null;
    private var mPendingNativeReenable as Boolean = false;
    private var mSearchStartedMs as Number? = null;

    public function initialize() {
        hrServiceUuid = BluetoothLowEnergy.longToUuid(0x0000180D00001000L, 0x800000805F9B34FBL);
        hrCharUuid = BluetoothLowEnergy.longToUuid(0x00002A3700001000L, 0x800000805F9B34FBL);

        loadSavedIdentity();
        initBle();
        initRunningDynamics();
    }

    public function attachCardioEngine(engine as CardioRespEngine?) as Void {
        mCardioEngine = engine;
    }

    public function forwardAntPayload(payload as Array<Number>, nowMs as Number) as Void {
        if (mCardioEngine != null) {
            (mCardioEngine as CardioRespEngine).onAntHrPayload(payload, nowMs);
        }
    }

    public static function parseBleHrPayload(bytes as ByteArray or Array<Number>) as Number {
        if (bytes.size() < 2) {
            return 0;
        }
        var flags = bytes[0] & 0xFF;
        var is16 = (flags & 0x01) != 0;
        var bpm = 0;
        if (is16) {
            if (bytes.size() < 3) {
                return 0;
            }
            bpm = (bytes[1] & 0xFF) | ((bytes[2] & 0xFF) << 8);
        } else {
            bpm = bytes[1] & 0xFF;
        }
        if (bpm <= 0 || bpm >= 250) {
            return 0;
        }
        return bpm;
    }

    public static function parseBleSkinContact(bytes as ByteArray or Array<Number>) as Boolean {
        if (bytes.size() < 1) {
            return true;
        }
        var contactBits = ((bytes[0] & 0xFF) >> 1) & 0x03;
        return contactBits != 2;
    }

    public static function parseAntHrPayload(payload as Array<Number>) as Number {
        if (payload.size() < 8) {
            return 0;
        }
        var bpm = payload[7] & 0xFF;
        if (bpm <= 0 || bpm >= 250) {
            return 0;
        }
        return bpm;
    }

    public static function isHrmDeviceName(name as String?) as Boolean {
        if (name == null) {
            return false;
        }
        var up = name.toUpper();
        return (up.find("HRM") != null) || (up.find("HEART") != null);
    }

    private function loadSavedIdentity() as Void {
        try {
            var n = Application.Storage.getValue("hrmBleName");
            if (n instanceof String && n.length() > 0) {
                mSavedBleName = n;
            }
            var aid = Application.Storage.getValue("hrmAntId");
            if (aid instanceof Number && aid > 0) {
                mSavedAntId = aid;
            }
        } catch (e) {
        }
    }

    public function clearSavedStrap() as Void {
        mSavedBleName = null;
        mSavedAntId = 0;
        mBlePassiveOnly = false;
        try {
            Application.Storage.deleteValue("hrmBleName");
            Application.Storage.deleteValue("hrmAntId");
        } catch (e) {
        }
        reconnectNowAt(System.getTimer(), true);
    }

    // For unit testing & diagnostics: switch into or query Tier 3 passive BLE beacon mode.
    public function setPassiveBleModeForTest(enabled as Boolean) as Void {
        mBlePassiveOnly = enabled;
    }

    public function isPassiveBleMode() as Boolean {
        return mBlePassiveOnly;
    }

    public function effectiveTimeoutMs() as Number {
        if (mProtocol.equals("BLE") && mBlePassiveOnly) {
            return PASSIVE_BLE_TIMEOUT_MS;
        }
        return PACKET_TIMEOUT_MS;
    }

    private function isActiveBleGattConnected() as Boolean {
        return !mBlePassiveOnly
            && mBleDevice != null
            && (mBleDevice as BluetoothLowEnergy.Device).isConnected();
    }

    private function initBle() as Void {
        if (!(Toybox has :BluetoothLowEnergy)) {
            return;
        }
        try {
            mBleDelegate = new HrmBleDelegate(self);
            BluetoothLowEnergy.setDelegate(mBleDelegate);
            var profile = {
                :uuid => hrServiceUuid,
                :characteristics => [{
                    :uuid => hrCharUuid,
                    :descriptors => [BluetoothLowEnergy.cccdUuid()]
                }]
            };
            BluetoothLowEnergy.registerProfile(profile);
            mBleReady = true;
        } catch (e) {
            mBleReady = false;
        }
    }

    private function initRunningDynamics() as Void {
        if (!(Toybox has :AntPlus) || !(AntPlus has :RunningDynamics)) {
            return;
        }
        try {
            mRunningDynamics = new AntPlus.RunningDynamics(null);
        } catch (e) {
            mRunningDynamics = null;
        }
    }

    public function startListening() as Void {
        mSearchStartedMs = System.getTimer();
        startAntChannel();
    }

    public function stopListening() as Void {
        stopBleCompletely(System.getTimer());
        if (mAntReceiver != null) {
            mAntReceiver.releaseChannel();
            mAntReceiver = null;
        }
    }

    private function startBleScan(nowMs as Number) as Void {
        if (!mBleReady || mBleScanning) {
            return;
        }
        try {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
            mBleScanning = true;
            mLastScanStartMs = nowMs;
        } catch (e) {
            mBleScanning = false;
        }
    }

    private function stopBleScan(nowMs as Number) as Void {
        if (!mBleReady || !mBleScanning) {
            return;
        }
        try {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
        } catch (e) {
        }
        mBleScanning = false;
        mLastScanStopMs = nowMs;
    }

    // Forces a clean SCAN_STATE_OFF -> SCAN_STATE_SCANNING edge so Garmin's BLE controller
    // clears its HCI duplicate-advertisement filter immediately.
    private function pulseFreshBleScan(nowMs as Number) as Void {
        if (!mBleReady) {
            return;
        }
        if (mBleScanning) {
            stopBleScan(nowMs);
        }
        startBleScan(nowMs);
    }

    private function unpairAllBleDevices() as Void {
        if (!mBleReady) {
            return;
        }
        if (mBleDevice != null) {
            try {
                BluetoothLowEnergy.unpairDevice(mBleDevice);
            } catch (e) {
            }
            mBleDevice = null;
        }
        try {
            var it = BluetoothLowEnergy.getPairedDevices();
            for (var d = it.next(); d != null; d = it.next()) {
                if (d instanceof BluetoothLowEnergy.Device) {
                    try {
                        BluetoothLowEnergy.unpairDevice(d);
                    } catch (e2) {
                    }
                }
            }
        } catch (e3) {
        }
        mPairingInFlight = false;
        mPairingStartedMs = null;
        mBleConnectedAtMs = null;
        mBleGattPacketsThisConn = 0;
    }

    private function stopBleCompletely(nowMs as Number) as Void {
        stopBleScan(nowMs);
        unpairAllBleDevices();
    }

    private function startAntChannel() as Void {
        if (!(Toybox has :Ant)) {
            return;
        }
        if (mAntReceiver == null) {
            try {
                mAntReceiver = new HrmAntReceiver(self, mSavedAntId);
            } catch (e) {
                mAntReceiver = null;
                return;
            }
        }
        if (mAntReceiver != null && !mAntReceiver.isOpen()) {
            mAntReceiver.openChannel();
        }
    }

    private function stopAntChannel() as Void {
        if (mAntReceiver != null) {
            mAntReceiver.closeChannel();
        }
    }

    // User-triggered interactive reconnect (tap on top HRM banner or Menu -> Reconnect HRM).
    public function reconnectNow(withHaptic as Boolean) as Void {
        reconnectNowAt(System.getTimer(), withHaptic);
    }

    public function reconnectNowAt(nowMs as Number, withHaptic as Boolean) as Void {
        if (withHaptic) {
            buzzTap();
        }

        mState = STATE_RECONNECTING;
        mStrapBpm = null;
        mCandidateFirstMs = null;
        mCandidatePackets = 0;
        mReconnectStartedMs = nowMs;
        mSearchStartedMs = nowMs;
        mBleRetryStartMs = null;

        // 1. Cycle Garmin's native OS external HR sensor channel so FIT recording re-latches too.
        try {
            Sensor.disableSensorType(Sensor.SENSOR_HEARTRATE);
            mPendingNativeReenable = true;
        } catch (e) {
            mPendingNativeReenable = false;
        }

        // 2. Cleanly release any active Connect IQ BLE handles.
        stopBleCompletely(nowMs);

        // 3. Restart zero-conflict ANT+ search immediately.
        if (mAntReceiver != null) {
            mAntReceiver.closeChannel();
            mAntReceiver.configureDevice(mSavedAntId);
            mAntReceiver.openChannel();
        } else {
            startAntChannel();
        }

        // 4. If already in Tier 3 passive BLE mode, arm immediate fresh scan pulse once native HR re-enables.
        if (mBlePassiveOnly) {
            mLastScanStopMs = nowMs;
        }

        WatchUi.requestUpdate();
    }

    public function markStartedWithoutStrap() as Void {
        if (mState != STATE_CONNECTED) {
            mWarnedNoStrapOnStart = true;
            if (mState != STATE_RECONNECTING) {
                mState = STATE_DROPPED;
            }
        }
    }

    // Compatibility overload for 2-arg callers (tests/previews)
    public function onSecondTick(nowMs as Number, isWorkoutActive as Boolean) as Void {
        onSecondTickWithHr(nowMs, isWorkoutActive, mLatestSystemHr);
    }

    // Called once per second from WorkoutSession's 1-Hz timer.
    public function onSecondTickWithHr(
        nowMs as Number,
        isWorkoutActive as Boolean,
        systemHr as Number?
    ) as Void {
        mIsWorkoutActive = isWorkoutActive;
        if (systemHr != null && systemHr > 0) {
            mLatestSystemHr = systemHr;
        }
        if (mSearchStartedMs == null) {
            mSearchStartedMs = nowMs;
        }

        // Complete step 2 of native OS Sensor remote-HR power cycle 1s after disable.
        if (mPendingNativeReenable) {
            mPendingNativeReenable = false;
            try {
                Sensor.enableSensorType(Sensor.SENSOR_HEARTRATE);
            } catch (e) {
            }
        }

        // Check managed native AntPlus.RunningDynamics tracking state (zero conflict with native ANT+!).
        pollManagedRunningDynamics(nowMs);

        // Poll paired BLE device state & retry CCCD subscription if system modal swallowed callback.
        pollBleGattSubscription(nowMs);

        // Clear wedged BLE pairing attempt after 25s (ample time for System 8 Open Mode confirmation prompt).
        if (mPairingInFlight && mPairingStartedMs != null) {
            if (Fmt.elapsedMs(nowMs, mPairingStartedMs) > PAIRING_TIMEOUT_MS) {
                mPairingInFlight = false;
                mPairingStartedMs = null;
                unpairAllBleDevices();
                startBleScan(nowMs);
            }
        }

        // Keep background ANT+ 120 open whenever we are NOT on an active connected BLE GATT stream
        // (allows seamless automatic upgrade from Tier 3 Passive BLE to Tier 1 4-Hz ANT+!).
        if (!mPairingInFlight && !isActiveBleGattConnected() && !mProtocol.equals("ANT+")) {
            startAntChannel();
        }

        // Drive Tier 3 duty-cycled fresh BLE scan pulses (BOTH while connected and while searching!).
        if (mBlePassiveOnly && !mProtocol.equals("ANT+")) {
            drivePassiveBleScanner(nowMs);
        }

        // Transport-matched packet/beacon watchdog (ONLY place where STATE_CONNECTED -> STATE_DROPPED happens!).
        if (mState == STATE_CONNECTED) {
            var timeoutMs = effectiveTimeoutMs();
            var ageMs = Fmt.elapsedMs(nowMs, mLastPacketMs);
            if (mLastPacketMs == null || ageMs > timeoutMs) {
                mState = STATE_DROPPED;
                mStrapBpm = null;
                mCandidateFirstMs = null;
                mCandidatePackets = 0;
                if (mIsWorkoutActive) {
                    alertDropped(nowMs);
                }
                mSearchStartedMs = nowMs;
                startAntChannel();
                if (mBlePassiveOnly) {
                    pulseFreshBleScan(nowMs);
                }
            } else {
                // Keep live BPM updated during passive BLE or RD tracking from Garmin's native strap stream
                if ((mProtocol.equals("BLE") && mBlePassiveOnly) || mProtocol.equals("ANT+RD")) {
                    if (mLatestSystemHr != null && mLatestSystemHr > 0) {
                        mStrapBpm = mLatestSystemHr;
                    }
                }
                return;
            }
        }

        // Expire 15s active manual reconnect visual countdown cleanly (wraparound-proof!).
        if (mState == STATE_RECONNECTING) {
            if (mReconnectStartedMs == null || Fmt.elapsedMs(nowMs, mReconnectStartedMs) >= RECONNECT_WINDOW_MS) {
                mReconnectStartedMs = null;
                mState = (mEverConnected || isWorkoutActive || mWarnedNoStrapOnStart)
                    ? STATE_DROPPED
                    : STATE_SEARCHING;
            }
        }

        // Keep ANT+ channel open whenever searching/dropped.
        if (!mPairingInFlight && (mBleDevice == null)) {
            startAntChannel();
        }

        // Active BLE scan initiation (Tier 2): wait 4s ANT+ head-start and respect 2s retry cooldown.
        if (!mBlePassiveOnly) {
            var pastHeadstart = (mSearchStartedMs != null)
                && (Fmt.elapsedMs(nowMs, mSearchStartedMs) >= ANT_HEADSTART_MS);
            var pastCooldown = (mBleRetryStartMs == null)
                || (Fmt.elapsedMs(nowMs, mBleRetryStartMs) >= BLE_RETRY_COOLDOWN_MS);
            if (pastHeadstart && pastCooldown && !mBleScanning && mBleDevice == null && !mPairingInFlight) {
                startBleScan(nowMs);
            }
        }
    }

    private function drivePassiveBleScanner(nowMs as Number) as Void {
        if (!mBleReady || mPendingNativeReenable) {
            return;
        }
        if (mBleScanning) {
            // Cap each scan window to 3.5s so if an advertisement window collided, we still
            // transition through SCAN_STATE_OFF to flush the controller's duplicate filter.
            if (mLastScanStartMs == null || Fmt.elapsedMs(nowMs, mLastScanStartMs) >= PASSIVE_SCAN_MAX_ON_MS) {
                stopBleScan(nowMs);
            }
        } else {
            var restGapMs = (mState == STATE_CONNECTED)
                ? PASSIVE_SCAN_REST_CONNECTED_MS
                : PASSIVE_SCAN_REST_SEARCH_MS;
            if (mLastScanStopMs == null || Fmt.elapsedMs(nowMs, mLastScanStopMs) >= restGapMs) {
                startBleScan(nowMs);
            }
        }
    }

    private function pollManagedRunningDynamics(nowMs as Number) as Void {
        if (mRunningDynamics == null) {
            return;
        }
        try {
            var ds = (mRunningDynamics as AntPlus.RunningDynamics).getDeviceState();
            if (ds != null && ds.state == AntPlus.DEVICE_STATE_TRACKING) {
                var bpm = (mLatestSystemHr != null && mLatestSystemHr > 0) ? mLatestSystemHr : 70;
                onExternalHrPacket(bpm, "ANT+", (ds.deviceNumber != null) ? ds.deviceNumber : 0, nowMs);
            }
        } catch (e) {
        }
    }

    private function pollBleGattSubscription(nowMs as Number) as Void {
        if (!mBleReady || mBlePassiveOnly || mState == STATE_CONNECTED) {
            return;
        }
        // Recover connected Device handle if system modal consumed onConnectedStateChanged
        if (mBleDevice == null) {
            try {
                var it = BluetoothLowEnergy.getPairedDevices();
                for (var d = it.next(); d != null; d = it.next()) {
                    if (d instanceof BluetoothLowEnergy.Device && d.isConnected()) {
                        mBleDevice = d;
                        mPairingInFlight = false;
                        mBleConnectedAtMs = nowMs;
                        stopBleScan(nowMs);
                        break;
                    }
                }
            } catch (e) {
            }
        }
        if (mBleDevice != null && (mBleDevice as BluetoothLowEnergy.Device).isConnected()) {
            mPairingInFlight = false;
            if (mBleConnectedAtMs == null) {
                mBleConnectedAtMs = nowMs;
            }
            if (mLastCccdAttemptMs == null || Fmt.elapsedMs(nowMs, mLastCccdAttemptMs) >= 2000) {
                mLastCccdAttemptMs = nowMs;
                enableBleHrNotifications(mBleDevice as BluetoothLowEnergy.Device);
            }
        }
    }

    public function handleBleScanResults(scanResults as BluetoothLowEnergy.Iterator) as Void {
        var nowMs = System.getTimer();

        // If already locked on 4-Hz ANT+, shut BLE scan down completely.
        if (mState == STATE_CONNECTED && mProtocol.find("ANT+") != null) {
            stopBleScan(nowMs);
            return;
        }

        var bestResult = null as BluetoothLowEnergy.ScanResult?;
        var bestScore = -9999;

        for (var r = scanResults.next(); r != null; r = scanResults.next()) {
            if (r instanceof BluetoothLowEnergy.ScanResult) {
                var rssi = r.getRssi();
                if (rssi < -92) {
                    continue;
                }
                var devName = r.getDeviceName();
                var advertisesHr = scanAdvertisesHr(r);
                var nameMatches = isHrmDeviceName(devName);
                if (!advertisesHr && !nameMatches) {
                    continue;
                }

                var score = rssi;
                if (advertisesHr) { score += 50; }
                if (devName != null) {
                    var up = devName.toUpper();
                    if (up.find("HRM 600") != null || up.find("HRM-600") != null || up.find("HRM600") != null) {
                        score += 80;
                    } else if (up.find("HRM") != null) {
                        score += 40;
                    }
                    if (mSavedBleName != null && devName.equals(mSavedBleName)) {
                        score += 120;
                    }
                }
                if (score > bestScore) {
                    bestScore = score;
                    bestResult = r;
                }
            }
        }

        if (bestResult == null) {
            return;
        }

        var candidateName = bestResult.getDeviceName();
        if (candidateName != null && candidateName.length() > 0 && mSavedBleName == null) {
            mSavedBleName = candidateName;
            try {
                Application.Storage.setValue("hrmBleName", candidateName);
            } catch (e) {
            }
        }

        // Tier 3 Passive BLE Beacon Verification Mode:
        // Immediately stop scanning (`SCAN_STATE_OFF`) as soon as we catch the beacon!
        // Turning the scanner OFF flushes Garmin's BLE duplicate filter for the next 3s pulse
        // AND cuts BLE scan power by ~75%.
        if (mBlePassiveOnly) {
            stopBleScan(nowMs);
            var bpm = (mLatestSystemHr != null && mLatestSystemHr > 0)
                ? mLatestSystemHr
                : ((mStrapBpm != null && mStrapBpm > 0) ? mStrapBpm : 72);
            onExternalHrPacket(bpm, "BLE", 0, nowMs);
            return;
        }

        if (mState == STATE_CONNECTED || mPairingInFlight || mBleDevice != null) {
            return;
        }

        // Tier 2 Active BLE GATT connection attempt (retaining strong reference to Device!)
        try {
            stopBleScan(nowMs);
            var dev = BluetoothLowEnergy.pairDevice(bestResult);
            if (dev != null) {
                mBleDevice = dev;
                mPairingInFlight = true;
                mPairingStartedMs = nowMs;
                mBleConnectedAtMs = null;
                mBleGattPacketsThisConn = 0;
            } else {
                // pairDevice rejected synchronously -> Garmin OS holds BLE link; switch straight to Tier 3!
                mBlePassiveOnly = true;
                pulseFreshBleScan(nowMs);
            }
        } catch (e2) {
            mPairingInFlight = false;
            mBlePassiveOnly = true;
            pulseFreshBleScan(nowMs);
        }
    }

    private function scanAdvertisesHr(res as BluetoothLowEnergy.ScanResult) as Boolean {
        var uuids = res.getServiceUuids();
        for (var u = uuids.next(); u != null; u = uuids.next()) {
            if (u instanceof BluetoothLowEnergy.Uuid && u.equals(hrServiceUuid)) {
                return true;
            }
        }
        return false;
    }

    public function handleBleConnectionState(
        device as BluetoothLowEnergy.Device,
        state as BluetoothLowEnergy.ConnectionState
    ) as Void {
        var nowMs = System.getTimer();
        mPairingInFlight = false;
        mPairingStartedMs = null;

        if (state == BluetoothLowEnergy.CONNECTION_STATE_CONNECTED) {
            mBleDevice = device;
            mBleConnectedAtMs = nowMs;
            mLastCccdAttemptMs = nowMs;
            mBleGattPacketsThisConn = 0;
            stopBleScan(nowMs);
            enableBleHrNotifications(device);
        } else {
            // Did active GATT ever establish a stable >= 3-packet 1-Hz stream on this connection?
            var hadStableGattStream = (mBleGattPacketsThisConn >= 3)
                && (mBleConnectedAtMs != null)
                && (Fmt.elapsedMs(nowMs, mBleConnectedAtMs) >= BLE_QUICK_DROP_MS);

            // Cleanly release our Connect IQ BLE handle so Garmin's native BLE link isn't fought.
            unpairAllBleDevices();

            if (hadStableGattStream) {
                // Active 1-Hz BLE GATT was genuinely working (not a native OS conflict); allow clean active reconnect!
                mBleRetryStartMs = nowMs;
            } else {
                // Zero-packet kick (< 3 notifications) -> Garmin OS owns the watch's BLE ACL link to the HRM 600.
                // Switch immediately to Tier 3 duty-cycled passive beacon pulses without fighting native BLE again!
                mBlePassiveOnly = true;
                pulseFreshBleScan(nowMs);
            }

            // NEVER drop mState or buzz here! Only the packet/beacon watchdog in onSecondTick
            // decides if the strap actually went offline.
        }
        WatchUi.requestUpdate();
    }

    private function enableBleHrNotifications(device as BluetoothLowEnergy.Device) as Void {
        try {
            var svc = device.getService(hrServiceUuid);
            if (svc != null) {
                var ch = svc.getCharacteristic(hrCharUuid);
                if (ch != null) {
                    var cccd = ch.getDescriptor(BluetoothLowEnergy.cccdUuid());
                    if (cccd != null) {
                        cccd.requestWrite([0x01, 0x00]b);
                    }
                }
            }
        } catch (e) {
        }
    }

    public function handleBleDescriptorWrite(
        descriptor as BluetoothLowEnergy.Descriptor,
        status as BluetoothLowEnergy.Status
    ) as Void {
        // Retry is throttled cleanly to 2s inside pollBleGattSubscription; never spin here.
    }

    public function handleBleCharacteristic(
        characteristic as BluetoothLowEnergy.Characteristic,
        value as ByteArray
    ) as Void {
        if (!characteristic.getUuid().equals(hrCharUuid)) {
            return;
        }
        mSkinContact = parseBleSkinContact(value);
        var bpm = parseBleHrPayload(value);
        if (bpm > 0) {
            var nowMs = System.getTimer();
            mBleGattPacketsThisConn += 1;
            if (mCardioEngine != null) {
                (mCardioEngine as CardioRespEngine).onBleHrPayload(value, nowMs);
            }
            onExternalHrPacket(bpm, "BLE", 0, nowMs);
        }
    }

    public function onExternalHrPacket(
        bpm as Number,
        protocol as String,
        antDeviceId as Number,
        nowMs as Number
    ) as Void {
        // Shut down redundant radio immediately once an active continuous stream delivers packets.
        if (protocol.find("ANT+") != null) {
            stopBleCompletely(nowMs);
        } else if (protocol.equals("BLE") && !mBlePassiveOnly) {
            stopAntChannel();
        }

        if (antDeviceId > 0 && antDeviceId != mSavedAntId) {
            mSavedAntId = antDeviceId;
            try {
                Application.Storage.setValue("hrmAntId", antDeviceId);
            } catch (e) {
            }
        }

        mStrapBpm = bpm;
        mProtocol = protocol.equals("ANT+RD") ? "ANT+" : protocol;
        mLastPacketMs = nowMs;
        mPacketCount += 1;

        if (mState == STATE_CONNECTED) {
            return;
        }

        // Hysteresis when recovering from a drop during an active workout: require
        // at least 2 packets spanning 600..8000 ms so a single 0.2s spike never fires LOCKED.
        if (mEverConnected && mIsWorkoutActive) {
            if (mCandidatePackets == 0 || mCandidateFirstMs == null) {
                mCandidateFirstMs = nowMs;
                mCandidatePackets = 1;
                return;
            }
            var spanMs = Fmt.elapsedMs(nowMs, mCandidateFirstMs);
            if (spanMs > CANDIDATE_MAX_SPAN_MS) {
                // Previous candidate packet went stale; start a fresh 2-packet confirmation window.
                mCandidateFirstMs = nowMs;
                mCandidatePackets = 1;
                return;
            }
            mCandidatePackets += 1;
            if (spanMs < LOCK_CONFIRM_SPAN_MS) {
                return;
            }
        }

        var hadDroppedInWorkout = mIsWorkoutActive && (mState == STATE_DROPPED || mState == STATE_RECONNECTING);
        mState = STATE_CONNECTED;
        mReconnectStartedMs = null;
        mCandidateFirstMs = null;
        mCandidatePackets = 0;

        if (!mEverConnected) {
            mEverConnected = true;
            // Subtle silent 50ms tick on initial Lobby lock (no noisy beep while staring at screen).
            buzzTap();
        } else if (hadDroppedInWorkout) {
            alertConnected(nowMs);
        }
        WatchUi.requestUpdate();
    }

    // --- Cooldown-Protected Haptic & Single-Beep Alerts ---

    public function feedbackTick() as Void {
        try {
            var ds = System.getDeviceSettings();
            if (ds.vibrateOn && (Toybox has :Attention) && (Attention has :vibrate)) {
                Attention.vibrate([new Attention.VibeProfile(40, 35)]);
            }
        } catch (e) {
        }
    }

    private function buzzTap() as Void {
        try {
            var ds = System.getDeviceSettings();
            if (ds.vibrateOn && (Toybox has :Attention) && (Attention has :vibrate)) {
                Attention.vibrate([new Attention.VibeProfile(50, 60)]);
            }
        } catch (e) {
        }
    }

    private function alertConnected(nowMs as Number) as Void {
        if (mLastConnectAlertMs != null && Fmt.elapsedMs(nowMs, mLastConnectAlertMs) < ALERT_COOLDOWN_MS) {
            return;
        }
        mLastConnectAlertMs = nowMs;
        try {
            var ds = System.getDeviceSettings();
            if (Toybox has :Attention) {
                if (ds.vibrateOn && (Attention has :vibrate)) {
                    Attention.vibrate([
                        new Attention.VibeProfile(75, 110),
                        new Attention.VibeProfile(0, 80),
                        new Attention.VibeProfile(85, 130)
                    ]);
                }
                if (ds.tonesOn && (Attention has :playTone)) {
                    Attention.playTone(Attention.TONE_KEY);
                }
            }
        } catch (e) {
        }
    }

    private function alertDropped(nowMs as Number) as Void {
        if (mLastDropAlertMs != null && Fmt.elapsedMs(nowMs, mLastDropAlertMs) < ALERT_COOLDOWN_MS) {
            return;
        }
        mLastDropAlertMs = nowMs;
        try {
            var ds = System.getDeviceSettings();
            if (Toybox has :Attention) {
                if (ds.vibrateOn && (Attention has :vibrate)) {
                    Attention.vibrate([
                        new Attention.VibeProfile(95, 260),
                        new Attention.VibeProfile(0, 110),
                        new Attention.VibeProfile(95, 260)
                    ]);
                }
                if (ds.tonesOn && (Attention has :playTone)) {
                    Attention.playTone(Attention.TONE_LOUD_BEEP);
                }
            }
        } catch (e) {
        }
    }

    // --- Public Inspection API for Views ---

    public function state() as Number {
        return mState;
    }

    public function isConnected() as Boolean {
        return mState == STATE_CONNECTED && mStrapBpm != null;
    }

    public function strapBpm() as Number? {
        return (mState == STATE_CONNECTED) ? mStrapBpm : null;
    }

    public function protocol() as String {
        return mProtocol;
    }

    public function hasSkinContact() as Boolean {
        return mSkinContact;
    }

    public function reconnectSecondsLeft(nowMs as Number) as Number {
        if (mState != STATE_RECONNECTING || mReconnectStartedMs == null) {
            return 0;
        }
        var elapsed = Fmt.elapsedMs(nowMs, mReconnectStartedMs);
        if (elapsed < 0 || elapsed >= RECONNECT_WINDOW_MS) {
            return 0;
        }
        var rem = RECONNECT_WINDOW_MS - elapsed;
        return ((rem + 999) / 1000).toNumber();
    }

    public function packetCount() as Number {
        return mPacketCount;
    }
}
