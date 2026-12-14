# Changelog

## 0.3.1

- Require parlance 0.4.4 so large state replacements reach active recorders without exhausting the paused listener budget.
- Support selective payload capture with the synchronous writer. Existing synchronous recordings keep their previous defaults.
- Add portable bounded snapshots and ordered batch delivery with capture policies, application context and loss counters.
- Add an optional native isolate writer with daily rotation and a disk budget.

## 0.3.0

- Require parlance 0.4.0 after removal of legacy runtime APIs and protocol modes.

## 0.2.0

- Read diagnostic decisions and stream lifecycle, distinguish omitted values, and scope historical IDs by epoch.
- Report malformed input and sequence gaps across files; expose bounded state history and explicit capture coverage.
- Serialize metadata-only recordings before native value encoding; flush after quiet periods and cancel flush timers on close.

- Require parlance 0.3.0.

- Require rpc_dart 7.2.0.

- Record and filter canonical target/word addresses and instance-scoped message IDs from the new participant API; retain the existing journal record format.

## 0.1.1

- Support parlance 0.2.0.

## 0.1.0

- First published release: reads a registry's journal (JSON lines, a file a
  day) back as conversations, traces and links.
