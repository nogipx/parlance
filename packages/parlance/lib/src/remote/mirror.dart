// Internal to the library: what these files show is not a promise
// Documented surface lives in schema.dart and app.dart.
// ignore_for_file: public_member_api_docs
import 'dart:async';

import 'package:rpc_dart/rpc_dart.dart' show RpcStatus, RpcStatusException;

import '../registry/descriptors.dart';
import '../registry/messages.dart';
import 'client.dart';

typedef _StateValues = Map<String?, Object?>;
typedef _SubscriptionFilter = ({Set<String>? states, Set<String>? facts});

/// Maintains a local copy of the registry across reconnects (SPEC §12).
final class RegistryMirror {
  /// Maximum retries per minute after malformed feed items.
  static const malformedLimit = 3;

  // Connection
  ParlanceClient? _client;
  StreamSubscription<RemoteFeed>? _feedSubscription;
  bool _synced = false;
  final List<DateTime> _malformedItemTimes = [];

  // Feed position
  String? _epoch;
  int _seq = 0;
  final List<String> _pastEpochs = [];

  // The host assigns IDs per session. The requested filter survives reconnects.
  int _subscriptionId = 0;
  _SubscriptionFilter? _requestedFilter;

  // Registry snapshot
  final Map<String, _StateValues> _states = {};
  Map<String, Object?> _catalog = const {};
  Map<String, String> _wordKinds = const {};
  Set<String> _deniedWords = const {};
  Map<String, String> _unavailable = const {};
  Map<String, int> _accessRevisions = const {};

  // Decode descriptors on first use and cache them until the catalog changes.
  Map<String, Object?> _descriptorJson = const {};
  final Map<String, Descriptor> _descriptors = {};

  // Internal observers capture values and access policy before the next feed item.
  final _observations = StreamController<Tick?>.broadcast(sync: true);

  // Application listeners receive events asynchronously.
  final _ticks = StreamController<Tick>.broadcast();
  final _changes = StreamController<void>.broadcast();
  final _catalogChanges = StreamController<void>.broadcast();
  final _statusChanges = StreamController<void>.broadcast();

  /// The requested filter exceeded the session limit. The mirror requests all words.
  void Function(Object error)? onRefused;

  /// A feed item could not be decoded. `gaveUp` indicates that retries stopped.
  void Function(Object error, {required bool gaveUp})? onMalformed;

  /// The host explicitly ended the session before closing the feed.
  void Function(String why)? onEnded;

  /// The snapshot reported facts that were no longer available for replay.
  void Function()? onFactsLost;

  String? get epoch => _epoch;
  int get seq => _seq;
  bool get synced => _synced;

  /// The catalog visible to the session's principal.
  Map<String, Object?> get catalog => _catalog;

  /// A null filter includes all states or facts in that category.
  Set<String>? get states => _requestedFilter?.states;
  Set<String>? get facts => _requestedFilter?.facts;

  /// Synchronous internal notifications. A null event carries no tick.
  Stream<Tick?> get observations => _observations.stream;

  /// Applied ticks in feed order.
  Stream<Tick> get ticks => _ticks.stream;

  /// Snapshot, tick, catalog, subscription or connection changes.
  Stream<void> get changes => _changes.stream;

  /// Initial catalog and subsequent replacements.
  Stream<void> get catalogChanges => _catalogChanges.stream;

  /// A catalog or availability update may have changed [statusOf].
  Stream<void> get statusChanges => _statusChanges.stream;

  /// The latest host policy revision for the canonical address.
  int accessRevision(String word) => _accessRevisions[word] ?? 0;

  /// Whether the current catalog declares [name] as a query.
  bool isQuery(String name) => _wordKinds[name] == 'query';

  /// Resolves access and availability from the latest feed data (SPEC §6.5).
  WordStatus statusOf(String name) {
    final kind = _wordKinds[name];
    if (kind == null) return const WordMissing();
    if (_deniedWords.contains(name)) return const WordNotPermitted();
    switch (kind) {
      case 'command' ||
          'query' ||
          'serverStream' ||
          'clientStream' ||
          'bidiStream':
        if (_unavailable[name] case final reason?) {
          return WordUnavailable(reason);
        }
    }
    return const WordReady();
  }

