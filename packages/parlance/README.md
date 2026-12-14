# parlance

**A shared language for the parts of an app that should not know each other.**

A screen, a heating module, a plugin, a phone on the network, an AI agent. Keeping such parts apart is nothing new: interfaces, dependency injection, an event bus. But each of those draws the line its own way, pair by pair, and leaves the rest to every team: who owns a value, who may change it, why it changed, how a part outside the process joins in.

parlance draws the line once, as a language. Each part uses a common vocabulary and an explicit target principal, and ownership, rights and causes come with the language rather than with each pair. *Parlance* is the way of speaking used in a particular place; here, the place is your app.

## Targets

A word is addressed by its exact target and portable name:
`module/work/notes.add` and `module/personal/notes.add` are independent operations.
Both instances can use the same vocabulary with different implementations. One principal may own
several vocabularies; one `(principal, vocabulary)` has one active owner.

```dart
final client = IHouseClient(participant: viewer, target: houseTarget);
// Inside an owner, resolve its calling participant after attachment:
final dependency = IHouseClient.of(owner: this, target: houseTarget);
```

`participant` is who calls; `target` is the chosen receiver. Clients can be
bound before the target appears. A missing target is reported as missing;
there is no automatic fallback or broadcast. `participant.targets(vocabulary:
HouseVocabulary.name)` discovers actual publications; `targetChanges` observes them.
Each `WordTarget` groups its words in `vocabularies` (`PublishedVocabulary.name`
and `.words`). Search for a portable word with
`participant.targets(word: HouseCommand.setLight.name)`.
The generator exposes `HouseVocabulary.name`, `.words` and `.definition`; hosts
grant `.definition`, while discovery takes names.
Discovery reports permissions and availability for each published word; typed
clients check their own contract, and the application selects its dependency.

Raw tools use `WordAddress(target, 'house.light').toString()`. Catalog entries,
subscriptions, events, streams, diagnostics and the journal use that same full
address. `module` and `module/work` are separate targets; the existing `module`
ACL selector still covers both. Remote participants use wire protocol 2 and
require every current protocol feature. Other majors and incomplete peers are
refused on join and rejoin.

## Runtime access

Annotations declare the initial policy. The host can override one exact word
without recreating its owner or losing its state:

```dart
final address = WordAddress(houseTarget, HouseCommand.setLight.name);
host.setAccess(
  address: address,
  access: WordAccess(callers: Callers.only(['resident'])),
);
host.clearAccess(address: address); // restore the declared policy
```

A non-null override replaces the whole selector map; null inherits the declaration.
Overrides can precede publication and survive reconnect of the same target.
Revocation updates statuses and discovery, clears inaccessible mirror values and
stops active data streams. State/fact listeners keep their desired subscription;
regrant refreshes states and resumes facts from the new grant. On reconnect,
continuously permitted facts can replay within the retention window. An explicit
`recent(n)` read checks current access. By default the host retains up to 100
facts per address, subject to its byte budget. `HostLimits.light` retains none.

