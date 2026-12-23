# CodingAgentKit

A cross-platform Swift package for driving coding agents over HTTP + SSE. It speaks to one server, [tailscode-server](https://github.com/guitaripod/tailscode-server), and through it to three agents behind one unified model:

- **Claude Code**: a subscription-billed Claude Code session as structured HTTP + SSE.
- **opencode** and **Oh My Pi**: hosted by the bridge over the Agent Client Protocol, their own chats listed and run beside Claude's (`AgentSession.agentID`, `MachineAgentHosting`).

Beside them, **delegate** (`delegate serve`) is a tiered task dispatcher: a packet goes in, a cheaper model tries it in an isolated worktree, a verifier decides, failures escalate, and the passing patch is applied; `DelegateKit` follows every run as a stream.

It compiles, tests, and **runs on Linux and Apple platforms**. No Keychain, no OSLog, no UIKit anywhere in the core — so it works headless on a server as well as inside an iOS app.

## Why

A coding agent on your own machine is worth reaching from every device you own. The bridge gives the three agents one HTTP surface with one multiplexed Server-Sent Events stream, and this package reduces what it says to one model: `CodingAgentBackend` for the calls, `MessageReducer` for the stream, `AgentConversation` for a chat that survives a flaky link. An app written against it draws every agent with the same code.

## Modules

| Product | Purpose |
|---|---|
| `AgentCore` | Transport (URLSession REST + SSE), unified models, `CodingAgentBackend`, `MessageReducer`, `AgentConversation`, protocols (`SecretStore`, `SessionCache`), swift-log facade. No backend specifics, no Apple-only imports. |
| `BridgeKit` | Client for tailscode-server + event decoder + `BridgeBackend`, over one multiplexed SSE stream: Claude Code's chats and those of the agents the bridge hosts. |
| `FormerServerKit` | Reads the servers an app used to talk to (`opencode serve`, omp-bridge) for the one thing still asked of them: moving a saved server onto the machine's bridge (`FormerServer`). No chat is run through it. |
| `LocalKit` | The Claude Code chats a computer keeps on its own disk as a backend that only watches (`LocalBackend`): no server, nothing written. A client links it itself; the umbrella leaves it out. |
| `TranscriptKit` | The reader of Claude Code's transcripts, on Foundation alone: titles, turns, tools, subagents, workflows, goals and search. tailscode-server reads with it too, so a chat is the same one from the folder and from the server. |
| `DelegateKit` | Client for the delegate daemon (tiered task dispatcher): packets, runs, tier health, approvals, held patches (read, apply, discard), and the run event stream. |
| `CodingAgentKit` | Umbrella that re-exports `AgentCore`, `BridgeKit`, `FormerServerKit` and `DelegateKit`. |
| `AgentTestSupport` | `MockBackend` (scriptable, injectable mid-stream failure) + SSE replay helpers for previews and deterministic tests — no live server needed. |
| `CodingAgentKitApple` | Apple-only companion: `KeychainSecretStore`, `ConnectionProfile`, `ConnectionProfileStore`. Empty on Linux so the core stays portable. |
| `codeagent` | Scriptable CLI that exercises the whole stack. |

`BridgeKit`, `FormerServerKit` and `DelegateKit` depend only on `AgentCore`; the core never imports a concrete backend. `LocalKit` depends on `AgentCore`, `BridgeKit` and `TranscriptKit`, and `TranscriptKit` on nothing.

## Requirements

- Swift 6.1+ (developed and CI'd on 6.2).
- Linux or Apple (iOS 18+ / macOS 15+).

## Install

```swift
.package(url: "https://github.com/guitaripod/CodingAgentKit.git", from: "0.86.1")
```

Then depend on the umbrella, or just the pieces you need:

```swift
.product(name: "CodingAgentKit", package: "CodingAgentKit")
// or: "AgentCore", "BridgeKit", "FormerServerKit", "DelegateKit", "LocalKit", "TranscriptKit"
```

## Library usage

```swift
import CodingAgentKit

let backend = BridgeBackend(config: ServerConfig(
    baseURL: URL(string: "http://100.x.y.z:4098")!,
    credentials: BasicCredentials(password: "…")
))

let session = try await backend.createSession(title: nil, directory: nil)
let conversation = AgentConversation(backend: backend, sessionID: session.id)

Task {
    try await conversation.send("List the Swift files in this project.")
}

// One AsyncStream of full snapshots — ideal for a UIKit view controller.
// Auto-reconnects with backoff; surfaces status, permission prompts, failures, and connection phase.
for await state in await conversation.states() {
    render(state.messages)              // [ChatMessage], updated as events arrive
    spinner.isHidden = state.status != .running
    banner.isHidden  = state.connection == .live
    if let permission = state.pendingPermissions.first {
        try await conversation.respond(to: permission, decision: .once)
    }
}
```

The same code runs a chat with a hosted agent: `machineAgents(refreshBrains:)` (`MachineAgentHosting`) says which agents the machine has, their models are offered beside Claude's in `availableModels()`, and a listed session says whose it is in `agentID`. For tests and previews, use `MockBackend` from `AgentTestSupport` instead of a live backend.

### Resilience

`AgentConversation` is built to survive real-world sessions on flaky links:

- **Auto-reconnect with backoff** — the event stream reconnects with capped exponential backoff + jitter, and every gap is healed with a catch-up `messages(for:)` refresh.
- **Status inference from streaming** — not every agent sends an explicit "running" status, so streaming activity on an unfinished assistant message flips the state to `.running` on its own; clients always see a busy indicator.
- **Transcript-derived status recovery** — status events that fired while disconnected are gone forever, so after every refresh the transcript is the source of truth: a completed or visibly-streaming last message corrects a stale status.
- **Divergence recovery** — a text delta for a part the reducer has never seen means the local transcript diverged from the server's (a reconnect gap); instead of fabricating a bubble that starts mid-response, the delta is dropped and the transcript re-fetched.
- **Session cache** — plug in a `SessionCache` (a pure-Foundation `FileSessionCache` ships in the core) and cold starts render instantly from disk while the live transcript loads; snapshots persist at turn boundaries.
- **Many observers, one connection** — every `states()` caller gets its own stream over a shared refcounted connection (two panes on one chat cost one socket), and `reconnect()` re-dials underneath live observers.
- **One socket per server** — against a protocol-2 bridge, `BridgeStream` multiplexes every conversation, the chat list and subagent activity over a single sequenced `/stream` connection with replay on reconnect, gap detection, and a heartbeat watchdog.
- **Approvals converge** — a permission answered on another device resolves the pending card everywhere; answered ids are remembered so it never re-prompts.

## Backend capabilities

Not every backend can do everything. Each backend declares a `BackendCapabilities` value; gate UI on it rather than on the concrete type. Calling an unsupported *action* method throws `AgentError.unsupported`; the optional *read* methods (`usageQuota()`, `sessionUsage(_:)`, `sessionSpend(_:)`, `usageAnalytics(days:)`, `subagents(for:)`, `availableAgents()`) instead return `nil`/empty when unsupported. `searchTranscripts(_:limit:)` throws `AgentError.unsupported` — gate it on `supportsTranscriptSearch`.

Beyond the flags, capability is also expressed as protocols a backend conforms to: `FileBrowsingBackend` (listing + content), `GitObservingBackend` (`gitSnapshot`/`gitPatch`/`gitCommit` — the project's repository, read but never operated), `AuthenticatingBackend` (`ServerAuth` — the split browser sign-in below), and `SelfUpdatingBackend` (`ServerUpdate` — a server that reports what it runs vs. what it could run, and updates itself through its own restart, `restartRequired` and all). Check conformance with `as?`.

Model and reasoning effort are chosen **per prompt** via `SendPrompt.model` / `SendPrompt.reasoningEffort`, not applied as a standing session setting.

| Capability | Flag | tailscode-server |
|---|---|:-:|
| File browsing (`FileBrowsingBackend`) | `supportsFileBrowsing` | ✅ ¹ |
| Diffs | `supportsDiffs` | — |
| Permission prompts | `supportsPermissions` | ✅ ⁵ |
| Structured questions | `supportsQuestions` | ✅ ² |
| Multiple sessions | `supportsMultipleSessions` | ✅ |
| Model selection (per prompt) | `supportsModelSelection` | ✅ |
| Attachments (files/images in prompts) | `supportsAttachments` | ✅ |
| Reasoning effort (per prompt) | `supportsReasoningEffort` | ✅ |
| Clear conversation in place | `supportsClearing` | ✅ |
| Fork session | `supportsForking` | ✅ |
| Rename session | `supportsRenaming` | ✅ |
| Revert to a message | `ConversationState.canRevert` ⁵ | ✅ |
| Abort current turn | `supportsAbort` | ✅ |
| Session usage (per-turn cost/tokens) | `supportsSessionUsage` | ✅ |
| Whole-session spend report | — ⁴ | ✅ |
| Account-wide usage analytics | `supportsUsageAnalytics` | ✅ |
| Transcript search (whole machine) | `supportsTranscriptSearch` | ✅ |
| Subagents | `supportsSubagents` | ✅ |
| Server-side slash commands | `supportsCommands` | ✅ |
| Goals (`/goal`) | `supportsGoals` | ✅ |
| Compaction as a transcript event | `supportsCompaction` | ✅ |
| Interrupted turns | `reportsInterruptions` | ✅ |
| Stop background work | `supportsBackgroundStop` | ✅ |
| Live usage quota (rate-limit gauges) | — ³ | ✅ |
| Server-held queue | `supportsServerQueue` | ✅ |
| Session marks (saved/pinned/archived/read) | `supportsSessionMarks` | ✅ |
| Schedules on the machine | `supportsSchedules` | ✅ |
| ACP agents hosted by the server | `supportsMachineAgents` | ✅ |
| Conversation chapters | — ⁷ | ✅ |
| Measured context window | — ⁸ | ✅ |
| Wait on a turn from another process | — ⁶ | ✅ |

¹ The bridge serves file listing and content (`listFiles`/`fileContent`); `diff`, `find`, and `providers` have no bridge equivalent yet and return empty.
² Claude's questions arrive in the transcript rather than as a protocol prompt, and `answersQuestionsByMessage` is `true`: answer by sending an ordinary message, not by calling a respond endpoint. `QuestionRequest.awaitingAnswer` derives what is still open from the transcript. A hosted agent's question arrives as a card and is answered on it.
³ No `BackendCapabilities` flag — probe by calling `usageQuota()` / `additionalUsageQuotas()`, which return `nil`/empty when the backend has no usage API.
⁴ Probe by calling `sessionSpend(_:)`, which returns `nil` when the backend cannot price a conversation.
⁵ What a hosted agent adds is said per conversation, never by the server's flags alone: a chat with opencode or Oh My Pi asks leave on a card (`ConversationState.pendingPermissions`), and a chat with opencode can be wound back (`ConversationState.canRevert`), which Claude's cannot.
⁶ Ask `turnWaitSupport()`. `turnWaitRequest(for:until:)` vends a fully authorised request with no side effect that the server answers only when the session's turn ends or stops for the person — made to be handed to a background `URLSession` owned by the system, which may re-send it — and `turnWaitResult(status:headers:body:sessionID:)` reads the answer. Ask for `until: .workSettles` and a bridge that holds it waits for the whole stretch — nothing running, carried or queued, and ten seconds of quiet — answering `TurnWaitResult.settled` true, with `duration` and `toolCount` covering all of it; an older bridge answers at the turn's end and leaves `settled` out. The bridges hold `GET /sessions/:id/wait` open; opencode 2.x has its own `POST /api/experimental/session/{id}/wait`; opencode 1.x has no way to wait without sending a prompt, so it is never offered one. A transport failure reads `.undetermined`, never `.serverTooOld`.
⁷ No capability flag: `ConversationState.chapters` is adopted from every transcript read and every stream frame. tailscode-server 1.22+ serves chapters.
⁸ Conformance to `MeasuredContext`: `measuredContext(for:)` asks tailscode-server's `GET /sessions/:id/context` what fills the window as the CLI itself counts it, and `nil` is "cannot say".

### Beyond messages

A transcript is more than text and tool calls, and the Kit models the rest as first-class parts and reads rather than leaving them for each client to re-derive:

- **`Compaction`** — a context compaction is a seam in the conversation: tokens before/after, how long it took, how many messages carried over, and the CLI's own summary. It arrives as a `MessagePart`, not as a wall of prose in the chat.
- **`ConversationChapter`** — the stretches a conversation has been through, oldest first: where each began (the person's message, by turn and id), when, who named it (`prompt`, `model`, `person`, `agent`, `schedule`, `fork`, `kept`) and, once the next began, a one-sentence gist of what it came to. `ConversationState.chapters` takes them from every read and every `chapters` frame, and a revision counted lower than one already held is never adopted, so a slow read cannot undo a rename.
- **`MeasuredContext`** — what fills a Claude conversation's window as the CLI itself counts it: system prompt, tools, memory files, skills, agents, the messages split by kind, the buffer held back and where auto-compaction starts. `nil` is "cannot say", never an estimate.
- **`DevicePushRules`** — a phone's own notification choices on its push registration: whether finished work is news (`settled`, `everyTurn`, `failures`, `never`), the shortest work worth a push, whether asks are, and the muted chats.
- **`ChatMessage.error`** — a turn a bridge ended with an error keeps the provider's own words, live and on a later read, so a failed turn shows as failed instead of a prompt nobody answered.
- **`QuestionRequest`** — structured multi-question, multi-option asks with free-text "Other", plus the transcript-derived answer state above.
- **Subagents** — `subagents(for:)` and `subagentMessages(sessionID:agentID:)` fetch a spawned agent's own transcript, keyed back to the tool call that spawned it.
- **`AgentCommand`** — what a turn will actually resolve on that machine: built-ins, user, project and plugin commands, with argument hints.
- **`SessionGoal`** — a `/goal` in flight, whether it was met or failed, and what it cost.
- **Tool-call summaries** — `ToolCallSummary` turns raw tool JSON into the line a human wants to read ("Read `ReconnectScheduler.swift` · 148 lines"), so clients don't each write their own.
- **`SessionSpendReport`** — the whole conversation priced turn by turn across the four token tiers, provenance stated, always an estimate; `UsageAnalyticsReport` widens it to the machine's month — daily buckets, models, projects, tools, what caching saved, records.
- **Git, read** — `GitSnapshot` (branch, upstream drift, triageable status, recent commits, half-done merges), `GitPatch`, `GitCommitDetail` — via `GitObservingBackend`.
- **`ServerAuth`** — a signed-out server as a state: `beginSignIn()` returns the status carrying the OAuth URL the machine printed, `submitSignInCode(_:)` hands over the code the browser produced and returns the signed-in status. The sign-in happens on the server; the person happens wherever they are.
- **`ServerUpdate`** — what a server runs vs. what it could run, with the honesty baked into the type: the running binary's own stamp beside the checkout's, `restartRequired`, and a `RemoteCheck` that can say "the remote was never reached" instead of "up to date".
- **`TurnInterruption`** — a turn the machine cut off, as data: the progress its transcript proves (tools, files, commands, partial answer), what queued behind it, whether it has been resumed.
- **Live compaction** — `ConversationState.activeCompaction` carries a compaction as it runs (and keeps it running while a prompt queues behind it), so a client can show the seam being made, not just the seam.
- **`listAllSessions(knownDirectories:)`** — the complete machine-wide listing, subagent sidecar sessions excluded (`AgentSession.isSubagent`), for the client that lists every chat on every server.

## Discovering servers on a tailnet

You don't have to type IP addresses. `AgentCore` ships discovery primitives:

- **`ConnectionProbe`** classifies any base URL: `.ok(agentType:version:)` (tailscode-server from `/status`; a former server, `opencode serve` or omp-bridge, is still told apart so an app can move it onto the machine's bridge), `.authFailed`, `.unreachable`, or `.notAnAgentServer`. Unreachable probes are retried once. This is what `codeagent discover` uses.
- **`TailscaleClient`** fetches your tailnet's devices from the Tailscale API, with either OAuth client credentials or a raw API token (`tskey-api-…`).
- **`TailnetScanner`** probes every device's addresses and hostname on the bridge's port and the two a former server answered on (default `4098`, `4096`, `4099`; up to 16 concurrent probes) and returns ready-to-connect `Suggestion`s — backend type, version, and whether a password is required — deduplicated to one per server, preferring hostname-addressed, no-auth entries.

```swift
let devices = try await TailscaleClient().fetchDevices(with: "tskey-api-…")
let suggestions = await TailnetScanner().scan(devices: devices)
for s in suggestions {
    print("\(s.name) → \(s.baseURL) (\(s.backend))\(s.requiresAuth ? " 🔒" : "")")
}
```

## CLI

```
codeagent health   [--host URL] [--password …]
codeagent discover                   # probe the URL and say what answers
codeagent sessions
codeagent new
codeagent send <session-id> "<prompt>" [--model providerID/modelID] [--attach FILE]
codeagent stream <session-id>
codeagent files [path]
codeagent find <pattern>
codeagent providers
```

Config resolves from flags, then environment: `BRIDGE_HOST` (default `http://127.0.0.1:4098`) and `BRIDGE_PASSWORD`, with `CODEAGENT_PASSWORD` as a fallback.

```bash
export BRIDGE_PASSWORD=secret
codeagent send "$(codeagent new)" "Summarize README.md"
```

## Running the server

[tailscode-server](https://github.com/guitaripod/tailscode-server) on port 4098, one per machine. Its installer sets it up as a service and prints a pairing link; Basic auth user `claude`, configured here with `BRIDGE_HOST` and `BRIDGE_PASSWORD`. It finds opencode and Oh My Pi on the machine by itself and hosts them.

The service is reached over a private network (Tailscale recommended). Never expose it publicly.

## Security model

Run the server bound to a private network. **Tailscale is the firewall**: point the Kit at the tailnet IP. tailscode-server admits a node signed into the same Tailscale account and asks anyone else for its password.

Credential storage is abstracted behind `SecretStore` (an `EnvironmentSecretStore` ships in the core). An app supplies a Keychain implementation; the core never imports `Security`.

## Cross-platform notes

- SSE streams over native `URLSession.bytes` on Apple platforms and [`AsyncHTTPClient`](https://github.com/swift-server/async-http-client) on Linux (where `URLSession.bytes` does not exist), both feeding the package's own incremental `SSEParser`. REST uses `URLSession.data(for:)`, which exists everywhere.
- No `UIKit`/`AVFoundation`/`Combine`/`Security`/`os` imports anywhere in `Sources/`. Logging goes through `swift-log`; an app bootstraps an OSLog backend, Linux uses stdout.
- Every string the Kit puts in front of a person — error messages, tool-call summaries, status fallbacks — resolves through `AgentText` against `AgentCore`'s own `Localizable.xcstrings`, so a localized app doesn't get English leaking out of its engine.

## Develop & test

```bash
scripts/test.sh              # swift build + swift test (sets Linux LD_LIBRARY_PATH)
swift test --filter MessageReducerTests
```

Decoder and reducer tests run offline against fixtures captured from live servers.

## Documentation

```bash
swift package --disable-sandbox generate-documentation --target AgentCore
```

## Used by

- [Tailscode](https://github.com/guitaripod/Tailscode) — native clients for iOS (UIKit), Linux (GTK4) and macOS (AppKit), all built on this Kit.
- [tailscode-server](https://github.com/guitaripod/tailscode-server): the server `BridgeKit` speaks to It was called claude-bridge until 1.52.0.

## License

GPL-3.0 — see [LICENSE](LICENSE).
