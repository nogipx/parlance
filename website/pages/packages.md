# Packages and API

Start with the runtime and generator. Add tools when a host needs recording, automation or inspection.

## Core libraries

| Import from parlance | Purpose |
| --- | --- |
| [schema.dart](https://pub.dev/documentation/parlance/latest/schema/) | Vocabulary declarations, owners, clients and result types |
| [app.dart](https://pub.dev/documentation/parlance/latest/app/) | Host, participant registration, grants, sessions and schema exports |
| [testing.dart](https://pub.dev/documentation/parlance/latest/testing/) | TestHost, stand-ins and observations |
| [tools.dart](https://pub.dev/documentation/parlance/latest/tools/) | Registry inspection and dynamic interactions |

The release-line compatibility policy covers schema and app. Before 1.0, a new minor release may break the API. Isolate tools and testing imports from shared application contracts. The API links above follow the latest published package.

## Companion packages

- [parlance_generator](https://pub.dev/packages/parlance_generator) generates typed Dart parts using build_runner.
- [parlance_links](https://pub.dev/packages/parlance_links) runs [typed Dart reactions](automation.md) and JSON rules with a participant’s permissions.
- [parlance_journal](https://pub.dev/packages/parlance_journal) captures [recent context](diagnostics.md), delivers batches on VM and web, and records native JSONL files.
- [parlance_mcp](https://pub.dev/packages/parlance_mcp) exposes inspection tools to agents.
- [Parlance Console](https://github.com/nogipx/parlance/tree/main/apps/parlance_console) inspects hosts and opens journal recordings.

## Source and contracts

Read the [release notes](https://github.com/nogipx/parlance/blob/main/packages/parlance/CHANGELOG.md) before upgrading. The [core skill and detailed contracts](https://github.com/nogipx/parlance/tree/main/packages/parlance/skills/parlance-core) cover ownership, wire behavior, compatibility and diagnostics. The [guest example](https://github.com/nogipx/parlance/tree/main/examples/guests) shows independent modules sharing vocabulary packages.
