import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// Discard confirmation dialog delegate so a workout is never discarded accidentally.
class DiscardConfirmDelegate extends WatchUi.ConfirmationDelegate {
    private var mSession as WorkoutSession;

    public function initialize(session as WorkoutSession) {
        ConfirmationDelegate.initialize();
        mSession = session;
    }

    public function onResponse(response as WatchUi.Confirm) as Boolean {
        if (response == WatchUi.CONFIRM_YES) {
            mSession.discardSession();
        }
        return true;
    }
}

// Menu2 handler for both Pause Menu (Resume / Reconnect / Save / Discard)
// and Quick Action Menu (Reconnect / Mark Lap / Switch Mode / Clear Saved Strap).
class WalkHikeMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var mSession as WorkoutSession;

    public function initialize(session as WorkoutSession) {
        Menu2InputDelegate.initialize();
        mSession = session;
    }

    public function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :resume) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            mSession.resumeSession();
        } else if (id == :reconnect) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            mSession.hrm.reconnectNow(true);
        } else if (id == :lap) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            mSession.markLap();
        } else if (id == :save) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            mSession.saveSession();
        } else if (id == :discard) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            var msg = WatchUi.loadResource(Rez.Strings.ConfirmDiscard) as String;
            WatchUi.pushView(
                new WatchUi.Confirmation(msg),
                new DiscardConfirmDelegate(mSession),
                WatchUi.SLIDE_IMMEDIATE
            );
        } else if (id == :toggleMode) {
            mSession.toggleMode();
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        } else if (id == :clearStrap) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            mSession.hrm.clearSavedStrap();
        }
    }

    public function onBack() as Void {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        // Keeping session paused when backing out of pause menu gives user a chance
        // to inspect pages while paused; pressing START resumes or re-opens pause menu.
    }
}

// Primary touch & 5-button input handler for Forerunner 965 (454x454 touchscreen).
//
// IMPORTANT FR965 TOUCH ARCHITECTURE (from devices/fr965/simulator.json & BehaviorDelegate docs):
//   - Garmin maps BOTH `CLICK_TYPE_TAP` touchscreen taps AND the physical `KEY_ENTER` button
//     to `BehaviorDelegate.onSelect()` first! If `onSelect()` returns `true`, `onTap(clickEvent)`
//     is NEVER called and every screen tap anywhere in the Lobby starts the workout.
//   - Similarly, `SWIPE_RIGHT` maps to `onBack()` alongside physical `KEY_ESC`.
//   - Therefore, `onSelect()` MUST return `false` so physical START/STOP (`KEY_ENTER`/`KEY_START`)
//     routes exclusively to `onKey(keyEvent)` while touchscreen taps route exclusively to
//     coordinate-checked `onTap(clickEvent)`.
class WalkHikeDelegate extends WatchUi.BehaviorDelegate {
    private static const DRAG_SWIPE_THRESHOLD_PX = 54;

    private var mSession as WorkoutSession;
    private var mDragStartX as Number = 0;
    private var mDragStartY as Number = 0;
    private var mDragStartAtMs as Number? = null;
    private var mDragConsumed as Boolean = false;
    private var mLastTouchTurnAtMs as Number? = null;

    public function initialize(session as WorkoutSession) {
        BehaviorDelegate.initialize();
        mSession = session;
    }

    // Always return false so touchscreen taps reach `onTap(clickEvent)` with (x, y) coordinates,
    // while physical START/STOP presses fall through to `onKey(KEY_ENTER)`.
    public function onSelect() as Boolean {
        return false;
    }

    private function isRecentTouchPageTurn(nowMs as Number) as Boolean {
        if (mLastTouchTurnAtMs == null) {
            return false;
        }
        var dt = Fmt.elapsedMs(nowMs, mLastTouchTurnAtMs);
        return (dt >= 0 && dt < 280);
    }

    // Advances (+1) or rewinds (-1) the active page carousel across Lobby, Workout, Paused, and Saved AAR.
    public function stepPageByDirection(delta as Number) as Boolean {
        var phase = mSession.phase();
        if (phase == WorkoutSession.PHASE_LOBBY) {
            mSession.toggleMode();
            return true;
        }
        if (phase == WorkoutSession.PHASE_ACTIVE || phase == WorkoutSession.PHASE_PAUSED) {
            if (delta > 0) {
                mSession.nextPage();
            } else {
                mSession.prevPage();
            }
            return true;
        }
        if (phase == WorkoutSession.PHASE_SAVED) {
            if (delta > 0) {
                mSession.nextSummaryPage();
            } else {
                mSession.prevSummaryPage();
            }
            return true;
        }
        return false;
    }

