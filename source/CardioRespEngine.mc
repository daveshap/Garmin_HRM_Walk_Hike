import Toybox.Lang;
import Toybox.Math;

// Real-time R-R Beat-to-Beat HRV (O(1) rMSSD & O(N) Prefix-Sum DFA alpha-1), Dual-Source
// Respiration Rate (Garmin Firstbeat + R-R Respiratory Sinus Arrhythmia), Locomotor-Respiratory
// Coupling (Steps:Breath), Smoothed Trail Grade %, Minetti (2002) Metabolic Slope Cost,
// and Self-Calibrating "Hill & Effort Impact" Tri-System Comparison Engine.
//
// Engineered for Connect IQ VM bytecode efficiency:
//   - Zero heap allocations per heartbeat
//   - O(1) sliding rMSSD ring buffer
//   - O(N) prefix-sum closed-form DFA alpha-1 (eliminates O(N * numScales) inner loops)
class CardioRespEngine {
    private static const RR_CAP = 96;
    private static const DIFF_CAP = 18;
    private static const GRADE_CAP = 16;

    // Fixed 96-beat artifact-cleaned R-R ring buffer (in milliseconds)
    private var mCleanRr as Array<Number>;
    private var mCleanHead as Number = 0;
    private var mCleanCount as Number = 0;
    private var mConsecutivePairs as Boolean = false;

    // O(1) sliding squared-difference ring buffer for instant zero-loop rMSSD
    private var mDiffSqRing as Array<Float>;
    private var mDiffHead as Number = 0;
    private var mDiffCount as Number = 0;
    private var mDiffSqSum as Float = 0.0f;

    // Pre-allocated scratch buffers for zero-alloc median5 & prefix-sum DFA alpha-1
    private var mRecent5 as Array<Number>;
    private var mSort5 as Array<Number>;
    private var mRecent5Count as Number = 0;
    private var mRecent5Pos as Number = 0;
    private var mConsecRejected as Number = 0;

    private var mP1 as Array<Float>;
    private var mP2 as Array<Float>;
    private var mPk as Array<Float>;
    private var mScales as Array<Number>;

    // ANT+ Device Type 120 (0x78) beat counter & 1/1024s timestamp state
    private var mAntLastBeatCount as Number? = null;
    private var mAntLastBeatTime1024 as Number? = null;
    private var mStrapBatteryPct as Number? = null;

    // Nullable System.getTimer() timestamps (wraparound-safe via Fmt.elapsedMs)
    private var mLastDirectRrAtMs as Number? = null;
    private var mLastAnyRrAtMs as Number? = null;

    // Live HRV metrics
    private var mPrevCleanRr as Number = 0;
    private var mRmssdVal as Float? = null;
    private var mDfaAlpha1 as Float? = null;
    private var mTicksSinceDfa as Number = 0;

    // Real-time R-R Respiratory Sinus Arrhythmia (RSA) cycle detector
    private var mRrSlowMean as Float = 0.0f;
    private var mRsaPrevSign as Number = 0;
    private var mRsaCycleDur as Number = 0;
    private var mRsaPeakSwing as Float = 0.0f;
    private var mRsaHalfCrossed as Boolean = false;
    private var mRsaBrpm as Float? = null;

    // Fused Respiration & Step-to-Breath Coupling
    private var mLiveBrpm as Float? = null;
    private var mLiveCadenceSpm as Number = 0;

    // Rolling 16-second distance/altitude ring buffer for jitter-free Grade %
    private var mGradeDistM as Array<Float>;
    private var mGradeAltM as Array<Float>;
    private var mGradeValid as Array<Boolean>;
    private var mGradeHead as Number = 0;
    private var mGradePct as Float = 0.0f;
    private var mHasGrade as Boolean = false;
    private var mSlopeMult as Float = 1.0f;

    // Self-calibrating Personal Flat-Cruise Baseline (Walk & Hike)
    private var mBaseHr as Float = 106.0f;
    private var mBaseBrpm as Float = 18.0f;
    private var mBaseRmssd as Float = 32.0f;
    private var mBaseSeededFromLobby as Boolean = false;
    private var mFlatMovingTicks as Number = 0;

