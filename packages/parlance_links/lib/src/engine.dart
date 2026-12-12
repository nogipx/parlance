import 'dart:async';

import 'package:parlance/tools.dart';

import 'model.dart';
import 'validation.dart';

part 'rule.dart';
part 'active.dart';
part 'management.dart';

/// Why a received trigger did not start a run.
enum SkipReason {
  busy,
  full,
  superseded,
  condition,
  throttled,
  conversationLimit,
  accessChanged,
}

/// A decision made before the first step of a run.
typedef LinkSkip = ({String id, SkipReason reason});

/// A trigger of the owner's that links name by a key of their own
/// (`{sms: "!lights"}`): it stands for one of the triggers links know
/// ([translate]), and [accept] picks what of what that fired a run gets.
final class TriggerExtension {
  const TriggerExtension(this.name, {required this.translate, this.accept});

  /// The key that names it in a trigger.
  final String name;

  /// The trigger it stands for, of the link's trigger object; throws
  /// [FormatException] when the object is not one of it. Its throttles
  /// hold unless the link says its own.
  final Trigger Function(Map<String, Object?> options) translate;

  /// The data a run gets of [data], what the trigger fired with; null: it
  /// does not run. Without it, the data as it came.
  final Object? Function(Object? data, Map<String, Object?> options)? accept;
}

/// A link that could not be taken, and why.
final class LinkProblem {
  const LinkProblem(this.link, this.message);

  /// Its id, or its place in the list when it has none.
  final String link;
  final String message;

  @override
  String toString() => '$link: $message';
}

/// A run that ended: [why] it stopped short, or null when it did all.
final class LinkRun {
  const LinkRun(this.link, this.data, this.why);
  final Link link;
  final Object? data;
  final String? why;
}

/// The links of one participant, run as it: what they call, they call as
/// [participant], with its rights and no more, so a link may do exactly
/// what its owner may.
///
/// The owner's buttons go in its [vocabulary]: the state
/// `<vocabulary>.links.buttons` (how each looks now; meta `buttons: true`,
/// and `press`: the command that presses one)
/// and the command `<vocabulary>.links.press`, which [pressers] may call.
final class Links {
  Links(
    IParticipant participant, {
    this.vocabulary = 'rules',
    Callers? pressers,
    List<TriggerExtension> extensions = const [],
    this.onError,
    this.onRun,
    this.onSkip,
    this.conversationLimit = 16,
  }) : participant = participant.raw,
       pressers = pressers ?? Callers.anyone,
       _extensions = {for (final e in extensions) e.name: e};

  final IRawParticipant participant;
  final String vocabulary;
  final Callers pressers;
  final Map<String, TriggerExtension> _extensions;
  final ErrorSink? onError;

  /// Told of every run that ended.
  final void Function(LinkRun run)? onRun;

  /// Observe skipped events without retaining their payloads.
  final void Function(LinkSkip skip)? onSkip;

  /// Admission budget per conversation in the last 256 tracked conversations.
  final int conversationLimit;

  List<Link> _links = const [];
  List<LinkProblem> _problems = const [];
  final Map<String, _Active> _active = {};
  final _typed = <String, Rule<Object?>>{};
  final _translated = <ExtensionTrigger, Trigger>{};
  final Map<String, int> _conversations = {};
  IStateHandle? _buttons;
  IHandle? _press;
  List<Object?> _shown = const [];
  bool _disposed = false;

  /// How many loads were made: the last one alone starts its links.
  int _loads = 0;

  String get buttonsState => WordAddress(
    participant.who.whole,
    '$vocabulary.links.buttons',
  ).toString();
  String get pressCommand =>
      WordAddress(participant.who.whole, '$vocabulary.links.press').toString();

  /// The links taken, in order.
  List<Link> get links => _links;

  /// What the last [load] could not take.
  List<LinkProblem> get problems => _problems;

  /// Replace all rules at once. Invalid definitions leave the previous
  /// subscriptions intact. No vocabulary is published for Dart rules.
  void install(Iterable<Rule<Object?>> rules) {
    if (_disposed) throw StateError('Links disposed');
    final next = <String, _Active>{};
    for (final rule in rules) {
      final link = rule._link();
      if (next.containsKey(link.id)) {
        throw ArgumentError('Duplicate rule ${link.id}');
      }
      next[link.id] = _Active(this, link, rule);
    }
    _loads++;
    _stop();
    _problems = const [];
    _links = List.unmodifiable(next.values.map((a) => a.link));
    _active.addAll(next);
    for (final a in next.values) {
      _typed[a.link.id] = a.rule!;
      a.start();
    }
  }

