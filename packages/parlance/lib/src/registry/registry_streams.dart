part of 'registry.dart';

/// Provides the source for one data subscription.
typedef StreamHandler = Stream<Object?> Function(StreamCall call);

/// A stream opening, including its caller and immutable parameters.
final class StreamCall {
  /// The library's opening context, also used by remote owners.
  StreamCall(
    this.id,
    this.word,
    Kept params,
    this.cause,
    this.expired, {
    this.itemShape,
    this.traceparent,
    this.input,
    this.inputShape,
    this.kind = 'serverStream',
  }) : _params = params;

  /// The identity of this subscription, never reused for retries.
  final String id;

  /// Its stream word.
  final String word;

  /// Who opened it and what the opening follows from.
  final Cause cause;

  /// Cancelled when this subscription ends.
  final CancellationToken expired;

  /// Trace context of the semantic operation, never of individual elements.
  final String? traceparent;

  final Kept _params;

  /// Its atomic word kind.
  final String kind;

  /// The representation its handler returns; null means JSON.
  final Shape<Object?>? itemShape;

  /// Admitted input sequence; completion only closes the input direction.
  final Stream<Object?>? input;

  /// Representation of input elements; null means JSON.
  final Shape<Object?>? inputShape;

  /// Its parameters as JSON.
  Map<String, Object?> get params => _params.json! as Map<String, Object?>;

  /// Parameters kept as typed values locally, decoded at a connection edge.
  T paramsAs<T>(Shape<T> shape) => _params.asShape(shape);

  /// Who opened it.
  Principal get by => cause.by;

  /// Reads each input in the owner's declared representation.
  Stream<T> inputAs<T>(Shape<T> shape) => input!.map(
    (v) => identical(inputShape, shape) ? v as T : shape.fromJson(v),
  );
}

final class _StreamEntry {
  _StreamEntry(
    this.descriptor,
    this.handler,
    this.whyNot,
    this.params,
    this.item,
    this.input,
  );
  final DataStreamDescriptor descriptor;
  final StreamHandler handler;
  final WhyNot? whyNot;
  final Shape<Object?> params;
  final Shape<Object?> item;
  final Shape<Object?>? input;
  final Set<StreamLease> open = {};

  Stream<Object?> bindInput(
    Stream<Object?> source,
    Shape<Object?>? sourceShape,
    StreamLease lease,
    StreamLimits limits,
    DataStreamStats stats,
    int Function(int) checkWeight,
  ) {
    // Admission has verified that this word accepts input.
    final target = input!;
    Object? convert(Object? value) {
      try {
        if (sourceShape == null || identical(sourceShape, target)) {
          return target.check(value);
        }
        return target.check(target.fromJson(sourceShape.toJson(value)));
      } on Object catch (error) {
        throw StreamFailure(StreamFailureCode.invalidArgument, '$error');
      }
    }

    return lease.bindInput(
      () => source.map(convert),
      limits: limits,
      stats: stats,
      weigh: (value) => checkWeight(jsonWeight(target.toJson(value))),
    );
  }

  Stream<T> serve<T>(StreamCall call, Shape<T> itemShape) {
    final singleResult = call.kind == 'clientStream';
    var hasResult = false;
    final result = handler(call).map((value) {
      try {
        if (singleResult) {
          if (hasResult) {
            throw const StreamFailure(
              StreamFailureCode.invalidArgument,
              'a client stream returns exactly one result',
            );
          }
          hasResult = true;
        }
        final checked = item.check(value);
        if (identical(itemShape, item)) return checked as T;
        return itemShape.fromJson(item.toJson(checked));
      } on Object catch (e) {
        throw StreamFailure(StreamFailureCode.invalidArgument, '$e');
      }
    });
    if (!singleResult) return result;
    return result.transform(
      StreamTransformer.fromHandlers(
        handleDone: (sink) {
          if (!hasResult) {
            sink.addError(
              const StreamFailure(
                StreamFailureCode.invalidArgument,
                'a client stream ended without its result',
              ),
            );
          }
          sink.close();
        },
      ),
    );
  }
}