    // Latest live snapshot for Hill Impact deltas
    private var mLiveHr as Number? = null;
    private var mMaxHrRef as Number = 185;
    private var mStrapActive as Boolean = false;

    public function initialize() {
        mCleanRr = new Array<Number>[RR_CAP];
        for (var i = 0; i < RR_CAP; i++) {
            mCleanRr[i] = 0;
        }

        mDiffSqRing = new Array<Float>[DIFF_CAP];
        for (var d = 0; d < DIFF_CAP; d++) {
            mDiffSqRing[d] = 0.0f;
        }

        mRecent5 = [0, 0, 0, 0, 0] as Array<Number>;
        mSort5 = [0, 0, 0, 0, 0] as Array<Number>;

        mP1 = new Array<Float>[RR_CAP + 1];
        mP2 = new Array<Float>[RR_CAP + 1];
        mPk = new Array<Float>[RR_CAP + 1];
        for (var p = 0; p <= RR_CAP; p++) {
            mP1[p] = 0.0f;
            mP2[p] = 0.0f;
            mPk[p] = 0.0f;
        }
        mScales = [4, 6, 8, 10, 12, 16] as Array<Number>;

        mGradeDistM = new Array<Float>[GRADE_CAP];
        mGradeAltM = new Array<Float>[GRADE_CAP];
        mGradeValid = new Array<Boolean>[GRADE_CAP];
        for (var j = 0; j < GRADE_CAP; j++) {
            mGradeDistM[j] = 0.0f;
            mGradeAltM[j] = 0.0f;
            mGradeValid[j] = false;
        }
    }

    public function resetForNewWorkout(z1FloorBpm as Number, maxHrBpm as Number) as Void {
        mCleanHead = 0;
        mCleanCount = 0;
        mConsecutivePairs = false;

        for (var d = 0; d < DIFF_CAP; d++) {
            mDiffSqRing[d] = 0.0f;
        }
        mDiffHead = 0;
        mDiffCount = 0;
        mDiffSqSum = 0.0f;

        mRecent5Count = 0;
        mRecent5Pos = 0;
        mConsecRejected = 0;
        mPrevCleanRr = 0;
        mTicksSinceDfa = 0;
        mDfaAlpha1 = null;

        mRsaPrevSign = 0;
        mRsaCycleDur = 0;
        mRsaPeakSwing = 0.0f;
        mRsaHalfCrossed = false;

        for (var j = 0; j < GRADE_CAP; j++) {
            mGradeDistM[j] = 0.0f;
            mGradeAltM[j] = 0.0f;
            mGradeValid[j] = false;
        }
        mGradeHead = 0;
        mGradePct = 0.0f;
        mHasGrade = false;
        mSlopeMult = 1.0f;
        mFlatMovingTicks = 0;

        if (maxHrBpm >= 130 && maxHrBpm <= 230) {
            mMaxHrRef = maxHrBpm;
        }

        if (!mBaseSeededFromLobby) {
            var seedHr = (z1FloorBpm >= 75 && z1FloorBpm <= 145) ? (z1FloorBpm + 6).toFloat() : 106.0f;
            mBaseHr = seedHr;
            mBaseBrpm = 18.0f;
            mBaseRmssd = 32.0f;
        }
    }

    // ------------------------------------------------------------------ 1. R-R Packet Parsers