    private function triggerTouchPageTurn(delta as Number, nowMs as Number) as Boolean {
        if (isRecentTouchPageTurn(nowMs)) {
            return true;
        }
        var ok = stepPageByDirection(delta);
        if (ok) {
            mLastTouchTurnAtMs = nowMs;
            if (mSession.phase() != WorkoutSession.PHASE_LOBBY) {
                mSession.hrm.feedbackTick();
            }
        }
        return ok;
    }

    // Physical hardware buttons ONLY (never triggered by touchscreen taps/swipes).
    public function onKey(keyEvent as WatchUi.KeyEvent) as Boolean {
        var key = keyEvent.getKey();

        // Top-right physical START/STOP button
        if (key == WatchUi.KEY_ENTER || key == WatchUi.KEY_START) {
            return handleStartStopButton();
        }

        // Physical UP / DOWN buttons (fallback if BehaviorDelegate returns false)
        if (key == WatchUi.KEY_UP) {
            return stepPageByDirection(-1);
        }
        if (key == WatchUi.KEY_DOWN) {
            return stepPageByDirection(1);
        }

        // Bottom-right physical BACK/LAP button
        if (key == WatchUi.KEY_ESC || key == WatchUi.KEY_LAP) {
            var phase = mSession.phase();
            if (phase == WorkoutSession.PHASE_ACTIVE) {
                mSession.markLap();
                return true;
            }
            if (phase == WorkoutSession.PHASE_PAUSED) {
                pushPauseMenu();
                return true;
            }
            if (phase == WorkoutSession.PHASE_SAVED) {
                mSession.returnToLobby();
                return true;
            }
            // In PHASE_LOBBY, return false so the system exits the watch-app cleanly.
            return false;
        }

        return false;
    }

    private function handleStartStopButton() as Boolean {
        var phase = mSession.phase();
        if (phase == WorkoutSession.PHASE_LOBBY) {
            mSession.requestStartFromLobby();
            return true;
        }
        if (phase == WorkoutSession.PHASE_ACTIVE) {
            mSession.pauseSession();
            pushPauseMenu();
            return true;
        }
        if (phase == WorkoutSession.PHASE_PAUSED) {
            pushPauseMenu();
            return true;
        }
        if (phase == WorkoutSession.PHASE_SAVED) {
            mSession.returnToLobby();
            return true;
        }
        return false;
    }

    // Middle-left UP button or touch swipe down -> previous page
    public function onPreviousPage() as Boolean {
        if (isRecentTouchPageTurn(System.getTimer())) {
            return true;
        }
        return stepPageByDirection(-1);
    }

    // Bottom-left DOWN button or touch swipe up -> next page
    public function onNextPage() as Boolean {
        if (isRecentTouchPageTurn(System.getTimer())) {
            return true;
        }
        return stepPageByDirection(1);
    }

    // Long-press UP (MENU) -> quick action menu (Reconnect HRM, Mark Lap, Mode, Forget Strap)
    public function onMenu() as Boolean {
        var phase = mSession.phase();
        if (phase == WorkoutSession.PHASE_SAVED) {
            return true;
        }
        pushActionMenu();
        return true;
    }

    // Return false outside Lobby so physical BACK/LAP routes exclusively to `onKey(KEY_ESC)`
    // while touchscreen right-swipes (`SWIPE_RIGHT`) route exclusively to `onSwipe()` page navigation!
    public function onBack() as Boolean {
        return false;
    }

    // Omnidirectional touchscreen swipe navigation (Vertical UP/DOWN + Horizontal LEFT/RIGHT):
    //   - Swipe UP or Swipe LEFT   -> Next Page (natural scroll up / advance horizontal page dots)
    //   - Swipe DOWN or Swipe RIGHT -> Previous Page
    public function onSwipe(swipeEvent as WatchUi.SwipeEvent) as Boolean {
        var nowMs = System.getTimer();
        var dir = swipeEvent.getDirection();
        if (dir == WatchUi.SWIPE_UP || dir == WatchUi.SWIPE_LEFT) {
            return triggerTouchPageTurn(1, nowMs);
        }
        if (dir == WatchUi.SWIPE_DOWN || dir == WatchUi.SWIPE_RIGHT) {
            return triggerTouchPageTurn(-1, nowMs);
        }
        return false;
    }