  /// Replace the current rules with the valid entries from [json].
  /// A failed catalog request leaves the previous rules running. An unreadable
  /// condition prevents only the rules that need that state from starting.
  Future<void> load(List<Object?> json) async {
    if (_disposed) throw StateError('Links disposed');
    final load = ++_loads;
    final catalog = json.isEmpty
        ? null
        : RuleCatalog(await participant.describe());
    if (_disposed || load != _loads) return;
    final translated = <ExtensionTrigger, Trigger>{};
    final links = <Link>[];
    final problems = <LinkProblem>[];
    final ids = <String>{};
    for (final (i, j) in json.indexed) {
      final at = j is Map && j['id'] is String ? j['id']! as String : '#$i';
      try {
        final link = Link.parse(j);
        catalog!.check(link);
        for (final t in link.triggers) {
          if (t is ExtensionTrigger) {
            try {
              final resolved = _resolve(t);
              if (resolved is ExtensionTrigger) {
                throw const FormatException(
                  'an extension must resolve to a built-in trigger',
                );
              }
              translated[t] = resolved;
            } on FormatException {
              rethrow;
            } on Object catch (e) {
              // The owner's translate failing is this link's problem only.
              throw FormatException('${t.raw.keys.join(', ')}: $e');
            }
          }
        }
        if (!ids.add(link.id)) throw FormatException('id ${link.id} twice');
        links.add(link);
      } on FormatException catch (e) {
        problems.add(LinkProblem(at, e.message));
      }
    }
    Set<String> inputs(Link l) => {
      if (l.enabled) ...{...?l.only?.reads, ...?l.button?.lit?.reads},
    };
    final reads = {for (final l in links) ...inputs(l)};
    final failed = <String>{};
    await Future.wait(
      reads.map((state) async {
        try {
          await participant.fetch(state, keep: false);
          if (participant.status(state) is WordNotPermitted) {
            throw StateError('may not read $state');
          }
        } on Object catch (e, st) {
          failed.add(state);
          if (!_disposed && load == _loads) _err(e, st);
        }
      }),
    );
    if (_disposed || load != _loads) return;
    if (!participant.synced && links.isNotEmpty) {
      final error = StateError('the registry is not reachable now');
      _err(error);
      throw error;
    }
    links.removeWhere((l) {
      final unavailable = inputs(l).intersection(failed);
      if (unavailable.isEmpty) return false;
      problems.add(LinkProblem(l.id, 'Cannot read ${unavailable.join(', ')}'));
      return true;
    });
    _stop();
    _links = List.unmodifiable(links);
    _problems = List.unmodifiable(problems);
    for (final l in links) {
      for (final t in l.triggers.whereType<ExtensionTrigger>()) {
        _translated[t] = translated[t]!;
      }
    }
    _syncButtons();
    for (final l in links) {
      if (l.enabled) _active[l.id] = _Active(this, l)..start();
    }
  }

  void _syncButtons() {
    if (!_links.any((l) => l.enabled && l.button != null)) {
      _disposeButtons();
      return;
    }
    if (_buttons == null) _defineButtons();
    _showButtons();
  }

  /// Presses button [id], as the cause of [cause] (the press command's
  /// call): null when its run did all, else why not.
  Future<String?> press(String id, {Cause? cause, String? callId}) async {
    final a = _active[id];
    if (a == null || a.link.button == null) return 'no button $id';
    return a.fire(
      a.link.button!,
      const <String, Object?>{},
      cause: cause,
      id: callId,
      wait: true,
    );
  }

  /// How each button looks now, in the order of the links: what
  /// `<vocabulary>.links.buttons` holds.
  List<Map<String, Object?>> buttons() => [
    for (final l in _links)
      if (l.button case final b? when l.enabled) _look(l, b),
  ];

