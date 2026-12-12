import '../registry/address.dart';
import '../registry/cause.dart';
// Internal to the library: what these files show is not a promise
// Documented surface lives in schema.dart and app.dart.
// ignore_for_file: public_member_api_docs
import 'dart:async';

import '../registry/compat.dart';
import '../registry/descriptors.dart';
import '../registry/messages.dart';
import '../registry/shapes.dart';
import '../registry/words.dart';
import '../remote/built.dart';
import '../remote/client.dart';
import '../remote/mirror.dart';
import 'view.dart';

/// Reads from the local [mirror] and forwards calls through [client].
/// Subscriptions follow the words requested by listeners and typed clients.
final class MirrorView implements IRegistryView {
  MirrorView(this.mirror, [ParlanceClient? client]) : _client = client;

  final RegistryMirror mirror;
  ParlanceClient? _client;

  // Replay the full schema set after reconnecting or a failed report.
  final BuiltTold _built = BuiltTold();
  bool _needsSchemaReplay = false;

  // Reference counts by word determine the next subscription.
  final Map<String, int> _stateListeners = {};
  final Map<String, int> _factListeners = {};

  // Keep typed dependencies and explicitly retained fetches for this view's lifetime.
  final Set<String> _kept = {};
  final Set<String> _fetched = {};

  bool _subscriptionScheduled = false;
  Future<void>? _settled;

  /// Assigning a new client resends the schemas used by this view.
  ParlanceClient? get client => _client;
  set client(ParlanceClient? c) {
    _client = c;
    if (c != null && !_built.isEmpty) unawaited(_tell(c, _built.standing()));
  }

  /// Each word told once, by fingerprint, and again to a new client; the
  /// states among them kept from now on ([keep]).
  @override
  void builtAgainst(Iterable<IWord> words, {String? from, Principal? target}) {
    keep(words, target: target);
    final ops = _built.tell({
      for (final w in words)
        (target == null ? w.name : WordAddress(target, w.name).toString()):
            schemaOfWord(w),
    }, from: from);
    if (ops.isEmpty) return;
    if (_client case final c?) {
      unawaited(_tell(c, _needsSchemaReplay ? _built.standing() : ops));
    }
  }

  /// Send fingerprints first, then any schemas the host requests.
  Future<void> _tell(ParlanceClient c, List<Map<String, Object?>> ops) async {
    try {
      _needsSchemaReplay = false;
      final answers = await c.apply(ops);
      final more = [
        for (var i = 0; i < ops.length && i < answers.length; i++)
          ?_built.answered(ops[i], answers[i]),
      ];
      if (more.isNotEmpty) await c.apply(more);
    } on Object {
      // Retry with the complete set on the next report.
      _needsSchemaReplay = true;
    }
  }

  /// Keeps the states among [words] from now on, for as long as it lives:
  /// what the code holding them reads (a guard, a handler, a screen's
  /// first frame) reads them, listened to or not, once [settled].
  void keep(Iterable<IWord> words, {Principal? target}) {
    final fresh = {
      for (final w in words.whereType<IStateWord<Object?>>())
        if (target == null ? w.name : WordAddress(target, w.name).toString()
            case final name when _kept.add(name))
          name,
    };
    if (fresh.isNotEmpty) _want(_stateListeners, fresh, 1);
  }

  @override
  Object? read(String state, {String? key}) => mirror.read(state, key: key);

  /// Across a connection a value is JSON: decoded, once a value.
  @override
  T? readAs<T>(String state, Shape<T> shape, {String? key}) =>
      decodeKnown(shape, read(state, key: key));

  @override
  Map<String?, Object?> readAll(String state) => mirror.readAll(state);

  @override
  Map<String?, T> readAllAs<T>(String state, Shape<T> shape) =>
      decodeAllKnown(shape, readAll(state));

  @override
  Future<Map<String?, Object?>> fetch(String state, {bool keep = true}) async {
    if (_fetched.contains(state)) {
      await settled;
      return mirror.readAll(state);
    }
    if (keep) _fetched.add(state);
    _want(_stateListeners, {state}, 1);
    await settled;
    final values = mirror.readAll(state);
    if (!keep) _want(_stateListeners, {state}, -1);
    return values;
  }

  Future<void> Function() observe(
    String state,
    void Function(Tick?) add,
    void Function() close,
  ) {
    final sub = mirror.observations.listen(add, onDone: close);
    _want(_stateListeners, {state}, 1);
    return () {
      _want(_stateListeners, {state}, -1);
      return sub.cancel();
    };
  }

