part of 'session.dart';

/// One feed of a session ([RemoteSession.onFeed]): the registry's feed as
/// the session follows it, handed to the connection as fast as it takes it.
/// It applies backpressure, so a slow client pauses it: what waits is held,
/// and ticks held past the session's `SessionLimits.backlog` are dropped.
final class _Feed {
  _Feed(this._s, WireFeedRequest request)
    : _last = request.since,
      _sent = request.since,
      _sentEpoch = request.epoch {
    out = StreamController<WireFeedItem>(
      onListen: _listen,
      onResume: _drain,
      onCancel: _stop,
    );
  }

  final RemoteSession _s;
  late final StreamController<WireFeedItem> out;
  StreamSubscription<FeedItem>? _items;
  StreamSubscription<CatalogChange>? _catalog;
  StreamSubscription<(String, int)>? _grants;
  // Only until the feed consumes the last tick covered by each grant.
  final Map<String, int> _after = {};

  /// Whether the connection listens: until then it gets no items nor
  /// catch-ups from the session.
  bool listened = false;

  /// The last seq the feed took: a tick it takes starts after it, so a
  /// tick left out (nothing in it the session follows) leaves no gap.
  int? _last;

  /// The last seq it handed to the connection, and of which epoch: the
  /// client's until the feed hands it one of this registry's.
  int? _sent;
  String? _sentEpoch;

  /// The last seq of a tick it saw, sent or left out.
  int? _seen;

  /// The commands that could not run when the feed last told, and why.
  Map<String, String> _unavailable = const {};

  /// What waits while the connection is not taking more; ticks carry
  /// their seq.
  final List<(WireFeedItem, int?)> _held = [];
  bool _behind = false;
  bool _factsDropped = false;

  /// A subscription's values went with what it held: it follows again from
  /// a snapshot, which has every state it carries.
  bool _valuesDropped = false;

  Registry get _registry => _s.registry;

  void _listen() {
    listened = true;
    _grants = _registry.readGrantsFor(_s.principal).listen((grant) {
      if (!_behind && grant.$2 > (_seen ?? -1)) _after[grant.$1] = grant.$2;
    });
    _describe();
    _catalog = _registry.catalogChanges.listen((c) {
      if (c is! AccessChanged) _describe();
    });
    _follow();
  }

  WireFeedItem _filtered(WireFeedItem item) {
    final json = {...item.json};
    // Access may have changed while a paused feed held this item.
    switch (item.kind) {
      case 'catalog':
        return WireFeedItem('catalog', _s._description());
      case 'snapshot' || 'values':
        final states = json['states'] as Map? ?? const {};
        json['states'] = {
          for (final e in states.entries)
            if (_s._carries(e.key as String)) e.key as String: e.value,
        };
        if (json.containsKey('keep')) {
          json['keep'] = (_s._stateFilter ?? _s._stateNames().toSet())
              .where(_s._reads)
              .toList();
        }
      case 'tick':
        json['changes'] = [
          for (final c in json['changes'] as List? ?? const [])
            if (_s._carries((c as Map)['state'] as String)) c,
        ];
        json['facts'] = [
          for (final f in json['facts'] as List? ?? const [])
            if (_s._hearsFact((f as Map)['fact'] as String)) f,
        ];
    }
    return WireFeedItem(item.kind, json);
  }

  void _hand((WireFeedItem, int?) i) {
    out.add(_filtered(i.$1));
    if (i.$2 case final seq?) {
      _sent = seq;
      _sentEpoch = _registry.epoch;
    }
  }

  /// Too far behind: what it holds of ticks and values goes, the rest
  /// stays (the catalog last told, what cannot run), and the feed follows
  /// again once the client takes more: from the last seq sent, or, values
  /// gone, from a snapshot. What it holds stays within the backlog, however
  /// often the part across subscribes.
  void _drop() {
    _factsDropped |= _held.any(
      (i) =>
          i.$1.kind == 'tick' &&
          (i.$1.json['facts'] as List? ?? const []).isNotEmpty,
    );
    // Of the catalog, of each kind and of what cannot run, only the last
    // told counts.
    String? last((WireFeedItem, int?) i) => switch (i.$1.kind) {
      'catalog' || 'unavailable' => i.$1.kind,
      _ => null,
    };
    _valuesDropped |= _held.any((i) => i.$1.kind == 'values');
    final lastOf = {for (final i in _held) ?last(i): i};
    _held.retainWhere((i) => last(i) != null && lastOf[last(i)] == i);
    if (!_behind) {
      _behind = true;
      _after.clear();
      unawaited(_items?.cancel());
      _items = null;
    }
  }

  void send(WireFeedItem item, [int? seq]) {
    if (!out.isPaused && _held.isEmpty) return _hand((item, seq));
    _held.add((item, seq));
    if (_s.limits.backlog case final max? when _held.length > max) _drop();
  }

