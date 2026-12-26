/// A stopwatch that reads a clock the test moves (microseconds).
class FakeStopwatch implements Stopwatch {
  FakeStopwatch(this._now);

  final int Function() _now;
  int _from = 0;

  @override
  void reset() => _from = _now();
  @override
  void start() {}
  @override
  void stop() {}
  @override
  int get elapsedMicroseconds => _now() - _from;
  @override
  int get elapsedMilliseconds => elapsedMicroseconds ~/ 1000;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
