# Host access policy and unexpected-dependency diagnostics

Approved implementation contract. Host.setAccess(address:, access:) installs an
immutable field-wise override for an exact WordAddress. Host.clearAccess restores
the declared policy. Precedence: host field override, annotation, participant
default, existing implicit access. Selector maps replace as a whole. Null inherits;
an empty Callers denies everyone. Commands, queries and input streams use callers;
states, facts and server streams use readers. Only the host mutates policies.
Overrides may precede publication, survive re-publication/reconnect of the same
target, and end with their host or explicit clearing.

## What a guest may use

`Host.setParticipantAccess` limits one whole principal (including its owners) to
specific foreign publications. Install the policy before creating or serving a
third-party participant to apply it to the initial snapshot and the first call.

```dart
const guest = Principal('plugin', 'quick-note');
const notebook = Principal('module', 'notebook');
host.setParticipantAccess(guest, allowed: {
  WordAddress(notebook, NotesCommand.add.name): WordRole.command,
});
host.serve(guest, endpoint);
```

The guest can call this notebook's `notes.add` if its publisher allows the
call. Reading or watching a state, receiving a fact (including recent facts),
asking a query and opening a stream each require the corresponding address and
word role. Publishing another word, or replacing a command with a query at the
same address, grants no additional access. Catalogs still show denied words.
The participant's own publications remain subject to their publisher policies.

An empty map denies all foreign publications. Calling the setter again replaces
the list, and `clearParticipantAccess` restores publisher-only checks. The host
keeps the policy across reconnects. Existing readers and streams follow the
revocation behavior below. A call whose handler has started may finish.

## Effective word policies

Declarations and owner handles remain unchanged. Effective descriptors, statuses,
discovery, MCP and RPC catalogs all reflect host policy. ACL changes are catalog
changes, not schema changes. New requests and retries check current ACL. Successful
retry identity is retained even while denied. Admission is rechecked after awaits
before a handler starts; started calls finish normally.

State/fact subscriptions retain their desired words while access is denied, stop
delivery, and resume when granted. States refresh from current values. A resumed
fact subscription receives only events committed after that reader regained access
to the fact. On reconnect, each state the reader regained is replaced with its
current value or full set of keys. Retained events for continuously permitted
words still arrive in order while the replay window covers the cursor. An
explicit `recent()` read uses the reader's current permission to fetch history.
Revoked state values are removed from remote mirrors. Queued undelivered
items are checked again. Per-address accessRevisions travel with the catalog so
queued state snapshots and facts can be rejected even after a rapid revoke/regrant.
Normal initial values and updates retain their delivery semantics. Active data streams close with notPermitted when revoked.

The host bounds its history of access changes with `HostLimits.retainTicks` and
`retainBytes`. Once either access history or data history no longer covers the
requested interval, the feed sends a current snapshot. It reports `factsLost`
when the client may have missed events. Disposing the last participant of a
principal releases its live revision table. Its configured policy persists until
the host calls `clearParticipantAccess`.

Access.warn permits an interaction and records an AccessWarning with caller, word,
operation, time, optional ID and cause. Commands/queries warn on invocation, streams
on opening, states/facts on actual reads or subscription admission. Status/catalog/
discovery are silent; delivered elements do not warn individually. Host tools can
observe registry.accessWarnings; LogScope records warnings, with development-only
diagnostics when no logger is configured. Arguments and payloads are not recorded.
