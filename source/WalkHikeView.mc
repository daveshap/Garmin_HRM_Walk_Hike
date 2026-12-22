import Toybox.Activity;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Position;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

// 454x454 AMOLED high-legibility avionics-style renderer for Forerunner 965:
//   - Lobby: Pre-start HRM 600 lock gate (tappable reconnect), WALK/HIKE toggle, GPS fix, START
//   - Shared Active Header (Pages 1-6): 6 page dots + independent [ STRAP ] and [ GPS ] status tiles
//     (solid red master-warning STRAP tile on drop so it is unmistakable at a 0.2s glance)
//   - Page 1 (HR & Trend): Massive BPM + bold Z1-Z5 badge (explicit amber WRIST degraded state on drop)
//     + true-range full-activity HR curve
//   - Page 2 (Progress): Massive Total Distance + big Active Timer & Activity Steps
//   - Page 3 (Zone Minutes): Full-span thick Z5..Z1 progress bars + bold cumulative MM:SS / XhYYm times
//   - Page 4 (Altitude): Shaded full-activity terrain profile with large integrated live altitude bug
//     + giant Ascent & Descent readouts (strict single-source deduplication)
//   - Page 5 (Vector — Heading & Pace): Open HUD sliding compass tape + big Cardinal/Degrees + massive Pace
//   - Page 6 (Clock & Sunset): Bold Day/Date + optically centered massive Clock + giant Sunset/Sunrise countdown
//   - Page 7 (Respiration, HRV & Calories): Native Firstbeat Breathing Rate + Steps/Breath + Beat-to-Beat HRV & Calories
//   - Page 8 (Hill & Effort Impact — Walk & Hike): Kinematic Grade % & Vertical Speed + Measured-Flat HR / BR / HRV deltas
class WalkHikeView extends WatchUi.View {
    private const CX = 227;

    private var mSession as WorkoutSession;

    // Oversized FR965 RobotoCondensedBold / Regular vector font table (0.815x cell-height ratio)
    private var fB134 as Graphics.FontType = Graphics.FONT_NUMBER_THAI_HOT;
    private var fB112 as Graphics.FontType = Graphics.FONT_NUMBER_THAI_HOT;
    private var fB96  as Graphics.FontType = Graphics.FONT_NUMBER_HOT;
    private var fB76  as Graphics.FontType = Graphics.FONT_NUMBER_MEDIUM;
    private var fB56  as Graphics.FontType = Graphics.FONT_NUMBER_MILD;
    private var fB44  as Graphics.FontType = Graphics.FONT_LARGE;
    private var fB38  as Graphics.FontType = Graphics.FONT_LARGE;
    private var fB28  as Graphics.FontType = Graphics.FONT_MEDIUM;
    private var fB24  as Graphics.FontType = Graphics.FONT_SMALL;
    private var fR23  as Graphics.FontType = Graphics.FONT_SMALL;
    private var fIcons as WatchUi.FontResource?;

    public function initialize(session as WorkoutSession) {
        View.initialize();
        mSession = session;
    }

    private function loadBoldFont(size as Number, fallback as Graphics.FontDefinition) as Graphics.FontType {
        if (Graphics has :getVectorFont) {
            var vf = Graphics.getVectorFont({
                :face => ["RobotoCondensedBold", "RobotoCondensedRegular", "RobotoRegular"],
                :size => size
            });
            if (vf != null) {
                return vf;
            }
        }
        return fallback;
    }

    private function loadRegFont(size as Number, fallback as Graphics.FontDefinition) as Graphics.FontType {
        if (Graphics has :getVectorFont) {
            var vf = Graphics.getVectorFont({
                :face => ["RobotoCondensedRegular", "RobotoRegular"],
                :size => size
            });
            if (vf != null) {
                return vf;
            }
        }
        return fallback;
    }

    public function onLayout(dc as Graphics.Dc) as Void {
        fB134 = loadBoldFont(134, Graphics.FONT_NUMBER_THAI_HOT);
        fB112 = loadBoldFont(112, Graphics.FONT_NUMBER_THAI_HOT);
        fB96  = loadBoldFont(96,  Graphics.FONT_NUMBER_HOT);
        fB76  = loadBoldFont(76,  Graphics.FONT_NUMBER_MEDIUM);
        fB56  = loadBoldFont(56,  Graphics.FONT_NUMBER_MILD);
        fB44  = loadBoldFont(44,  Graphics.FONT_LARGE);
        fB38  = loadBoldFont(38,  Graphics.FONT_LARGE);
        fB28  = loadBoldFont(28,  Graphics.FONT_MEDIUM);
        fB24  = loadBoldFont(24,  Graphics.FONT_SMALL);
        fR23  = loadRegFont(23,   Graphics.FONT_SMALL);
        fIcons = WatchUi.loadResource(Rez.Fonts.F_icons24) as WatchUi.FontResource;
    }

    public function onUpdate(dc as Graphics.Dc) as Void {
        var dispMode = mSession.displayMode();

        if (dispMode == WorkoutSession.DISPLAY_OFF) {
            if (dc has :setAntiAlias) {
                dc.setAntiAlias(false);
            }
            dc.setColor(Pal.BG, Pal.BG);
            dc.clear();
            return;
        }

        var settings = System.getDeviceSettings();
        var isMetricDist = (settings.distanceUnits == System.UNIT_METRIC);
        var isMetricElev = (settings.elevationUnits == System.UNIT_METRIC);
        var is24Hour = settings.is24Hour;
        var phase = mSession.phase();

        if (dispMode == WorkoutSession.DISPLAY_LOW_POWER) {
            if (dc has :setAntiAlias) {
                dc.setAntiAlias(false);
            }
            dc.setColor(Pal.BG, Pal.BG);
            dc.clear();
            drawLowPowerAod(dc, phase, isMetricDist, is24Hour);
            return;
        }

        if (dc has :setAntiAlias) {
            dc.setAntiAlias(true);
        }
        dc.setColor(Pal.BG, Pal.BG);
        dc.clear();

        var nowMs = System.getTimer();
        if (phase == WorkoutSession.PHASE_LOBBY) {
            drawLobby(dc, nowMs, is24Hour);
            return;
        }
        if (phase == WorkoutSession.PHASE_SAVED) {
            drawSavedSummary(dc, isMetricDist, isMetricElev);
            return;
        }

        // Active or Paused 6-page big-readout workout views
        drawPersistentStatusHeader(dc, nowMs);

        var page = mSession.page();
        if (page == WorkoutSession.PAGE_HR_TREND) {
            drawPageHrAndTrend(dc);
        } else if (page == WorkoutSession.PAGE_PROGRESS) {
            drawPageProgress(dc, isMetricDist);
        } else if (page == WorkoutSession.PAGE_ZONES) {
            drawPageZones(dc);
        } else if (page == WorkoutSession.PAGE_ALTITUDE) {
            drawPageAltitude(dc, isMetricElev);
        } else if (page == WorkoutSession.PAGE_VECTOR) {
            drawPageVector(dc, isMetricDist);
        } else if (page == WorkoutSession.PAGE_CLOCK_SUNSET) {
            drawPageClockAndSunset(dc, is24Hour);
        } else if (page == WorkoutSession.PAGE_RESP_HRV) {
            drawPageRespAndHrv(dc);
        } else {
            drawPageHillImpact(dc, isMetricElev);
        }

        if (mSession.isLapBannerActive()) {
            drawLapOverlayPill(dc);
        } else if (phase == WorkoutSession.PHASE_PAUSED) {
            drawPausedFooterPill(dc);
        }
    }

