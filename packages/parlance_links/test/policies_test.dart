import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:parlance/tools.dart';
import 'package:parlance_links/parlance_links.dart';
import 'package:test/test.dart';

import 'links_test.dart' show Bench, house, plug, pump;
import 'state_feed_test.dart' show connect;

const settings = Principal('settings');
const enabled = StateWordOf('config.enabled', PlainShape(BoolType()));
const level = StateWordOf('st.level', PlainShape(IntType()));

enum _Save implements ICommandWord<(), void> {
  now;

  @override
  String get name => 'st.save';
  @override
  RecordShape<()> get params => RecordShape.none;
  @override
  Shape<void>? get returns => null;
}

enum _Edit implements IFactWord<String> {
  changed;

  @override
  String get name => 'st.changed';
  @override
  Shape<String> get shape => const PlainShape(TextType());
}

final class _App {
  final b = Bench();
  late final edited = b.s.defineFact(
    FactDescriptor(_Edit.changed.name, type: const TextType()),
  );
  late final setting = b.host
      .participant(settings, vocabularies: [const WordSet.open('config')])
      .raw
      .defineState(StateDescriptor(enabled.name, type: const BoolType()));
  final calls = <Cause>[];
  Links get links => b.links;
  _App() {
    b.s.defineCommand(
      CommandDescriptor(_Save.now.name, callers: Callers.anyone),
      (c) => calls.add(c.cause),
    );
    edited;
    setting.set(true);
    b.level.set(0);
  }
  Rule<String> reaction(String id) => Rule.on(
    house,
    _Edit.changed,
    id: id,
  ).whenState(settings, enabled, (on) => on).send(house, _Save.now);
}

void _timed(void Function(_App app, FakeAsync time) check) {
  fakeAsync((time) {
    final app = _App();
    check(app, time);
    unawaited(app.b.dispose());
    time.flushMicrotasks();
    expect(time.nonPeriodicTimerCount, 0);
    expect(time.periodicTimerCount, 0);
  });
}