  Object? read(String state, {String? key}) =>
      _deniedWords.contains(state) ? null : _states[state]?[key];

  Map<String?, Object?> readAll(String state) => Map.unmodifiable(
    _deniedWords.contains(state) ? const {} : _states[state] ?? const {},
  );

  /// Waits until the mirror reaches [seq] in [epoch], even for filtered ticks.
  /// Returns false on timeout, loss of sync or an epoch known to have ended.
  Future<bool> reach(String epoch, int seq, {Duration? timeout}) async {
    bool hasReached() => _synced && _epoch == epoch && _seq >= seq;
    bool epochEnded() => _pastEpochs.contains(epoch);
    if (hasReached()) return true;
    if (epochEnded() || !_synced) return false;
    try {
      final reached = changes.firstWhere(
        (_) => hasReached() || epochEnded() || !_synced,
      );
      await (timeout == null ? reached : reached.timeout(timeout));
      return hasReached();
    } on TimeoutException {
      return false;
    } on StateError {
      return false;
    }
  }

  /// Applies the filter now or on reconnect. A null category includes all words.
  /// When connected, waits for the subscription update or a connection change.
  Future<void> subscribe({Set<String>? states, Set<String>? facts}) async {
    final client = _client;
    if (client == null) {
      _requestedFilter = (states: states, facts: facts);
      return;
    }
    int requestedId;
    try {
      requestedId = await client.subscribe(states: states, facts: facts);
      _requestedFilter = (states: states, facts: facts);
    } on RpcStatusException catch (e) {
      if (e.statusCode != RpcStatus.resourceExhausted) rethrow;
      // A filter over the session limit falls back to the full feed.
      onRefused?.call(e);
      _requestedFilter = null;
      requestedId = await client.subscribe();
    }
    if (_subscriptionId >= requestedId || _client != client || !_synced) return;
    try {
      await changes.firstWhere(
        (_) => _subscriptionId >= requestedId || _client != client || !_synced,
      );
    } on StateError {
      return;
    }
  }

  /// Resumes the feed from the last applied position after connecting to [client].
  void follow(ParlanceClient client) {
    _client = client;
    _subscriptionId = 0;
    if (_requestedFilter case (:final states, :final facts)) {
      // Restore the filter before requesting the initial snapshot.
      unawaited(
        client
            .subscribe(states: states, facts: facts)
            .then((_) {}, onError: (Object _) {}),
      );
    }
    _malformedItemTimes.clear();
    _feed(client);
  }

  void _feed(ParlanceClient client) {
    unawaited(_feedSubscription?.cancel());
    _feedSubscription = client
        .feed(epoch: _epoch, since: _epoch == null ? null : _seq)
        .listen(
          _apply,
          onError: (Object _) => _lost(),
          onDone: _lost,
          cancelOnError: true,
        );
  }

  void _lost() {
    _synced = false;
    _observations.add(null);
    _changes.add(null);
  }

  /// Returns null for missing or unrecognized descriptors (SPEC §14).
  Descriptor? descriptorOf(String name) {
    if (_descriptors[name] case final cached?) return cached;
    final json = _descriptorJson[name];
    if (json == null) return null;
    try {
      return _descriptors[name] = Descriptor.fromJson(json);
    } on FormatException {
      return null;
    }
  }

