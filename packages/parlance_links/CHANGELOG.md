# Changelog

## 0.4.0

- Install typed reactions to facts and state changes with generated command parameters, filters and debounce.
- Add a latest-pending execution mode and report skipped events with `onSkip`.
- Check JSON mappings against available descriptors, reject empty action lists and isolate unreadable conditions.
- Read committed state events directly with Parlance 0.4.3. Apply the conversation budget even on light hosts.
- Add typed state conditions, throttle, hold and delay policies.
- Manage rules independently and inspect dependencies, activity and outcomes.
- Breaking for exhaustive switches on `RunMode`. Include `latest` alongside `single` and `queue`.

## 0.3.0

- Require parlance 0.4.0; link references resolve exact word addresses without aliases.

## 0.2.0

- Require parlance 0.3.0.

- Breaking: link state/fact/call references require canonical target/word addresses. Button state and press command addresses include their publishing principal.

## 0.1.1

- Support parlance 0.2.0.

## 0.1.0

- First published release: reactions written as data — when something happens,
  if something holds, call commands — run by the participant that owns them.
