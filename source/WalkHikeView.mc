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
//   - Page 7 (Respiration, HRV & Calories): Giant Breathing Rate + Steps:Breath ratio + Beat-to-Beat HRV & Total Calories
//   - Page 8 (Hill & Effort Impact — Walk & Hike): Live Grade % + Minetti Slope Cost x + unified HR / BR / HRV surge bars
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
        if (dc has :setAntiAlias) {
            dc.setAntiAlias(true);
        }
        dc.setColor(Pal.BG, Pal.BG);
        dc.clear();

        var settings = System.getDeviceSettings();
        var isMetricDist = (settings.distanceUnits == System.UNIT_METRIC);
        var isMetricElev = (settings.elevationUnits == System.UNIT_METRIC);
        var is24Hour = settings.is24Hour;
        var nowMs = System.getTimer();

        var phase = mSession.phase();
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
            drawPageHillImpact(dc);
        }

        if (mSession.isLapBannerActive()) {
            drawLapOverlayPill(dc);
        } else if (phase == WorkoutSession.PHASE_PAUSED) {
            drawPausedFooterPill(dc);
        }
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
            var proto = hrm.protocol();
            var sBat = mSession.cardio.strapBatteryPct();
            titleStr = (sBat != null)
                ? ("HRM 600 · " + sBat.format("%d") + "%")
                : ("HRM 600 · " + proto);
            connectedBpm = hrm.strapBpm();
            if (!hrm.hasSkinContact()) {
                subStr = "WET STRAP PADS";
            }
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

        if (st == HrmManager.STATE_CONNECTED && connectedBpm != null && hrm.hasSkinContact()) {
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

        // Symmetrically centered independent [ STRAP ] and [ GPS ] tiles around CX = 227.
        // Fixed hrmW = 146 across all states so [ GPS ] NEVER shifts horizontally on disconnect!
        var pillY = 38;
        var pillH = 38;
        var pillR = 19;

        var isNominal = hrm.isConnected();
        var hrmW = 146;
        var gpsW = 92;
        var tileGap = 8;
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
            // Solid high-contrast amber master-caution annunciator
            var rem = hrm.reconnectSecondsLeft(nowMs);
            var rTxt = "RETRY " + rem.format("%d") + "s";
            drawPill(dc, hrmX, pillY, hrmW, pillH, pillR, Pal.HRM_SEARCH, Pal.HRM_SEARCH, 0);
            dc.setColor(0x05070A, Graphics.COLOR_TRANSPARENT);
            dc.drawText(hrmMidX, pillY + 19, fB24, rTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            // Solid vivid red master-warning annunciator paired directly with STRAP ("NO STRAP")
            var warnFill = pulseOn ? 0xFF2A40 : 0xC81629;
            drawPill(dc, hrmX, pillY, hrmW, pillH, pillR, warnFill, 0xFF6B7A, 2);
            var nW = dc.getTextWidthInPixels("NO STRAP", fB24);
            var nx = hrmMidX - ((22 + nW) / 2).toNumber();
            drawIcon(dc, nx + 8, pillY + 19, "R", Pal.INK);
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(nx + 22, pillY + 19, fB24, "NO STRAP", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        // Right Independent GPS Annunciator Tile
        var gpsX = hrmX + hrmW + tileGap;
        var gpsMidX = gpsX + (gpsW / 2).toNumber();

        var gpsQ = mSession.gpsQuality();
        var gpsCol = Pal.CORAL;
        var gpsBg = 0x2C100C;
        var gpsTxt = "WAIT";
        if (gpsQ >= Position.QUALITY_USABLE) {
            gpsCol = Pal.HRM_OK;
            gpsBg = Pal.HRM_OK_BG;
            gpsTxt = "GPS";
        } else if (gpsQ == Position.QUALITY_POOR || gpsQ == Position.QUALITY_LAST_KNOWN) {
            gpsCol = Pal.HRM_SEARCH;
            gpsBg = Pal.HRM_SEARCH_BG;
            gpsTxt = "2D";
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
        var plotW = w - padLeft - 48; // Compact 48px right scale column for bold max/min bounds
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
        var ai = mSession.activityInfo();
        var distM = (ai != null) ? ai.elapsedDistance : 0.0f;
        var distStr = Fmt.distance(distM, isMetricDist);
        var distLbl = isMetricDist ? "DISTANCE · KM" : "DISTANCE · MI";

        // 1. Massive Upper/Equator Hero: Total Distance (y = 84..238)
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 96, fB28, distLbl, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var distFont = (dc.getTextWidthInPixels(distStr, fB134) > 350) ? fB96 : fB134;
        dc.setColor(Pal.MINT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 172, distFont, distStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        drawHDivider(dc, 244, 182);

        // Center vertical divider for lower 2-up split
        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX, 254, CX, 382);
        dc.setPenWidth(1);

        // 2. Lower Left: Active Time (x = 132, dynamic pixel-width fit for multi-hour "1:42:18")
        var timerMs = (ai != null && ai.timerTime != null) ? ai.timerTime : (mSession.activeSeconds() * 1000);
        var timerStr = Fmt.timerHMS(timerMs);
        var timerFont = fitSplitFont(dc, timerStr, 152);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(132, 272, fB28, "TIME", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.GOLD, Graphics.COLOR_TRANSPARENT);
        dc.drawText(132, 332, timerFont, timerStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 3. Lower Right: Activity Steps (x = 322, dynamic pixel-width fit for "16,840"+ steps)
        var stepsStr = Fmt.thousands(mSession.stepTracker.totalSteps());
        var stepsFont = fitSplitFont(dc, stepsStr, 152);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(322, 272, fB28, "STEPS", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(322, 332, stepsFont, stepsStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // ------------------------------------------------------------------ Page 3: Cumulative Zone Minutes

    private function drawPageZones(dc as Graphics.Dc) as Void {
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
            var zSec = mSession.zones.zoneSeconds(z);
            var isCur = (z == activeZone);

            // Left: Bold Zone Pill (inverted solid badge for currently active HR zone)
            var zTxt = "Z" + z.format("%d");
            if (isCur) {
                drawPill(dc, badgeCenterX - 27, ry - 20, 54, 40, 11, zCol, zCol, 0);
                dc.setColor(0x05070A, Graphics.COLOR_TRANSPARENT);
                dc.drawText(badgeCenterX, ry, fB28, zTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            } else {
                dc.setColor(zCol, Graphics.COLOR_TRANSPARENT);
                dc.drawText(badgeCenterX, ry, fB38, zTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            }

            // Middle: Full-Span Thick 22px Rounded Progress Bar
            dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(barX, ry - 11, barW, 22, 7);
            if (zSec > 0) {
                var fillW = Fmt.round((zSec.toFloat() / maxSec.toFloat()) * barW.toFloat());
                if (fillW < 10) { fillW = 10; }
                if (fillW > barW) { fillW = barW; }
                dc.setColor(zCol, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(barX, ry - 11, fillW, 22, 7);
            }

            // Right: Tabular colon-pinned Cumulative Zone Time ("19:40" or "1h12m")
            // Bypass Garmin's `TEXT_JUSTIFY_RIGHT (0) | TEXT_JUSTIFY_VCENTER (4)` VectorFont center-fallback bug!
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
            coupleStr = ce.stepsPerBreathLabel();
            coupleCol = Pal.SKY;
            coupleFont = (dc.getTextWidthInPixels(coupleStr, fB96) <= 152) ? fB96 : fB56;
        } else if (strapOk) {
            coupleStr = "SYNC";
            coupleCol = Pal.SUBTLE;
            coupleFont = fB56;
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

    private function drawPageHillImpact(dc as Graphics.Dc) as Void {
        var ce = mSession.cardio;
        var strapOk = mSession.hrm.isConnected();

        // 1. Upper Split Header: Live Trail Grade (%) & Minetti Metabolic Hill Cost (x) (y = 84..176)
        var gRound = ce.gradePercentRounded();
        var gradeStr = "0%";
        var gradeCol = Pal.DIM;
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
        } else {
            gradeCol = Pal.SUBTLE;
        }

        var mult = ce.slopeMultiplier();
        var costStr = mult.format("%.1f") + "x";
        var costCol = (mult >= 2.2f) ? Pal.CORAL : ((mult >= 1.3f) ? Pal.GOLD : ((mult < 0.9f) ? Pal.SKY : Pal.MINT));

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(132, 94, fB24, "GRADE", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        var gFont = fitSplitFont(dc, gradeStr, 156);
        dc.setColor(gradeCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(132, 140, gFont, gradeStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX, 90, CX, 170);
        dc.setPenWidth(1);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(322, 94, fB24, "HILL COST", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        var cFont = fitSplitFont(dc, costStr, 156);
        dc.setColor(costCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(322, 140, cFont, costStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // Concise Baseline Section Divider ("─── VS FLAT ───") clarifying the 3 center-zero delta bars
        var refLbl = "VS FLAT";
        var refHalf = (dc.getTextWidthInPixels(refLbl, fB24) / 2).toNumber() + 12;
        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX - 180, 185, CX - refHalf, 185);
        dc.drawLine(CX + refHalf, 185, CX + 180, 185);
        dc.setPenWidth(1);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 185, fB24, refLbl, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 2. Unified Center-Zero Bipolar Deviation Bars (HR, BR, HRV vs. Personal Flat-Cruise Datum):
        //    - Center white line = your personal Flat-Cruise Baseline (0 delta).
        //    - '+' deviations strictly extend RIGHT of the white datum; '-' strictly extend LEFT; 0 draws NO bar!
        //    - Unified 1-to-1 deflection-to-color calibration across all 3 rows (<33% Mint, 33..64% Gold, >=65% Coral).
        var dHr = ce.hrDeltaFromFlat();
        var hrDev = (dHr != null) ? ce.hrSignedDeviation() : 0.0f;
        var hrTxt = "--";
        var hrCol = Pal.SUBTLE;
        if (dHr != null) {
            var hv = dHr as Number;
            hrTxt = ((hv > 0) ? "+" : "") + hv.format("%d");
            hrCol = strainColorForRatio(hrDev);
        }
        drawBipolarImpactRow(dc, 226, "HR", dHr, hrDev, hrCol, hrTxt);

        var dBr = strapOk ? ce.brDeltaFromFlat() : null;
        var brDev = (dBr != null) ? ce.brSignedDeviation() : 0.0f;
        var brTxt = "--";
        var brCol = Pal.SUBTLE;
        if (dBr != null) {
            var bv = dBr as Number;
            brTxt = ((bv > 0) ? "+" : "") + bv.format("%d");
            brCol = strainColorForRatio(brDev);
        }
        drawBipolarImpactRow(dc, 281, "BR", dBr, brDev, brCol, brTxt);

        var dHrv = strapOk ? ce.hrvPctChangeFromFlat() : null;
        var hrvDev = (dHrv != null) ? ce.hrvSignedDeviation() : 0.0f;
        var hrvTxt = "--";
        var hrvCol = Pal.SUBTLE;
        if (dHrv != null) {
            var rv = dHrv as Number;
            hrvTxt = ((rv > 0) ? "+" : "") + rv.format("%d") + "%";
            // Negative HRV change (-72%) represents sympathetic hill clamp strain (-hrvDev > 0)
            hrvCol = strainColorForRatio(-hrvDev);
        }
        drawBipolarImpactRow(dc, 336, "HRV", dHrv, hrvDev, hrvCol, hrvTxt);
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
        // Full-span 190px track (x = 108..298, matching Page 3's x = 110..296 cohesive bar-to-number lockup!)
        var barX = 108;
        var barW = 190;
        var midX = barX + (barW / 2).toNumber(); // x = 203 shared vertical Flat-Cruise Datum
        var halfW = (barW / 2).toNumber();       // 95 px each direction
        var rightEdgeX = 388;

        // Left: Bold System Tag ("HR", "BR", "HRV")
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(74, ry, fB28, label, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // Center: Full-Span 22px Rounded Track
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(barX, ry - 11, barW, 22, 7);

        // Strict One-Sided Directional Fill (ZERO corner-radius back-bleed across midX, ZERO bar on 0):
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

        // Crisp White Vertical Flat-Cruise Reference Datum at exact bar midpoint (x = 203)
        dc.setColor(Pal.BG, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(midX - 2, ry - 14, 5, 28);
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(midX - 1, ry - 14, 3, 28);

        // Right: Signed Delta tightly coupled to the bar track (x = 308..388)
        var dFont = fB38;
        var tW = dc.getTextWidthInPixels(deltaTxt, dFont);
        if (tW > 84) {
            dFont = fB28;
            tW = dc.getTextWidthInPixels(deltaTxt, dFont);
        }
        var valCol = deltaTxt.equals("--") ? Pal.SUBTLE : barCol;
        dc.setColor(valCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(rightEdgeX - tW, ry, dFont, deltaTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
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

        // Distinct signature accent & header identity for each of the 4 bespoke AAR pages
        // (Warning amber is reserved strictly for HIGH load states, never used as a decorative header!)
        var titleTxt = mSession.modeName() + " SAVED";
        var pageAccent = isHike ? Pal.SKY : Pal.MINT;
        if (sp == WorkoutSession.SUMMARY_LOAD_RATIO) {
            titleTxt = "LOAD RATIO";
            pageAccent = Pal.SKY;
        } else if (sp == WorkoutSession.SUMMARY_LOAD_RECOVERY) {
            titleTxt = "SESSION EFFORT";
            pageAccent = Pal.MINT;
        } else if (sp == WorkoutSession.SUMMARY_CARDIO_ELEV) {
            titleTxt = "HEART & CLIMB";
            pageAccent = Pal.CORAL;
        }

        // 1. Top 4-Page Carousel Indicator (elongated signature pill on active page, muted dots on inactive)
        var totalIndW = 16 + 3 * 6 + 3 * 10; // 64 px total centered around CX = 227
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

        // 2. Clean Un-Boxed Avionics Page Header (y = 44, subtle rule at y = 65 — never a capsule competing with DONE!)
        dc.setColor(pageAccent, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 44, fB28, titleTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        drawHDivider(dc, 65, 136);

        // 3. Four Visually Distinctive Bespoke Debrief Layouts (y = 74..362 — zero repeated 2x2 spreadsheets!)
        if (sp == WorkoutSession.SUMMARY_TOTALS) {
            drawSavedPageTotals(dc, sum, isMetricDist, pageAccent);
        } else if (sp == WorkoutSession.SUMMARY_LOAD_RATIO) {
            drawSavedPageLoadRatio(dc, sum);
        } else if (sp == WorkoutSession.SUMMARY_LOAD_RECOVERY) {
            drawSavedPageLoadAndRecovery(dc, sum);
        } else {
            drawSavedPageCardioAndClimb(dc, sum, isMetricElev);
        }

        // 4. Sole Bordered Interactive Control: Bottom [ DONE ] Pill (y = 380..422)
        drawPill(dc, CX - 78, 380, 156, 42, 21, 0x102A45, Pal.SKY, 2);
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 401, fB28, "DONE", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // AAR Page 1/4: Hero Monument Distance + 3-Bay Horizontal Mission Deck (TIME | PACE | STEPS)
    private function drawSavedPageTotals(
        dc as Graphics.Dc,
        sum as Dictionary,
        isMetricDist as Boolean,
        modeAccent as Number
    ) as Void {
        var distStr = Fmt.distance(sum[:distM] as Float, isMetricDist);
        var distUnit = isMetricDist ? "KM" : "MI";
        var heroFont = (dc.getTextWidthInPixels(distStr, fB112) <= 250) ? fB112 : fB96;
        var dW = dc.getTextWidthInPixels(distStr, heroFont);
        var uW = dc.getTextWidthInPixels(distUnit, fB38);
        var gap = 12;
        var startX = CX - ((dW + gap + uW) / 2).toNumber();

        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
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
        var stepsStr = Fmt.thousands(sum[:steps] as Number);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(100, 256, fB24, "TIME", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(227, 256, fB24, "PACE", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(354, 256, fB24, "STEPS", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // Neutral off-white ink across all 3 cumulative totals (reserving amber strictly for elevated/high warnings)
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(100, 312, fitDeckFont(dc, timeStr, 110), timeStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(227, 312, fitDeckFont(dc, paceStr, 110), paceStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.DIM, Graphics.COLOR_TRANSPARENT);
        dc.drawText(354, 312, fitDeckFont(dc, stepsStr, 110), stepsStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // AAR Page 2/4: Acute:Chronic Load Ratio + 0.8..1.3 Corridor Gauge + Dual Proportional Comparison Bars
    private function drawSavedPageLoadRatio(dc as Graphics.Dc, sum as Dictionary) as Void {
        var acute = sum[:acuteLoad] as Number;
        var chronic = sum[:chronicLoad] as Number;
        var acwr = sum[:acwr] as Float;
        var status = sum[:loadStatus] as Number;

        var ratioStr = acwr.format("%.2f");
        var stTxt = LoadHistoryEngine.statusLabel(status);
        var ratioCol = Pal.HRM_OK;
        if (status == LoadHistoryEngine.STATUS_LOW) {
            ratioCol = Pal.SKY;
        } else if (status == LoadHistoryEngine.STATUS_HIGH) {
            ratioCol = Pal.HRM_SEARCH;
        } else if (status == LoadHistoryEngine.STATUS_OVERREACH) {
            ratioCol = Pal.CORAL;
        }

        // Upper Hero: Giant Ratio ("1.20") + Semantic Zone Classification ("OPTIMAL")
        var rW = dc.getTextWidthInPixels(ratioStr, fB76);
        var sW = dc.getTextWidthInPixels(stTxt, fB28);
        var gap = 16;
        var startX = CX - ((rW + gap + sW) / 2).toNumber();

        dc.setColor(ratioCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(startX, 112, fB76, ratioStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(startX + rW + gap, 118, fB28, stTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        // Labeled ACWR Sweet-Spot Corridor Gauge (scale 0.0 .. 2.0, optimal 0.8 .. 1.3)
        var gx = 69;
        var gw = 316;
        var gy = 162;
        var gh = 18;
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(gx, gy, gw, gh, 8);

        var optX0 = gx + Fmt.round(0.40f * gw.toFloat()); // 0.8
        var optX1 = gx + Fmt.round(0.65f * gw.toFloat()); // 1.3
        dc.setColor(0x114A30, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(optX0, gy, optX1 - optX0, gh);
        dc.setColor(Pal.HRM_OK, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(optX0, gy - 3, 2, gh + 6);
        dc.fillRectangle(optX1 - 1, gy - 3, 2, gh + 6);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(optX0, 198, fR23, "0.8", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(optX1, 198, fR23, "1.3", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var normPos = acwr / 2.0f;
        if (normPos < 0.04f) { normPos = 0.04f; }
        if (normPos > 0.96f) { normPos = 0.96f; }
        var markerX = gx + Fmt.round(normPos * gw.toFloat());
        dc.setColor(Pal.BG, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(markerX, gy + 9, 10);
        dc.setColor(ratioCol, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(markerX, gy + 9, 8);
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(markerX, gy + 9, 3);

        drawHDivider(dc, 222, 174);

        // Lower Dual Proportional Comparison Bars: 7-Day Acute Load vs. 28-Day Chronic Baseline
        var maxLoad = (acute > chronic) ? acute : chronic;
        var scaleMax = maxLoad.toFloat() * 1.12f;
        if (scaleMax < 30.0f) { scaleMax = 30.0f; }

        drawLoadComparisonBarRow(dc, 262, "ACUTE", acute, scaleMax, ratioCol, ratioCol);
        drawLoadComparisonBarRow(dc, 322, "CHRONIC", chronic, scaleMax, 0x5D7A9C, Pal.INK);
    }

    private function drawLoadComparisonBarRow(
        dc as Graphics.Dc,
        ry as Number,
        label as String,
        loadVal as Number,
        scaleMax as Float,
        barCol as Number,
        numCol as Number
    ) as Void {
        var barX = 148;
        var barW = 142;
        var barH = 20;

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(136, ry, fB24, label, Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(barX, ry - 10, barW, barH, 7);

        if (loadVal > 0) {
            var frac = loadVal.toFloat() / scaleMax;
            if (frac > 1.0f) { frac = 1.0f; }
            var fillW = Fmt.round(frac * barW.toFloat());
            if (fillW < 10) { fillW = 10; }
            dc.setColor(barCol, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(barX, ry - 10, fillW, barH, 7);
        }

        var valTxt = loadVal.format("%d");
        var vFont = fitDeckFont(dc, valTxt, 86);
        dc.setColor(numCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(302, ry, vFont, valTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // AAR Page 3/4: Cohesive Aerobic Training Effect Hero (Score + 1..5 Segmented Scale) + 3-Bay Deck (LOAD | RECOVERY | CALORIES)
    private function drawSavedPageLoadAndRecovery(dc as Graphics.Dc, sum as Dictionary) as Void {
        var wLoad = sum[:workoutLoad] as Number;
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

        // 1. Single-Concept Upper Hero: Aerobic Training Effect ("1.6" + "AEROBIC / MINOR") directly tethered to 1..5 gauge
        var teStr = hasTe ? te.format("%.1f") : "--";
        var verdictStr = hasTe ? LoadHistoryEngine.teBenefitLabel(te) : "UNRATED";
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

        // 5-Segment Continuous 0..5 Aerobic Ruler:
        //   - Boundary ticks "0  1  2  3  4  5" sit at the 6 exact segment edges so 1.6 visibly sits 60% between 1 and 2!
        //   - Fill stops strictly at the live score position (never bleeding bright fill past the marker dot).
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

        // 6 boundary edge ticks ("0  1  2  3  4  5") aligned directly to each segment boundary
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

        drawHDivider(dc, 222, 176);

        // 2. Lower 3-Bay Supporting Deck: Whole-Word Labels (LOAD | RECOVERY | CALORIES) in calm neutral ink
        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(163, 238, 163, 346);
        dc.drawLine(291, 238, 291, 346);
        dc.setPenWidth(1);

        var loadStr = wLoad.format("%d");
        var recStr = (recHrs >= 0) ? (recHrs.format("%d") + "h") : "--";
        var kcalStr = (kcal > 0) ? Fmt.thousands(kcal) : "--";

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(100, 254, fB24, "LOAD", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(227, 254, fB24, "RECOVERY", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(354, 254, fB24, "CALORIES", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(100, 310, fitDeckFont(dc, loadStr, 108), loadStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((recHrs >= 0) ? Pal.INK : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(227, 310, fitDeckFont(dc, recStr, 108), recStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((kcal > 0) ? Pal.DIM : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(354, 310, fitDeckFont(dc, kcalStr, 108), kcalStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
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
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(98, 214, fB24, "AVG", Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((avgHr > 0) ? Pal.INK : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(108, 212, fB44, avgTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(254, 214, fB24, "MAX", Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((maxHr > 0) ? Pal.CORAL : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(264, 212, fB44, maxTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(344, 216, fR23, "BPM", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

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
        dc.setColor(Pal.MINT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(134, 322, fitCompactFont(dc, ascStr, 138), ascStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        drawIcon(dc, 256, 272, "V", Pal.SKY);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(334, 272, fB24, "DESCENT · " + uElev, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.SKY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(320, 322, fitCompactFont(dc, descStr, 138), descStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawSavedBorderlessHrPlot(
        dc as Graphics.Dc,
        x0 as Number, y0 as Number, w as Number, h as Number,
        avgHr as Number, maxHr as Number
    ) as Void {
        var series = mSession.hrSeries;
        var n = series.count();
        var plotW = w - 46; // Right 46px column reserved for exact peak/min BPM scale ticks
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

        // 3. Exact plotted-Y right-hand peak & trough scale ticks
        var yMaxLbl = yBot - Fmt.round(((maxV - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
        var yMinLbl = yBot - Fmt.round(((minV - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
        if (yMinLbl - yMaxLbl < 26) {
            yMaxLbl = yTop + 4;
            yMinLbl = yBot - 4;
        }
        var rightX = x0 + w;
        dc.setColor(Pal.CORAL, Graphics.COLOR_TRANSPARENT);
        dc.drawText(rightX, yMaxLbl, fR23, maxV.format("%d"), Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(rightX, yMinLbl, fR23, minV.format("%d"), Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);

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