    public function onAntHrPayload(payload as Array<Number>, nowMs as Number) as Void {
        if (payload.size() < 8) {
            return;
        }
        var bpm = payload[7] & 0xFF;
        if (bpm <= 0 || bpm >= 250) {
            return;
        }

        var page = payload[0] & 0x7F;
        if (page == 7) {
            var pct = payload[1] & 0xFF;
            if (pct >= 0 && pct <= 100) {
                mStrapBatteryPct = pct;
            }
        }

        var beatTime = (payload[4] & 0xFF) | ((payload[5] & 0xFF) << 8);
        var beatCount = payload[6] & 0xFF;

        if (mAntLastBeatCount == null || mAntLastBeatTime1024 == null) {
            mAntLastBeatCount = beatCount;
            mAntLastBeatTime1024 = beatTime;
            if (page == 4) {
                var prevTime0 = (payload[2] & 0xFF) | ((payload[3] & 0xFF) << 8);
                var dt0 = (beatTime - prevTime0) & 0xFFFF;
                if (dt0 > 0) {
                    var rr0 = Fmt.round((dt0.toFloat() * 1000.0f) / 1024.0f);
                    mLastDirectRrAtMs = nowMs;
                    ingestRawRr(rr0, nowMs);
                }
            }
            return;
        }

        var dCount = (beatCount - (mAntLastBeatCount as Number)) & 0xFF;
        if (dCount == 0) {
            return;
        }

        var prevBeatTime = mAntLastBeatTime1024 as Number;
        mAntLastBeatCount = beatCount;
        mAntLastBeatTime1024 = beatTime;

        if (dCount == 1) {
            var dt1 = (beatTime - prevBeatTime) & 0xFFFF;
            var rr1 = Fmt.round((dt1.toFloat() * 1000.0f) / 1024.0f);
            mLastDirectRrAtMs = nowMs;
            ingestRawRr(rr1, nowMs);
        } else if (dCount == 2 && page == 4) {
            var midTime = (payload[2] & 0xFF) | ((payload[3] & 0xFF) << 8);
            var dtA = (midTime - prevBeatTime) & 0xFFFF;
            var dtB = (beatTime - midTime) & 0xFFFF;
            mLastDirectRrAtMs = nowMs;
            ingestRawRr(Fmt.round((dtA.toFloat() * 1000.0f) / 1024.0f), nowMs);
            ingestRawRr(Fmt.round((dtB.toFloat() * 1000.0f) / 1024.0f), nowMs);
        } else {
            mConsecutivePairs = false;
        }
    }

    public function onBleHrPayload(bytes as ByteArray or Array<Number>, nowMs as Number) as Void {
        var sz = bytes.size();
        if (sz < 2) {
            return;
        }
        var flags = bytes[0] & 0xFF;
        if ((flags & 0x10) == 0) {
            return;
        }
        var off = 1 + (((flags & 0x01) != 0) ? 2 : 1) + (((flags & 0x08) != 0) ? 2 : 0);
        while (off + 1 < sz) {
            var rr1024 = (bytes[off] & 0xFF) | ((bytes[off + 1] & 0xFF) << 8);
            off += 2;
            if (rr1024 > 0) {
                var rr = Fmt.round((rr1024.toFloat() * 1000.0f) / 1024.0f);
                mLastDirectRrAtMs = nowMs;
                ingestRawRr(rr, nowMs);
            }
        }
    }

    public function onSystemRrIntervals(intervals as Array<Number>, strapConnected as Boolean, nowMs as Number) as Void {
        if (!strapConnected) {
            return;
        }
        if (mLastDirectRrAtMs != null && Fmt.elapsedMs(nowMs, mLastDirectRrAtMs) <= 2500) {
            return;
        }
        for (var i = 0; i < intervals.size(); i++) {
            var rr = intervals[i];
            if (rr != null && rr > 0) {
                ingestRawRr(rr, nowMs);
            }
        }
    }

    // ------------------------------------------------------------------ 2. Zero-Alloc O(1) Beat Ingestion & O(N) DFA a1