/// The library's definitions and subscriptions for data streams.
extension RegistryStreams on Registry {
  /// Ends subscriptions before removing remote words, preserving the reason
  /// that their owner disappeared (connection loss versus withdrawal).
  void endTargetStreams(Iterable<String> names, StreamFailure failure) {
    for (final name in names) {
      for (final lease in [...?_streams[name]?.open]) {
        lease.end(failure);
      }
    }
  }

  /// Defines a data stream. Removing it terminates all active subscriptions.
  IHandle defineStream(
    DataStreamDescriptor d,
    StreamHandler handler, {
    WhyNot? whyNot,
    Shape<Object?>? params,
    Shape<Object?>? item,
    Shape<Object?>? input,
  }) {
    _checkFree(d.name);
    _checkKnown(d);
    _checkAccess(d);
    _streams[d.name] = _StreamEntry(
      d,
      handler,
      whyNot,
      params != null && params.keptAsIs ? params : JsonValue(d.params),
      item != null && item.keptAsIs ? item : JsonValue(d.type),
      d.input == null
          ? null
          : (input != null && input.keptAsIs ? input : JsonValue(d.input!)),
    );
    _announce(DescriptorAdded(d));
    return Disposer(() => _undefine(d.name));
  }

  (_StreamEntry, Kept) _admitStream(
    String name,
    Kept params,
    Principal by, {
    required String kind,
    required bool hasInput,
  }) {
    final entry = _streams[name];
    if (entry == null) throw StreamFailure(StreamFailureCode.missing, name);
    if (entry.descriptor.kind != kind || (entry.input != null) != hasInput) {
      throw const StreamFailure(
        StreamFailureCode.invalidArgument,
        'the stream word has a different interaction type',
      );
    }
    if (!mayRead(by, name)) {
      throw StreamFailure(
        StreamFailureCode.notPermitted,
        '$by may not subscribe to $name',
      );
    }
    if (entry.whyNot?.call() case final why?) {
      throw StreamFailure(StreamFailureCode.unavailable, why);
    }
    Kept admitted;
    try {
      admitted = _admitParams(entry.params, params);
    } on Object catch (e) {
      throw StreamFailure(StreamFailureCode.invalidArgument, '$e');
    }
    // Availability and serializers are user code: they may withdraw an owner.
    if (_disposing || !identical(_streams[name], entry)) {
      throw const StreamFailure(
        StreamFailureCode.unavailable,
        'the stream owner was withdrawn during admission',
      );
    }
    if (!mayRead(by, name)) {
      throw StreamFailure(
        StreamFailureCode.notPermitted,
        '$by may not use $name',
      );
    }
    return (entry, admitted);
  }

  IHandle _reserveStream(
    _StreamEntry entry,
    StreamLease lease,
    _StreamObservation observation,
    Principal reader,
    int? limit,
  ) {
    final active = _streamReaders.putIfAbsent(reader, () => {});
    if (limit != null && active.length >= limit) {
      if (active.isEmpty) _streamReaders.remove(reader);
      throw const StreamFailure(
        StreamFailureCode.resourceExhausted,
        'too many active stream subscriptions',
      );
    }
    active.add(observation);
    entry.open.add(lease);
    return Disposer(() {
      active.remove(observation);
      if (active.isEmpty && identical(_streamReaders[reader], active)) {
        _streamReaders.remove(reader);
      }
      entry.open.remove(lease);
    });
  }