Use `host.setParticipantAccess(who, allowed: ...)` before registration to
restrict a principal and its owners to exact foreign addresses and roles.
The publisher must also allow access. An empty map denies all foreign words.
See the [access guide](https://github.com/nogipx/parlance/blob/main/website/pages/access.md)
for reserved identities and registration authority.

Access.warn permits an interaction and reports an unexpected dependency to the
developer through logs and host.registry.accessWarnings. It does not request user
confirmation. Inspection is silent; stream elements do not warn individually.
See [the runnable example](example/access.dart).

## The words

A vocabulary is made of **words**: a name and a type. There are seven kinds, like parts of speech:

| Kind | Means | Example | You |
| --- | --- | --- | --- |
| **state** | what is so now | `house.heat`, `house.light` | read and watch it; only its owner writes it |
| **command** | a request to do something | `house.set_light`, `house.lock` | call it; exactly one handler answers |
| **query** | a question that changes nothing | `orders.page`, `catalog.search` | ask it, again if need be; nothing of it is kept |
| **fact** | what happened | `house.rang`, `house.motion` | hear it; live delivery with bounded recent history |
| **serverStream** | parameters → output sequence | `sensor.samples` | consume until it ends or you cancel |
| **clientStream** | input sequence → result | `documents.save` | send input, await completion |
| **bidiStream** | input sequence ↔ output sequence | `documents.preview` | send and receive within one operation |

A **query** computes an answer from its arguments. The registry rejects Parlance writes, fact publication and command calls from a query handler. Keep external effects such as database writes out of the handler too.

| | command | query |
| --- | --- | --- |
| does | changes something: writes, says, calls | only answers |
| asked again with its id | reuses a retained result for the same caller and arguments if access still permits it | runs again |
| call record (journal, `explain`) | subject to retention limits | no command record |
| who may, by default | must be said | as who may read |
| to an agent | an action | safe to ask |
| a write, a fact, a command from its handler | done | refused by the registry |
| in Dart | `ICommandWord`, `.call(params)` | `IQueryWord`, `.ask(params)` |

A **keyed state** holds one value per ID under a stable word: `house.light`
has a value for each room. Owners set and remove keys explicitly; clients read
and watch individual keys or the whole state. Domain entity lists, labels and
metadata are ordinary states or queries. Owners validate ID existence in their
handlers; static alternatives use enums.

Many consumers of one value that changes: a state. One asker's answer to its own params: a query. Anything that changes the world: a command.

### Large values and retention

Keep the current selection or a document revision in state. Use an indexed
query for a screenful of rows and a data stream for a long transfer. Stream
items bypass replay history, command deduplication and the journal.

```dart
final host = Host(limits: HostLimits(
  historyBytes: 16 << 20,
  dedupBytes: 8 << 20,
  retainWord: (word) => word != 'house/clip.preview',
));
```

These byte settings show the defaults. Set either to `null` to remove that
aggregate ceiling. The per-store limits still apply. The numbers estimate
retained values. They exclude live state, in-flight work, ID metadata and
transport queues. A fact referenced in both replay and recent history counts
towards both. Tools can inspect `registry.retainedHistoryBytes` and
`registry.retainedDedupBytes`.

- History evicts oldest entries across replay, permissions, recent facts,
  completed calls and diagnostics. A word excluded by the pure predicate
  still reaches live subscribers. Its entire batch creates a replay gap.
  Clients behind that gap resume with a snapshot.
- Explicit command IDs have a separate retry budget, even with
  `HostLimits.light`. If parameters cannot fit, the host refuses the call
  before dispatch. If a reply is evicted, the caller still gets the initial
  result. Further attempts with that ID receive `Refusal.unavailable` until
  ID expiry or count eviction. Reconcile the operation before retrying with
  a new ID. Applications requiring durable idempotency must store it themselves.
- Recording is independent of host retention. Attach a recorder from
  [parlance_journal](https://pub.dev/packages/parlance_journal) before the
  operation. Use `MemoryJournal` for recent context, `BatchJournal` for an
  application sink on any platform, or `AsyncJournalWriter` for native files.
  These omit payloads by default. The synchronous `JournalWriter` records
  values by default. Pass `payloads: false` for metadata only.

### Data streams

A **serverStream** is a lazy `Stream<T>` provided by its owner on each subscription.
The owner decides whether to share a source or create separate work. It may be
finite or continuous; Parlance keeps no last element or history, and does not
retry after a connection loss. Errors are terminal `StreamFailure`s with stable
codes. Cancellation reaches the source subscription; paused consumers have a
bounded queue and overflow fails explicitly. `HostLimits.streams` and
`SessionLimits.streams` configure `StreamLimits` (subscription count, pending
items/bytes and element size). Reopening can repeat work and cost.

The host can cap the combined weight of pending input and output queues
per caller with `HostLimits(participantBufferBytes: 4 << 20)`. This optional
budget applies to the host registry. It excludes transport buffers, application
objects and already delivered elements. Cancellation releases outstanding charges.
Use `streamPolicy: (caller, word, {required input}) => ...` to return a stricter
`StreamLimits` for one operation or null to inherit. Input flows from the
caller to the owner. The host and session ceilings always apply. Keep this
callback pure. Weights estimate JSON size, not actual bytes on the network.

Client and bidi streams take one required positional `Stream<T>` plus named
parameters. They use `callers`; server streams use `readers`. A client stream
starts on invocation and returns `Future<R>` (or `Future<void>`); server and
bidi streams start on listening. Input completion leaves output open; errors,
cancellation or final output completion end the whole operation. The three
kinds are distinct in schemas and compatibility checks, with no direction flag.
See the runnable [document example](example/streams.dart).

Host tools (`package:parlance/tools.dart`) can inspect
`host.registry.activeStreams` and subscribe to `host.registry.streamEvents`.
Immutable snapshots show the caller, cause, kind, elapsed time, separate
input/output counts, queue sizes and pause/half-close flags. Lifecycle events
distinguish completion, cancellation, failure and rejected admission. Diagnostics
retain no payloads or history; each event listener has a bounded queue. With a
host logger, each admitted operation also has a span in the existing causal
trace, without logging parameters or element contents. Byte counts are estimates
of JSON size, rather than transport traffic.

```dart
@Vocabulary('sensor')
abstract class Sensor {
  @ServerStreamWord('samples')
  Stream<int> samples({required String device});
}
```

The generated owner implements `samples`, returning its own `Stream<int>`.
The client uses `client.samples(device: 'outdoor').listen(...)` and cancels the
returned subscription, or supplies `cancel: token`. The source starts on
`listen`, after access and parameter checks. Binary media and agent consumption
through MCP are separate features. The complete contract is
[stream words](skills/parlance-core/references/streams.md).

Every word has an **owner**, the part that defined it. Nobody changes someone else's state: you ask its owner with a command, and the owner decides what to write. A command says nothing of which states its handler writes; what it wrote is told after, by causes.

Around the words:

- **Who speaks.** Every write and call is made by a principal (`resident/ann`, `module/visit`, `guest/bob`), and every command says who may call it. A refusal says why: not permitted, unavailable now, denied by a guard.
- **Why it is so.** Every change carries its cause: who acted and the call it answered. The same causes make the traces: with a log, every call is a span, the calls it led to its children, across the network too. For a keyed light on target `home`, use `host.registry.explain('home/house.light', key: 'kitchen')` with `HostRegistry` from `package:parlance/tools.dart`. The retained trail can show which call led to the write.
- **Words are a public API.** Renaming a word breaks its callers. Use an explicit word version for a new contract; there are no old-name aliases.

## One way, small or large

| Piece | Library | What it is |
| --- | --- | --- |
| words | `schema.dart` | A vocabulary written once as an abstract class (`@Vocabulary`); the generator makes its typed words, the base of its owner and its client. What an owner and a part that uses the words see. |
| a host | `app.dart` | What `main` does: a `Host` makes the participants of the app's parts and serves them across connections; another process joins with `Host.join`. `HostLimits.light` disables retained ticks and recent facts while keeping command deduplication. |
| a test | `testing.dart` | `TestHost`: a `Host` for a test, stand-ins for the modules it leaves out, what happened read back. |
| tools | `tools.dart` | The registry underneath, for tools: a journal, an inspector, a host of guests in another language. Not frozen. |
| agents | the package `parlance_mcp` and its binary `parlance-mcp` | Curated MCP tools, so an AI agent speaks the vocabulary too. |

An owner and the parts that use its words do not know where they run: in the host's process and across a connection they are given the same `IParticipant`.

## In short

One way for every part to say what it has, what it can be asked and what happened to it, whether it sits in the same process, across the network or in an agent, and one record of who asked, whether they were allowed, and why the world is as it is now.

- A whole host in miniature: [`example/`](example/) (`dart run example/main.dart`).
- The contract the code follows, section by section: [`skills/parlance-core/references/`](skills/parlance-core/references/).