    public function ingestRawRr(rr as Number, nowMs as Number) as Void {
        if (rr < 260 || rr > 2000) {
            mConsecutivePairs = false;
            return;
        }

        if (mRecent5Count >= 5) {
            var med = median5InPlace();
            var diff = (rr - med).abs();
            var limit = (med * 24) / 100;
            if (diff > limit && mConsecRejected < 3) {
                mConsecRejected += 1;
                mConsecutivePairs = false;
                return;
            }
        }

        mConsecRejected = 0;
        mRecent5[mRecent5Pos] = rr;
        mRecent5Pos = (mRecent5Pos + 1) % 5;
        if (mRecent5Count < 5) {
            mRecent5Count += 1;
        }

        mLastAnyRrAtMs = nowMs;

        mCleanRr[mCleanHead] = rr;
        mCleanHead = (mCleanHead + 1) % RR_CAP;
        if (mCleanCount < RR_CAP) {
            mCleanCount += 1;
        }

        // O(1) sliding rMSSD update (zero inner loops!)
        if (mConsecutivePairs && mPrevCleanRr > 0) {
            var d = (rr - mPrevCleanRr).toFloat();
            if (d.abs() <= 150.0f) {
                var dsq = d * d;
                if (mDiffCount >= DIFF_CAP) {
                    mDiffSqSum -= mDiffSqRing[mDiffHead];
                } else {
                    mDiffCount += 1;
                }
                mDiffSqRing[mDiffHead] = dsq;
                mDiffHead = (mDiffHead + 1) % DIFF_CAP;
                mDiffSqSum += dsq;
                if (mDiffSqSum < 0.0f) { mDiffSqSum = 0.0f; }

                if (mDiffCount >= 4) {
                    var rawRmssd = Math.sqrt(mDiffSqSum / mDiffCount.toFloat()).toFloat();
                    if (rawRmssd < 1.0f) { rawRmssd = 1.0f; }
                    if (rawRmssd > 180.0f) { rawRmssd = 180.0f; }
                    mRmssdVal = (mRmssdVal == null)
                        ? rawRmssd
                        : ((mRmssdVal as Float) * 0.62f + rawRmssd * 0.38f);
                }
            }
        }
        mPrevCleanRr = rr;
        mConsecutivePairs = true;

        updateRsaRespiration(rr);
    }

    private function median5InPlace() as Number {
        mSort5[0] = mRecent5[0];
        mSort5[1] = mRecent5[1];
        mSort5[2] = mRecent5[2];
        mSort5[3] = mRecent5[3];
        mSort5[4] = mRecent5[4];
        for (var i = 1; i < 5; i++) {
            var key = mSort5[i];
            var j = i - 1;
            while (j >= 0 && mSort5[j] > key) {
                mSort5[j + 1] = mSort5[j];
                j -= 1;
            }
            mSort5[j + 1] = key;
        }
        return mSort5[2];
    }

    private function updateRsaRespiration(rr as Number) as Void {
        var rrf = rr.toFloat();
        if (mRrSlowMean <= 0.0f) {
            mRrSlowMean = rrf;
            return;
        }
        mRrSlowMean = mRrSlowMean * 0.82f + rrf * 0.18f;
        var rsa = rrf - mRrSlowMean;

        mRsaCycleDur += rr;
        if (rsa.abs() > mRsaPeakSwing) {
            mRsaPeakSwing = rsa.abs();
        }

        var sign = (rsa >= 0.0f) ? 1 : -1;
        if (mRsaPrevSign == 0) {
            mRsaPrevSign = sign;
            return;
        }

        if (sign != mRsaPrevSign) {
            if (!mRsaHalfCrossed) {
                mRsaHalfCrossed = true;
            } else {
                if (mRsaCycleDur >= 1050 && mRsaCycleDur <= 7500 && mRsaPeakSwing >= 1.2f) {
                    var instBrpm = 60000.0f / mRsaCycleDur.toFloat();
                    if (instBrpm >= 8.0f && instBrpm <= 58.0f) {
                        mRsaBrpm = (mRsaBrpm == null)
                            ? instBrpm
                            : ((mRsaBrpm as Float) * 0.76f + instBrpm * 0.24f);
                    }
                }
                mRsaCycleDur = 0;
                mRsaPeakSwing = 0.0f;
                mRsaHalfCrossed = false;
            }
            mRsaPrevSign = sign;
        } else if (mRsaCycleDur > 8500) {
            mRsaCycleDur = 0;
            mRsaPeakSwing = 0.0f;
            mRsaHalfCrossed = false;
        }
    }