  /// Opens one lazy stream. Elements are neither retained nor committed.
  Stream<T> openStream<T>(
    String name,
    Kept params,
    Shape<T> itemShape, {
    required Principal by,
    Stream<Object?>? input,
    Shape<Object?>? inputShape,
    String kind = 'serverStream',
    Cause? cause,
    CancellationToken? cancel,
    StreamLimits? limits,
    StreamLease? lifetime,
    void Function()? onClosed,
  }) {
    final bounds = this.limits.streams.restrict(
      limits ?? StreamLimits.unbounded,
    );
    final policy = this.limits.streamPolicy;
    final outputBounds = bounds.restrict(
      policy?.call(by.whole, name, input: false) ?? StreamLimits.unbounded,
    );
    final inputBounds = input == null
        ? bounds
        : bounds.restrict(
            policy?.call(by.whole, name, input: true) ?? StreamLimits.unbounded,
          );
    final budgetBytes = this.limits.participantBufferBytes;
    // The bridge updates pendingBytes synchronously after weighing each item.
    // Read only this caller's live queues, including the opposite direction.
    int checkWeight(int weight) {
      if (budgetBytes == null) return weight;
      var remaining = budgetBytes - weight;
      for (final stream
          in _streamReaders[by.whole] ?? const <_StreamObservation>{}) {
        remaining -= stream.input.pendingBytes + stream.output.pendingBytes;
      }
      if (remaining < 0) {
        throw const StreamFailure(
          StreamFailureCode.resourceExhausted,
          'participant stream buffer limit exceeded',
        );
      }
      return weight;
    }

    final lease = lifetime ?? StreamLease();
    IHandle? reservation;
    IHandle? cancelled;
    IHandle? use;
    _StreamObservation? observation;
    final inputStats = DataStreamStats();
    final outputStats = DataStreamStats();
    final id = newId();
    return boundedStream<T>(
      () {
        if (cancel?.isCancelled ?? false) {
          throw const StreamFailure(
            StreamFailureCode.cancelled,
            'the subscription was cancelled',
          );
        }
        refuseInQuery('open stream $name');
        if (_disposing) {
          throw const StreamFailure(
            StreamFailureCode.unavailable,
            'the host ended',
          );
        }
        final current = _StreamObservation(
          this,
          id,
          name,
          kind,
          _inConversation(cause ?? Cause(by)),
          input: inputStats,
          output: outputStats,
        );
        observation = current;
        final (found, admitted) = _admitStream(
          name,
          params,
          by,
          kind: kind,
          hasInput: input != null,
        );
        reservation = _reserveStream(
          found,
          lease,
          current,
          by.whole,
          outputBounds.restrict(inputBounds).subscriptions,
        );
        cancelled = cancel?.onCancel(lease.token.cancel);
        if (lease.token.isCancelled) throw lease.failure;
        _streamLeases[id] = lease;
        _warnAccess(
          name,
          by,
          AccessOperation.openStream,
          id: id,
          cause: current.cause,
        );
        usedBy(name, by);
        use = _uses.listening(name, by);
        _converse(id, name, current.cause);
        current.open();
        if (lease.token.isCancelled) throw lease.failure;
        final call = StreamCall(
          id,
          found.descriptor.name,
          admitted,
          current.cause,
          lease.token,
          traceparent: current.span.traceparent,
          itemShape: found.item,
          kind: kind,
          inputShape: found.input,
          input: input == null
              ? null
              : found.bindInput(
                  input,
                  inputShape,
                  lease,
                  inputBounds,
                  inputStats,
                  checkWeight,
                ),
        );
        return found.serve(call, itemShape);
      },
      limits: outputBounds,
      stats: outputStats,
      pauseSource: true,
      weigh: (x) => checkWeight(jsonWeight(itemShape.toJson(x))),
      cancel: lease.token,
      cancelFailure: () => lease.failure,
      onClosed: (items, bytes, error) {
        cancelled?.dispose();
        if (reservation != null) {
          _streamLeases.remove(id);
          reservation?.dispose();
          reservation = null;
        }
        use?.dispose();
        use = null;
        lease.token.cancel();
        observation?.close(error);
        observation = null;
        onClosed?.call();
      },
    );
  }
}
