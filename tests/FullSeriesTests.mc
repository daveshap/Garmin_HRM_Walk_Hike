import Toybox.Lang;
import Toybox.Test;

(:test)
function fullSeriesFoldsPairsWithoutSlidingWindowLoss(logger as Test.Logger) as Boolean {
    var buf = new FullSeriesBuffer();
    // Fill 180 seconds at 1s resolution: first 90 at 100 bpm, next 90 at 140 bpm
    for (var i = 0; i < 90; i++) {
        buf.pushSecond(100);
    }
    for (var j = 0; j < 90; j++) {
        buf.pushSecond(140);
    }
    Test.assertEqual(buf.count(), 180);
    Test.assertEqual(buf.stepSeconds(), 1);
    Test.assertEqual(buf.minValue(), 100);
    Test.assertEqual(buf.maxValue(), 140);

    // Pushing 2 more seconds triggers pairwise fold (180 -> 90, stepSeconds = 2)
    // and appends the new 2-second bucket (160 bpm) at index 90 -> count = 91!
    buf.pushSecond(158);
    buf.pushSecond(162);
    Test.assertEqual(buf.stepSeconds(), 2);
    Test.assertEqual(buf.count(), 91);
    // Earliest workout history from t=0 is STILL preserved at index 0!
    Test.assertEqual(buf.values()[0], 100);
    Test.assertEqual(buf.values()[45], 140);
    Test.assertEqual(buf.values()[90], 160);
    Test.assertEqual(buf.minValue(), 100);
    Test.assertEqual(buf.maxValue(), 160);
    return true;
}

(:test)
function fullSeriesPreservesMissingGapsAndNegativeElevations(logger as Test.Logger) as Boolean {
    var elev = new FullSeriesBuffer();
    elev.pushSecond(0);     // sea level 0m is valid, NOT missing!
    elev.pushSecond(null);  // missing GPS/baro sample stays MISSING
    elev.pushSecond(-42);   // Death Valley below sea level is valid!
    Test.assertEqual(elev.count(), 3);
    Test.assertEqual(elev.values()[0], 0);
    Test.assertEqual(elev.values()[1], FullSeriesBuffer.MISSING);
    Test.assertEqual(elev.values()[2], -42);
    Test.assertEqual(elev.minValue(), -42);
    Test.assertEqual(elev.maxValue(), 0);
    return true;
}
