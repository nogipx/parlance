# Parlance Console

Double-click **parlance_console.app** in Finder. Console starts the collector or connects to one that is already running. Devices send diagnostics to `ws://127.0.0.1:9500`. Agents connect using Streamable HTTP at `http://127.0.0.1:9501/mcp` with an `Authorization: Bearer <token>` header. The first launch creates the token in `~/.parlance/mcp-token` with owner-only permissions. The HTTP endpoint is local to the Mac even when Wi-Fi is enabled. Closing the window stops a collector that this instance started.

To build and open the macOS app from this checkout:

```sh
"./Parlance Console.command"
```

The script uses the workspace Flutter SDK through FVM. The built app can be moved to Applications and opened there.

Open **Wi-Fi**, enable **Accept devices over Wi-Fi**, then copy the address for your phone into its collector settings. Use the same local network as the Mac. Console saves the setting and starts its listeners again next time. Switching it off or closing Console disconnects its Wi-Fi clients. Android uses WebSocket on port 9444. For iPhone, install `mkcert` on the Mac, install `rootCA.pem` from `mkcert -CAROOT` on the phone and enable full trust in Certificate Trust Settings. The iPhone endpoint uses WSS on port 9443.

On first use with an iPhone, run the certificate command shown in **Wi-Fi** on the Mac, then toggle Wi-Fi off and on in Console. The command creates a certificate and private key for the Mac’s current LAN address in `~/.parlance`. Repeat if the address changes or the certificate expires. Console uses these files on subsequent launches.

Select a device under **Logs** to follow its latest 200 records, pause updates or filter by minimum level and trace ID. **Inspector** shows the selected host’s states, facts and commands. Select a word to read it, explain a change, inspect its recent facts or invoke a command when the host permits it. **Journal** opens recorded files. The web build opens the offline journal viewer.

**Journal → Live** follows the selected host about once per second. Pause the
feed to inspect a conversation, then resume from the same cursor. The console
reports gaps when the host has evicted entries. Hosts opt in with
`CollectorHost(shareJournal: true, …)`. For older hosts or collectors the
Live tab can follow the latest facts of a selected word. **Journal → Files**
opens saved recordings independently.

## Journal playback

Conversations of a parlance journal (`parlance_journal`'s JSON lines),
loaded, drawn and played back. Runs in a browser and on macOS.

- **Open or drop** journal files (`journal-2026-10-28.jsonl`; several days at
  once go in the order of their days). In a browser, `?journal=<url>` opens
  the journal at that address, relative to the viewer's: a link to a journal
  opens it.
- **Conversations**: when each started, the word it started with and who
  (its origin), how long it went on, how many entries, and its calls
  refused, failed or timed out. Search by any recorded word, state key, who or id; *Problems* keeps
  those with a refusal, a failure, a timeout, cancellation or a lost reply.
- **A conversation** as a tree on its time: each message under the one it
  followed from, a call as a bar from its start to its end, a fact and a
  write as a mark; colours tell how a call ended.
- **A message**: who, when, what it follows from, its conversation and
  origin, its trace, how a call ended and why, its values, how it came about
  (the path from the first message), and the entry as written.
- **Evidence**: incomplete parents, ambiguous identities, omitted values and
  unreadable fragments are explicit. Admission and retry decisions expand under
  the operation. A state change opens its history across conversations; a history
  item opens the conversation which caused it. Stream lifecycle is recorded
  without retaining its elements.
- **Playback**: the playhead goes over what was loaded at 1×, 10×, 60× or
  600×, jumping quiet stretches; the list and the tree show only what had
  happened by then. Stop shows everything again.

```sh
fvm flutter run -d chrome            # or -d macos
fvm flutter build web --no-web-resources-cdn   # self-contained, to serve anywhere
fvm dart run tool/sample_journal.dart          # a sample journal to look at
```