    // Handles walking-speed thumb drags (>250ms or 54..89px) that Garmin's strict <250ms SwipeEvent ignores.
    public function onDrag(dragEvent as WatchUi.DragEvent) as Boolean {
        var coords = dragEvent.getCoordinates();
        if (coords.size() < 2) {
            return false;
        }
        var nowMs = System.getTimer();
        var dtype = dragEvent.getType();

        if (dtype == WatchUi.DRAG_TYPE_START) {
            mDragStartX = coords[0];
            mDragStartY = coords[1];
            mDragStartAtMs = nowMs;
            mDragConsumed = false;
            return false;
        }

        if (mDragConsumed || mDragStartAtMs == null) {
            return mDragConsumed;
        }

        var elapsed = Fmt.elapsedMs(nowMs, mDragStartAtMs);
        if (elapsed > 1500) {
            return false;
        }

        var dx = coords[0] - mDragStartX;
        var dy = coords[1] - mDragStartY;
        var adx = dx.abs();
        var ady = dy.abs();

        if (adx >= DRAG_SWIPE_THRESHOLD_PX || ady >= DRAG_SWIPE_THRESHOLD_PX) {
            mDragConsumed = true;
            // Primary axis determines direction: Up (dy < 0) or Left (dx < 0) -> Next (+1); Down/Right -> Prev (-1)
            var step = (ady >= adx)
                ? ((dy < 0) ? 1 : -1)
                : ((dx < 0) ? 1 : -1);
            return triggerTouchPageTurn(step, nowMs);
        }

        if (dtype == WatchUi.DRAG_TYPE_STOP) {
            mDragStartAtMs = null;
        }
        return false;
    }

    // Fallback flick handler (0=Up, 90=Right, 180=Down, 270=Left) for diagonal/short touch flicks.
    public function onFlick(flickEvent as WatchUi.FlickEvent) as Boolean {
        if (flickEvent.getDistance() < 48) {
            return false;
        }
        var nowMs = System.getTimer();
        var deg = ((flickEvent.getDirection() % 360) + 360) % 360;
        // Up (315..45) or Left (225..315) -> Next (+1); Right (45..135) or Down (135..225) -> Prev (-1)
        var step = (deg >= 225 || deg < 45) ? 1 : -1;
        return triggerTouchPageTurn(step, nowMs);
    }

    // Touchscreen tap hit-testing (454x454 FR965 AMOLED):
    //   - Top HRM Banner / Gate Card: immediate one-tap Reconnect HRM Now!
    //   - Lobby Sport Switcher: switch WALK <-> HIKE and remain in Lobby
    //   - Lobby Bottom Start Pill: start workout
    //   - Saved After-Action Report: bottom [ DONE ] pill returns to Lobby; left/right edge taps flip pages
    public function onTap(clickEvent as WatchUi.ClickEvent) as Boolean {
        if (isRecentTouchPageTurn(System.getTimer())) {
            return true;
        }
        var coords = clickEvent.getCoordinates();
        if (coords.size() < 2) {
            return true;
        }
        var x = coords[0];
        var y = coords[1];
        var phase = mSession.phase();

        if (phase == WorkoutSession.PHASE_LOBBY) {
            // Top HRM 600 gate card (y: 24..158) -> reconnect when searching/dropped
            if (y >= 24 && y <= 158) {
                if (!mSession.hrm.isConnected()) {
                    mSession.hrm.reconnectNow(true);
                } else {
                    mSession.hrm.feedbackTick();
                }
                return true;
            }
            // Middle WALK | HIKE pill (y: 162..236) -> select tapped side and stay in Lobby
            if (y >= 162 && y <= 236) {
                if (x < 227) {
                    mSession.setMode(WorkoutSession.MODE_WALK);
                } else {
                    mSession.setMode(WorkoutSession.MODE_HIKE);
                }
                return true;
            }
            // Bottom START button only (y: 312..428, x: 92..362)
            if (y >= 312 && y <= 428 && x >= 92 && x <= 362) {
                mSession.requestStartFromLobby();
                return true;
            }
            return true;
        }

        if (phase == WorkoutSession.PHASE_ACTIVE || phase == WorkoutSession.PHASE_PAUSED) {
            // Persistent top HRM status / drop banner (y <= 96):
            if (y <= 96) {
                if (!mSession.hrm.isConnected()) {
                    mSession.hrm.reconnectNow(true);
                } else {
                    mSession.hrm.feedbackTick();
                }
                return true;
            }
            // If paused, tapping bottom-center opens pause menu
            if (phase == WorkoutSession.PHASE_PAUSED && y >= 340) {
                pushPauseMenu();
                return true;
            }
            return true;
        }

        if (phase == WorkoutSession.PHASE_SAVED) {
            // Dedicated bottom [ DONE ] pill (y >= 364, x: 108..346) returns to Lobby
            // so swiping/tapping the report body never accidentally dismisses the After-Action Report!
            if (y >= 364 && x >= 108 && x <= 346) {
                mSession.hrm.feedbackTick();
                mSession.returnToLobby();
                return true;
            }
            // Convenient left/right edge tap to step through the 3 After-Action Report screens
            if (y >= 80 && y < 364) {
                if (x >= 330) {
                    mSession.hrm.feedbackTick();
                    mSession.nextSummaryPage();
                } else if (x <= 124) {
                    mSession.hrm.feedbackTick();
                    mSession.prevSummaryPage();
                }
            }
            return true;
        }

        return true;
    }