  @override
  Stream<void> changes(Set<String> states) {
    late StreamController<void> out;
    StreamSubscription<void>? sub;
    out = StreamController<void>(
      onListen: () {
        _want(_stateListeners, states, 1);
        // A tick of any state the mirror keeps, the values a subscription
        // brings, a lost or found connection: each told.
        sub = mirror.changes.listen((_) => out.add(null));
      },
      onCancel: () async {
        _want(_stateListeners, states, -1);
        await sub?.cancel();
      },
    );
    return out.stream;
  }

  @override
  Stream<FactMessage> facts(String fact) {
    late StreamController<(int, FactMessage)> out;
    StreamSubscription<Tick>? sub;
    StreamSubscription<void>? policy;
    var allowed = mirror.statusOf(fact) is! WordNotPermitted;
    var after = allowed ? -1 : mirror.seq;
    out = StreamController<(int, FactMessage)>(
      onListen: () {
        allowed = mirror.statusOf(fact) is! WordNotPermitted;
        after = allowed ? -1 : mirror.seq;
        _want(_factListeners, {fact}, 1);
        policy = mirror.statusChanges.listen((_) {
          final now = mirror.statusOf(fact) is! WordNotPermitted;
          if (!now || !allowed) after = mirror.seq;
          allowed = now;
        });
        sub = mirror.ticks.listen((tick) {
          for (final event in tick.facts) {
            if (event.fact == fact) {
              out.add((mirror.accessRevision(fact), event));
            }
          }
        });
      },
      onCancel: () async {
        _want(_factListeners, {fact}, -1);
        await sub?.cancel();
        await policy?.cancel();
      },
    );
    return out.stream
        .where(
          (event) =>
              event.$1 == mirror.accessRevision(fact) &&
              mirror.statusOf(fact) is! WordNotPermitted &&
              event.$2.seq > after,
        )
        .map((event) => event.$2);
  }

  @override
  Stream<(T, FactMessage)> factsAs<T>(String fact, Shape<T> shape) =>
      facts(fact).expand((m) {
        try {
          return [(decodeWith(shape, m.payload) as T, m)];
        } on Object {
          // A payload this build cannot read (SPEC §25.2): not heard.
          return const [];
        }
      });

  @override
  Future<List<FactMessage>> recent(String fact, int count) async =>
      await client?.recent(fact, count) ?? const [];

  /// Counts who asks for [names] in [wanted]; the mirror subscribes anew
  /// when what anyone asks for changes.
  void _want(Map<String, int> wanted, Set<String> names, int by) {
    var changed = false;
    for (final n in names) {
      final now = (wanted[n] ?? 0) + by;
      if (now <= 0) {
        changed |= wanted.remove(n) != null;
      } else {
        changed |= !wanted.containsKey(n);
        wanted[n] = now;
      }
    }
    if (!changed || _subscriptionScheduled) return;
    // What changes in one turn goes in one subscription: a look at many
    // states asks once to add them and once to let them go.
    _subscriptionScheduled = true;
    _settled = Future(() {
      _subscriptionScheduled = false;
      return mirror
          .subscribe(
            states: {..._stateListeners.keys},
            facts: {..._factListeners.keys},
          )
          .catchError((Object _) {});
    });
  }

  /// Completes when the mirror has the values of what its listeners ask
  /// for now: a read after it reads them, not null for not having them
  /// yet.
  Future<void> get settled => _settled ?? Future.value();

  @override
  Future<CallResult<Object?>> callAs(
    String command,
    Object? params,
    Shape<Object?> shape,
  ) => call(command, shape.toJson(params)! as Map<String, Object?>);

  @override
  Future<CallResult<Object?>> call(
    String command,
    Map<String, Object?> params,
  ) async {
    final client = this.client;
    if (client == null) return const CallFailed('not connected');
    await settled;
    final r = await client.callAt(command, params);
    if ((r.epoch, r.seq) case (final epoch?, final seq?)) {
      await mirror.reach(epoch, seq);
    }
    return r.result;
  }

  @override
  bool get synced => mirror.synced;

  @override
  WordStatus status(String word) => mirror.statusOf(word);

  @override
  Descriptor? descriptor(String word) => mirror.descriptorOf(word);

  @override
  Stream<WordStatus> statusChanges(String word) {
    late StreamController<WordStatus> out;
    StreamSubscription<void>? sub;
    WordStatus? last;
    void tell() {
      final now = mirror.statusOf(word);
      if (now == last) return;
      last = now;
      out.add(now);
    }

    out = StreamController<WordStatus>(
      onListen: () {
        tell();
        sub = mirror.statusChanges.listen((_) => tell());
      },
      onCancel: () => sub?.cancel(),
    );
    return out.stream;
  }
}
