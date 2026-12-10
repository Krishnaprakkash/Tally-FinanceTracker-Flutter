/// A money axis in paise: [min] to [max] in steps of [step], always including
/// zero.
typedef AxisScale = ({int min, int max, int step});

/// The tightest axis with a round step (1, 2 or 5 times a power of ten) and at
/// most about four intervals that holds every one of [values].
AxisScale axisScale(Iterable<int> values) {
  var low = 0, high = 0;
  for (final v in values) {
    if (v < low) low = v;
    if (v > high) high = v;
  }
  // ₹100 is the smallest step worth labelling.
  var magnitude = 10000;
  var step = magnitude;
  while ((high - low) > step * 4) {
    if (step == magnitude) {
      step = magnitude * 2;
    } else if (step == magnitude * 2) {
      step = magnitude * 5;
    } else {
      magnitude *= 10;
      step = magnitude;
    }
  }
  // `~/` rounds towards zero, so round away from it by hand.
  final min = -((-low + step - 1) ~/ step) * step;
  final max = (high + step - 1) ~/ step * step;
  return (min: min, max: max == min ? min + step : max, step: step);
}