    // Ultra-sparse (<3% lit pixels, zero filled pills, zero 180-point charts, zero anti-aliasing)
    // AMOLED Always-On Display renderer with 1-minute 4-point subpixel burn-in orbit.
    private function drawLowPowerAod(
        dc as Graphics.Dc,
        phase as Number,
        isMetricDist as Boolean,
        is24Hour as Boolean
    ) as Void {
        var mins = localClockMins();
        var orbit = mins % 4;
        var ox = (orbit == 0 || orbit == 3) ? -3 : 3;
        var oy = (orbit < 2) ? -3 : 3;
        var cx = CX + ox;
        var clkStr = Fmt.clock(mins, is24Hour);

        if (phase == WorkoutSession.PHASE_LOBBY) {
            var locked = mSession.hrm.isConnected();
            dc.setColor(locked ? 0x12A862 : 0xB88220, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                cx, 134 + oy, fB24,
                locked ? "STRAP READY" : "HRM SEARCH",
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
            dc.setColor(0x9E9A92, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                cx, 224 + oy, fB76,
                Fmt.clockMain(mins, is24Hour),
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
            dc.setColor(0x6E7685, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                cx, 314 + oy, fB24,
                mSession.modeName() + " · READY",
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
            return;
        }

        if (phase == WorkoutSession.PHASE_SAVED) {
            var sum = mSession.savedSummary();
            var rawDist = sum[:distM] as Float?;
            var distTxt = (rawDist != null && (rawDist as Float) >= 0.0f)
                ? (Fmt.distance(rawDist, isMetricDist) + (isMetricDist ? " KM" : " MI"))
                : "--";
            var timerMs = sum[:timerMs] as Number;

            dc.setColor(0x12A862, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                cx, 138 + oy, fB24,
                mSession.modeName() + " SAVED",
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
            dc.setColor(0x9E9A92, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, 224 + oy, fB76, distTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(0x6E7685, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                cx, 312 + oy, fB28,
                Fmt.timerHMS(timerMs),
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
            return;
        }

        // Active or Paused Workout Low-Power Wrist-Down HUD
        var strapOk = mSession.hrm.isConnected();
        if (phase == WorkoutSession.PHASE_PAUSED) {
            dc.setColor(0xC88E24, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                cx, 122 + oy, fB28,
                "PAUSED  ·  " + clkStr,
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
        } else if (strapOk) {
            dc.setColor(0x12A862, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                cx, 124 + oy, fB24,
                "STRAP  ·  " + clkStr,
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
        } else {
            var hasFallbackHr = (mSession.effectiveHeartRate() != null && (mSession.effectiveHeartRate() as Number) > 0);
            dc.setColor(0xE03246, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                cx, 122 + oy, fB28,
                hasFallbackHr ? "NO HRM  ·  WRIST" : "NO HRM STRAP",
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
        }

        var effHr = mSession.effectiveHeartRate();
        var hrTxt = (effHr != null && (effHr as Number) > 0) ? (effHr as Number).format("%d") : "--";
        var hrCol = 0x9E9A92;
        if (effHr != null && (effHr as Number) > 0 && strapOk) {
            var zIdx = mSession.zones.zoneForBpm(effHr);
            var baseCol = (zIdx >= 0) ? Pal.zoneColor(zIdx) : Pal.INK;
            hrCol = Pal.lerp(0x000000, baseCol, 0.68f);
        }
        dc.setColor(hrCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 218 + oy, fB112, hrTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var ai = mSession.activityInfo();
        var curTimerMs = (ai != null && ai.timerTime != null && (ai.timerTime as Number) > 0)
            ? (ai.timerTime as Number)
            : (mSession.activeSeconds() * 1000);
        var curDistM = mSession.liveDistanceMeters();
        var hasDist = (curDistM != null && (curDistM as Float) >= 0.0f);
        var progStr = Fmt.timerHMS(curTimerMs);
        if (hasDist) {
            progStr = progStr + "  ·  " + Fmt.distance(curDistM, isMetricDist) + (isMetricDist ? " KM" : " MI");
        }
        dc.setColor(0x7C8494, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 318 + oy, fB28, progStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // ------------------------------------------------------------------ Helpers

    private function drawIcon(dc as Graphics.Dc, x as Number, yCenter as Number, glyph as String, color as Number) as Void {
        if (fIcons == null) {
            return;
        }
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            x, yCenter, fIcons as WatchUi.FontResource, glyph,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );
    }

    private function drawPill(
        dc as Graphics.Dc,
        x as Number, y as Number, w as Number, h as Number, r as Number,
        fillCol as Number, borderCol as Number, borderW as Number
    ) as Void {
        dc.setColor(fillCol, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(x, y, w, h, r);
        if (borderW > 0) {
            dc.setPenWidth(borderW);
            dc.setColor(borderCol, Graphics.COLOR_TRANSPARENT);
            dc.drawRoundedRectangle(x, y, w, h, r);
            dc.setPenWidth(1);
        }
    }

    private function drawHDivider(dc as Graphics.Dc, y as Number, halfSpan as Number) as Void {
        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX - halfSpan, y, CX + halfSpan, y);
        dc.setPenWidth(1);
    }

    private function localClockMins() as Number {
        var ct = System.getClockTime();
        return ct.hour * 60 + ct.min;
    }

    // Picks largest bold font from [fB76, fB56, fB44] that fits strictly within maxPx.
    private function fitSplitFont(dc as Graphics.Dc, text as String, maxPx as Number) as Graphics.FontType {
        if (dc.getTextWidthInPixels(text, fB76) <= maxPx) {
            return fB76;
        }
        if (dc.getTextWidthInPixels(text, fB56) <= maxPx) {
            return fB56;
        }
        return fB44;
    }

    // Picks largest bold font from [fB56, fB44, fB38, fB28] that fits strictly within maxPx.
    private function fitCompactFont(dc as Graphics.Dc, text as String, maxPx as Number) as Graphics.FontType {
        if (dc.getTextWidthInPixels(text, fB56) <= maxPx) {
            return fB56;
        }
        if (dc.getTextWidthInPixels(text, fB44) <= maxPx) {
            return fB44;
        }
        if (dc.getTextWidthInPixels(text, fB38) <= maxPx) {
            return fB38;
        }
        return fB28;
    }

    // Picks largest bold font from [fB44, fB38, fB28] for 3-column horizontal telemetry decks.
    private function fitDeckFont(dc as Graphics.Dc, text as String, maxPx as Number) as Graphics.FontType {
        if (dc.getTextWidthInPixels(text, fB44) <= maxPx) {
            return fB44;
        }
        if (dc.getTextWidthInPixels(text, fB38) <= maxPx) {
            return fB38;
        }
        return fB28;
    }

    // ------------------------------------------------------------------ View 0: Pre-Start Lobby

    private function drawLobby(dc as Graphics.Dc, nowMs as Number, is24Hour as Boolean) as Void {
        var hrm = mSession.hrm;
        var st = hrm.state();
        var pulseOn = Fmt.pulseSecondOn(nowMs);

        // 1. Top Tappable HRM 600 Lock Gate Card (y = 44..154, w = 256, r = 24 -> 14px bezel clearance)
        var cardW = 256;
        var cardH = 110;
        var cardX = CX - (cardW / 2).toNumber();
        var cardY = 44;

        var borderCol = Pal.HRM_SEARCH;
        var bgCol = Pal.HRM_SEARCH_BG;
        var iconGlyph = "C";
        var titleStr = "HRM SEARCHING";
        var subStr = "TAP TO RECONNECT";
        var connectedBpm = null as Number?;

        if (st == HrmManager.STATE_CONNECTED) {
            borderCol = Pal.HRM_OK;
            bgCol = Pal.HRM_OK_BG;
            titleStr = hrm.displayStrapTitle();
            connectedBpm = hrm.strapBpm();
        } else if (st == HrmManager.STATE_RECONNECTING) {
            borderCol = Pal.HRM_SEARCH;
            bgCol = Pal.HRM_SEARCH_BG;
            iconGlyph = "R";
            var leftS = hrm.reconnectSecondsLeft(nowMs);
            titleStr = "RETRYING " + leftS.format("%d") + "s";
            subStr = "BLE + ANT+ + OS HR";
        } else if (st == HrmManager.STATE_DROPPED) {
            borderCol = pulseOn ? Pal.HRM_DROP : 0xAA1F2E;
            bgCol = Pal.HRM_DROP_BG;
            iconGlyph = "R";
            titleStr = "NO HRM STRAP";
            subStr = "TAP TO RECONNECT";
        }

        drawPill(dc, cardX, cardY, cardW, cardH, 24, bgCol, borderCol, 2);

        if (st == HrmManager.STATE_CONNECTED && connectedBpm != null) {
            var tW = dc.getTextWidthInPixels(titleStr, fB24);
            var headX = CX - ((28 + tW) / 2).toNumber();
            drawIcon(dc, headX + 10, cardY + 26, "C", borderCol);
            dc.setColor(borderCol, Graphics.COLOR_TRANSPARENT);
            dc.drawText(headX + 28, cardY + 26, fB24, titleStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

            var bpmTxt = connectedBpm.format("%d");
            var bpmW = dc.getTextWidthInPixels(bpmTxt, fB76);
            var unitW = dc.getTextWidthInPixels("BPM", fB28);
            var lockW = bpmW + 8 + unitW;
            var startX = CX - (lockW / 2).toNumber();
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(startX, cardY + 74, fB76, bpmTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(borderCol, Graphics.COLOR_TRANSPARENT);
            dc.drawText(startX + bpmW + 8, cardY + 80, fB28, "BPM", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            drawIcon(dc, CX, cardY + 24, iconGlyph, borderCol);
            dc.setColor(borderCol, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, cardY + 57, fB28, titleStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, cardY + 87, fR23, subStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        // 2. WALK | HIKE Segmented Mode Toggle (y = 168..228, w = 320)
        var togW = 320;
        var togH = 60;
        var togX = CX - (togW / 2).toNumber();
        var togY = 168;
        drawPill(dc, togX, togY, togW, togH, 18, Pal.CARD_BG, Pal.CARD_BORDER, 2);

        var isHike = (mSession.mode() == WorkoutSession.MODE_HIKE);
        var activeHalfX = isHike ? (CX + 2) : (togX + 4);
        var halfW = (togW / 2).toNumber() - 6;
        var modeAccent = isHike ? Pal.SKY : Pal.MINT;
        var modeFill = isHike ? 0x102A45 : 0x0B2D20;
        drawPill(dc, activeHalfX, togY + 4, halfW, togH - 8, 14, modeFill, modeAccent, 2);

        dc.setColor(!isHike ? Pal.MINT : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX - 78, togY + 30, fB38, "WALK", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(isHike ? Pal.SKY : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX + 78, togY + 30, fB38, "HIKE", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 3. GPS Lock + Fallback Wrist Info + Clock/Battery (y = 246..306)
        var gpsQ = mSession.gpsQuality();
        var gpsCol = Pal.CORAL;
        var gpsTxt = "GPS WAIT";
        if (gpsQ >= Position.QUALITY_USABLE) {
            gpsCol = Pal.HRM_OK;
            gpsTxt = "GPS READY";
        } else if (gpsQ == Position.QUALITY_POOR || gpsQ == Position.QUALITY_LAST_KNOWN) {
            gpsCol = Pal.HRM_SEARCH;
            gpsTxt = "GPS 2D";
        }

        if (hrm.isConnected()) {
            var gTxtW = dc.getTextWidthInPixels(gpsTxt, fB28);
            var gx0 = CX - ((28 + gTxtW) / 2).toNumber();
            drawIcon(dc, gx0 + 10, 259, "G", gpsCol);
            dc.setColor(gpsCol, Graphics.COLOR_TRANSPARENT);
            dc.drawText(gx0 + 28, 259, fB28, gpsTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            drawIcon(dc, 108, 259, "G", gpsCol);
            dc.setColor(gpsCol, Graphics.COLOR_TRANSPARENT);
            dc.drawText(125, 259, fR23, gpsTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

            var sysHr = mSession.systemHeartRate();
            var ohrTxt = (sysHr != null) ? ("WRIST " + sysHr.format("%d")) : "WRIST --";
            drawIcon(dc, 252, 259, "W", Pal.SUBTLE);
            dc.setColor(Pal.DIM, Graphics.COLOR_TRANSPARENT);
            dc.drawText(269, 259, fR23, ohrTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        var batt = Fmt.round(System.getSystemStats().battery);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            CX, 293, fR23,
            Fmt.clock(localClockMins(), is24Hour) + "  ·  WATCH " + batt.format("%d") + "%",
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );

        // 4. Bottom START Action Pill (or Armed Missing-Strap Confirmation Gate, y = 318..390)
        var btnW = 246;
        var btnH = 72;
        var btnX = CX - (btnW / 2).toNumber();
        var btnY = 318;

        if (mSession.isWristOverrideArmed()) {
            drawPill(dc, btnX, btnY, btnW, btnH, 28, 0x361B05, Pal.HRM_SEARCH, 3);
            dc.setColor(Pal.HRM_SEARCH, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, btnY + 23, fB24, "NO HRM STRAP", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, btnY + 49, fB24, "START = WRIST HR", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            var ready = hrm.isConnected();
            var sBorder = ready ? modeAccent : Pal.HRM_SEARCH;
            var sFill = ready ? modeFill : 0x261B06;
            drawPill(dc, btnX, btnY, btnW, btnH, 28, sFill, sBorder, 3);
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                CX, btnY + 36, fB38,
                "START " + mSession.modeName(),
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
        }
    }

    // ------------------------------------------------------------------ Shared Top [ STRAP ] [ GPS ] Tiles

    // Two independent avionics annunciator pills across Pages 1-6 (y = 35..73):
    //   - Left pill (HRM Strap): calm dark-green when locked; SOLID vivid red master-warning tile
    //     on drop (`NO HRM`) or solid amber tile during active retry (`RETRY 14s`).
    //   - Right pill (GPS): independent status (`GPS`, `2D`, or `WAIT`) so signals never mix.
    private function drawPersistentStatusHeader(dc as Graphics.Dc, nowMs as Number) as Void {
        var hrm = mSession.hrm;
        var st = hrm.state();
        var pulseOn = Fmt.pulseSecondOn(nowMs);

        // 8 Page indicator dots centered symmetrically around CX = 227 at y = 17
        var curPage = mSession.page();
        var midDot = (WorkoutSession.PAGE_COUNT - 1).toFloat() * 0.5f;
        var dotStep = (WorkoutSession.PAGE_COUNT > 6) ? 12.0f : 14.0f;
        for (var p = 0; p < WorkoutSession.PAGE_COUNT; p++) {
            var dx = CX + Fmt.round((p.toFloat() - midDot) * dotStep);
            dc.setColor((p == curPage) ? Pal.INK : 0x3E4656, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(dx, 17, (p == curPage) ? 4 : 2);
        }

        // Symmetrically centered equal-width [ STRAP ] and [ GPS ] tiles around CX = 227:
        // Both pills are 122px wide with a 10px center gap right on CX = 227 (aligning directly
        // with the 12 o'clock bezel tick and vertical page crosshairs, with zero state shift).
        var pillY = 38;
        var pillH = 38;
        var pillR = 19;

        var isNominal = hrm.isConnected();
        var hrmW = 122;
        var gpsW = 122;
        var tileGap = 10;
        var pairW = hrmW + tileGap + gpsW;
        var hrmX = CX - (pairW / 2).toNumber();
        var hrmMidX = hrmX + (hrmW / 2).toNumber();

        if (isNominal) {
            drawPill(dc, hrmX, pillY, hrmW, pillH, pillR, Pal.HRM_OK_BG, Pal.HRM_OK, 2);
            var lblW = dc.getTextWidthInPixels("STRAP", fB24);
            var sx = hrmMidX - ((24 + lblW) / 2).toNumber();
            drawIcon(dc, sx + 9, pillY + 19, "C", Pal.HRM_OK);
            dc.setColor(Pal.HRM_OK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(sx + 24, pillY + 19, fB24, "STRAP", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        } else if (st == HrmManager.STATE_RECONNECTING) {
            var rem = hrm.reconnectSecondsLeft(nowMs);
            var rTxt = "RETRY " + rem.format("%d") + "s";
            drawPill(dc, hrmX, pillY, hrmW, pillH, pillR, Pal.HRM_SEARCH, Pal.HRM_SEARCH, 0);
            dc.setColor(0x05070A, Graphics.COLOR_TRANSPARENT);
            dc.drawText(hrmMidX, pillY + 19, fB24, rTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            var warnFill = pulseOn ? 0xFF2A40 : 0xC81629;
            drawPill(dc, hrmX, pillY, hrmW, pillH, pillR, warnFill, 0xFF6B7A, 2);
            var nW = dc.getTextWidthInPixels("NO HRM", fB24);
            var nx = hrmMidX - ((22 + nW) / 2).toNumber();
            drawIcon(dc, nx + 8, pillY + 19, "R", Pal.INK);
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(nx + 22, pillY + 19, fB24, "NO HRM", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        // Right Equal-Width Independent GPS Annunciator Tile
        var gpsX = hrmX + hrmW + tileGap;
        var gpsMidX = gpsX + (gpsW / 2).toNumber();

        var gpsQ = mSession.gpsQuality();
        var gpsCol = Pal.CORAL;
        var gpsBg = 0x2C100C;
        var gpsTxt = "NO GPS";
        if (gpsQ >= Position.QUALITY_USABLE) {
            gpsCol = Pal.HRM_OK;
            gpsBg = Pal.HRM_OK_BG;
            gpsTxt = "GPS";
        } else if (gpsQ == Position.QUALITY_POOR || gpsQ == Position.QUALITY_LAST_KNOWN) {
            gpsCol = Pal.HRM_SEARCH;
            gpsBg = Pal.HRM_SEARCH_BG;
            gpsTxt = "GPS 2D";
        }

        drawPill(dc, gpsX, pillY, gpsW, pillH, pillR, gpsBg, gpsCol, 2);
        var gW = dc.getTextWidthInPixels(gpsTxt, fB24);
        var gx = gpsMidX - ((22 + gW) / 2).toNumber();
        drawIcon(dc, gx + 8, pillY + 19, "G", gpsCol);
        dc.setColor(gpsCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(gx + 22, pillY + 19, fB24, gpsTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // ------------------------------------------------------------------ Page 1: Giant HR/Zone + Full Trend

    private function drawPageHrAndTrend(dc as Graphics.Dc) as Void {
        var hr = mSession.effectiveHeartRate();
        var maxHr = mSession.maxHeartRateValue();
        var strapConnected = mSession.hrm.isConnected();
        var zone = mSession.zones.zoneForBpm(hr);
        var hasHr = (hr != null && hr > 0);
        var zCol = hasHr ? Pal.zoneColor(zone) : Pal.SUBTLE;

        // 1. Massive Dead-Centered [ BPM + Zone Pill ] Hero Lockup (y = 84..224)
        //    STRICT AVIONICS COLOR DISCIPLINE: Zone colors (Z1..Z5) ONLY encode HR Zones.
        //    When strap drops, BPM shifts to neutral off-white (never Z4 orange!), Zone badge
        //    keeps its true hollow Zone color (matching the chart dot below), and a vivid crimson
        //    [ WRIST ] degraded-source pill alerts the wearer alongside [ NO STRAP ].
        var hrStr = hasHr ? (hr as Number).format("%d") : "--";
        var hrW = dc.getTextWidthInPixels(hrStr, fB134);
        var badgeW = 88;
        var gap = 18;
        var totalW = hrW + gap + badgeW;
        var leftX = CX - (totalW / 2).toNumber();

        var heroCol = strapConnected ? zCol : Pal.INK;
        dc.setColor(heroCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(leftX, 152, fB134, hrStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        var badgeX = leftX + hrW + gap;
        var badgeMidX = badgeX + (badgeW / 2).toNumber();
        var zLabel = (zone >= 1) ? ("Z" + zone.format("%d")) : ((zone == 0) ? "<Z1" : "Z-");

        if (strapConnected) {
            // Nominal Strap Lock (including <Z1 warmup below Zone 1, Z1..Z5, or awaiting first sample):
            // NEVER render the red WRIST fallback pill while the external strap is connected.
            var zLabelFont = (zLabel.length() > 2) ? fB28 : fB38;
            if (hasHr) {
                drawPill(dc, badgeX, 106, badgeW, 50, 14, zCol, zCol, 0);
                dc.setColor(0x05070A, Graphics.COLOR_TRANSPARENT);
                dc.drawText(badgeMidX, 131, zLabelFont, zLabel, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            } else {
                drawPill(dc, badgeX, 106, badgeW, 50, 14, 0x0A1018, Pal.SUBTLE, 2);
                dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
                dc.drawText(badgeMidX, 131, zLabelFont, zLabel, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            }

            dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(badgeMidX, 180, fB28, "BPM", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            // Degraded Wrist Fallback: hollow true-Zone pill + explicit crimson [ WRIST ] caution pill
            var zBorder = hasHr ? zCol : Pal.SUBTLE;
            var zLabelFont = (zLabel.length() > 2) ? fB28 : fB38;
            drawPill(dc, badgeX, 102, badgeW, 48, 14, 0x0A1018, zBorder, 2);
            dc.setColor(zBorder, Graphics.COLOR_TRANSPARENT);
            dc.drawText(badgeMidX, 126, zLabelFont, zLabel, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

            drawPill(dc, badgeX - 3, 158, badgeW + 6, 32, 10, Pal.HRM_DROP_BG, Pal.HRM_DROP, 2);
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(badgeMidX, 174, fB24, "WRIST", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        // 2. Tall Full-Activity (0:00 -> now) True-Range HR Trend Box (y = 228..384, w = 312, r = 18)
        drawFullHrChart(dc, CX - 156, 228, 312, 156, hr, maxHr);
    }

    private function drawFullHrChart(
        dc as Graphics.Dc,
        x0 as Number, y0 as Number, w as Number, h as Number,
        liveHr as Number?, peakHr as Number
    ) as Void {
        drawPill(dc, x0, y0, w, h, 18, 0x0A0E14, Pal.CARD_BORDER, 2);

        var series = mSession.hrSeries;
        var n = series.count();
        var hasLive = (liveHr != null && liveHr > 0);
        if ((!series.hasValidData() || n < 1) && !hasLive) {
            dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                x0 + (w / 2).toNumber(), y0 + (h / 2).toNumber(), fB28,
                "WAITING FOR HR...",
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
            return;
        }

        var minV = series.hasValidData() ? (series.minValue() as Number) : (liveHr as Number);
        var maxV = series.hasValidData() ? (series.maxValue() as Number) : (liveHr as Number);
        if (hasLive) {
            var lv = liveHr as Number;
            if (lv < minV) { minV = lv; }
            if (lv > maxV) { maxV = lv; }
        }
        if (peakHr > maxV) {
            maxV = peakHr;
        }

        // Scale Y-axis strictly to the actual observed [minV..maxV] data range (with symmetric
        // breathing margin) so peak and trough labels align truthfully with the plotted curve!
        var lo = minV - 4;
        var hi = maxV + 4;
        if (hi - lo < 18) {
            var mid = ((hi + lo) / 2).toNumber();
            lo = mid - 9;
            hi = mid + 9;
        }

        var padLeft = 16;
        var padY = 14;
        var plotW = w - padLeft - 56; // 56px right scale column so live endpoint halo clears 3-digit max/min bounds
        var plotH = h - padY * 2;
        var yBot = y0 + h - padY;

        // Subtle horizontal HR zone threshold guide lines that fall inside the active data range
        var thresh = mSession.zones.thresholds();
        dc.setPenWidth(1);
        for (var z = 1; z <= 4; z++) {
            var tz = thresh[z];
            if (tz > lo && tz < hi) {
                var gy = yBot - Fmt.round(((tz - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
                dc.setColor(0x1B2332, Graphics.COLOR_TRANSPARENT);
                dc.drawLine(x0 + padLeft, gy, x0 + padLeft + plotW, gy);
            }
        }

        // Position maxV and minV labels at their exact plotted Y coordinates (+3px optical digit cap-center)
        var yMaxLbl = yBot - Fmt.round(((maxV - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat()) + 3;
        var yMinLbl = yBot - Fmt.round(((minV - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat()) + 3;
        if (yMaxLbl < y0 + 18) { yMaxLbl = y0 + 18; }
        if (yMinLbl > y0 + h - 16) { yMinLbl = y0 + h - 16; }
        if (yMinLbl - yMaxLbl < 34) {
            yMaxLbl = y0 + 20;
            yMinLbl = y0 + h - 18;
        }

        var maxTxt = maxV.format("%d");
        var minTxt = minV.format("%d");
        var rightEdgeX = x0 + w - 10;
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(rightEdgeX - dc.getTextWidthInPixels(maxTxt, fB24), yMaxLbl, fB24, maxTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.DIM, Graphics.COLOR_TRANSPARENT);
        dc.drawText(rightEdgeX - dc.getTextWidthInPixels(minTxt, fB24), yMinLbl, fB24, minTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        var totalPts = hasLive ? (n + 1) : n;
        var denom = (totalPts > 1) ? (totalPts - 1).toFloat() : 1.0f;
        var vals = series.values();
        var prevX = -1;
        var prevY = -1;
        var prevCol = Pal.HRM_OK;
        var lastX = -1;
        var lastY = -1;
        var lastCol = Pal.HRM_OK;

        dc.setPenWidth(4);
        for (var i = 0; i < totalPts; i++) {
            var v = (i < n) ? vals[i] : (liveHr as Number);
            if (v == FullSeriesBuffer.MISSING || v <= 0) {
                prevX = -1;
                continue;
            }
            var px = x0 + padLeft + Fmt.round((i.toFloat() / denom) * plotW.toFloat());
            var py = yBot - Fmt.round(((v - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
            var col = Pal.zoneColor(mSession.zones.zoneForBpm(v));

            if (prevX >= 0) {
                var midX = Fmt.round((prevX + px).toFloat() / 2.0f);
                var midY = Fmt.round((prevY + py).toFloat() / 2.0f);
                dc.setColor(prevCol, Graphics.COLOR_TRANSPARENT);
                dc.drawLine(prevX, prevY, midX, midY);
                dc.setColor(col, Graphics.COLOR_TRANSPARENT);
                dc.drawLine(midX, midY, px, py);
            }
            prevX = px;
            prevY = py;
            prevCol = col;
            lastX = px;
            lastY = py;
            lastCol = col;
        }
        dc.setPenWidth(1);

        if (lastX >= 0) {
            // Draw live beacon dot directly onto the continuous curve tip (no black hole erasing the line!)
            dc.setColor(lastCol, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(lastX, lastY, 6);
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(lastX, lastY, 2);
        }
    }

    // ------------------------------------------------------------------ Page 2: Distance, Steps & Time

    private function drawPageProgress(dc as Graphics.Dc, isMetricDist as Boolean) as Void {
        // 1. Massive Upper/Equator Hero: Total Distance (y = 84..238)
        var rawDistM = mSession.liveDistanceMeters();
        var hasDist = (rawDistM != null && (rawDistM as Float) >= 0.0f);
        var distStr = hasDist ? Fmt.distance(rawDistM, isMetricDist) : "--";
        var distLbl = isMetricDist ? "DISTANCE · KM" : "DISTANCE · MI";

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 96, fB28, distLbl, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var distFont = (dc.getTextWidthInPixels(distStr, fB134) > 350) ? fB96 : fB134;
        dc.setColor(hasDist ? Pal.MINT : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 172, distFont, distStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        drawHDivider(dc, 244, 182);

        // Center vertical divider for lower 2-up split
        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX, 254, CX, 382);
        dc.setPenWidth(1);

        // 2. Lower Left: Active Time (x = 132, dynamic pixel-width fit for multi-hour "1:42:18")
        var ai = mSession.activityInfo();
        var timerMs = (ai != null && ai.timerTime != null && (ai.timerTime as Number) > 0)
            ? (ai.timerTime as Number)
            : (mSession.activeSeconds() * 1000);
        var timerStr = Fmt.timerHMS(timerMs);
        var timerFont = fitSplitFont(dc, timerStr, 152);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(132, 272, fB28, "TIME", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.GOLD, Graphics.COLOR_TRANSPARENT);
        dc.drawText(132, 332, timerFont, timerStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 3. Lower Right: Activity Steps (x = 322, "--" when step telemetry is unavailable)
        var hasSteps = mSession.stepTracker.hasSteps();
        var stepsStr = hasSteps ? Fmt.thousands(mSession.stepTracker.totalSteps()) : "--";
        var stepsFont = fitSplitFont(dc, stepsStr, 152);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(322, 272, fB28, "STEPS", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(hasSteps ? Pal.INK : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(322, 332, stepsFont, stepsStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // ------------------------------------------------------------------ Page 3: Cumulative Zone Minutes

    private function drawPageZones(dc as Graphics.Dc) as Void {
        var hasZones = mSession.zones.hasValidZones();
        var curHr = mSession.effectiveHeartRate();
        var activeZone = mSession.zones.zoneForBpm(curHr);
        var maxSec = mSession.zones.maxZoneSeconds();
        if (maxSec < 1) { maxSec = 1; }

        // 5 spacious rows (Z5..Z1) with full-span 186px progress bars and colon-pinned tabular durations
        var badgeCenterX = 76;
        var barX = 110;
        var barW = 186; // x = 110..296
        var colonX = 352;
        var timeRightX = 388;

        for (var idx = 0; idx < 5; idx++) {
            var z = 5 - idx;
            var ry = 110 + idx * 57; // 110, 167, 224, 281, 338
            var zCol = Pal.zoneColor(z);
            var zSec = hasZones ? mSession.zones.zoneSeconds(z) : 0;
            var isCur = (hasZones && z == activeZone);

            // Left: Bold Zone Pill (inverted solid badge for currently active HR zone)
            var zTxt = "Z" + z.format("%d");
            if (isCur) {
                drawPill(dc, badgeCenterX - 27, ry - 20, 54, 40, 11, zCol, zCol, 0);
                dc.setColor(0x05070A, Graphics.COLOR_TRANSPARENT);
                dc.drawText(badgeCenterX, ry, fB28, zTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            } else {
                dc.setColor(hasZones ? zCol : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
                dc.drawText(badgeCenterX, ry, fB38, zTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            }

            // Middle: Full-Span Thick 22px Rounded Progress Bar
            dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(barX, ry - 11, barW, 22, 7);
            if (hasZones && zSec > 0) {
                var fillW = Fmt.round((zSec.toFloat() / maxSec.toFloat()) * barW.toFloat());
                if (fillW < 10) { fillW = 10; }
                if (fillW > barW) { fillW = barW; }
                dc.setColor(zCol, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(barX, ry - 11, fillW, 22, 7);
            }

            // Right: Tabular colon-pinned Cumulative Zone Time ("19:40", "1h12m", or "--:--" if no profile zones)
            if (!hasZones) {
                dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
                var naW = dc.getTextWidthInPixels("--:--", fB38);
                dc.drawText(timeRightX - naW, ry, fB38, "--:--", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
            } else {
                var timeCol = (zSec > 0 || isCur) ? Pal.INK : Pal.SUBTLE;
                dc.setColor(timeCol, Graphics.COLOR_TRANSPARENT);
                if (zSec < 3600) {
                    var mmStr = ((zSec > 0) ? (zSec / 60).toNumber() : 0).format("%d");
                    var ssStr = ((zSec > 0) ? (zSec % 60) : 0).format("%02d");
                    var mmW = dc.getTextWidthInPixels(mmStr, fB38);
                    dc.drawText(colonX - 4 - mmW, ry, fB38, mmStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
                    dc.drawText(colonX, ry - 2, fB38, ":", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
                    dc.drawText(colonX + 5, ry, fB38, ssStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
                } else {
                    var timeTxt = Fmt.zoneTimeCompact(zSec);
                    var tW = dc.getTextWidthInPixels(timeTxt, fB38);
                    dc.drawText(timeRightX - tW, ry, fB38, timeTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
                }
            }
        }
    }

    // ------------------------------------------------------------------ Page 4: Altitude Profile & Climb

    private function drawPageAltitude(dc as Graphics.Dc, isMetricElev as Boolean) as Void {
        var ai = mSession.activityInfo();
        var altM = (ai != null) ? ai.altitude : null;
        var elevStr = Fmt.elevation(altM, isMetricElev);
        var uShort = isMetricElev ? "M" : "FT";

        // 1. Avionics Terrain Profile with Large Integrated Live Altitude Bug (y = 86..244, w = 324, r = 16)
        //    Strict single-source deduplication: current altitude + unit live right on the curve bug!
        drawAvionicsElevationProfile(dc, CX - 162, 86, 324, 158, altM, elevStr, uShort);

        drawHDivider(dc, 254, 180);

        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX, 264, CX, 386);
        dc.setPenWidth(1);

        // 2. Lower Left: Giant Total Ascent (inline unit header, clean unsigned numeral — zero duplication)
        var ascVal = Fmt.ascentValue((ai != null) ? ai.totalAscent : null, isMetricElev);
        var ascFont = fitSplitFont(dc, ascVal, 150);

        drawIcon(dc, 66, 278, "U", Pal.MINT);
        dc.setColor(Pal.MINT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(142, 278, fB24, "ASCENT · " + uShort, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(132, 338, ascFont, ascVal, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 3. Lower Right: Giant Total Descent
        var descVal = Fmt.ascentValue((ai != null) ? ai.totalDescent : null, isMetricElev);
        var descFont = fitSplitFont(dc, descVal, 150);

        drawIcon(dc, 254, 278, "V", Pal.SKY);
        dc.setColor(Pal.SKY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(334, 278, fB24, "DESCENT · " + uShort, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(322, 338, descFont, descVal, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawAvionicsElevationProfile(
        dc as Graphics.Dc,
        x0 as Number, y0 as Number, w as Number, h as Number,
        liveAltM as Float?, elevStr as String, uShort as String
    ) as Void {
        drawPill(dc, x0, y0, w, h, 16, 0x081018, Pal.CARD_BORDER, 2);

        var series = mSession.elevSeries;
        var n = series.count();
        var hasLive = (liveAltM != null);

        if (!series.hasValidData() || n < 2) {
            drawIcon(dc, CX - 78, y0 + (h / 2).toNumber(), "M", Pal.SKY);
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                CX + 16, y0 + (h / 2).toNumber(), fB56,
                elevStr + " " + uShort,
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
            return;
        }

        var minM = series.minValue() as Number;
        var maxM = series.maxValue() as Number;
        if (hasLive) {
            var lm = Fmt.round(liveAltM as Float);
            if (lm < minM) { minM = lm; }
            if (lm > maxM) { maxM = lm; }
        }
        var lo = minM - 3;
        var hi = maxM + 4;
        if (hi - lo < 14) {
            var mid = ((hi + lo) / 2).toNumber();
            lo = mid - 7;
            hi = mid + 7;
        }

        var padLeft = 16;
        var bugColW = 112; // Compact right avionics altitude-bug column (+16px wider ridge curve!)
        var plotW = w - padLeft - bugColW;
        var plotTop = y0 + 18;
        var yBot = y0 + h - 16;
        var plotH = yBot - plotTop;

        var vals = series.values();
        var denom = (n - 1).toFloat();
        var prevX = -1;
        var prevY = -1;
        var lastX = -1;
        var lastY = -1;

        for (var i = 0; i < n; i++) {
            var v = vals[i];
            if (v == FullSeriesBuffer.MISSING) {
                prevX = -1;
                continue;
            }
            var px = x0 + padLeft + Fmt.round((i.toFloat() / denom) * plotW.toFloat());
            var py = yBot - Fmt.round(((v - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
            if (py < plotTop) { py = plotTop; }
            if (py > yBot) { py = yBot; }

            dc.setPenWidth(2);
            dc.setColor(0x102942, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(px, py, px, yBot);

            if (prevX >= 0) {
                dc.setPenWidth(4);
                dc.setColor(Pal.SKY, Graphics.COLOR_TRANSPARENT);
                dc.drawLine(prevX, prevY, px, py);
            }
            prevX = px;
            prevY = py;
            lastX = px;
            lastY = py;
        }
        dc.setPenWidth(1);

        // Large Avionics PFD Live Altitude Bug anchored directly to the live curve endpoint
        if (lastX >= 0) {
            dc.setColor(Pal.SKY, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(lastX, lastY, 6);
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(lastX, lastY, 2);

            var bugH = 66;
            var bugW = 96;
            var bugX = x0 + w - bugW - 8;
            var bugY = lastY - (bugH / 2).toNumber();
            if (bugY < y0 + 10) { bugY = y0 + 10; }
            if (bugY + bugH > y0 + h - 10) { bugY = y0 + h - 10 - bugH; }
            var bugMidX = bugX + (bugW / 2).toNumber();
            var bugMidY = bugY + (bugH / 2).toNumber();

            // Pointer leader line from live dot into altitude bug box
            dc.setPenWidth(2);
            dc.setColor(Pal.SKY, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(lastX + 6, lastY, bugX, bugMidY);
            dc.setPenWidth(1);

            drawPill(dc, bugX, bugY, bugW, bugH, 12, 0x0F2740, Pal.SKY, 2);
            var bugFont = (dc.getTextWidthInPixels(elevStr, fB38) > (bugW - 12)) ? fB28 : fB38;
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(bugMidX, bugY + 23, bugFont, elevStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(Pal.SKY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(bugMidX, bugY + 49, fB24, uShort, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }

    // ------------------------------------------------------------------ Page 5: Vector (Heading & Pace)

    private function drawPageVector(dc as Graphics.Dc, isMetricDist as Boolean) as Void {
        var ai = mSession.activityInfo();
        var hdgRad = (ai != null && ai.currentHeading != null)
            ? ai.currentHeading
            : ((ai != null) ? ai.track : null);
        var deg = Fmt.headingDeg(hdgRad);
        var cardStr = Fmt.headingCardinal(deg);
        var degStr = (deg != null) ? (deg.format("%d") + "°") : "--°";

        // 1. Open Avionics HUD Sliding Heading Tape (y = 86..154, h = 68, w = 312)
        drawHeadingTape(dc, CX - 156, 86, 312, 68, deg);

        // 2. Giant Centered [ Cardinal + Degrees ] Readout (y = 202)
        var cardW = dc.getTextWidthInPixels(cardStr, fB76);
        var degW = dc.getTextWidthInPixels(degStr, fB56);
        var hdgLockW = cardW + 16 + degW;
        var hdgStartX = CX - (hdgLockW / 2).toNumber();

        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(hdgStartX, 202, fB76, cardStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.SKY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(hdgStartX + cardW + 16, 206, fB56, degStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        drawHDivider(dc, 252, 184);

        // 3. Massive Current Pace (strictly Direction + Pace — zero bottom clutter!)
        var speedMps = (ai != null) ? ai.currentSpeed : null;
        var paceStr = Fmt.pace(speedMps, isMetricDist);
        var paceLbl = isMetricDist ? "PACE / KM" : "PACE / MI";

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 276, fB28, paceLbl, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 344, fB112, paceStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawHeadingTape(
        dc as Graphics.Dc,
        x0 as Number, y0 as Number, w as Number, h as Number,
        headingDeg as Number?
    ) as Void {
        drawPill(dc, x0, y0, w, h, 16, 0x0A0F17, Pal.CARD_BORDER, 2);

        if (headingDeg == null) {
            dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, y0 + (h / 2).toNumber(), fB24, "WAITING FOR HEADING", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }

        // +/- 65 degrees visible across inner 268px:
        //   - Top gold pointer: y0+2 .. y0+13 (11px)
        //   - Pure black gap:   y0+13 .. y0+21 (8px separation — zero text collision!)
        //   - Bold labels:      centered at y0+32 (fB24)
        //   - Bottom ticks:     y0+50 .. y0+64
        var innerMargin = 22;
        var halfDegSpan = 65;
        var pxPerDeg = ((w - innerMargin * 2).toFloat() / (halfDegSpan * 2).toFloat());

        for (var offset = -halfDegSpan; offset <= halfDegSpan; offset++) {
            var markDeg = ((headingDeg + offset) % 360 + 360) % 360;
            if ((markDeg % 15) != 0) {
                continue;
            }
            var tx = CX + Fmt.round(offset.toFloat() * pxPerDeg);
            var isCard45 = ((markDeg % 45) == 0);
            var isNorth = (markDeg == 0);

            dc.setPenWidth(isCard45 ? 3 : 1);
            dc.setColor(isNorth ? Pal.CORAL : (isCard45 ? Pal.INK : Pal.SUBTLE), Graphics.COLOR_TRANSPARENT);
            dc.drawLine(tx, y0 + h - (isCard45 ? 16 : 10), tx, y0 + h - 3);

            if (isCard45 && offset.abs() <= 55) {
                var lbl = "N";
                if (markDeg == 45) { lbl = "NE"; }
                else if (markDeg == 90) { lbl = "E"; }
                else if (markDeg == 135) { lbl = "SE"; }
                else if (markDeg == 180) { lbl = "S"; }
                else if (markDeg == 225) { lbl = "SW"; }
                else if (markDeg == 270) { lbl = "W"; }
                else if (markDeg == 315) { lbl = "NW"; }
                dc.setColor(isNorth ? Pal.CORAL : Pal.INK, Graphics.COLOR_TRANSPARENT);
                dc.drawText(tx, y0 + 32, fB24, lbl, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            }
        }
        dc.setPenWidth(1);

        // Fixed bright Gold lubber-line pointer triangle at top center (CX), cleanly clear of text
        dc.setColor(Pal.GOLD, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon([
            [CX - 8, y0 + 2],
            [CX + 8, y0 + 2],
            [CX, y0 + 13]
        ]);
    }

    // ------------------------------------------------------------------ Page 6: Clock, Date & Sunset

    private function drawPageClockAndSunset(dc as Graphics.Dc, is24Hour as Boolean) as Void {
        // 1. Bold Day & Date ("TUE · DEC 15", y = 104)
        var gInfo = Time.Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        var dateStr = Fmt.shortDateUpper(
            gInfo.day_of_week as Number,
            gInfo.month as Number,
            gInfo.day as Number
        );
        dc.setColor(Pal.SKY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 102, fB38, dateStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 2. Massive Optically Centered Time of Day ("5:21" centered near CX, compact "PM" tag to its right)
        var mins = localClockMins();
        var mainStr = Fmt.clockMain(mins, is24Hour);
        var ampmStr = Fmt.clockAmPm(mins, is24Hour);

        if (ampmStr.length() > 0) {
            var mW = dc.getTextWidthInPixels(mainStr, fB134);
            var aW = dc.getTextWidthInPixels(ampmStr, fB28);
            // Shift main digits by only 1/4 of AM/PM width so giant digits stay optically centered under Date
            var mainCenterX = CX - (aW / 4).toNumber();
            var mainRightX = mainCenterX + (mW / 2).toNumber();

            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(mainCenterX, 182, fB134, mainStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(mainRightX + 10, 206, fB28, ampmStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, 182, fB134, mainStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        drawHDivider(dc, 254, 182);

        // 3. Daylight Budget: Giant Sunset / Sunrise Countdown (strictly deduplicated — no redundant clock or download icon!)
        var solar = mSession.solarInfo();
        var sunTitle = "TO SUNSET";
        var sunVal = "--";

        if (solar != null) {
            var sunUp = solar[:sunUp] as Boolean;
            sunTitle = sunUp ? "TO SUNSET" : "TO SUNRISE";
            sunVal = Fmt.durationMins(solar[:nextMin] as Number);
        }

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 280, fB28, sunTitle, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Pal.GOLD, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 344, fB96, sunVal, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // ------------------------------------------------------------------ Page 7: Respiration, Steps:Breath & R-R HRV / DFA a1

    private function drawPageRespAndHrv(dc as Graphics.Dc) as Void {
        var ce = mSession.cardio;
        var strapOk = mSession.hrm.isConnected();
        var br = ce.breathingRateBrpm();
        var hasBr = (strapOk && br != null && (br as Number) > 0);

        var brCol = Pal.SUBTLE;
        if (hasBr) {
            var bv = br as Number;
            if (bv < 24) {
                brCol = Pal.MINT;
            } else if (bv <= 35) {
                brCol = Pal.GOLD;
            } else {
                brCol = Pal.CORAL;
            }
        }

        // 1. Symmetric 4-Quadrant Avionics Crosshair (Fixed x = 132 | x = 322 columns — zero horizontal shift,
        //    generous +10px breathing room below top [ STRAP ] [ GPS ] annunciator pills!):
        //    Upper Left:  "BR / MIN"   -> Giant 96px Breathing Rate ("29" or "--")
        //    Upper Right: "STEPS / BR" -> Giant 96px Sky-Blue Coupling Ratio ("3.7", "REST", or "--")
        var brStr = hasBr ? (br as Number).format("%d") : "--";
        var brFont = hasBr ? fB96 : fB76;

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(132, 108, fB24, "BR / MIN", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(hasBr ? brCol : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(132, 176, brFont, brStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX, 102, CX, 232);
        dc.setPenWidth(1);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(322, 108, fB24, "STEPS / BR", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var coupleStr = "--";
        var coupleCol = Pal.SUBTLE;
        var coupleFont = fB76;
        if (strapOk && hasBr) {
            var candidate = ce.stepsPerBreathLabel();
            if (!candidate.equals("--")) {
                coupleStr = candidate;
                coupleCol = Pal.SKY;
                coupleFont = (dc.getTextWidthInPixels(coupleStr, fB96) <= 152) ? fB96 : fB56;
            }
        }
        dc.setColor(coupleCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(322, 176, coupleFont, coupleStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        drawHDivider(dc, 246, 180);

        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX, 258, CX, 388);
        dc.setPenWidth(1);

        // 2. Lower Left: Beat-to-Beat HRV (rMSSD in ms, x = 132) — strict avionics state colors!
        var rmssd = ce.hrvRmssd();
        var hrvStr = (strapOk && rmssd != null) ? (rmssd as Number).format("%d") : "--";
        var hrvCol = Pal.SUBTLE;
        if (strapOk && rmssd != null) {
            var rv = rmssd as Number;
            hrvCol = (rv >= 24) ? Pal.MINT : ((rv >= 14) ? Pal.GOLD : Pal.CORAL);
        }
        var hrvFont = fitSplitFont(dc, hrvStr, 148);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(132, 278, fB24, "HRV · MS", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(hrvCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(132, 340, hrvFont, hrvStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 3. Lower Right: Total Activity Calories (x = 322 — neutral warm-white total, never warning amber!)
        var kcal = mSession.liveCaloriesValue();
        var kcalStr = "--";
        var kcalCol = Pal.SUBTLE;
        if (kcal != null && (kcal as Number) >= 0) {
            var kv = kcal as Number;
            kcalStr = Fmt.thousands(kv);
            kcalCol = (kv > 0) ? Pal.INK : Pal.DIM;
        }
        var kcalFont = fitSplitFont(dc, kcalStr, 148);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(322, 278, fB24, "CALORIES", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(kcalCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(322, 340, kcalFont, kcalStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // ------------------------------------------------------------------ Page 8: Unified Hill & Effort Impact (Walk & Hike)

    private function drawPageHillImpact(dc as Graphics.Dc, isMetricElev as Boolean) as Void {
        var ce = mSession.cardio;
        var st = mSession.stepTracker;
        var strapOk = mSession.hrm.isConnected();

        // 1. Upper Split Header: Pure Kinematic Grade (rise / run %) & Vertical Speed (rise / time) (y = 84..176)
        //    Strictly "--" until actually measured — NEVER fake "0%" or "1.0x" before moving!
        var gRound = st.gradePercentRounded();
        var gradeStr = "--";
        var gradeCol = Pal.SUBTLE;
        if (gRound != null) {
            var gv = gRound as Number;
            if (gv > 0) {
                gradeStr = "+" + gv.format("%d") + "%";
                gradeCol = (gv >= 10) ? Pal.CORAL : ((gv >= 3) ? Pal.GOLD : Pal.MINT);
            } else if (gv < 0) {
                gradeStr = gv.format("%d") + "%";
                gradeCol = (gv <= -8) ? Pal.SKY : Pal.MINT;
            } else {
                gradeStr = "0%";
                gradeCol = Pal.DIM;
            }
        }

        var vSpd = st.verticalSpeed(isMetricElev);
        var vertHeader = isMetricElev ? "VERT · M/H" : "VERT · FT/H";
        var vertStr = "--";
        var vertCol = Pal.SUBTLE;
        if (vSpd != null) {
            var vv = vSpd as Number;
            var highClimb = isMetricElev ? 550 : 1800;
            var modClimb = isMetricElev ? 240 : 800;
            var steepDesc = isMetricElev ? -400 : -1300;
            if (vv > 0) {
                vertStr = "+" + Fmt.thousands(vv);
                vertCol = (vv >= highClimb) ? Pal.CORAL : ((vv >= modClimb) ? Pal.GOLD : Pal.MINT);
            } else if (vv < 0) {
                vertStr = Fmt.thousands(vv);
                vertCol = (vv <= steepDesc) ? Pal.SKY : Pal.MINT;
            } else {
                vertStr = "0";
                vertCol = Pal.DIM;
            }
        }

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(132, 108, fB24, "GRADE", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        var gFont = fitCompactFont(dc, gradeStr, 152);
        dc.setColor(gradeCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(132, 154, gFont, gradeStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX, 102, CX, 184);
        dc.setPenWidth(1);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(322, 108, fB24, vertHeader, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        var vFont = fitCompactFont(dc, vertStr, 152);
        dc.setColor(vertCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(322, 154, vFont, vertStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // Baseline Divider: clear "WALK FLAT TO CAL" prompt until measured flat baseline locks; then "VS FLAT"
        var refLbl = ce.hasFlatBaseline() ? "VS FLAT" : "WALK FLAT TO CAL";
        var refHalf = (dc.getTextWidthInPixels(refLbl, fB24) / 2).toNumber() + 12;
        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX - 180, 202, CX - refHalf, 202);
        dc.drawLine(CX + refHalf, 202, CX + 180, 202);
        dc.setPenWidth(1);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 202, fB24, refLbl, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 2. Unified Center-Zero Bipolar Deviation Bars (HR, BR, HRV vs. Measured Flat-Walk Datum):
        //    Strictly "--" with zero bar deflection until measured flat walking baseline locks in this workout!
        var dHr = ce.hrDeltaFromFlat();
        var hrDev = (dHr != null) ? ce.hrSignedDeviation() : 0.0f;
        var hrTxt = "--";
        var hrCol = Pal.SUBTLE;
        if (dHr != null) {
            var hv = dHr as Number;
            hrTxt = ((hv > 0) ? "+" : "") + hv.format("%d");
            hrCol = strainColorForRatio(hrDev);
        }
        drawBipolarImpactRow(dc, 244, "HR", dHr, hrDev, hrCol, hrTxt);

        var dBr = strapOk ? ce.brDeltaFromFlat() : null;
        var brDev = (dBr != null) ? ce.brSignedDeviation() : 0.0f;
        var brTxt = "--";
        var brCol = Pal.SUBTLE;
        if (dBr != null) {
            var bv = dBr as Number;
            brTxt = ((bv > 0) ? "+" : "") + bv.format("%d");
            brCol = strainColorForRatio(brDev);
        }
        drawBipolarImpactRow(dc, 298, "BR", dBr, brDev, brCol, brTxt);

        var dHrv = strapOk ? ce.hrvPctChangeFromFlat() : null;
        var hrvDev = (dHrv != null) ? ce.hrvSignedDeviation() : 0.0f;
        var hrvTxt = "--";
        var hrvCol = Pal.SUBTLE;
        if (dHrv != null) {
            var rv = dHrv as Number;
            hrvTxt = ((rv > 0) ? "+" : "") + rv.format("%d") + "%";
            hrvCol = strainColorForRatio(-hrvDev);
        }
        drawBipolarImpactRow(dc, 352, "HRV", dHrv, hrvDev, hrvCol, hrvTxt);
    }

    private function strainColorForRatio(strainRatio as Float) as Number {
        if (strainRatio >= 0.65f) {
            return Pal.CORAL;
        }
        if (strainRatio >= 0.33f) {
            return Pal.GOLD;
        }
        return Pal.MINT;
    }

    private function drawBipolarImpactRow(
        dc as Graphics.Dc,
        ry as Number,
        label as String,
        deltaVal as Number?,
        signedDev as Float,
        barCol as Number,
        deltaTxt as String
    ) as Void {
        // Optically balanced row across circular chord:
        //   Left tag ("HR"/"BR"/"HRV") centered at x = 80 | 194px track x = 114..308 (midX = 211) | Value centered at x = 348
        var barX = 114;
        var barW = 194;
        var midX = barX + (barW / 2).toNumber();
        var halfW = (barW / 2).toNumber();
        var valCenterX = 348;

        // Left: Bold System Tag ("HR", "BR", "HRV")
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(80, ry, fB28, label, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // Center: Full-Span 22px Rounded Track
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(barX, ry - 11, barW, 22, 7);

        // Strict One-Sided Directional Fill (zero corner-radius back-bleed across midX, zero bar on 0):
        if (deltaVal != null && (deltaVal as Number) != 0) {
            var dv = deltaVal as Number;
            var magPx = Fmt.round(signedDev.abs() * (halfW - 3).toFloat());
            if (magPx < 5) { magPx = 5; }
            dc.setColor(barCol, Graphics.COLOR_TRANSPARENT);
            if (dv > 0) {
                if (magPx < 12) {
                    dc.fillRectangle(midX + 2, ry - 11, magPx, 22);
                } else {
                    dc.fillRoundedRectangle(midX, ry - 11, magPx, 22, 6);
                    dc.fillRectangle(midX, ry - 11, 6, 22);
                }
            } else {
                if (magPx < 12) {
                    dc.fillRectangle(midX - 1 - magPx, ry - 11, magPx, 22);
                } else {
                    dc.fillRoundedRectangle(midX - magPx, ry - 11, magPx, 22, 6);
                    dc.fillRectangle(midX - 6, ry - 11, 6, 22);
                }
            }
        }

        // Crisp White Vertical Flat-Cruise Reference Datum at exact bar midpoint
        dc.setColor(Pal.BG, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(midX - 2, ry - 14, 5, 28);
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(midX - 1, ry - 14, 3, 28);

        // Right: Signed Delta or "--" centered cleanly in the right column (x = 348, max 72px)
        var dFont = (dc.getTextWidthInPixels(deltaTxt, fB38) <= 72) ? fB38 : fB28;
        var valCol = deltaTxt.equals("--") ? Pal.SUBTLE : barCol;
        dc.setColor(valCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(valCenterX, ry, dFont, deltaTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // ------------------------------------------------------------------ Overlays & Saved Summary

    private function drawPausedFooterPill(dc as Graphics.Dc) as Void {
        drawPill(dc, CX - 108, 390, 216, 44, 18, 0x331A06, Pal.HRM_SEARCH, 2);
        dc.setColor(Pal.HRM_SEARCH, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 412, fB24, "PAUSED · PRESS START", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawLapOverlayPill(dc as Graphics.Dc) as Void {
        drawPill(dc, CX - 104, 388, 208, 46, 18, 0x092E38, Pal.SKY, 2);
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            CX, 411, fB38,
            "LAP " + mSession.lapCount().format("%d"),
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );
    }

    private function drawSavedSummary(dc as Graphics.Dc, isMetricDist as Boolean, isMetricElev as Boolean) as Void {
        var sum = mSession.savedSummary();
        var sp = mSession.summaryPage();
        var isHike = (mSession.mode() == WorkoutSession.MODE_HIKE);

        // 3 Bespoke Zero-Guesswork Native Garmin Debrief Pages (100% real .FIT & Firstbeat fields only)
        var titleTxt = mSession.modeName() + " SAVED";
        var pageAccent = isHike ? Pal.SKY : Pal.MINT;
        if (sp == WorkoutSession.SUMMARY_EFFORT) {
            titleTxt = "TRAINING EFFECT";
            pageAccent = Pal.SKY;
        } else if (sp == WorkoutSession.SUMMARY_CARDIO_ELEV) {
            titleTxt = "HEART & CLIMB";
            pageAccent = Pal.CORAL;
        }

        // 1. Top 3-Page Carousel Indicator (elongated signature pill on active page, muted dots on inactive)
        var totalIndW = 16 + 2 * 6 + 2 * 10; // 48 px total centered around CX = 227
        var curX = CX - (totalIndW / 2).toNumber();
        for (var i = 0; i < WorkoutSession.SUMMARY_PAGE_COUNT; i++) {
            if (i == sp) {
                dc.setColor(pageAccent, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(curX, 15, 16, 6, 3);
                curX += 16 + 10;
            } else {
                dc.setColor(0x4A5568, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(curX + 3, 18, 3);
                curX += 6 + 10;
            }
        }

        // 2. Clean Un-Boxed Avionics Page Header (y = 44, subtle rule at y = 65 — never a capsule competing with DONE)
        dc.setColor(pageAccent, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 44, fB28, titleTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        drawHDivider(dc, 65, 136);

        // 3. Three Visually Distinctive Native Garmin Debrief Views (y = 74..362)
        if (sp == WorkoutSession.SUMMARY_TOTALS) {
            drawSavedPageTotals(dc, sum, isMetricDist, pageAccent);
        } else if (sp == WorkoutSession.SUMMARY_EFFORT) {
            drawSavedPageEffortAndRecovery(dc, sum);
        } else {
            drawSavedPageCardioAndClimb(dc, sum, isMetricElev);
        }

        // 4. Sole Bordered Interactive Control: Bottom [ DONE ] Pill (y = 380..422)
        drawPill(dc, CX - 78, 380, 156, 42, 21, 0x102A45, Pal.SKY, 2);
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 401, fB28, "DONE", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // AAR Page 1/3: Hero Monument Distance + 3-Bay Horizontal Mission Deck (TIME | PACE | STEPS)
    private function drawSavedPageTotals(
        dc as Graphics.Dc,
        sum as Dictionary,
        isMetricDist as Boolean,
        modeAccent as Number
    ) as Void {
        var rawDist = sum[:distM];
        var hasDist = (rawDist != null && (rawDist as Float) >= 0.0f);
        var distStr = hasDist ? Fmt.distance(rawDist as Float, isMetricDist) : "--";
        var distUnit = isMetricDist ? "KM" : "MI";
        var heroFont = (dc.getTextWidthInPixels(distStr, fB112) <= 250) ? fB112 : fB96;
        var dW = dc.getTextWidthInPixels(distStr, heroFont);
        var uW = dc.getTextWidthInPixels(distUnit, fB38);
        var gap = 12;
        var startX = CX - ((dW + gap + uW) / 2).toNumber();

        dc.setColor(hasDist ? Pal.INK : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(startX, 146, heroFont, distStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(modeAccent, Graphics.COLOR_TRANSPARENT);
        dc.drawText(startX + dW + gap, 166, fB38, distUnit, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        drawHDivider(dc, 226, 176);

        // 3-Bay Horizontal Instrument Deck (x = 100 | x = 227 | x = 354, dividers at x = 163 & x = 291)
        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(163, 242, 163, 348);
        dc.drawLine(291, 242, 291, 348);
        dc.setPenWidth(1);

        var timeStr = Fmt.timerHMS(sum[:timerMs] as Number);
        var paceStr = Fmt.pace(sum[:avgSpd] as Float, isMetricDist);
        var rawSteps = sum[:steps];
        var hasSteps = (rawSteps != null && (rawSteps as Number) >= 0);
        var stepsStr = hasSteps ? Fmt.thousands(rawSteps as Number) : "--";

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(100, 256, fB24, "TIME", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(227, 256, fB24, "PACE", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(354, 256, fB24, "STEPS", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(100, 312, fitDeckFont(dc, timeStr, 110), timeStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(paceStr.equals("--:--") ? Pal.SUBTLE : Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(227, 312, fitDeckFont(dc, paceStr, 110), paceStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(hasSteps ? Pal.DIM : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(354, 312, fitDeckFont(dc, stepsStr, 110), stepsStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // AAR Page 2/3: Native Garmin Firstbeat Aerobic Training Effect (0..5 Ruler) + Spacious 2-Column (RECOVERY | CALORIES)
    private function drawSavedPageEffortAndRecovery(dc as Graphics.Dc, sum as Dictionary) as Void {
        var te = sum[:te] as Float;
        var recHrs = sum[:recHrs] as Number;
        var kcal = sum[:calories] as Number;

        var hasTe = (te >= 0.0f);
        var teCol = Pal.SUBTLE;
        if (hasTe) {
            if (te < 1.0f) {
                teCol = Pal.Z0;
            } else if (te < 2.0f) {
                teCol = Pal.SKY;
            } else if (te < 3.0f) {
                teCol = Pal.MINT;
            } else if (te < 4.0f) {
                teCol = Pal.GOLD;
            } else {
                teCol = Pal.CORAL;
            }
        }

        // 1. Upper Hero: Native Garmin Firstbeat Aerobic Training Effect ("1.6 AEROBIC / MINOR")
        var teStr = hasTe ? te.format("%.1f") : "--";
        var verdictStr = WorkoutSession.teBenefitLabel(te);
        var numW = dc.getTextWidthInPixels(teStr, fB76);
        var tagW1 = dc.getTextWidthInPixels("AEROBIC", fB24);
        var tagW2 = dc.getTextWidthInPixels(verdictStr, fB28);
        var rightColW = (tagW1 > tagW2) ? tagW1 : tagW2;
        var gap = 18;
        var startX = CX - ((numW + gap + rightColW) / 2).toNumber();

        dc.setColor(teCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(startX, 112, fB76, teStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(startX + numW + gap, 98, fB24, "AEROBIC", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(teCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(startX + numW + gap, 126, fB28, verdictStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        // 5-Segment Continuous 0..5 Aerobic Ruler with exact boundary edge ticks ("0  1  2  3  4  5")
        var segCols = [Pal.Z0, Pal.SKY, Pal.MINT, Pal.GOLD, Pal.CORAL] as Array<Number>;
        var barStartX = 67;
        var segW = 60;
        var segGap = 5;
        var barY = 164;
        var barH = 14;
        var clampedTe = 0.0f;
        if (hasTe) {
            clampedTe = te;
            if (clampedTe < 0.0f) { clampedTe = 0.0f; }
            if (clampedTe > 5.0f) { clampedTe = 5.0f; }
        }

        var bugX = barStartX;
        for (var s = 0; s < 5; s++) {
            var sx = barStartX + s * (segW + segGap);
            dc.setColor(0x1A2230, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(sx, barY, segW, barH, 5);

            if (hasTe && clampedTe > s.toFloat()) {
                var segFrac = clampedTe - s.toFloat();
                if (segFrac > 1.0f) { segFrac = 1.0f; }
                var fillW = Fmt.round(segFrac * segW.toFloat());
                if (fillW >= 6) {
                    dc.setColor(segCols[s], Graphics.COLOR_TRANSPARENT);
                    dc.fillRoundedRectangle(sx, barY, fillW, barH, 5);
                } else if (fillW > 0) {
                    dc.setColor(segCols[s], Graphics.COLOR_TRANSPARENT);
                    dc.fillRectangle(sx, barY + 2, fillW, barH - 4);
                }
                if (clampedTe <= (s + 1).toFloat()) {
                    bugX = sx + fillW;
                }
            }
        }
        if (hasTe && clampedTe >= 5.0f) {
            bugX = barStartX + 4 * (segW + segGap) + segW;
        }

        for (var b = 0; b <= 5; b++) {
            var tickX = (b == 0)
                ? barStartX
                : ((b == 5)
                    ? (barStartX + 4 * (segW + segGap) + segW)
                    : (barStartX + b * (segW + segGap) - 3));
            dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(tickX, 196, fR23, b.format("%d"), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        if (hasTe) {
            dc.setColor(Pal.BG, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(bugX, barY + 7, 9);
            dc.setColor(teCol, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(bugX, barY + 7, 7);
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(bugX, barY + 7, 3);
        }

        drawHDivider(dc, 224, 176);

        // 2. Spacious 2-Column Native Garmin Deck: RECOVERY (ActivityMonitor.timeToRecovery) | CALORIES (Activity.Info.calories)
        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX, 240, CX, 348);
        dc.setPenWidth(1);

        var recStr = (recHrs >= 0) ? (recHrs.format("%d") + "h") : "--";
        var kcalStr = (kcal >= 0) ? Fmt.thousands(kcal) : "--";

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(134, 256, fB24, "RECOVERY", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(320, 256, fB24, "CALORIES", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor((recHrs >= 0) ? Pal.INK : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(134, 312, fitCompactFont(dc, recStr, 138), recStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((kcal >= 0) ? Pal.DIM : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(320, 312, fitCompactFont(dc, kcalStr, 138), kcalStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // AAR Page 4/4: Borderless Crimson-Shaded Heart Rate Module (Curve + Inline AVG / MAX BPM) + Dedicated Climb Strip
    private function drawSavedPageCardioAndClimb(dc as Graphics.Dc, sum as Dictionary, isMetricElev as Boolean) as Void {
        var avgHr = sum[:avgHr] as Number;
        var maxHr = sum[:maxHr] as Number;
        var ascM = sum[:ascentM] as Number;
        var descM = sum[:descentM] as Number;
        var uElev = isMetricElev ? "M" : "FT";

        // 1. Unified Upper Heart Rate Module: Borderless Crimson-Shaded HR Plot (y = 78..182) + Inline AVG / MAX Strip (y = 212)
        drawSavedBorderlessHrPlot(dc, 74, 78, 306, 102, avgHr, maxHr);

        var avgTxt = (avgHr > 0) ? avgHr.format("%d") : "--";
        var maxTxt = (maxHr > 0) ? maxHr.format("%d") : "--";

        // Coupled single-line Heart Rate summary caption directly under the crimson HR trace
        var avgLblW = dc.getTextWidthInPixels("AVG", fB24);
        var maxLblW = dc.getTextWidthInPixels("MAX", fB24);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(104 - avgLblW, 214, fB24, "AVG", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((avgHr > 0) ? Pal.INK : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(112, 212, fB44, avgTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(256 - maxLblW, 214, fB24, "MAX", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((maxHr > 0) ? Pal.CORAL : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(264, 212, fB44, maxTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(342, 216, fR23, "BPM", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        drawHDivider(dc, 246, 172);

        // 2. Dedicated Lower Climb Strip: ↑ ASCENT | ↓ DESCENT (y = 262..354)
        var ascStr = Fmt.ascentValue(ascM, isMetricElev);
        var descStr = Fmt.ascentValue(descM, isMetricElev);

        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX, 260, CX, 350);
        dc.setPenWidth(1);

        drawIcon(dc, 74, 272, "U", Pal.MINT);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(146, 272, fB24, "ASCENT · " + uElev, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((ascM >= 0) ? Pal.MINT : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(134, 322, fitCompactFont(dc, ascStr, 138), ascStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        drawIcon(dc, 256, 272, "V", Pal.SKY);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(334, 272, fB24, "DESCENT · " + uElev, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((descM >= 0) ? Pal.SKY : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(320, 322, fitCompactFont(dc, descStr, 138), descStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawSavedBorderlessHrPlot(
        dc as Graphics.Dc,
        x0 as Number, y0 as Number, w as Number, h as Number,
        avgHr as Number, maxHr as Number
    ) as Void {
        var series = mSession.hrSeries;
        var n = series.count();
        var plotW = w - 38; // Compact 38px right scale gutter tightly coupled (8px gap) to curve endpoint
        var yTop = y0 + 8;
        var yBot = y0 + h - 6;
        var plotH = yBot - yTop;

        // Top-left unmistakable chart-identity micro-badge ("HR · BPM")
        dc.setColor(Pal.CORAL, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x0, y0 + 4, fB24, "HR", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        if (!series.hasValidData() || n < 2) {
            dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(x0, y0 + (h / 2).toNumber(), w, 8, 4);
            if (avgHr > 0) {
                var frac = (maxHr > 0) ? (avgHr.toFloat() / maxHr.toFloat()) : 0.65f;
                if (frac < 0.25f) { frac = 0.25f; }
                if (frac > 1.0f) { frac = 1.0f; }
                dc.setColor(Pal.CORAL, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(x0, y0 + (h / 2).toNumber(), Fmt.round(w.toFloat() * frac), 8, 4);
            }
            return;
        }

        // Normalize Y-axis STRICTLY to the plotted series' own [minV..maxV] so the peak ALWAYS
        // reaches the top of the plot and never leaves dead empty upper space!
        var minV = series.minValue() as Number;
        var maxV = series.maxValue() as Number;
        var lo = minV - 2;
        var hi = maxV + 2;
        if (hi - lo < 12) {
            var mid = ((hi + lo) / 2).toNumber();
            lo = mid - 6;
            hi = mid + 6;
        }

        // Subtle baseline & average-HR dashed/solid reference hairlines
        dc.setPenWidth(1);
        dc.setColor(0x19212E, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x0 + 34, yTop, x0 + plotW, yTop);
        dc.drawLine(x0, yBot, x0 + plotW, yBot);
        if (avgHr > lo && avgHr < hi) {
            var ay = yBot - Fmt.round(((avgHr - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
            dc.setColor(0x283448, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(x0, ay, x0 + plotW, ay);
        }

        var vals = series.values();
        var denom = (n - 1).toFloat();
        var prevX = -1;
        var prevY = -1;
        var peakX = -1;
        var peakY = -1;
        var bestVal = -999999;

        // 1. Subtle dark-crimson vertical shaded curtain beneath the Heart Rate curve
        dc.setPenWidth(2);
        dc.setColor(0x2B0E14, Graphics.COLOR_TRANSPARENT);
        for (var s = 0; s < n; s += 2) {
            var sv = vals[s];
            if (sv == FullSeriesBuffer.MISSING || sv <= 0) {
                continue;
            }
            var sx = x0 + Fmt.round((s.toFloat() / denom) * plotW.toFloat());
            var sy = yBot - Fmt.round(((sv - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
            if (sy < yBot) {
                dc.drawLine(sx, sy + 2, sx, yBot - 1);
            }
        }

        // 2. Crisp 3px Heart-Rate Crimson/Coral curve (never sky-blue so it never mimics DESCENT!)
        dc.setPenWidth(3);
        dc.setColor(Pal.CORAL, Graphics.COLOR_TRANSPARENT);
        for (var i = 0; i < n; i++) {
            var v = vals[i];
            if (v == FullSeriesBuffer.MISSING || v <= 0) {
                prevX = -1;
                continue;
            }
            var px = x0 + Fmt.round((i.toFloat() / denom) * plotW.toFloat());
            var py = yBot - Fmt.round(((v - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
            if (prevX >= 0) {
                dc.drawLine(prevX, prevY, px, py);
            }
            if (v >= bestVal) {
                bestVal = v;
                peakX = px;
                peakY = py;
            }
            prevX = px;
            prevY = py;
        }
        dc.setPenWidth(1);

        // 3. Exact plotted-Y right-hand peak & trough scale ticks (explicit TEXT_JUSTIFY_LEFT width offset
        //    to avoid Garmin VectorFont TEXT_JUSTIFY_RIGHT (0) | TEXT_JUSTIFY_VCENTER (4) center-fallback drift!)
        var yMaxLbl = yBot - Fmt.round(((maxV - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
        var yMinLbl = yBot - Fmt.round(((minV - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
        if (yMinLbl - yMaxLbl < 26) {
            yMaxLbl = yTop + 4;
            yMinLbl = yBot - 4;
        }
        var maxScaleTxt = maxV.format("%d");
        var minScaleTxt = minV.format("%d");
        var scaleLeftX = x0 + plotW + 8;
        dc.setColor(Pal.CORAL, Graphics.COLOR_TRANSPARENT);
        dc.drawText(scaleLeftX, yMaxLbl, fR23, maxScaleTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(scaleLeftX, yMinLbl, fR23, minScaleTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        if (peakX >= 0) {
            dc.setColor(Pal.BG, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(peakX, peakY, 6);
            dc.setColor(Pal.CORAL, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(peakX, peakY, 5);
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(peakX, peakY, 2);
        }
    }
}
