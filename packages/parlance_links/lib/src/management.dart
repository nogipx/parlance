part of 'engine.dart';

/// The most recent decision or completion, without the triggering payload.
enum RuleOutcome { started, completed, skipped, failed }

/// A point-in-time view. Addresses include the publishing target.
final class RuleStatus {
  RuleStatus._(
    Link link,
    _Active? active,
    Rule<Object?>? rule,
    Iterable<Trigger> triggers,
  ) : id = link.id,
      enabled = active != null,
      running = active?._running ?? false,
      queued = active?._queue.length ?? 0,
      pending = active?._pending != null || (active?._holding ?? 0) > 0,
      last = active?._last,
      skip = active?._skipReason,
      failure = active?._failure,
      listensTo = Set.unmodifiable({
        for (final t in triggers)
          if (t is FactTrigger) t.fact else if (t is StateTrigger) t.state,
      }),
      reads = Set.unmodifiable({
        ...?link.only?.reads,
        ...?link.button?.lit?.reads,
        if (rule != null)
          for (final c in rule._conditions) c.state,
      }),
      calls = Set.unmodifiable(
        link.steps.whereType<CallStep>().map((s) => s.command),
      );

  final String id;
  final bool enabled, running, pending;
  final int queued;
  final RuleOutcome? last;
  final SkipReason? skip;
  final String? failure;
  final Set<String> listensTo, reads, calls;
}

/// Manage individual rules without replacing unrelated subscriptions.
extension RuleManagement on Links {
  /// One snapshot per installed rule, including disabled ones.
  List<RuleStatus> get rules => List.unmodifiable(_links.map(_status));

  RuleStatus _status(Link link) => RuleStatus._(
    link,
    _active[link.id],
    _typed[link.id],
    link.triggers.map((t) => t is ExtensionTrigger ? _translated[t]! : t),
  );

  /// Null if the rule has been removed or was never installed.
  RuleStatus? status(String id) {
    for (final link in _links) {
      if (link.id == id) return _status(link);
    }
    return null;
  }

  /// Find triggers, conditions and command steps referencing [word].
  /// Omit [target] to include every publisher of the same word.
  List<RuleStatus> uses(IWord word, {Principal? target}) {
    bool matches(String name) {
      final address = WordAddress.parse(name);
      return address.word == word.name &&
          (target == null || address.target == target);
    }

    return rules
        .where(
          (r) =>
              r.listensTo.any(matches) ||
              r.reads.any(matches) ||
              r.calls.any(matches),
        )
        .toList(growable: false);
  }

  /// Add one Dart rule to the current set.
  void add(Rule<Object?> rule) {
    if (_disposed) throw StateError('Links disposed');
    final link = rule._link();
    if (_links.any((l) => l.id == rule.id)) {
      throw ArgumentError('Duplicate rule ${rule.id}');
    }
    _loads++;
    _typed[link.id] = rule;
    _links = List.unmodifiable([..._links, link]);
    _active[link.id] = _Active(this, link, rule)..start();
  }

  /// Stop subscriptions, queued runs and timers. Returns true on a change.
  bool disable(String id) => _change(id, false);

  /// Start with a new baseline. Events missed while off are not replayed.
  bool enable(String id) => _change(id, true);

  /// Forget the definition as well as stopping the rule.
  bool remove(String id) => _change(id, null);

  bool _change(String id, bool? enabled) {
    if (_disposed) throw StateError('Links disposed');
    final index = _links.indexWhere((l) => l.id == id);
    if (index < 0) return false;
    final old = _links[index];
    if (old.enabled == enabled) return false;
    _loads++;
    _active.remove(id)?.stop();
    final next = _links.toList();
    if (enabled == null) {
      next.removeAt(index);
      _typed.remove(id);
      for (final trigger in old.triggers.whereType<ExtensionTrigger>()) {
        _translated.remove(trigger);
      }
    } else {
      next[index] = Link(
        id: id,
        name: old.name,
        enabled: enabled,
        triggers: old.triggers,
        steps: old.steps,
        only: old.only,
        mode: old.mode,
        queueLimit: old.queueLimit,
        json: old.json.isEmpty ? const {} : {...old.json, 'enabled': enabled},
      );
    }
    _links = List.unmodifiable(next);
    if (enabled == true) {
      _active[id] = _Active(this, next[index], _typed[id])..start();
    }
    if (old.button != null) _syncButtons();
    return true;
  }
}
