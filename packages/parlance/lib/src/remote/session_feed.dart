part of 'session.dart';

typedef _QueuedFeedItem = (WireFeedItem, int?);

/// One feed of a session ([RemoteSession.onFeed]): the registry's feed as
/// the session follows it, handed to the connection as fast as it takes it.
/// It applies backpressure, so a slow client pauses it: what waits is held,
/// and ticks held past the session's `SessionLimits.backlog` are dropped.
final class _Feed {
  _Feed(this._session, WireFeedRequest request)
    : _includedSeq = request.since,
      _sentSeq = request.since,
      _sentEpoch = request.epoch {
    out = StreamController<WireFeedItem>(
      onListen: _listen,
      onResume: _drain,
      onCancel: _stop,
    );
  }

  final RemoteSession _session;
  late final StreamController<WireFeedItem> out;

  StreamSubscription<FeedItem>? _items;
  StreamSubscription<CatalogChange>? _catalog;
  StreamSubscription<(String, int)>? _grants;

  // Only until the feed consumes the last tick covered by each grant.
  final Map<String, int> _skipThrough = {};

  /// Whether the connection listens: until then it gets no items nor
  /// catch-ups from the session.
  bool listened = false;

  // Last sequence included in the outgoing feed, including queued items.
  int? _includedSeq;

  // Last position handed to the connection. Resume from here after a drop.
  int? _sentSeq;
  String? _sentEpoch;

  // Last processed sequence, including ticks filtered out of this feed.
  int? _processedSeq;

  /// The commands that could not run when the feed last told, and why.
  Map<String, String> _unavailable = const {};

  /// What waits while the connection is not taking more; ticks carry
  /// their seq.
  final List<_QueuedFeedItem> _held = [];
  bool _behind = false;
  bool _factsDropped = false;

  /// A subscription's values went with what it held: it follows again from
  /// a snapshot, which has every state it carries.
  bool _valuesDropped = false;

  Registry get _registry => _session.registry;

