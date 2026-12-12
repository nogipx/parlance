# Status and errors

A status describes the word when you check it. The call outcome tells you what happened when you tried. Permissions and availability can change between the two.

## Before a call

Read `lamp.status(LampCommand.setPower)` or subscribe to `lamp.statusChanges(LampCommand.setPower)`.

| Status | What to check |
| --- | --- |
| `WordReady` | You can attempt the command. A guard may still refuse it. |
| `WordMissing` | Verify the target and that its owner is attached. |
| `WordNotPermitted` | Check the publisher’s policy and the caller’s grants. |
| `WordUnavailable` | Show the reason and wait for an availability change. |
| `WordMismatch` | [Compare the generated contract with the published word](mismatches.md). |

## After a call

Generated methods return the declared value on success. A void command completes normally. Catch `CallNotDone` to inspect an unsuccessful result.

```dart
try {
  await lamp.setPower(enabled: true);
} on CallNotDone catch (error) {
  print(error.result.why);
  rethrow;
}
```

| Result | Meaning |
| --- | --- |
| `CallDone` | The handler completed successfully. |
| `CallRefused` | Admission failed. Inspect the reason before changing the request. |
| `CallFailed` | The operation failed. The handler may have thrown or returned an invalid answer. Check for effects before retrying. |
| `CallTimedOut` | The caller stopped waiting. The work may finish later. |
| `CallCancelled` | The caller cancelled. Check whether work already started. |
| `CallLost` | The reply was lost. Execution is uncertain. |

For `Refusal.invalidParams`, [see how the registry validates parameters](validation.md).

## Decide whether to retry

Setting power to a chosen value is easier to reconcile than toggling it. Read the actual state once the participant is synchronized. For a non-repeatable operation, use a durable domain request ID and check the owner’s record.

For tools accepting an explicit command ID, reuse the original ID, caller, address and arguments within the host’s deduplication window. Reusing a retained ID with different arguments or a different command can return `Refusal.idConflict`. Access is checked again. A host restart, expiry or eviction ends that protection. Queries run again on every request. The generated lamp command exposes cancellation but no retry ID. Calling the method again issues a new request.
