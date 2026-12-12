/// Finish synchronous teardown before propagating its first failure.
final class Cleanup {
  Object? _first;
  StackTrace? _stack;

  /// Attempt one independent cleanup step.
  void run(void Function() step) {
    try {
      step();
    } on Object catch (error, stack) {
      _first ??= error;
      _stack ??= stack;
    }
  }

  /// Report the original error once the remaining resources are released.
  void finish() {
    if (_first case final error?) Error.throwWithStackTrace(error, _stack!);
  }
}
