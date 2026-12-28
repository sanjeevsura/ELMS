/// Accept only genuinely new GPS observations, including stationary fixes.
/// Bound both observation cadence and actual emission rate to avoid floods.
class FreshFixGate {
  FreshFixGate({
    this.minimumInterval = const Duration(seconds: 1),
    this.maximumAge = const Duration(seconds: 10),
    this.maximumFutureSkew = const Duration(seconds: 2),
  });
  final Duration minimumInterval;
  final Duration maximumAge;
  final Duration maximumFutureSkew;
  DateTime? _lastObservation;
  DateTime? _lastEmission;
  DateTime? get lastEmission => _lastEmission;

  bool accept(DateTime observedAt, {DateTime? now}) {
    final current = (now ?? DateTime.now()).toUtc();
    final fix = observedAt.toUtc();
    if (current.difference(fix) > maximumAge ||
        fix.difference(current) > maximumFutureSkew)
      return false;
    if (_lastObservation != null &&
        (fix.difference(_lastObservation!) < minimumInterval))
      return false;
    if (_lastEmission != null &&
        current.difference(_lastEmission!) < minimumInterval)
      return false;
    _lastObservation = fix;
    _lastEmission = current;
    return true;
  }
}