  /// Replaces the catalog only after all indexes have been parsed successfully.
  void takeCatalog(Map<String, Object?> json) {
    final Map<String, Object?> descriptors;
    final Map<String, String> words;
    final Set<String> closed;
    final Map<String, String> unavailable;
    final Map<String, int> revisions;
    try {
      final all = [
        for (final d in json['descriptors'] as List? ?? const [])
          (d as Map).cast<String, Object?>(),
      ];
      descriptors = {for (final d in all) d['name']! as String: d};
      words = {for (final d in all) d['name']! as String: d['is']! as String};
      closed = {
        for (final u in json['unreadable'] as List? ?? const []) u as String,
        for (final e in (json['access'] as Map? ?? const {}).entries)
          if (e.value == Access.deny.name) e.key as String,
      };
      unavailable = Map<String, String>.from(
        json['unavailable'] as Map? ?? const {},
      );

      revisions = Map<String, int>.from(
        json['accessRevisions'] as Map? ?? const {},
      );
      if (revisions.values.any((v) => v < 0)) {
        throw const FormatException('negative access revision');
      }
    } on Object catch (e) {
      throw FormatException('a catalog this side cannot read: $e');
    }
    _accessRevisions = revisions;
    _catalog = json;
    _descriptorJson = descriptors;
    _descriptors.clear();
    _wordKinds = words;
    _deniedWords = closed;
    _unavailable = unavailable;
    // A catalog update can remove a state or revoke access without a tick.
    _states.removeWhere(
      (name, _) => _wordKinds[name] != 'state' || _deniedWords.contains(name),
    );
    _catalogChanges.add(null);
    _statusChanges.add(null);
  }

  void _unreadable(Object error) {
    final now = DateTime.now();
    _malformedItemTimes
      ..removeWhere((t) => now.difference(t) > const Duration(minutes: 1))
      ..add(now);
    final gaveUp = _malformedItemTimes.length > malformedLimit;
    onMalformed?.call(error, gaveUp: gaveUp);
    if (gaveUp) {
      unawaited(_feedSubscription?.cancel());
      _feedSubscription = null;
      _lost();
      return;
    }
    _epoch = null;
    if (_client case final c?) _feed(c);
  }

  void _apply(RemoteFeed item) {
    try {
      _take(item);
    } on Object catch (e) {
      _unreadable(e);
    }
  }

  void _take(RemoteFeed item) {
    switch (item) {
      case RemoteMalformed(:final kind, :final error):
        return _unreadable(
          FormatException('a $kind item this side cannot read: $error'),
        );
      case RemoteCatalog(:final json):
        takeCatalog(json);
        // A resumed feed may have no new ticks after the initial catalog.
        if (_epoch != null && json['epoch'] == _epoch) _synced = true;
      case RemoteSnapshot(:final snapshot, :final subscription):
        _subscriptionId = subscription;
        if (_epoch case final was? when was != snapshot.epoch) {
          _pastEpochs.add(was);
          if (_pastEpochs.length > 8) _pastEpochs.removeAt(0);
        }
        _epoch = snapshot.epoch;
        _seq = snapshot.seq;
        _states
          ..clear()
          ..addAll({
            for (final e in snapshot.states.entries)
              if (!_deniedWords.contains(e.key)) e.key: {...e.value},
          });
        _synced = true;
        if (snapshot.factsLost) onFactsLost?.call();
      case RemoteTick(:final tick):
        if (tick.epoch != _epoch || tick.from != _seq + 1) {
          // A gap: start over from a snapshot.
          _epoch = null;
          if (_client case final c?) follow(c);
          return;
        }
        for (final c in tick.changes) {
          if (_deniedWords.contains(c.state)) continue;
          if (c.removed) {
            _states[c.state]?.remove(c.key);
          } else {
            (_states[c.state] ??= {})[c.key] = c.value;
          }
        }
        _seq = tick.to;
        _synced = true;
        _ticks.add(tick);
      case RemoteEnded(:final why):
        onEnded?.call(why);
        return;
      case RemoteUnavailable(:final unavailable):
        _unavailable = unavailable;
        _statusChanges.add(null);
        return;
      case RemoteValues(:final subscription, :final states, :final keep):
        _subscriptionId = subscription;
        if (keep != null) _states.removeWhere((k, _) => !keep.contains(k));
        for (final e in states.entries) {
          if (!_deniedWords.contains(e.key)) _states[e.key] = {...e.value};
        }
    }
    _observations.add(item is RemoteTick ? item.tick : null);
    _changes.add(null);
  }

  Future<void> dispose() async {
    await _feedSubscription?.cancel();
    await _observations.close();
    await _ticks.close();
    await _changes.close();
    await _catalogChanges.close();
    await _statusChanges.close();
  }
}
