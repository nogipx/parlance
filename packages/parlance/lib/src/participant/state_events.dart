import 'dart:async';

import '../registry/messages.dart';
import '../registry/shapes.dart';
import 'participant.dart';

/// Capture each committed value and its own cause together. Read the current
/// value only at subscription and on a reset. A policy change invalidates
/// events already queued for a paused listener.
Stream<StateEvent<T>> observeState<T>(
  IRawParticipant participant,
  String state,
  Shape<T> shape,
  String? key, {
  required int Function() sequence,
  required Future<void> Function() Function(
    void Function(Tick?) add,
    void Function() close,
  )
  subscribe,
}) {
  const absent = Object();
  return Stream<(int, StateEvent<T>)>.multi((out) {
    var after = sequence();
    var revision = participant.accessRevision(state);
    bool allowed() =>
        participant.synced && participant.status(state) is WordReady;
    void snapshot() {
      after = sequence();
      revision = participant.accessRevision(state);
      final value = allowed()
          ? participant.readAs(state, shape, key: key)
          : null;
      out.add((revision, (value: value, id: null, cause: null)));
    }

    final subscription = subscribe((tick) {
      if (tick == null || revision != participant.accessRevision(state)) {
        snapshot();
        return;
      }
      for (final change in tick.changes) {
        if (change.state != state ||
            change.key != key ||
            change.seq <= after ||
            !allowed()) {
          continue;
        }
        final native = keptValueOf(change, shape, absent);
        final value = change.removed
            ? null
            : identical(native, absent)
            ? decodeKnown(shape, change.value, out.addError)
            : native as T?;
        out.add((revision, (value: value, id: change.id, cause: change.cause)));
      }
    }, out.close);
    out.onCancel = subscription;
    snapshot();
  }).where((e) => e.$1 == participant.accessRevision(state)).map((e) => e.$2);
}