  void _listen() {
    listened = true;
    _grants = _registry.readGrantsFor(_session.principal).listen((grant) {
      if (!_behind && grant.$2 > (_processedSeq ?? -1)) {
        _skipThrough[grant.$1] = grant.$2;
      }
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
        return WireFeedItem('catalog', _session._description());
      case 'snapshot' || 'values':
        final states = json['states'] as Map? ?? const {};
        json['states'] = {
          for (final e in states.entries)
            if (_session._carries(e.key as String)) e.key as String: e.value,
        };
        if (json.containsKey('keep')) {
          json['keep'] =
              (_session._stateFilter ?? _session._stateNames().toSet())
                  .where(_session._reads)
                  .toList();
        }
      case 'tick':
        json['changes'] = [
          for (final c in json['changes'] as List? ?? const [])
            if (_session._carries((c as Map)['state'] as String)) c,
        ];
        json['facts'] = [
          for (final f in json['facts'] as List? ?? const [])
            if (_session._hearsFact((f as Map)['fact'] as String)) f,
        ];
    }
    return WireFeedItem(item.kind, json);
  }

  void _hand(_QueuedFeedItem i) {
    out.add(_filtered(i.$1));
    if (i.$2 case final seq?) {
      _sentSeq = seq;
      _sentEpoch = _registry.epoch;
    }
  }

  /// Keep the latest catalog and availability while the client is paused.
  /// Resume from the last delivered sequence, or request a snapshot if
  /// subscription values were dropped.
  void _drop() {
    _factsDropped |= _held.any(
      (i) =>
          i.$1.kind == 'tick' &&
          (i.$1.json['facts'] as List? ?? const []).isNotEmpty,
    );
    String? last(_QueuedFeedItem i) => switch (i.$1.kind) {
      'catalog' || 'unavailable' => i.$1.kind,
      _ => null,
    };
    _valuesDropped |= _held.any((i) => i.$1.kind == 'values');
    final lastOf = {for (final i in _held) ?last(i): i};
    _held.retainWhere((i) => last(i) != null && lastOf[last(i)] == i);
    if (!_behind) {
      _behind = true;
      _skipThrough.clear();
      unawaited(_items?.cancel());
      _items = null;
    }
  }

  void send(WireFeedItem item, [int? seq]) {
    if (!out.isPaused && _held.isEmpty) return _hand((item, seq));
    _held.add((item, seq));
    if (_session.limits.backlog case final max? when _held.length > max) {
      _drop();
    }
  }

  /// Tells the client, by an empty tick, that the ticks it was not sent
  /// went by up to [seq]: a call answered there returns at once rather
  /// than wait for a tick that never comes.
  void catchUp(int seq) {
    final through = _processedSeq;
    final from = _includedSeq;
    if (through == null || from == null || from >= seq) return;
    final to = through < seq ? through : seq;
    if (to <= from) return;
    _includedSeq = to;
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
        _sentSeq = null;
        _sentEpoch = null;
      }
      _includedSeq = _sentSeq;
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
    final d = _session._description();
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
    final since = _sentSeq;
    final resuming = _registry.canResumeFeed(_sentEpoch, since);
    _processedSeq = resuming ? since : null;
    final grants = resuming
        ? _registry.readGrantsSince(_session.principal, since!)
        : const <String, int>{};
    _skipThrough.clear();
    int? refreshedAt;
    if (grants != null && grants.isNotEmpty) {
      _skipThrough.addAll(grants);
      final states = <String, Object?>{};
      for (final word in grants.keys) {
        if (_registry.stateDescriptor(word) == null ||
            !_session._carries(word)) {
          continue;
        }
        states[word] = _session._stateValues(word);
        _skipThrough[word] = _registry.seq;
      }
      if (states.isNotEmpty) {
        refreshedAt = _registry.seq;
        send(
          WireFeedItem('values', {
            'subscription': _session._subscriptionId,
            'states': states,
          }),
        );
        if (_behind) return;
      }
      if (since != null) _skipThrough.removeWhere((_, seq) => seq <= since);
    }
    final lostAtCurrentSeq = grants == null && since == _registry.seq;
    final feed = _registry.feed(
      epoch: grants == null ? null : _sentEpoch,
      since: since,
    );
    _items = feed.listen((item) {
      switch (item) {
        case Snapshot():
          _sendSnapshot(item, lostAtCurrentSeq: lostAtCurrentSeq);
        case Tick():
          _sendTick(item, refreshedAt: refreshedAt);
      }
      if (_skipThrough.isNotEmpty) {
        _skipThrough.removeWhere((_, seq) => seq <= _processedSeq!);
      }
    });
  }

  void _sendSnapshot(Snapshot snapshot, {required bool lostAtCurrentSeq}) {
    _includedSeq = snapshot.seq;
    _processedSeq = snapshot.seq;
    final states = <String, Map<String?, Object?>>{};
    for (final entry in snapshot.states.entries) {
      if (!_session._carries(entry.key)) continue;
      if ((_skipThrough[entry.key] ?? -1) >= snapshot.seq) {
        states[entry.key] = _registry.readAll(entry.key);
        _skipThrough[entry.key] = _registry.seq;
      } else {
        states[entry.key] = entry.value;
      }
    }
    send(
      WireFeedItem('snapshot', {
        ...Snapshot(
          epoch: snapshot.epoch,
          seq: snapshot.seq,
          states: states,
          factsLost: (snapshot.factsLost && !lostAtCurrentSeq) || _factsDropped,
        ).toJson(),
        'subscription': _session._subscriptionId,
      }),
      snapshot.seq,
    );
    _factsDropped = false;
  }

  void _sendTick(Tick tick, {required int? refreshedAt}) {
    _processedSeq = tick.to;
    final filtered = _session._tickOf(
      tick,
      _includedSeq == null ? tick.from : _includedSeq! + 1,
      _skipThrough,
    );
    if (filtered != null) {
      _includedSeq = tick.to;
      send(WireFeedItem('tick', filtered.toJson()), tick.to);
    } else if (tick.to <= _session._requiredSeq || tick.to == refreshedAt) {
      // A call or the replacement state values cover this tick.
      // Advance only after any other words in the replay were sent.
      catchUp(tick.to);
    }
    _availability();
  }

  /// The connection stopped listening.
  Future<void> _stop() async {
    _session._feeds.remove(this);
    _held.clear();
    _skipThrough.clear();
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