  /// Tells the client, by an empty tick, that the ticks it was not sent
  /// went by up to [seq]: a call answered there returns at once rather
  /// than wait for a tick that never comes.
  void catchUp(int seq) {
    final through = _seen;
    final from = _last;
    if (through == null || from == null || from >= seq) return;
    final to = through < seq ? through : seq;
    if (to <= from) return;
    _last = to;
    send(
      WireFeedItem(
        'tick',
        Tick(
          epoch: _registry.epoch,
          from: from + 1,
          to: to,
          changes: const [],
          facts: const [],
        ).toJson(),
      ),
      to,
    );
  }

  void _drain() {
    while (_held.isNotEmpty && !out.isPaused) {
      _hand(_held.removeAt(0));
    }
    if (_held.isEmpty && _behind && !out.isPaused) {
      _behind = false;
      if (_valuesDropped) {
        _valuesDropped = false;
        _sent = null;
        _sentEpoch = null;
      }
      _last = _sent;
      _follow();
    }
  }

  /// A policy change sends the current catalog before pruning mirror values.
  void policyChanged() {
    // Permanently remove revoked payloads, even if access returns before resume.
    for (var i = 0; i < _held.length; i++) {
      final old = _held[i];
      _held[i] = (_filtered(old.$1), old.$2);
    }
    if (listened) _describe();
  }

  void _describe() {
    final d = _s._description();
    _unavailable = d['unavailable']! as Map<String, String>;
    send(WireFeedItem('catalog', d));
  }

  /// After a tick: whether a command came to run or stopped, told as the
  /// whole set when it moved.
  void _availability() {
    final now = _registry.unavailableAfterTick;
    if (_sameMap(now, _unavailable)) return;
    _unavailable = now;
    send(WireFeedItem('unavailable', {'unavailable': now}));
  }

  void _follow() {
    if (_behind) return;
    final since = _sent;
    final resuming = _registry.canResumeFeed(_sentEpoch, since);
    _seen = resuming ? since : null;
    final grants = resuming
        ? _registry.readGrantsSince(_s.principal, since!)
        : const <String, int>{};
    _after.clear();
    int? refreshedAt;
    if (grants != null && grants.isNotEmpty) {
      _after.addAll(grants);
      final states = <String, Object?>{};
      for (final word in grants.keys) {
        if (_registry.stateDescriptor(word) == null || !_s._carries(word)) {
          continue;
        }
        states[word] = [
          for (final v in _registry.readAll(word).entries)
            {'key': ?v.key, 'value': v.value},
        ];
        _after[word] = _registry.seq;
      }
      if (states.isNotEmpty) {
        refreshedAt = _registry.seq;
        send(
          WireFeedItem('values', {
            'subscription': _s._subscription,
            'states': states,
          }),
        );
        if (_behind) return;
      }
      if (since != null) _after.removeWhere((_, seq) => seq <= since);
    }
    final lostAtCurrentSeq = grants == null && since == _registry.seq;
    final feed = _registry.feed(
      epoch: grants == null ? null : _sentEpoch,
      since: since,
    );
    _items = feed.listen((i) {
      switch (i) {
        case Snapshot():
          _last = i.seq;
          _seen = i.seq;
          final states = <String, Map<String?, Object?>>{};
          for (final e in i.states.entries) {
            if (!_s._carries(e.key)) continue;
            if ((_after[e.key] ?? -1) >= i.seq) {
              states[e.key] = _registry.readAll(e.key);
              _after[e.key] = _registry.seq;
            } else {
              states[e.key] = e.value;
            }
          }
          send(
            WireFeedItem('snapshot', {
              ...Snapshot(
                epoch: i.epoch,
                seq: i.seq,
                states: states,
                factsLost: (i.factsLost && !lostAtCurrentSeq) || _factsDropped,
              ).toJson(),
              'subscription': _s._subscription,
            }),
            i.seq,
          );
          _factsDropped = false;
        case Tick():
          _seen = i.to;
          final t = _s._tickOf(i, _last == null ? i.from : _last! + 1, _after);
          if (t != null) {
            _last = i.to;
            send(WireFeedItem('tick', t.toJson()), i.to);
          } else if (i.to <= _s._owed || i.to == refreshedAt) {
            // A call or the replacement state values cover this tick.
            // Advance only after any other words in the replay were sent.
            catchUp(i.to);
          }
          _availability();
      }
      if (_after.isNotEmpty) _after.removeWhere((_, seq) => seq <= _seen!);
    });
  }

  /// The connection stopped listening.
  Future<void> _stop() async {
    _s._feeds.remove(this);
    _held.clear();
    _after.clear();
    await _grants?.cancel();
    await _items?.cancel();
    await _catalog?.cancel();
  }

  /// The session ended: [last] goes, what it held does not, nothing after.
  Future<void> end([WireFeedItem? last]) async {
    await _stop();
    if (last != null) out.add(last);
    await out.close();
  }
}

bool _sameMap(Map<String, String> a, Map<String, String> b) =>
    a.length == b.length && a.entries.every((e) => b[e.key] == e.value);
