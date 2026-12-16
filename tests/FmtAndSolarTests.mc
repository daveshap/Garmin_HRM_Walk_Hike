import Toybox.Lang;
import Toybox.Test;

(:test)
function formattingAndMonotonicTimerGuardsHold(logger as Test.Logger) as Boolean {
    Test.assertEqual(Fmt.thousands(6840).equals("6,840"), true);
    Test.assertEqual(Fmt.timerHMS(2538000).equals("42:18"), true);
    Test.assertEqual(Fmt.timerHMS(4449000).equals("1:14:09"), true);
    Test.assertEqual(Fmt.pace(0.05f, false).equals("--:--"), true);
    Test.assertEqual(Fmt.pace(1.34112f, false).equals("20:00"), true);
    Test.assertEqual(Fmt.monotonicDeltaMs(1000, 1500), 0);
    Test.assertEqual(Fmt.monotonicDeltaMs(2500, 1500), 1000);

    // Negative System.getTimer() values (>24.85 days watch uptime)
    Test.assertEqual(Fmt.elapsedMs(-799998500, -800000000), 1500);
    Test.assertEqual(Fmt.monotonicDeltaMs(-799998500, -800000000), 1500);

    // Exact 32-bit signed overflow boundary (+2147483000 -> -2147482796 == +1500 ms)
    Test.assertEqual(Fmt.elapsedMs(-2147482796, 2147483000), 1500);
    // Exact -1 -> 0 wraparound boundary (-500 -> +1000 == +1500 ms)
    Test.assertEqual(Fmt.elapsedMs(1000, -500), 1500);
    // Null sentinel
    Test.assertEqual(Fmt.elapsedMs(-800000000, null), -1);

    // 8-page avionics formatters (heading, clock split, date, page count)
    Test.assert(Fmt.headingDeg(null) == null);
    Test.assertEqual(Fmt.headingDeg(5.550147f), 318);
    Test.assertEqual(Fmt.headingCardinal(318).equals("NW"), true);
    Test.assertEqual(Fmt.headingCardinal(0).equals("N"), true);
    Test.assertEqual(Fmt.clockMain(928, false).equals("3:28"), true);
    Test.assertEqual(Fmt.clockAmPm(928, false).equals("PM"), true);
    Test.assertEqual(Fmt.clockMain(928, true).equals("15:28"), true);
    Test.assertEqual(Fmt.clockAmPm(928, true).equals(""), true);
    Test.assertEqual(Fmt.shortDateUpper(3, 12, 15).equals("TUE · DEC 15"), true);
    Test.assertEqual(WorkoutSession.PAGE_COUNT, 8);
    return true;
}

(:test)
function solarHelperRejectsNullIslandAndComputesSunset(logger as Test.Logger) as Boolean {
    Test.assertEqual(SolarHelper.validDeg(0.0f, 0.0f), false);
    Test.assertEqual(SolarHelper.validDeg(36.07f, -79.10f), true);

    // 2026-12-15 20:00 UTC (3:00 PM EST) in Hillsborough, NC (36.07N, -79.10W, UTC-5)
    var s = SolarHelper.compute(1797364800, 36.07f, -79.10f, -18000);
    Test.assertEqual(s[:sunUp], true);
    Test.assert((s[:nextMin] as Number) >= 60 && (s[:nextMin] as Number) <= 180);
    Test.assert((s[:setMin] as Number) >= 990 && (s[:setMin] as Number) <= 1050);
    return true;
}