  Map<String, Object?> _look(Link l, ButtonTrigger b) {
    final lit = b.lit == null ? null : _holds(b.lit!);
    final look = b.look;
    return {
      'id': l.id,
      for (final e in look.entries)
        if (e.key != 'litLabel' && e.key != 'label') e.key: e.value,
      'label': lit == true && look['litLabel'] is String
          ? look['litLabel']
          : look['label'],
      'lit': ?lit,
      'unavailable': ?_unavailable(l),
    };
  }

  /// Why [l] cannot run now, or null.
  String? _unavailable(Link l) {
    if (l.only case final only? when !_holds(only)) return 'only when $only';
    for (final s in _firstCall(l)) {
      switch (participant.status(s.command)) {
        case WordReady():
          break;
        case WordUnavailable(:final why):
          return why;
        case final other:
          return '${s.command}: $other';
      }
    }
    return null;
  }

  /// The first call of [l], the one a button stands for.
  static Iterable<CallStep> _firstCall(Link l) =>
      l.steps.whereType<CallStep>().take(1);

  void _defineButtons() {
    final any = _links.any((l) => l.enabled && l.button != null);
    if (!any) return;
    _buttons = participant.defineState(
      StateDescriptor(
        buttonsState,
        type: const ListType(AnyType()),
        meta: {'buttons': true, 'press': pressCommand, 'label': 'Buttons'},
      ),
    );
    _press = participant.defineCommand(
      CommandDescriptor(
        pressCommand,
        params: const RecordType({'button': Field(TextType())}),
        callers: pressers,
        deadline: const Duration(minutes: 2),
        meta: const {'label': 'Press a button'},
      ),
      (call) async {
        final why = await press(
          call.params['button']! as String,
          cause: call.cause,
          callId: call.id,
        );
        if (why != null) throw StateError(why);
      },
    );
  }

  void _showButtons() {
    final h = _buttons;
    if (h == null || _disposed) return;
    final now = buttons();
    if (jsonEquals(now, _shown)) return;
    _shown = now;
    h.set(now);
  }

  /// The trigger an extension's stands for.
  Trigger _resolve(ExtensionTrigger t) {
    final e = _extensionOf(t);
    return e.translate(t.raw);
  }

  TriggerExtension _extensionOf(ExtensionTrigger t) {
    for (final k in t.raw.keys) {
      if (_extensions[k] case final e?) return e;
    }
    throw FormatException('no trigger ${t.raw.keys.join(', ')}');
  }

  bool _holds(Condition c) => switch (c) {
    StateIs(:final state, :final key, :final test) =>
      participant.synced &&
          participant.status(state) is WordReady &&
          switch (participant.read(state, key: key)) {
            null => false,
            final value => test.matches(value),
          },
    AllOf(:final all) => all.every(_holds),
    AnyOf(:final any) => any.any(_holds),
  };

  // A light remote host cannot verify a parent after it leaves the feed.
  // Match our own outgoing call ids locally for budgeting only. This never
  // grants an identity or tells the host to trust a conversation.
  final _outgoing = <String, String>{};

  String _conversation(Cause? cause, String id) {
    final root = cause?.conversationOf(id) ?? id;
    return _outgoing[root] ?? root;
  }

  String? _trackCall(String? conversation) {
    if (conversation == null) return null;
    final id = newId();
    _outgoing['${participant.who.whole.selector}#$id'] = conversation;
    if (_outgoing.length > 256) _outgoing.remove(_outgoing.keys.first);
    return id;
  }

  /// Whether one more run may start in conversation [id].
  bool _mayStart(String id) {
    final n = (_conversations[id] ?? 0) + 1;
    if (n > conversationLimit) return false;
    _conversations.remove(id);
    _conversations[id] = n;
    while (_conversations.length > 256) {
      _conversations.remove(_conversations.keys.first);
    }
    return true;
  }

  void _err(Object e, [StackTrace? st]) =>
      onError?.call(e, st ?? StackTrace.current);

  void _stop() {
    for (final a in _active.values) {
      a.stop();
    }
    _active.clear();
    _typed.clear();
    _translated.clear();
    _disposeButtons();
  }

  void _disposeButtons() {
    _buttons?.dispose();
    _buttons = null;
    _press?.dispose();
    _press = null;
    _shown = const [];
  }

  /// Stops every link; what runs now stops at its next step.
  Future<void> dispose() async {
    _disposed = true;
    _stop();
    _links = const [];
  }
}