    // Exact O(N) Prefix-Sum Detrended Fluctuation Analysis short-term exponent (DFA alpha-1):
    // Builds P1[k]=sum(y), P2[k]=sum(y^2), Pk[k]=sum(k*y) in ONE single O(N) pass, then evaluates
    // linear-detrended RSS of every box [a, a+n) in O(1) without any inner loop over box elements!
    public function recomputeDfaAlpha1() as Float? {
        var nTotal = mCleanCount;
        if (nTotal < 36) {
            return null;
        }

        var startIdx = (mCleanHead - nTotal + RR_CAP) % RR_CAP;
        var sumRr = 0.0f;
        for (var i = 0; i < nTotal; i++) {
            sumRr += mCleanRr[(startIdx + i) % RR_CAP].toFloat();
        }
        var meanRr = sumRr / nTotal.toFloat();

        mP1[0] = 0.0f;
        mP2[0] = 0.0f;
        mPk[0] = 0.0f;
        var yAcc = 0.0f;
        for (var k = 0; k < nTotal; k++) {
            yAcc += (mCleanRr[(startIdx + k) % RR_CAP].toFloat() - meanRr);
            var kp1 = k + 1;
            mP1[kp1] = mP1[k] + yAcc;
            mP2[kp1] = mP2[k] + (yAcc * yAcc);
            mPk[kp1] = mPk[k] + (k.toFloat() * yAcc);
        }

        var sumLx = 0.0f;
        var sumLy = 0.0f;
        var sumLxx = 0.0f;
        var sumLxy = 0.0f;
        var validScales = 0;

        for (var sIdx = 0; sIdx < 6; sIdx++) {
            var boxN = mScales[sIdx];
            if (boxN * 3 > nTotal) {
                continue;
            }
            var nf = boxN.toFloat();
            var xMean = 0.5f * (nf - 1.0f);
            var sxx = (nf * (nf * nf - 1.0f)) / 12.0f;
            var numBoxes = (nTotal / boxN).toNumber();

            var totalRss = 0.0f;
            var totalPts = 0;

            for (var dir = 0; dir < 2; dir++) {
                for (var b = 0; b < numBoxes; b++) {
                    var a = (dir == 0) ? (b * boxN) : (nTotal - (b + 1) * boxN);
                    var bEnd = a + boxN;
                    var sy = mP1[bEnd] - mP1[a];
                    var syy = mP2[bEnd] - mP2[a];
                    var sxy = (mPk[bEnd] - mPk[a]) - (a.toFloat() * sy);
                    var cov = sxy - xMean * sy;
                    var rss = syy - (sy * sy) / nf - (cov * cov) / sxx;
                    if (rss < 0.0001f) {
                        rss = 0.0001f;
                    }
                    totalRss += rss;
                    totalPts += boxN;
                }
            }

            if (totalPts > 0) {
                var fn = Math.sqrt(totalRss / totalPts.toFloat()).toFloat();
                if (fn > 0.0001f) {
                    var lx = Math.ln(nf).toFloat();
                    var ly = Math.ln(fn).toFloat();
                    sumLx += lx;
                    sumLy += ly;
                    sumLxx += lx * lx;
                    sumLxy += lx * ly;
                    validScales += 1;
                }
            }
        }

        if (validScales < 4) {
            return mDfaAlpha1;
        }
        var vf = validScales.toFloat();
        var denom = vf * sumLxx - sumLx * sumLx;
        if (denom.abs() < 0.0001f) {
            return mDfaAlpha1;
        }
        var rawAlpha = (vf * sumLxy - sumLx * sumLy) / denom;
        if (rawAlpha < 0.30f) { rawAlpha = 0.30f; }
        if (rawAlpha > 1.60f) { rawAlpha = 1.60f; }

        mDfaAlpha1 = (mDfaAlpha1 == null)
            ? rawAlpha
            : ((mDfaAlpha1 as Float) * 0.25f + rawAlpha * 0.75f);
        return mDfaAlpha1;
    }

    // ------------------------------------------------------------------ 3. 1-Hz Grade, Respiration & Hill Impact Tick

