# parlance

A language the parts of an app speak to each other in: states, commands,
queries, facts and data streams, who may say what, why each thing happened, and a journal
of it all.

Read the [documentation](https://nogipx.github.io/parlance/), try the
[playground](https://nogipx.github.io/parlance/playground.html) or
[build Field Notes](https://nogipx.github.io/parlance/fieldnotes.html).
See the [website README](website/README.md) to run the site locally.

| Package | What it is |
|---|---|
| `packages/parlance` | The language: the registry, participants and owners, remote sessions. Its contract is `packages/parlance/skills/parlance-core`. |
| `packages/parlance_generator` | Typed words from a vocabulary written once. |
| `packages/parlance_links` | Typed Dart reactions and JSON rules run with a participant’s permissions. |
| `packages/parlance_journal` | Bounded diagnostic snapshots, ordered batch delivery and native JSONL recording. |
| `packages/parlance_mcp` | Connect agents to running hosts and their logs. |
| `apps/parlance_console` | Live host inspection and logs on macOS, plus journal playback on macOS and web. |
| `examples/guests` | A host and two widlet guests: each guest a participant of the host's registry, one using the other's words and the host's, typed, through their words packages. |

Run `fvm flutter pub get` here, then `fvm dart test` in a Dart package or
`fvm flutter test` in Field Notes or Parlance Console.