void main() {
  test(
    'missing JSON state fails closed and filter skips are visible',
    () async {
      final app = _App();
      addTearDown(app.b.dispose);
      final links = app.links;
      await links.load([
        {
          'id': 'save',
          'when': {
            'fact': 'house/st.said',
            'where': {'n': 1},
          },
          'only': {'state': 'settings/config.enabled', 'not': false},
          'do': {'call': 'house/st.save'},
        },
      ]);
      app.b.said.say({'n': 2});
      await pump();
      expect(links.status('save')!.skip, SkipReason.condition);
      app.setting.remove();
      app.b.said.say({'n': 1});
      await pump();
      expect(app.calls, isEmpty);
      app.setting.set(true);
      app.b.said.say({'n': 1});
      await pump();
      expect(app.calls, hasLength(1));
      expect(links.status('save')!.last, RuleOutcome.completed);
    },
  );

  test('exceptions are inspectable and the next event can still run', () async {
    final app = _App();
    addTearDown(app.b.dispose);
    app.links.add(
      app.reaction('save').when((text) {
        if (text.isEmpty) throw StateError('empty edit');
        return true;
      }),
    );
    app.edited.say('');
    await pump();
    expect(app.links.status('save')!.last, RuleOutcome.failed);
    expect(app.links.status('save')!.failure, contains('empty edit'));
    app.edited.say('ready');
    await pump();
    expect(app.links.status('save')!.failure, isNull);
    expect(app.calls, hasLength(1));
  });

  test('a stable-value hold restarts on a change and cancels on removal', () {
    _timed((app, time) {
      const second = Duration(seconds: 1);
      app.links.add(
        Rule.changes(
          house,
          level,
          id: 'stable',
        ).holdFor(const Duration(seconds: 2)).send(house, _Save.now),
      );
      time.flushMicrotasks();
      app.b.level.set(1);
      time.elapse(second);
      app.b.level.set(2);
      time.elapse(second);
      expect(app.calls, isEmpty);
      time.elapse(second);
      expect(app.calls, hasLength(1));
      app.b.level.set(3);
      time.elapse(second);
      app.b.level.remove();
      time.elapse(second);
      expect(app.calls, hasLength(1));
    });
  });

  test(
    'introspection follows targets, conditions, filtering, disable and removal',
    () {
      _timed((app, time) {
        final links = app.links;
        links.add(app.reaction('save'));
        expect(links.rules.single.id, 'save');
        expect(links.uses(_Edit.changed).single.listensTo, {
          'house/st.changed',
        });
        expect(links.uses(enabled, target: settings).single.reads, {
          'settings/config.enabled',
        });
        expect(links.uses(enabled, target: house), isEmpty);
        expect(links.uses(_Save.now).single.calls, {'house/st.save'});
        app.setting.set(false);
        app.edited.say('one');
        time.flushMicrotasks();
        expect(links.status('save')!.skip, SkipReason.condition);
        app.setting.set(true);
        time.flushMicrotasks();
        expect(app.calls, isEmpty);
        app.edited.say('two');
        time.flushMicrotasks();
        expect(links.status('save')!.last, RuleOutcome.completed);
        expect(app.calls, hasLength(1));
        expect(links.disable('save'), isTrue);
        expect(links.disable('save'), isFalse);
        expect(links.status('save')!.enabled, isFalse);
        app.edited.say('three');
        time.flushMicrotasks();
        expect(links.enable('save'), isTrue);
        expect(links.enable('save'), isFalse);
        app.edited.say('four');
        time.flushMicrotasks();
        expect(app.calls, hasLength(2));
        expect(links.remove('save'), isTrue);
        expect(links.status('save'), isNull);
        expect(links.enable('save'), isFalse);
        expect(links.uses(enabled), isEmpty);
      });
    },
  );
  test(
    'an unreadable or missing state cannot pass even a negative condition',
    () {
      _timed((app, time) {
        app.links.add(
          Rule.on(
            house,
            _Edit.changed,
            id: 'save',
          ).whenState(settings, enabled, (on) => !on).send(house, _Save.now),
        );
        app.setting.remove();
        app.edited.say('missing');
        time.flushMicrotasks();
        expect(app.calls, isEmpty);
        app.setting.set(false);
        app.b.host.setParticipantAccess(
          plug,
          allowed: {
            WordAddress(house, _Edit.changed.name): WordRole.fact,
            WordAddress(house, _Save.now.name): WordRole.command,
          },
        );
        app.edited.say('blocked');
        time.flushMicrotasks();
        expect(app.calls, isEmpty);
        app.b.host.clearParticipantAccess(plug);
        app.edited.say('allowed');
        time.flushMicrotasks();
        expect(app.calls, hasLength(1));
      });
    },
  );
  test(
    'a remote condition subscribes, updates and releases independently',
    () async {
      final app = _App();
      addTearDown(app.b.dispose);
      final participant = await connect(
        app.b.host,
        true,
        who: const Principal('rule', 'remote'),
      );
      final links = Links(participant);
      addTearDown(links.dispose);
      links.add(app.reaction('save'));
      await participant.settle();
      expect(participant.read('settings/config.enabled'), true);
      app.setting.set(false);
      await participant.settle();
      await pump();
      app.edited.say('off');
      await pump();
      expect(links.status('save')!.skip, SkipReason.condition);
      app.setting.set(true);
      await participant.settle();
      app.edited.say('on');
      await pump();
      expect(app.calls, hasLength(1));
      links.remove('save');
      await participant.settle();
      await pump();
      expect(participant.read('settings/config.enabled'), isNull);
    },
  );
  test('throttle counts admitted events and allows the exact boundary', () {
    _timed((app, time) {
      const window = Duration(seconds: 1);
      app.links.add(app.reaction('save').throttle(window));
      app.edited.say('one');
      time.elapse(const Duration(milliseconds: 999));
      app.edited.say('two');
      time.flushMicrotasks();
      expect(app.links.status('save')!.skip, SkipReason.throttled);
      time.elapse(const Duration(milliseconds: 1));
      app.edited.say('three');
      time.flushMicrotasks();
      expect(app.calls, hasLength(2));
    });
  });
  test(
    'delay respects queue bounds, cancellation and conditions at execution',
    () {
      _timed((app, time) {
        const wait = Duration(seconds: 1);
        app.links.add(
          app.reaction('save').delay(wait).mode(RunMode.queue, queueLimit: 1),
        );
        app.edited.say('a');
        app.edited.say('b');
        app.edited.say('c');
        time.flushMicrotasks();
        final saving = app.links.status('save')!;
        expect(saving.running, isTrue);
        expect(saving.queued, 1);
        expect(saving.skip, SkipReason.full);
        app.setting.set(false);
        time.elapse(wait);
        expect(app.calls, isEmpty);
        expect(app.links.status('save')!.running, isTrue);
        app.links.disable('save');
        app.setting.set(true);
        time.elapse(wait);
        expect(app.calls, isEmpty);
        app.links.enable('save');
        app.edited.say('d');
        time.elapse(wait);
        expect(app.calls, hasLength(1));
      });
    },
  );
  test(
    'holdFor fires once per continuous match, retaining the newest cause',
    () {
      _timed((app, time) {
        const wait = Duration(seconds: 2);
        app.links.add(
          Rule.changes(
            house,
            level,
            id: 'high',
          ).when((v) => v >= 10).holdFor(wait).send(house, _Save.now),
        );
        time.flushMicrotasks();
        app.b.level.set(11);
        time.elapse(const Duration(seconds: 1));
        expect(app.links.status('high')!.pending, isTrue);
        app.b.level.set(1);
        time.elapse(wait);
        expect(app.calls, isEmpty);
        app.b.level.set(10);
        time.elapse(const Duration(seconds: 1));
        app.b.level.set(12, cause: const Cause(house, conversation: 'last'));
        time.elapse(const Duration(seconds: 1));
        expect(app.calls.single.conversation, 'last');
        app.b.level.set(13);
        time.elapse(wait);
        expect(app.calls, hasLength(1));
        app.b.level.set(0);
        app.b.level.set(10);
        time.elapse(wait);
        expect(app.calls, hasLength(2));
      });
    },
  );
  test(
    'disabling one rule leaves a sibling timer intact and drops pending work',
    () {
      _timed((app, time) {
        const wait = Duration(seconds: 1);
        app.links.install([
          app.reaction('one').debounce(wait),
          app.reaction('two').debounce(wait),
        ]);
        app.edited.say('a');
        time.flushMicrotasks();
        expect(app.links.status('one')!.pending, isTrue);
        app.links.disable('one');
        time.elapse(wait);
        expect(app.calls, hasLength(1));
        expect(app.links.status('two')!.last, RuleOutcome.completed);
        expect(() => app.links.add(app.reaction('two')), throwsArgumentError);
        expect(() => app.reaction('bad').holdFor(wait), throwsStateError);
        expect(
          () => app.reaction('bad').delay(Duration.zero),
          throwsArgumentError,
        );
      });
    },
  );
  test('disabled JSON button can be enabled, inspected and removed', () async {
    final app = _App();
    addTearDown(app.b.dispose);
    final links = app.links;
    await links.load([
      {
        'id': 'save',
        'enabled': false,
        'when': {
          'button': {'label': 'Save'},
        },
        'do': {'call': 'house/st.save'},
      },
    ]);
    expect(links.status('save')!.enabled, isFalse);
    links.enable('save');
    expect(links.buttons().single['id'], 'save');
    expect(await links.press('save'), isNull);
    expect(app.calls, hasLength(1));
    links.disable('save');
    expect(links.buttons(), isEmpty);
    links.enable('save');
    expect(links.uses(_Save.now), hasLength(1));
    links.remove('save');
    expect(await links.press('save'), isNotNull);
  });
}