    public function onSecondTick(
        nowMs as Number,
        isLobby as Boolean,
        isActive as Boolean,
        strapConnected as Boolean,
        hrBpm as Number?,
        sysRespBrpm as Number?,
        cadenceSpm as Number?,
        distM as Float?,
        altM as Float?,
        speedMps as Float?
    ) as Void {
        mStrapActive = strapConnected;
        mLiveHr = hrBpm;
        mLiveCadenceSpm = (cadenceSpm != null && cadenceSpm > 0) ? cadenceSpm : 0;
        if (!strapConnected) {
            mConsecutivePairs = false;
        }

        var rrFresh = strapConnected
            && (mLastAnyRrAtMs != null)
            && (Fmt.elapsedMs(nowMs, mLastAnyRrAtMs) <= 15000);

        var sysValid = (strapConnected && sysRespBrpm != null && sysRespBrpm >= 6 && sysRespBrpm <= 62);
        var rsaValid = (rrFresh && mRsaBrpm != null);
        if (sysValid && rsaValid) {
            var targetBr = (sysRespBrpm as Number).toFloat() * 0.65f + (mRsaBrpm as Float) * 0.35f;
            mLiveBrpm = (mLiveBrpm == null) ? targetBr : ((mLiveBrpm as Float) * 0.70f + targetBr * 0.30f);
        } else if (sysValid) {
            var sb = (sysRespBrpm as Number).toFloat();
            mLiveBrpm = (mLiveBrpm == null) ? sb : ((mLiveBrpm as Float) * 0.70f + sb * 0.30f);
        } else if (rsaValid) {
            mLiveBrpm = mRsaBrpm;
        } else if (!strapConnected) {
            mLiveBrpm = null;
        }

        if (isLobby && strapConnected) {
            if (hrBpm != null && hrBpm >= 42 && hrBpm <= 125) {
                var walkSeedHr = (hrBpm + 18).toFloat();
                if (walkSeedHr < 92.0f) { walkSeedHr = 92.0f; }
                if (walkSeedHr > 122.0f) { walkSeedHr = 122.0f; }
                mBaseHr = mBaseSeededFromLobby ? (mBaseHr * 0.90f + walkSeedHr * 0.10f) : walkSeedHr;
                mBaseSeededFromLobby = true;
            }
            if (mLiveBrpm != null) {
                var walkSeedBr = (mLiveBrpm as Float) + 4.0f;
                if (walkSeedBr < 15.0f) { walkSeedBr = 15.0f; }
                if (walkSeedBr > 23.0f) { walkSeedBr = 23.0f; }
                mBaseBrpm = mBaseBrpm * 0.90f + walkSeedBr * 0.10f;
            }
            if (mRmssdVal != null) {
                var walkSeedHrv = (mRmssdVal as Float) * 0.82f;
                if (walkSeedHrv < 16.0f) { walkSeedHrv = 16.0f; }
                if (walkSeedHrv > 68.0f) { walkSeedHrv = 68.0f; }
                mBaseRmssd = mBaseRmssd * 0.90f + walkSeedHrv * 0.10f;
            }
            return;
        }

        if (!isActive) {
            return;
        }

        mTicksSinceDfa += 1;
        if (rrFresh && mTicksSinceDfa >= 5) {
            mTicksSinceDfa = 0;
            recomputeDfaAlpha1();
        }

        updateGradeAndMinetti(distM, altM, speedMps);

        var spd = (speedMps != null) ? speedMps : 0.0f;
        if (spd >= 0.45f && mGradePct.abs() <= 2.5f) {
            mFlatMovingTicks += 1;
            var alpha = (mFlatMovingTicks <= 15) ? 0.16f : 0.03f;
            if (hrBpm != null && hrBpm >= 60 && hrBpm <= 165) {
                mBaseHr = mBaseHr * (1.0f - alpha) + hrBpm.toFloat() * alpha;
            }
            if (mLiveBrpm != null) {
                mBaseBrpm = mBaseBrpm * (1.0f - alpha) + (mLiveBrpm as Float) * alpha;
            }
            if (rrFresh && mRmssdVal != null) {
                var rv = mRmssdVal as Float;
                if (rv >= 8.0f && rv <= 95.0f) {
                    mBaseRmssd = mBaseRmssd * (1.0f - alpha) + rv * alpha;
                }
            }
        }
    }

