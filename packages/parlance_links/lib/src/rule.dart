part of 'engine.dart';

/// A Dart reaction. Build one with [Rule.on] or [Rule.changes], add commands
/// in execution order and install the complete set with [Links.install].
/// Each mapping receives the original trigger, even after an earlier call.
final class Rule<T> {
  Rule._(
    this.id,
    this._trigger,
    this._shape, {
    List<_Action> actions = const [],
    List<_Requirement> conditions = const [],
    bool Function(Object?)? filter,
    Duration? debounce,
    Duration? hold,
    Duration? throttle,
    Duration? delay,
    RunMode mode = RunMode.single,
    int limit = 10,
  }) : _actions = actions,
       _conditions = conditions,
       _filter = filter,
       _debounce = debounce,
       _hold = hold,
       _throttle = throttle,
       _delay = delay,
       _mode = mode,
       _limit = limit;

  /// Listen for a fact at exactly [source].
  static Rule<E> on<E>(
    Principal source,
    IFactWord<E> fact, {
    required String id,
  }) => Rule<E>._(
    id,
    FactTrigger(WordAddress(source, fact.name).toString(), const Filter({})),
    fact.shape,
  );

  /// Observe changes between present values. The first snapshot establishes
  /// a baseline. Removing the value clears that baseline.
  static Rule<E> changes<E>(
    Principal source,
    IStateWord<E> state, {
    required String id,
    String? key,
  }) {
    if ((state.key == null) != (key == null)) {
      throw ArgumentError('Supply a key exactly for keyed states');
    }
    return Rule<E>._(
      id,
      StateTrigger(WordAddress(source, state.name).toString(), key: key),
      state.shape,
    );
  }

  /// Stable name in diagnostics.
  final String id;
  final Trigger _trigger;
  final Shape<T> _shape;
  final List<_Action> _actions;
  final bool Function(Object?)? _filter;
  final List<_Requirement> _conditions;
  final Duration? _debounce, _hold, _throttle, _delay;
  final RunMode _mode;
  final int _limit;

  Rule<T> _copy({
    List<_Action>? actions,
    List<_Requirement>? conditions,
    bool Function(Object?)? filter,
    Duration? debounce,
    Duration? hold,
    Duration? throttle,
    Duration? delay,
    RunMode? mode,
    int? limit,
  }) => Rule<T>._(
    id,
    _trigger,
    _shape,
    actions: actions ?? _actions,
    conditions: conditions ?? _conditions,
    filter: filter ?? _filter,
    debounce: debounce ?? _debounce,
    hold: hold ?? _hold,
    throttle: throttle ?? _throttle,
    delay: delay ?? _delay,
    mode: mode ?? _mode,
    limit: limit ?? _limit,
  );

  /// Filter the incoming payload. With holdFor, the predicate must stay true.
  Rule<T> when(bool Function(T event) test) => _copy(
    filter: (event) => (_filter?.call(event) ?? true) && test(event as T),
  );

  /// Require a readable, present state from another module. The condition
  /// does not trigger a run itself. Multiple conditions must all hold.
  Rule<T> whenState<S>(
    Principal source,
    IStateWord<S> state,
    bool Function(S value) test, {
    String? key,
  }) {
    if ((state.key == null) != (key == null)) {
      throw ArgumentError('Supply a key exactly for keyed states');
    }
    final address = WordAddress(source, state.name).toString();
    return _copy(
      conditions: [
        ..._conditions,
        _Requirement(address, (p) {
          final current = p.readAs(address, state.shape, key: key);
          return current != null && test(current);
        }),
      ],
    );
  }

  static Duration _positive(Duration value) {
    if (value <= Duration.zero) throw ArgumentError.value(value, 'duration');
    return value;
  }

  /// Keep the latest event until the stream has been quiet for [duration].
  Rule<T> debounce(Duration duration) => _copy(debounce: _positive(duration));

  /// Admit at most one run per interval across all events of this rule.
  Rule<T> throttle(Duration interval) => _copy(throttle: _positive(interval));

  /// Delay the first command of each admitted run, including queued runs.
  Rule<T> delay(Duration duration) => _copy(delay: _positive(duration));

  /// Fire once after the state predicate has stayed true for [duration].
  /// Without a predicate the value itself must remain unchanged.
  Rule<T> holdFor(Duration duration) {
    if (_trigger is! StateTrigger) {
      throw StateError('holdFor requires Rule.changes');
    }
    return _copy(hold: _positive(duration));
  }

  /// Choose what happens while a command is in flight.
  Rule<T> mode(RunMode mode, {int queueLimit = 10}) {
    if (queueLimit < 1) throw ArgumentError.value(queueLimit, 'queueLimit');
    return _copy(mode: mode, limit: queueLimit);
  }

  /// Invoke a generated command with the parameters computed from the event.
  Rule<T> call(Principal target, CommandMapping<T> command) {
    final address = WordAddress(target, command._name).toString();
    return _copy(
      actions: [
        ..._actions,
        _Action(
          address,
          command._shape,
          (event) => command._params(event as T),
        ),
      ],
    );
  }

  /// Invoke a command without parameters.
  Rule<T> send<R>(Principal target, ICommandWord<(), R> command) =>
      call(target, command.from((_) => ()));

  Link _link() {
    if (id.trim().isEmpty) throw ArgumentError.value(id, 'id');
    if (_actions.isEmpty) throw ArgumentError('Rule $id has no commands');
    return Link(
      id: id,
      name: id,
      triggers: List.unmodifiable([_trigger]),
      steps: List.unmodifiable([
        if (_delay case final duration?) WaitStep(duration),
        for (final a in _actions) CallStep(a.address, const {}),
      ]),
      mode: _mode,
      queueLimit: _limit,
    );
  }
}

final class _Requirement {
  const _Requirement(this.state, this.matches);
  final String state;
  final bool Function(IRawParticipant) matches;
}

final class _Action {
  const _Action(this.address, this.shape, this.params);
  final String address;
  final Shape<Object?> shape;
  final Object? Function(Object?) params;
}

/// Bind the command's parameter type before Dart infers the mapping.
/// This keeps an invalid mapping from widening the parameters to Object.
extension MapCommand<P, R> on ICommandWord<P, R> {
  /// Map an event to the exact parameter record of this command.
  CommandMapping<T> from<T>(P Function(T event) map) =>
      CommandMapping<T>._(name, params, map);
}

/// A command and its parameter mapping, made with [MapCommand.from].
final class CommandMapping<T> {
  const CommandMapping._(this._name, this._shape, this._params);
  final String _name;
  final Shape<Object?> _shape;
  final Object? Function(T) _params;
}