    // Pause menu item order:
    //   1. Resume
    //   2. Save Activity (always directly below Resume for instant STOP -> DOWN -> START muscle memory)
    //   3. Reconnect HRM Now (ONLY shown when external HRM is NOT actively connected)
    //   4. Discard
    public static function shouldShowPauseReconnect(strapConnected as Boolean) as Boolean {
        return !strapConnected;
    }

    private function pushPauseMenu() as Void {
        var menu = new WatchUi.Menu2({:title => mSession.modeName() + " PAUSED"});
        menu.addItem(new WatchUi.MenuItem(
            WatchUi.loadResource(Rez.Strings.MenuResume) as String,
            null, :resume, null
        ));
        menu.addItem(new WatchUi.MenuItem(
            WatchUi.loadResource(Rez.Strings.MenuSave) as String,
            null, :save, null
        ));
        if (shouldShowPauseReconnect(mSession.hrm.isConnected())) {
            menu.addItem(new WatchUi.MenuItem(
                WatchUi.loadResource(Rez.Strings.MenuReconnect) as String,
                hrmSubLabel(), :reconnect, null
            ));
        }
        menu.addItem(new WatchUi.MenuItem(
            WatchUi.loadResource(Rez.Strings.MenuDiscard) as String,
            null, :discard, null
        ));
        WatchUi.pushView(menu, new WalkHikeMenuDelegate(mSession), WatchUi.SLIDE_UP);
    }

    private function pushActionMenu() as Void {
        var menu = new WatchUi.Menu2({:title => "HRM & OPTIONS"});
        menu.addItem(new WatchUi.MenuItem(
            WatchUi.loadResource(Rez.Strings.MenuReconnect) as String,
            hrmSubLabel(), :reconnect, null
        ));
        if (mSession.phase() == WorkoutSession.PHASE_ACTIVE) {
            menu.addItem(new WatchUi.MenuItem(
                WatchUi.loadResource(Rez.Strings.MenuLap) as String,
                "Lap " + (mSession.lapCount() + 1).format("%d"), :lap, null
            ));
        } else if (mSession.phase() == WorkoutSession.PHASE_LOBBY) {
            var modeStr = (mSession.mode() == WorkoutSession.MODE_HIKE)
                ? (WatchUi.loadResource(Rez.Strings.MenuSwitchHike) as String)
                : (WatchUi.loadResource(Rez.Strings.MenuSwitchWalk) as String);
            menu.addItem(new WatchUi.MenuItem(
                modeStr, "Tap to toggle", :toggleMode, null
            ));
        }
        menu.addItem(new WatchUi.MenuItem(
            WatchUi.loadResource(Rez.Strings.MenuClearStrap) as String,
            "Re-scan all HRMs", :clearStrap, null
        ));
        WatchUi.pushView(menu, new WalkHikeMenuDelegate(mSession), WatchUi.SLIDE_UP);
    }

    private function hrmSubLabel() as String {
        if (mSession.hrm.isConnected()) {
            var b = mSession.hrm.strapBpm();
            var bStr = (b != null) ? (b.format("%d") + " bpm · ") : "";
            return "Connected (" + bStr + mSession.hrm.protocol() + ")";
        }
        return "Cycle BLE + ANT+ + OS HR";
    }
}