    private function updateGradeAndMinetti(distM as Float?, altM as Float?, speedMps as Float?) as Void {
        if (distM == null || altM == null) {
            return;
        }
        var anchorIdx = -1;
        var bestSpan = 0.0f;

        for (var age = 3; age <= GRADE_CAP; age++) {
            var idx = (mGradeHead - age + GRADE_CAP) % GRADE_CAP;
            if (mGradeValid[idx]) {
                var span = distM - mGradeDistM[idx];
                if (span >= 8.0f) {
                    anchorIdx = idx;
                    bestSpan = span;
                    break;
                } else if (span >= 5.0f && span > bestSpan) {
                    anchorIdx = idx;
                    bestSpan = span;
                }
            }
        }

        mGradeDistM[mGradeHead] = distM;
        mGradeAltM[mGradeHead] = altM;
        mGradeValid[mGradeHead] = true;
        mGradeHead = (mGradeHead + 1) % GRADE_CAP;

        var spd = (speedMps != null) ? speedMps : 0.0f;
        if (anchorIdx >= 0 && bestSpan >= 5.0f && spd >= 0.30f) {
            var dz = altM - mGradeAltM[anchorIdx];
            var slope = dz / bestSpan;
            if (slope > 0.45f) { slope = 0.45f; }
            if (slope < -0.45f) { slope = -0.45f; }
            var pct = slope * 100.0f;
            mGradePct = mHasGrade ? (mGradePct * 0.72f + pct * 0.28f) : pct;
            mHasGrade = true;
        } else if (spd < 0.18f && mHasGrade) {
            mGradePct = mGradePct * 0.90f;
        }

        mSlopeMult = computeMinettiMultiplier(mGradePct / 100.0f);
    }

    public static function computeMinettiMultiplier(slopeRatio as Float) as Float {
        var i = slopeRatio;
        if (i > 0.45f) { i = 0.45f; }
        if (i < -0.45f) { i = -0.45f; }
        var i2 = i * i;
        var i3 = i2 * i;
        var i4 = i2 * i2;
        var i5 = i4 * i;
        var cw = 280.5f * i5 - 58.7f * i4 - 76.8f * i3 + 51.9f * i2 + 19.6f * i + 2.5f;
        var mult = cw / 2.5f;
        if (mult < 0.55f) { mult = 0.55f; }
        if (mult > 6.50f) { mult = 6.50f; }
        return mult;
    }

    // ------------------------------------------------------------------ 4. Public Avionics View Getters

    public function hasStrapTelemetry() as Boolean {
        return mStrapActive;
    }

    public function strapBatteryPct() as Number? {
        return mStrapBatteryPct;
    }

    public function breathingRateBrpm() as Number? {
        if (!mStrapActive || mLiveBrpm == null) {
            return null;
        }
        return Fmt.round(mLiveBrpm as Float);
    }

    // Locomotor-Respiratory Coupling value for "STEPS / BR" quadrant ("2.8", "4.0", "REST", or "--")
    public function stepsPerBreathRatio() as Float? {
        var br = breathingRateBrpm();
        if (br == null || br <= 0 || mLiveCadenceSpm < 42) {
            return null;
        }
        var ratio = mLiveCadenceSpm.toFloat() / br.toFloat();
        if (ratio < 1.0f) { ratio = 1.0f; }
        if (ratio > 9.9f) { ratio = 9.9f; }
        return ratio;
    }

    public function stepsPerBreathLabel() as String {
        var br = breathingRateBrpm();
        if (br == null || br <= 0) {
            return "--";
        }
        if (mLiveCadenceSpm < 42) {
            return "REST";
        }
        var ratio = stepsPerBreathRatio();
        if (ratio == null) {
            return "--";
        }
        return (ratio as Float).format("%.1f");
    }

    public function hrvRmssd() as Number? {
        if (!mStrapActive || mRmssdVal == null) {
            return null;
        }
        return Fmt.round(mRmssdVal as Float);
    }

    public function dfaAlpha1() as Float? {
        if (!mStrapActive) {
            return null;
        }
        return mDfaAlpha1;
    }

    public function cleanBeatCount() as Number {
        return mCleanCount;
    }

    public function gradePercentRounded() as Number? {
        if (!mHasGrade) {
            return null;
        }
        return Fmt.round(mGradePct);
    }

    public function slopeMultiplier() as Float {
        return mSlopeMult;
    }

    public function flatBaselineHr() as Number {
        return Fmt.round(mBaseHr);
    }

    public function flatBaselineBrpm() as Number {
        return Fmt.round(mBaseBrpm);
    }

    public function flatBaselineRmssd() as Number {
        return Fmt.round(mBaseRmssd);
    }

    public function hrDeltaFromFlat() as Number? {
        if (mLiveHr == null || mLiveHr <= 0) {
            return null;
        }
        return (mLiveHr as Number) - Fmt.round(mBaseHr);
    }

    public function brDeltaFromFlat() as Number? {
        var br = breathingRateBrpm();
        if (br == null) {
            return null;
        }
        return br - Fmt.round(mBaseBrpm);
    }

    public function hrvPctChangeFromFlat() as Number? {
        if (!mStrapActive || mRmssdVal == null || mBaseRmssd < 4.0f) {
            return null;
        }
        var pct = (((mRmssdVal as Float) - mBaseRmssd) / mBaseRmssd) * 100.0f;
        if (pct < -95.0f) { pct = -95.0f; }
        if (pct > 150.0f) { pct = 150.0f; }
        return Fmt.round(pct);
    }

    // Bipolar Center-Zero Deviation Ratios in [-1.0 .. +1.0] anchored at shared 0.50f Flat Datum:
    //   + values ALWAYS extend RIGHT of the center white baseline tick;
    //   - values ALWAYS extend LEFT of the center white baseline tick!
    private static const FLAT_CENTER_RATIO = 0.50f;

    public function flatDatumRatio() as Float {
        return FLAT_CENTER_RATIO;
    }

    // Signed normalized deviation [-1.0 .. +1.0]: personalized ~45 BPM climb reserve -> +1.0 (right)
    // Unified across HR, BR (+/-24 br/min), and HRV (+/-90%) so bar deflection % and severity
    // color tiers (<33% Mint, 33..64% Gold, >=65% Coral) match 1-to-1 across all 3 rows!
    public function hrSignedDeviation() as Float {
        var d = hrDeltaFromFlat();
        if (d == null) {
            return 0.0f;
        }
        var fullScale = (mMaxHrRef.toFloat() - mBaseHr) * 0.56f;
        if (fullScale < 38.0f) { fullScale = 38.0f; }
        if (fullScale > 52.0f) { fullScale = 52.0f; }
        var dev = (d as Number).toFloat() / fullScale;
        if (dev < -1.0f) { dev = -1.0f; }
        if (dev > 1.0f) { dev = 1.0f; }
        return dev;
    }

    // Signed normalized deviation [-1.0 .. +1.0]: +24 BR/min -> +1.0 (right), -24 BR/min -> -1.0 (left)
    public function brSignedDeviation() as Float {
        var d = brDeltaFromFlat();
        if (d == null) {
            return 0.0f;
        }
        var dev = (d as Number).toFloat() / 24.0f;
        if (dev < -1.0f) { dev = -1.0f; }
        if (dev > 1.0f) { dev = 1.0f; }
        return dev;
    }

    // Signed normalized deviation [-1.0 .. +1.0]: +90% HRV -> +1.0 (right), -90% HRV -> -1.0 (left)
    public function hrvSignedDeviation() as Float {
        var pct = hrvPctChangeFromFlat();
        if (pct == null) {
            return 0.0f;
        }
        var dev = (pct as Number).toFloat() / 90.0f;
        if (dev < -1.0f) { dev = -1.0f; }
        if (dev > 1.0f) { dev = 1.0f; }
        return dev;
    }
}
