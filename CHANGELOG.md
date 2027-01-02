# Changelog

## 0.133.0

### Added
- `MachineHorizons`: the goals a tailscode-server works on by itself for weeks (1.111.0). `MachineHorizon` carries the goal, the number the machine reads once a day and its readings, the target and the day it is due, the questions waiting for the person and the latest rounds; the calls make one, draft one from a sentence, try its measure, wake a round, tell it something and answer it. `BridgeBackend` and `MockBackend` keep them, and `BackendCapabilities.supportsHorizons` says whether a server does.
- `AgentSession.horizonID`: the horizon a conversation is a round of.

### Fixed
- A master drafted from a conversation or a skill is waited for up to five minutes. The agent that writes it may read for longer than the thirty seconds an ordinary call is given.

## 0.132.0

### Added
- `FinishedWork` and `FinishedWorkTeller` in AgentCore: what a stretch of work came to, in a sentence or two written by the model the person runs themselves. It is asked only at an address on their own network, only while its server already holds the model in memory, and for twenty seconds at most.
- `NoticeWriter`, and `DevicePushRegistration.writer`: a device names that model to its servers, so their pushes about finished work carry the summary.
- `PrivateAddress` and `SecretFilter`: which addresses are the person's own, and text with what looks like a secret taken out.

## 0.131.0

### Added
- `PairingCall` in PairingKit: how a computer introduces itself to a phone that waits for one. The port the phone listens on, the one line the computer sends, the phone's answer, and the rules a call is read by: only over a tailnet, never with a password in it, and a caller is believed about its own address alone.

## 0.130.0

### Changed
- `BridgeBackend.additionalUsageQuotas` asks every provider's route at the same time and keeps their order. They were asked one after another, and a provider that does not answer held each later one for up to twenty seconds.

## 0.129.0

### Added
- `BridgeBackend.additionalUsageQuotas` also reads `/usage/ollama-cloud` — the Ollama Cloud session and weekly windows a bridge reports from the key its own machine spends with.

## 0.128.0

### Added
- `BridgeBackend.additionalUsageQuotas` also reads `/usage/deepseek` — the DeepSeek prepaid balance a bridge reports from the key its own machine spends with, in the account's own currency.
- `BRUsage.Gauge` carries `currency`, so a bridge-reported balance need not read as dollars.

## 0.127.0

### Added
- `BridgeBackend.additionalUsageQuotas` also reads `/usage/openrouter` — the OpenRouter prepaid balance a bridge reports from the key its own machine spends with.

## 0.126.0

### Changed
- `TranscriptIndex.rows` leaves out the headless runs another chat made from its own shell (`claude -p` in a script), which filled a list with one row each. They still open by id.

## 0.125.0

### Added
- `MadeMedia.files(shell:)` and `MadeMedia.folder(after:in:)`: where the agent's shell stands once an earlier command has moved it.

### Changed
- `MadeMedia` finds a 3D model whose path no call names. A model is made by a script, so the call says `blender -b -P build.py` and Blender prints `Saved "mug.blend"`, a name with no folder. The folders the call stood in, named or read a script from are followed to the file, and the disk's times still prove it. Of 14 runs of real agents asked for a model, 4 were proved before and 14 are now.
- A copy exported under the name of the Blender file saved beside it is not shown as a second model.
- A script handed to `Write` or `Edit` no longer counts as making the files it names.

## 0.124.0

### Added
- `ModelView`: a 3D model an agent made, as its server made it ready to be shown. It carries Blender's own picture of it, a copy to turn (`ModelFormat`, GLB or USDZ), and the camera, the lamps, the film, the size and the names of the parts, in metres with Y up, so a live view opens on the very picture the still shows. `modelView(for:format:again:)` asks tailscode-server for one from 1.105.0.
- `ServerFile.revision(of:)`: which showing of a file a reference means, so an older answer keeps the model as it was.
- `ClientFeatures.modelsByPath`: the app shows a 3D model whose path a reply names, which a server tells its agents.
- `MockBackend(modelViews:)`, for a client's tests and films.

### Changed
- `MadeMedia` counts a 3D model a tool call wrote (Blender, USD, glTF, FBX, OBJ, STL, PLY) among what it made.

## 0.123.0

### Added
- `ConversationState.catchUps`: how many times a read has brought the conversation up to date after it was opened, dialled again, or lost its place in the stream. Words that come with a new count were written while nobody was watching; words that come between two counts came down the stream. A client that writes an answer out a character at a time shows the first whole and writes the second.

## 0.122.0

### Added
- `AgentSession.pending` (`PendingWork`): the conversation's work was ended to free memory, since when, how much it held, and whether the server goes on with it by itself. `TurnInterruption.pending` says the same in the conversation. tailscode-server sends both from 1.104.0.
- `TurnInterruption.resumed(at:)`.

## 0.121.0

### Added
- A message can be spoken to a model other than the conversation's own: `PeerRosterEntry.speaks`. That model answers in the conversation itself, and `ChatMessage.speaker` (`ChatSpeaker`) says whose words an answer is, `ChatMessage.addressed` whom the person spoke to. `ChatMessage.handsFloorOver` tells the note between two models from a report of finished work, and `PeerRun.speaks` tells such a run from one that works beside the conversation. `AgentCapabilities.supportsGuests` says whether a server takes one, which tailscode-server does from 1.103.0.

## 0.120.0

### Added
- `UsageQuota.Gauge.spentUSD` and `spentSince`: what the turns in one machine's transcripts would have cost at list prices since a plan's window opened, which tailscode-server counts from 1.102.0. `UsageQuota.spentBy` names that machine the same whatever address it is reached by, and `UsageQuota.spend` is its spend by model and time where it could not read the plan just now.
- `UsageQuota.Gauge.worthUSD` and `weeks`, for whoever folds the machines' readings together: what the whole window is worth, and how many of the account's weeks that is. No server sends them.

### Changed
- `Rate.forModel` prices a model by its family and version, from the price list as it stood on 2026-12-29. One price a family was left from older models, so today's Opus, Sonnet and Haiku read far too high. `Rate.cacheRead` is a property of the model's rate instead of one constant, and `Rate.longPrompt` is the higher price Haiku 5.5 takes past 100,000 tokens. `cost(of:)` prices one call: add up several after pricing them, not before.

## 0.119.0

### Added
- `AgentSession.workedIn` (`WorkedPlace`): the project a chat with no folder of its own turned out to be about, which tailscode-server reads from what the agent did from 1.101.0. `directory` still says where the chat runs.
- `AgentSession.projectIcon` and `ProjectIconBackend`: the id of the project's own icon and the call that fetches it.

## 0.118.0

### Added
- `HarnessWake` in `TranscriptKit`: what set an agent going again when nobody typed (background work that ended, another chat's message, a stop hook), as the sentence and the `Notice` it is in the conversation. A server that streams a turn and the reader of its transcript say it in the same words.

### Fixed
- The transcript reader folded the reply to another chat's message, and the one to a stop hook, into the answer before it, because Claude Code marks both lines as its own and they were skipped. Each now stands between the two answers with a `Notice`, as a background job's report does.

## 0.117.0

### Added
- A roster names the person's other chats as well as models: `PeerRosterEntry.chat` (`PeerChatRef`), which the conversation's model may read and ask. `AgentCapabilities.supportsChatLinks` says whether a server takes one, which tailscode-server does from 1.96.0.
- `PeerRun.chat` and `PeerRun.question` for a question put to such a chat, and `PeerRunState.waitingForTurn` while it waits behind what that chat is doing.
- `PeerHostingBackend.peerGrant(leadSession:leadMachine:chats:)`: leave for a conversation on another server to read and ask the chats it names, and no others.

## 0.116.0

### Added
- `UploadDesk`: carries a video, or any file too large to ride inside a message, to a tailscode-server 1.95.0 or newer while the message is still being written. It keeps the file, sends it in pieces over four connections, tries a piece again, and goes on where it stopped after the network or the app went away. `keep` takes a file in, `begin` starts it towards a server, `progress(of:)` says how far it is, and `landed` waits for it when the message goes. What is kept goes after two days, and past 4 GB the oldest go first.
- `PromptAttachment.carried(_:)`: an attachment the desk carries, named by its address in place of its bytes, so a queued or an interrupted message holds no video. `size` says what it weighs.
- `UploadingBackend` and `supportsUploads`, which `BridgeBackend` answers from `/status`. `ClipSlimming` and `ClipHearing` let a client make a smaller copy on a slow connection and hear the words said in a video.
- `AttachedClip` in `TranscriptKit`: what a server writes behind the person's words so an agent can see a video, and how a client takes it out again to show the video itself.
- `SentFile.name(of:)`: the name a person gave a file they sent, without the mark the server keeps it under. The transcript shows it, and an agent is told it.
- `MockUploads` in `AgentTestSupport`: a server's half of it, in memory.

## 0.115.0

### Changed
- `AgentConversation.cancelCurrentTurn()` shows the turn stopped from the press. The word that a turn ended comes down the event stream behind everything the turn said, seconds later on a phone's link; every state now reads idle, with nothing left to approve, until the server confirms it. A stop that is refused or never arrives throws and puts the turn back.
- A message sent while a stop is out waits for it, so it can never be the turn that is stopped, and a prompt taken back on its way is stopped when it lands after all.
- `BridgeBackend.abort` gives each attempt a few seconds and dials a fresh connection for the next, where a connection the phone's sleep had killed used to hold a stop for half a minute. A bridge with nothing left to stop is no error any more.

### Added
- `cancelCurrentTurn(keepingPeers:)`, which leaves the runs the turn started on other models going.
- `HTTPClient.sendUrgently(_:attempts:)`, for a request somebody is waiting on that is safe to repeat.

## 0.114.1

### Fixed
- `WorkedTime` counts nothing for a line dated before the one it follows, where a record out of order used to add its hours again and again.

## 0.114.0

### Added
- `AgentSession.workedSeconds` and `turnStartedAt`: how long an agent has worked in a conversation, its turns added together, and when the open one began. The time between turns, and the time a question stood unanswered, is left out. `timeWorked(asOf:)` is the figure to show. They come from tailscode-server 1.92.0's `GET /sessions` and, for the chats of the computer an app runs on, from `LocalKit`; both are nil where nobody has counted.
- `WorkedTime` and `WorkedLedger` in `TranscriptKit`: the counting itself, a fold over a transcript's lines, and the count of every transcript on a machine. It is done once, off to the side of the list, kept in a file and carried on with what is written since.

## 0.113.0

### Added
- `renderWaitRequest(for:port:)` and `RenderWaitState`: a request a phone's background `URLSession` can hold until renders on the ComfyUI of the server's own machine are over, from tailscode-server 1.90.0's `GET /renders/wait`. A server from before it answers 404, which `RenderWaitState.decode` throws.

## 0.112.0

### Added
- `SharedChoice` and `SharedChoiceKeeping`: what a person chose in the app, kept by their servers and the same on every device. Each key is settled on its own, the later choice standing, and a choice taken back is remembered as one. `BridgeBackend` keeps them on tailscode-server 1.89.0 (`PATCH /choices/:shelf`), and `machineEvents()` says `choices` when another device changed something or when the stream lost its place.

### Fixed
- `machineEvents()` holds the server's stream open by itself. With nobody following the list or a conversation the connection was never dialled, or was let go of, and the caller waited for ever.

## 0.111.0

### Added
- `PictureKeeper` and `MadeMedia.keeper`: whoever reads transcripts may hold on to the pictures in them. It is offered each picture as the disk proves which call made it or was shown it, and one it still holds counts as made by that call after its file has been rewritten or cleared away. Without one, a conversation loses the picture of every earlier pass of an agent that draws at one path, the next time it is read.
- `MadeMedia.changed(_:after:)`: whether a file is still the one that stood there at a moment.

### Changed
- `TranscriptIndex.imageBytes` also says when the model was shown the picture, and finds one it has found before without mapping a transcript that has grown again.

### Fixed
- `LocalKit`: a picture the agent looked at is the one it looked at. A file rewritten since answers with the copy the transcript keeps, not with what stands at the path now.

## 0.110.0

### Added
- **A computer's own Claude Code chats, with no server between.** `LocalKit` is a backend over the folder the CLI keeps its projects in. `LocalBackend(folder:readsNamedFiles:)` lists every chat under the name it has there (the person's from `/rename`, else the one Claude Code wrote, else its first prompt), opens one end first and then whole, follows it, its agents and its goal while the agent works, searches all of them and shows the pictures a transcript keeps. It reads and never writes. A chat wears the id tailscode-server gives the same transcript, so once a server runs on that computer the conversation goes on there. With `readsNamedFiles: false` nothing outside the folder is looked at, which is all a sandboxed app that was handed one folder may do; `LocalFolderUnreadable` says the folder was moved or may no longer be read.
- `TranscriptKit`: the reader tailscode-server reads those transcripts with, now one reader for both and free of any server. It works on the file's bytes and decodes only the lines that say something. Over the 315 chats of one Mac it gives the same conversations as the reader it replaces for a fifth of the processor and a seventeenth of the memory, and lists them in 0.5 seconds instead of 4. A damaged line is passed over: a number nobody ever reached, words cut in half and a shape no line has are read by the tens of thousands in a test, and none stops it. The end of a chat that Claude Code took back and wrote again is read again, and whoever follows the chat is told to (`BackendEvent.resync`).
- `BackendCapabilities.watchesOnly`: the backend reads conversations and does nothing else, so a client asks for a server where it would have sent.
- `AgentSession.asks` (`AskedQuestion`): the question a chat has stopped at, from `LocalBackend` and from tailscode-server 1.87.0's `asks` on a listing. Nil where the server does not say.

## 0.109.1

### Fixed
- A transcript the server answers again keeps the messages the conversation already holds in the storage they are held in, and of a message that moved only the parts that moved are new. A reading installed in fresh strings was compared whole, once by each thing a client folds the transcript with and again with every word that arrived: 16 to 60 ms of an iPhone XS's main thread a word in a chat of 39 MB.

## 0.109.0

### Added
- `LiveActivityRegistration.inFront`: whether the app holding the card is on screen, where iOS shows neither the island nor the Lock Screen over it. tailscode-server 1.85.0 then pushes work moving on every five minutes instead of every 30 seconds, and a registration sent again without it brings the usual pace back. Omitted when nil, so an older server reads what it always did.

## 0.108.0

### Added
- `ToolCall.launchedAt`: when a call that handed its work to the background was made, read from tailscode-server 1.84.0. A message holds the calls of a whole stretch of a turn and is dated by its first word, so a workflow timed from its message read minutes longer than it ran. Nil where the server does not say.
- `ToolCallSummary.savedScriptName(_:)`: the workflow's name in the file its script was saved as, and a workflow launched from such a file is titled by it instead of by nothing.

## 0.107.0

### Added
- `AgentSession.ranUltracode`: whether the chat's latest turn the person asked for ran at ultracode, read from tailscode-server 1.83.0's `ultracode` on a listing or a session. Ultracode goes out as the hottest level with the word in the prompt, so `reasoningEffort` alone reads `max` for it. Nil where the server does not say.

## 0.106.1

### Fixed
- `MockBackend.setLiveEffort` reads a turn its own scripted send is streaming as under way, so the demo world takes a level picked mid-turn at its next step instead of saying it waits for the next message.

## 0.106.0

### Added
- **A level reaches the turn under way.** `CodingAgentBackend.setLiveEffort(sessionID:effort:)` changes the level a conversation thinks at without a message and answers `LiveEffort`: `.nextStep` when a turn under way takes it in at its next step, `.nextTurn` when none is running. A bridge that says `effort` on `/status` (tailscode-server 1.82.0) takes it; any other backend throws `AgentError.unsupported`. The conversation's recorded level stays what its last message set.
- `BackendCapabilities.supportsLiveEffort`, and `MockBackend.liveEfforts(in:)` for what a test or the demo sent.

## 0.105.0

### Added
- **A transcript is re-read as a difference.** A bridge that says `tail` on `/status` (tailscode-server 1.81.0) answers a read of a held conversation with the messages that changed (`226`, `A-IM: tailscode-messages`), and `BridgeBackend.transcript(for:)` merges them into the copy it holds. A difference that does not fit the copy is dropped and the conversation is read whole. An older bridge answers in full, as before.
- `BridgeBackend.recentTranscript(for:limit:)`: a chat this process holds no copy of shows its newest messages before the whole of it has been read. Asked only of a bridge that can answer it.
- `BackendCapabilities.transcriptReadsDifferences`: the whole read costs only what changed, so the engine always makes it and never splices an end, which cannot see a change above where it joins.
- `HTTPClient.sendConditional(_:ifNoneMatch:accepting:)` and `ConditionalReply.difference`. An exhaustive switch over `ConditionalReply` has a new case to answer.

### Changed
- A re-read that finds the conversation as it is no longer rebuilds it.
- Finding where a buffered answer meets the server's copy takes one pass instead of one per length, which held a long answer up for the better part of a second.

## 0.104.0

### Added
- `ModelInfo.family`: the model's name as its author wrote it (`Qwen4-35B-A3B-Optimus-Crime`), read from `/agents/models` (tailscode-server 1.80.0) where a local server describes the model, so a client can tell whose a codenamed model is. Nil from a server that says nothing.

## 0.103.0

### Added
- `ToolCall.made`: the pictures, videos and songs a call wrote, as the bridge proved them on its disk (tailscode-server 1.78.0), so a client shows what a turn made even when the reply never names its path. Nil from a server that says nothing.
- `ServerFile.preview(of:fit:)`: the same `/files/raw?path=` picture asked for no longer than `fit` pixels on its longer side, which a bridge from 1.78.0 answers with a small cached copy and an older one with the whole file.

## 0.102.0

### Added
- `ServerHealth.phones`: how many phones and iPads running the iOS app registered with a bridge for pushes in the last 30 days, read from `/status` (tailscode-server 1.76.0), nil from a bridge that does not say. A desk reads it to stop offering the phone app to someone who already carries it.

## 0.101.0

### Added
- A chat can be a row on its server's board instead of a Live Activity of its own: `CodingAgentBackend.registerLiveActivityRow(_:for:)` registers it with `POST /sessions/:id/live-activity/board` (tailscode-server 1.75.0) and answers false on a server too old for boards, which a client reads as "keep this row yourself". `LiveActivityStarter.board` asks the server to start a board with a push instead of a card.

## 0.100.0

### Added
- `ModelRefusal.Kind.free`: a provider's free models are used up for now (opencode Zen's "Free usage limit reached"), as tailscode-server 1.74.0 says it. Only free rows wear it; the provider's paid models may still answer.

## 0.99.0

### Added
- `ModelRefusal`: why a model's provider would not answer lately (an empty balance or plan, a rate limit, a missing key or sign-in, or a model the agent does not run), with the provider's name, when it takes requests again and whether it blocks a send. A kind a newer server adds decodes as `.other`.
- `ModelInfo.refusal` reads it from a catalog row (`/agents/models`), and `PeerRun.refusal` from a peer run that failed for it.

## 0.98.0

### Added
- Model peers (Tailscode docs/model-swarm.md): `PeerRosterEntry` and the roster a send carries (`SendPrompt.peers`, `AgentConversation.send(peers:)`); a peer run on its lead's card as `SubagentSummary.peer` decoding into `PeerRun`, with the machine going away carried on it; `AgentSession.askedBy` for the lead a peer chat works for; the `peers` feature in `/status`.
- `PeerHostingBackend`: a grant from a peer's server (`peerGrant`), the ■ on a card that stops one run (`stopPeerRun`), and Stop that leaves the lead's peers going (`abortKeepingPeers`, `POST /sessions/:id/abort?peers=keep`).
- `MockBackend` hosts peer runs for the demo world: grants, stopping one run, and Stop settling every live run.

### Fixed
- A peer run's id is sent percent-encoded once (`astra#1` as `astra%231`), so a card's stop and its steps reach the run instead of a 404.

## 0.97.2

### Fixed
- `ComposerPredictionRules.isEcho` uses the rule the prediction model was measured under in Tailscode's ColdRead eval (the same words, a 20-character run of the assistant's text, or a whole-string similarity of 0.82). The word-overlap rule it replaced silenced short answers to the assistant's own question, such as "Ship it now" after a reply that asked whether to ship.
- `ComposerPredictionRules.clean` stays silent on a reply whose reasoning block never closed instead of offering its first line of thinking.

## 0.97.1

### Fixed
- `SSEvent.mentions` searches bytes in portable Swift so AgentCore builds on Linux without `memmem`.

## 0.97.0

### Added
- `ComposerPredictionRules`, `ComposerPredictionBackend` and `BridgeBackend.composerPrediction(sessionID:)`: a bridge's ghosted guess at the next prompt after a settled turn, asked of the warm prediction model on its machine and silent when none is offered. `MockBackend` carries a scripted guess for the demo world.

## 0.95.0

### Added
- A bridge message's `effort` becomes `ChatMessage.reasoningEffort`: tailscode-server 1.65.0 reads the level each turn ran at off the agent's transcript, so a client can price every effort level. Absent, or empty, on an older server.

## 0.94.0

### Added
- `MachineCores.game` and `CoreYieldingBackend.setCoreGame(_:)`: game mode of a tailscode-server 1.64.0, which keeps agents on the efficient cores while a game Steam started runs, whatever the other switches say, and names the game while it runs. `isPlayingNow` says so, and `isAwayNow` and `lentCPUs` stand aside while it does. Absent on an older server.

## 0.93.0

### Added
- `SendPrompt.replyStyle` and `ReplyStyleSource`: a message can carry how long the person wants replies, in words the agent reads, and BridgeKit sends it to a tailscode-server 1.63.0, which keeps it as the conversation's from that message on. A send that names none asks the app's `ReplyStyleSource` by conversation id, so a message sent from anywhere carries it; an empty style clears the conversation's, and an older server ignores it.

## 0.92.0

### Added
- `StandingNotices` and `CodingAgentBackend.reportStandingNotices(_:)`: a device tells a tailscode-server 1.62.0 which chats its app icon counts, each with when its newest news came, so the server's pushes set the icon's number without waking the app; the answer names the chats the server already knows were read since, for the device to take down. Nil from a server without the route or one that does not push to the device.

## 0.91.0

### Added
- `PullRequest` and `AgentSession.pullRequests`, `openPullRequest`: the pull requests a conversation opened, as a tailscode-server 1.61.0 listing carries them (url, repository, number, title, state, draft, checks, review). A word a client does not know reads as the quietest one it does (a state as closed, a check or review as unsaid), and one broken entry costs only itself.

## 0.90.0

### Added
- `MachineCores.lend`, `fastCores`, `canLend`, `mostLent`, `lentCPUs` and `CoreYieldingBackend.setCoreLend(_:)`: a 1.58.0 server lends agents the last fast physical cores while the person is here, never all of them.
- `MachineCores.Away.onLock`, `holds`, `canIgnoreHolds`, `offersChoices`, `countsLock`, `countsHolds` and `offeredTimes`: whether a locked screen counts as away, whether a film or game keeping the screen awake counts as the person being here, and the twelve away times from 1 minute to 2 hours (`choices`), with the seven earlier servers snap to kept as `earlierChoices`.

### Changed
- `CoreYieldingBackend.setCoreAway` takes `onLock` and `holds`; the two-argument form stays as an extension.

## 0.89.0

### Added
- `SelfUpdatingBackend.restartServerNow()`: asks a server to start over without waiting for its machine to go quiet, picking the turns it cuts off back up once it is running again. `BridgeBackend` speaks `POST /restart/now` of tailscode-server 1.56.0 and never falls back to the waiting route: a bridge from before it throws `AgentError.unsupported` saying to update it.

## 0.88.0

### Added
- `MachineCores.away` and `CoreYieldingBackend.setCoreAway(enabled:after:)`: the second switch, under leaving the fast cores free, that lends them back to agents while the person is away from the machine (`Away`: whether a desktop session is there to say so, the switch, how many seconds of nobody count as away from `Away.choices`, whether the person is away now and since when; `isAwayNow`). `BridgeBackend` speaks `POST /cores/away` of tailscode-server 1.55.0; `MockBackend` keeps the switch.

## 0.87.0

### Added
- `MachineCores` and `CoreYieldingBackend`: a server's processors (fast and efficient, grouped by physical core), whether its agents leave the fast ones to the person (`setCoreYield`), and a measurement of every core alone (`probeCores`), with `efficientShare` for what an efficient core does against a fast one. `BridgeBackend` speaks it to tailscode-server 1.53.0 and answers nil to an older server; `MockBackend.setMachineCores` gives the demo machine processors.

## 0.86.2

### Fixed
- A message queued behind a running turn, or a queued message whose model was changed, names a hosted agent's model the way a sent message does (`opencode/opencode-go/deepseek-v4.1-flash`), not by its bare id. The server read the bare id's first part as another agent and refused the turn the queued message started ("This conversation is with opencode. Carry it to go on with another.").

## 0.86.1

The server the Kit speaks to is called tailscode-server from its 1.52.0 on; until then it was claude-bridge. Nothing on the wire changed, and the Kit speaks to a server under either name.

### Changed
- The log category of `BridgeBackend`'s HTTP client is `tailscode-server` (was `claude-bridge`).
- The CLI's abstract, the documentation and the test fixtures say the new name.

## 0.86.0

What follows a move to one server: the old server is turned off on its machine, and a device that holds only the old server's password is let into the bridge.

### Added
- **`MachineAgentHosting.retireFormerServer(of:)`**: asks a server to turn off, on its machine, the service of the server an agent used to be reached through. Answers **`FormerServerState`** (`running`, `busy`, `off`, `absent`, `kept`; `isSettled` once nothing is left to turn off), nil for a server that cannot, an older bridge among them. `busy` is a server in the middle of a turn: the bridge leaves it up and turns it off itself when the turn is over, and asking again says what became of it. `BridgeBackend` asks `POST /former-servers/:agent/retire` (claude-bridge 1.51.0).
- **`MachineAgentHosting.key(provingFormerPassword:of:)`**: a server's password for a device that proves it held the password of the agent's former server, asked before the device is signed in. Nil when refused or not possible. `BridgeBackend` asks `POST /pairing/former`.
- `MockBackend.hold(formerServer:of:)`, `formerServer(of:)`, `formerServerRetirements` and `hold(key:forFormerPassword:of:)` script both.

## 0.85.0

One server. The Kit speaks to claude-bridge and, through it, to the agents the bridge hosts; the clients for `opencode serve` and omp-bridge are gone, and what is left of them is the little an app needs to move a saved server onto the machine's bridge. This release breaks source: the renames and removals are listed whole.

### Removed
- **`OpenCodeKit`**: `OpenCodeBackend` and everything under it (both protocol generations, their decoders, ledger, queue and model catalog). opencode is reached through a bridge that hosts it; its chats are sessions with `agentID` `opencode`.
- **`ServeManagerBackend`** and **`RestartableBackend`**: restarting and setting up `opencode serve` from a client. A bridge updates and restarts itself (`SelfUpdatingBackend`).
- **`CodingAgentBackend.readMarks(of:)`**: asking one server for the read marks another keeps. Every chat's marks are kept by the server that lists it.
- **`TurnWaitSupport.Reason`**: `unavailable` carries no reason, since the only one left is that the server has no such route. `MockBackend.replayingOpenCode` went with the decoder it replayed through.
- `codeagent --backend`, `diff`, and the `OPENCODE_*` and `OMP_*` environment: the CLI talks to a bridge (`BRIDGE_HOST`, `BRIDGE_PASSWORD`).

### Changed
- **`ClaudeCodeKit` is `BridgeKit`** and **`ClaudeCodeBackend` is `BridgeBackend`**: it was never Claude's alone, and now runs three agents. The wire is untouched.
- **`ConnectionProfile.makeBackend(password:policy:features:)` returns an optional**: nil for an entry that still names a former server. `ConnectionProfileStore.makeBackend(_:policy:)` follows.
- **`TurnWaitSupport`** is `supported`, `serverTooOld`, `unavailable` or `undetermined`; a backend with no waiting route answers `unavailable`.
- `TerminalStream` and `TerminalCommand.run` take any **`TerminalHost`**, not only a backend.
- **`BridgeBackend.availableModels()` asks the machine before it answers for it.** What a bridge hosts was known only after a health check, so a list read first, or read while the machine was asleep, was Claude's shortlist alone, and an app that remembers the last list forgot the models of opencode and Oh My Pi. The first read now asks `/status` itself, and a machine that cannot be asked, or whose agents cannot be listed, throws.

### Added
- **`FormerServer`** (`AgentCore`): what an app may still ask of a server it used to talk to. Whether it answers, the newest chats it lists, and its terminals, which is everything the move to one server reads. `DialectFormerServer` reads omp-bridge through its bridge dialect.
- **`FormerServerKit`** with **`FormerOpencodeServer`**: the same three answers from `opencode serve`, 1.x or 2.x, including the terminal a 2.x server lends.
- **`ConnectionProfile.isFormer`** and **`formerServer(password:)`**: an entry saved for `opencode serve` or omp-bridge is a former server. It connects to nothing and is read only to be moved.
- **`TerminalHost`**: a server that holds shells for its clients, whether or not it is a backend. `TerminalHostingBackend` is a backend that is one.
- `MockBackend(healthDelay:)`: a server on a machine that is asleep or out of reach, which answers nothing until whoever asked gives up.

## 0.84.0

A conversation says for itself whether it can be wound back, and a bridge winds back the chats of a hosted agent that can.

### Added
- **`ConversationState.canRevert`**: whether one of the person's messages can be wound back to in this conversation. It is the server's word on the conversation where the server gives one (`TranscriptSnapshot.canRevert`) and `BackendCapabilities.supportsRevert` otherwise, so a client asks the conversation and never the server alone: a bridge hosts several agents, and only a chat with one that keeps snapshots can be wound back there. A state cached before this was kept reads as unable until the next read.
- **`ClaudeCodeBackend.revert(sessionID:to:)`** and **`restoreRevert(sessionID:)`** (`POST` and `DELETE /sessions/:id/revert`, claude-bridge 1.49): a chat with opencode hosted by a bridge is wound back and restored the way one on opencode's own server is. A session read carries the standing revert and `canRevert`, and the stream says a revert stands, was undone (`revert`) or was made final (`revertCommitted`), so `AgentConversation` shows it on every device exactly as it does for opencode's own server. A turn holding the conversation is the `409` a conversation already asks again on after stopping it.

## 0.83.0

A feature can be declared to one server and not the next, and a saved server can change what it is without carrying its old password along.

### Added
- **`ClientFeatures.declare(_:to:)`** and **`declared(to:)`**: features told to the servers at these addresses and to no other, beside what every server is told. An app that reaches opencode through its own server on one machine and through a bridge on another asks only the second bridge for its hosted agents' chats (`agent-sessions`), so no chat is ever listed twice. A server is the same server however its address is written; another port is another server.
- **`ServerConfig.features`**, passed through `ConnectionProfile.makeBackend(password:policy:features:)`: what one connection says the app can show, in place of what the app declared for the server. For a connection that has to ask a server something the app's other connections to it must not.
- **`ConnectionProfileStore.replace(_:password:)`**: saves a profile with exactly this password, removing the one it had when given none. `save` keeps a stored password when handed nil, which is right for a rename and wrong for an entry that now points at another server.
- **`AgentType.hostedID`**: the id a bridge hosts opencode (`opencode`) and Oh My Pi (`omp`) under.
- `MockBackend(healthFailure:)`: a server that is not there, or one that wants a password.

## 0.82.0

A waiting message's level can be changed where it waits, and a client can tell where it can.

### Added
- **`BackendCapabilities.supportsQueueEffortEdit`**: whether a prompt the server holds in its queue keeps a reasoning level of its own that `editQueued(id:reasoningEffort:)` can still change. True for claude-bridge and omp-bridge wherever they keep the queue (both store an `effort` per item and take it on `PATCH /sessions/:id/queue/:item`, an empty string handing the item back to the session's level). False for opencode 2, whose inbox holds a prompt's words alone and keeps the level on the session.

## 0.81.0

An app can run one command on the machine it talks to, a bridge says which conversation each of an older server's ids was, and a machine without Claude Code reads as what it is.

### Added
- **`TerminalCommand.run(_:through:directory:timeout:progress:ending:)`**: one command typed into a shell the server lends (`TerminalHostingBackend`), read line by line until a line of its output says how it ended, the terminal closed again whichever way the run goes. This is how an app installs something on the machine it talks to when the server has no route for it. A run that ends or runs out of time throws `TerminalCommand.Failure` with the last twelve lines it printed.
- **`TerminalText`**: what a terminal's bytes spell as lines, with colour and cursor codes taken out and a line a program drew over (a progress bar, a prompt being edited) read as it last stood. Bytes may be cut anywhere.
- **`MachineAgentHosting.formerIDs(of:)`**, and `ClaudeCodeBackend`'s answer to it (`GET /agents/:id/former-ids`, claude-bridge 1.48.0): which conversation each id an older server listed a chat under was, so what a device kept under such an id (a pin, a draft) can follow the chat. A bridge older than the route, and every other server, answers none.
- **`ServerHealth.hasClaudeCode`**, read from `claudeInstalled` in a bridge's `/status` (true where the server does not say). On a bridge without Claude Code `availableModels()` leaves Claude's models out and `defaultModel()` is the first model a hosted agent offers.
- `MockBackend.hold(formerIDs:of:)`.

## 0.80.0

What a hosted agent asks leave for is a card, a hosted agent's chat takes that agent's own commands, and a message can choose how an agent works.

### Added
- **`ClientFeatures.permissions`** (`permissions`): what a client declares to be handed the leave a hosted agent asks for (claude-bridge 1.46.0). A client that does not declare it is never left waiting on a card it cannot draw, because the bridge then gives the leave itself.
- **Permission cards from a bridge.** `ClaudeCodeBackend` reads the bridge's `permissions` frame, always the whole list, as `BackendEvent.permission` for each ask that came and `.permissionResolved` for each that went (`BridgeEventDecoder.events(_:sessionID:)`), answers one with `respond(to:decision:)` (`POST /sessions/:id/permissions/:ask`; an ask nobody holds any more is no failure), and reports `supportsPermissions` from `permissions` in `/status`.
- **`TranscriptSnapshot.permissions`**: what is waiting on leave, answered whole by the session read, so a conversation reopened or reconnected holds exactly the cards the server does. `AgentConversation` adopts it, leaving out an ask this device already answered.
- **`CodingAgentBackend.availableCommands(directory:agentID:)`**: the slash commands of the agent a conversation is with (`GET /agents/:id/commands`). The default answers the server's own list, which is all a server with one agent has. `AgentCommand.Source.agent` marks them.
- **`MachineAgent.modes`** and **`currentMode`**: the ways of working an agent offers (opencode's build and plan). `SendPrompt.agent` reaches a bridge as the message's `mode`.
- `MockBackend.holdPermissions(_:for:)`.

## 0.79.0

A bridge can show the conversations its hosted agents hold themselves, and a client can tell which those are.

### Added
- **`ClientFeatures.agentSessions`** (`agent-sessions`): what a client declares to be shown the chats opencode, Oh My Pi and any other hosted agent keep in their own lists (claude-bridge 1.45.0). A client that still lists one of those agents directly leaves it undeclared, so no chat shows twice.
- **`BackendCapabilities.listsAgentSessions`**, read from `agentSessions` in the bridge's `/status`.
- **`AgentSession.isImported`**, read from `imported` on a row: the bridge found this chat in an agent's own list and did not start it.

## 0.78.0

A chat read on one device is read on all of them, even on a server that keeps no marks.

### Added
- **`CodingAgentBackend.readMarks(of:)`**, and `ClaudeCodeBackend`'s answer to it (`POST /marks/lookup`, claude-bridge 1.44.0, marks protocol 2): the last looks a bridge keeps for conversations by id, whichever agent on its machine holds them. opencode keeps no marks, so the bridge beside it keeps them, and an id it holds nothing for is left out. A bridge older than the route answers 404, which reads as `unsupported`.
- **`SessionMarkChange.updatedAt`**, sent as the patch's `updatedAt`: when the conversation last changed by its own server, so a bridge keeping the read mark of a chat it does not list dates "set aside" against that chat's clock.
- The waited-on turn's tail now carries its last words, the prompt that began it and their span (on master since 0.77.1).

## 0.77.1

The end of a conversation is painted before a read that needs it, never beside every read.

### Fixed
- **The tail was asked for on every refresh, and it is thirty records.** `adoptRecentTail` painted the end before each read, which a chat opening on a slow link needs and which a refresh following a record advance does not — that read is the end already, and the tail beside it is thirty records spent saying what it is about to say. Ten record advances of a turn being written on a 4 MB conversation read **77 MB before this and 8 MB after**, one record per advance: on the 56 MB conversation that wrote 4.29 GB to an iPhone's flash in 26 minutes, that is a few kilobytes per ten seconds of a turn instead of the conversation and a tail.
- **A refresh is not a reopen.** `reopened` says which one it is: a chat being opened or redialled paints the end first, and so do the cases only the whole conversation can answer, while a record advance, a stale nudge and a manual refresh read the end alone.

## 0.77.0

A chat follows the conversation from where it stands, instead of reading the whole of it again.

### Added
- **`CodingAgentBackend.transcriptStillBegins(with:for:)`**, and `OpenCodeV2Backend`'s answer to it: whether the conversation the server holds still begins with the message this device holds first, asked for a page of the records at the start. A suffix read says what was written after the newest message and a tail says the end, so neither can notice a conversation rewritten above them — a compaction, a revert — and the whole read used to be the only thing that could find out, on a timer, whether anyone had asked. `OpenCodeV2Client.openingMessages` asks the message route for the first records in ascending order, and the answer is the first message the transcript draws among them, because a session's model is written before its first prompt and drawn nowhere.
- **A read that did not begin at the conversation's first message carries what it learned about a turn the server left unfinished**, in `TranscriptSnapshot.sidecar` and in the `CutOffWatch` that `interruption(for:)` reads first. A turn that ended is decided by its own last record; a turn the server is still running cannot have been cut off at all, so a read that finds one says so without needing the prompt that opened it — which a read of a turn being written, beginning after that prompt by construction, could never find. A run of records that can do neither leaves no sidecar rather than claiming there is nothing to say.
- **`OpenCodeV2Backend.interruption(for:)` asks the server whether the turn is running before it reads anything**, and settles a turn from the last sixty records when the prompt that opened it is inside them: the walk from the first message is only for a conversation whose last turn is older than that.

### Changed
- **A turn still being written is read from the record before it, not whole.** A newest message still being written is not an anchor — its parts keep arriving under the same id — so every record advance during a turn answered with the whole conversation: a 56 MB conversation was read 86 times in 26 minutes on an iPhone Air, 5.67 GB downloaded and 4.29 GB written to flash in the same window, which iOS reported as a disk-writes exception 85 times over the daily budget and which the phone spent the morning being hot about. What the server wrote after the newest message before the turn's is the turn as it stands, a handful of records that joins exactly; the end is spliced on when the server has written nothing of the turn yet, and the whole conversation is read only when neither can be joined.
- **A record that moved, answered by an end that says nothing did, is read whole.** A message rewritten in place above the join — a shell that ended while the app was away, a seam written by a compaction nobody watched — moves the session's own record and appears nowhere in a suffix or a tail. That one case still falls back to the whole conversation, which is what the periodic read used to cover without being able to tell the difference.
- **A picture nobody has checked against the beginning of the server's conversation for ten minutes is checked with that page of records**, not by reading the whole of it: `pictureVerifiedAt` replaces `lastFullReadAt` and is set by a whole read or by a check that passed, where a suffix or a tail read cannot set it because neither says anything about the messages above the join. A chat opened onto a cache whose beginning is still the server's first message now never reads the whole conversation at all.
- **A partial read that found a message rewritten under its own id is installed.** A suffix or a tail read that came back with the same messages it already held used to be skipped on the count and the last id alone, which is right for messages that are only ever appended and wrong for the one being written: the record it read had the finished text and the chat kept the half of it that arrived on the stream.
- **`useCompactionClock` is `useClock`**: the picture check is on the same clock, and a test moves time the same way for both.

### Fixed
- **opencode 1.x reads its transcript on the transcript timeout.** `messages(sessionID:)` went through `sendLarge` without one, so a thirteen-megabyte conversation was read against the thirty-second request deadline every other call uses instead of the five-minute one every other transcript read gets, and a slow link turned the read into a retry.

## 0.76.1

A queued prompt that carries a file can be edited, and a finished compaction leaves its seam.

### Fixed
- **A compaction the stream says has ended is read back, so the seam it left stays in the chat.** The summary is written where the compaction stood in the conversation, never at the end of it, so a card that came down on the stream's word alone left the chat with no trace that anything had been summarized — and a read that continues from the newest message cannot bring the seam back either. Ending a compaction outside a read now reads the whole conversation once, which is what draws it.
- **`editQueued` hands a file back in the shape the prompt route reads it from.** The inbox keeps a prompt's file as its bytes, its type and where they came from (`{data, mime, source}`); the prompt route takes one by where to read it from (`{uri}`). An edit took the item out of the inbox and admitted its payload unchanged, so editing any waiting prompt with an attachment was refused with `Missing key at ["files"][0]["uri"]`, and the prompt — not just the file — was lost with it. A file is translated on the way back now: the recorded source where it has one, and the bytes as a data uri where the file only ever lived inline.

## 0.76.0

A chat asks the server only for what is new instead of reading the whole conversation again.

### Added
- **`CodingAgentBackend.transcript(for:after:)`**: what the server wrote after a message the client already holds, oldest first, with the status, the queue and a standing revert the server gives beside it. `nil` from a backend that cannot read from a position, and from one whose anchor is gone.
- **`OpenCodeKit` reads it from the message route's own cursor.** The route has no "after" parameter, but its cursor carries the position and the server builds one of exactly this shape itself: base64 of the message id, the page's order and which side of the id the page continues on. `OpenCodeV2Client.suffixCursor(after:)` builds that cursor and `suffixMessages` follows the returned pages until the server stops. An empty page is two different answers — nothing was written, or the anchor is gone because the transcript was rewritten — so `holdsMessage` asks after the anchor itself: 404 means the caller must read the whole conversation.
- **A conversation reads whole only when it has to.** `AgentConversation` continues from the newest message it holds a server transcript for, and reads the whole conversation instead when a revert stands, a compaction is under way, the newest message is still being written, a recovery refresh is due, or the last whole read is older than ten minutes.

## 0.75.0

A chat opens on its last messages instead of on the whole conversation above them.

### Fixed
- **The end of a conversation is painted from one small read, even when nothing is held.** The tail was only ever asked for beside a transcript this device already had: a chat opened for the first time, or on a cache that had been pruned, held nothing, so its only read was the whole conversation walked from its first message — 200 records at a time, tens to hundreds of megabytes, and nothing on screen until the last page landed. The tail is asked for on every open now, and a tail that does not meet what is held replaces it until the full read says the whole of it, rather than leaving the reader looking at the transcript they opened the chat to get past. It arrives marked provisional, so the cache still installs over it with the tail spliced back on top, and a tail a full read overtook adds nothing.
- **A read that failed is tried again on its own.** A conversation holding no transcript had one read and nothing else coming: the events that would have healed it were spent before the chat opened, and a session that has finished never advances its record. It is now asked twice more (a second, then four) while nothing is loaded; the record follower re-reads every tick until a transcript has landed; and the stale-turn nudge covers an idle conversation holding nothing. Leaving and reopening the chat is no longer the only way to make it fill in.
- **A transcript read has its own deadline.** One page carries the output its tools read — tens of megabytes — and the resource budget that suits a health check ended one mid-body over a relayed link, which was a chat that never filled in. Large reads now go out on a pool of their own with `ConnectionPolicy.transcriptTimeout` (300 s), so one fails on a network error rather than on a deadline meant for a probe.

## 0.74.1

A terminal on Linux reads its pty's frames as bytes, not as text.

### Fixed
- **The pty's socket on Linux speaks the protocol itself.** Foundation's `URLSessionWebSocketTask` on Linux decodes every text frame as UTF-8, and when one is not — a pty's output is free not to be, and a frame larger than one read of the socket arrives in pieces with a character cut between two of them — it fails the transfer from inside libcurl's callback. That failure calls back into the multi handle, so the process traps in `MultiHandle.performAction` with `CURLM_RECURSIVE_API_CALL`, which is how Tailscode died on open once a shell had drawn a full screen in neovim. `OpenCodeKit` now reads the pty over swift-nio on Linux: the upgrade is written and read by hand, so the replay opencode sends behind its `101` is kept; each message is handed over as the bytes the server wrote; and a message the server fragments is put back together before the reader sees it. Apple platforms keep `URLSessionWebSocketTask`, which is sound there.

## 0.74.0

A repository says whose each uncommitted change is.

### Added
- **`GitChange.owner`** (`GitOwner`: `sessionID`, `title`, `active`): the chat whose write the change is, as claude-bridge 1.43 traces it from its transcripts, and **`GitSnapshot.ownersTraced`**, true when the server looked. A change with no owner on a traced snapshot was looked for and not found; an untraced snapshot (an older bridge, or one still reading after a start) says nothing about whose anything is. An owner that cannot be read is dropped without losing the change.

## 0.73.0

A client can ask which conversation made which commit.

### Added
- **`WorkObservingBackend`** with `work(since:limit:sessionID:hash:)`, answering a `WorkLedger` of `WorkCommit`s: a commit, the conversation that made it, the paths it changed, whether a remote has it (`pushed`, nil for a repository with no remote) and the tag it shipped in (`release`). `ClaudeCodeBackend` reads claude-bridge 1.42's `GET /work`; a bridge from before the route answers nil, which is "cannot say" and never "made nothing". `MockBackend(work:)` answers the same questions for a check or a demo.

## 0.72.1

- Oh My Pi is told which provider a model goes through: a message and a queued message name it `provider/id`, because one id can stand behind several providers that are separate accounts (Grok through an xAI sign-in and through OpenCode Go) and the id alone left the bridge to pick one. A model whose provider is not known keeps going by its id, and Claude Code's and opencode's naming is unchanged.

## 0.72.0

An agent that signs in its own way says its key is the other way in.

### Added
- **`MachineAgent.Key.alternative`**: claude-bridge 1.41 marks a key this way for an agent whose own sign-in is the usual way in (Antigravity: a Google account first, a Gemini API key as the other way), so a client offers the key beside the sign-in instead of as a step every setup takes. Absent from older bridges and for every other agent.

### Changed
- The mock machine's sign-in leaves an agent that offered no model with its default one, as a key or an install already did, so a demo agent signed in from its card has a model to pick.

## 0.71.0

A chat full of screenshots costs a device what it shows, not what it carries.

### Added
- **`EmbeddedFileShelf`**: opencode hands a picture a tool read back as a `data:` URL inside the part that names it, and a transcript with a dozen screenshots held tens of megabytes of base64 as strings for as long as the chat was open. The bytes go to a shelf under the caches folder while the page that carried them is decoded (`ShelvedURL` on opencode 2's tool content and 1.x's file parts, a prompt's inline files the same) and the part keeps a short `embedded:` reference that `attachmentData` reads back. A file nothing asked for in a month is cleared, and the oldest past a gigabyte.
- **`HeldTranscripts.release()`**: a bridge's held transcripts and lists, kept to be answered "unchanged", are let go when a client is asked for memory back, and a copy nobody has asked about in ten minutes is dropped on the next read; they were held per server for the life of the process.
- **`HTTPClient.sendLarge`**: on Apple platforms a transcript page is received into a file and read mapped. A 57 MB page gathered in memory by `URLSession` held an iPhone XS at 362 MB at the moment it arrived; received to a file, opening that chat peaks at 50-54 MB, and an iPad Pro at 142 MB where it was 277-366.

## 0.70.0

A named video plays on any device, and a server knows what the app shows.

### Added
- **`mediaStream(for:playback:)`** on `MediaStreamingBackend`: an Apple client asks for `.apple`, and a bridge with ffmpeg answers with a copy AVFoundation reads (a WebM, a Matroska or an Ogg converted once); the answer carries the served type and size. `streamingURL(for:)` stays as the `.any` reading.
- **`MediaDownloadingBackend`** and `fetchFile(_:to:)`: a file streams to disk as it arrives (`FileDownload`, a data delegate writing a `.part` sibling and moving it into place), and opencode 2 downloads a named file that way instead of holding it in memory.
- **`ClientFeatures`**: what the app shows, declared once and sent on every request as `X-Client-Features` (`media-by-path`), so a bridge can tell its agent that a path it writes shows the file.

## 0.69.0

A file an agent names by its path can be fetched and played.

### Added
- **`ServerFile`**: a file on the conversation's machine known only by the path an agent wrote rides as a `FileReference` under `/files/raw?path=`, with a revision so a client caches each naming apart. Every backend reads such a reference from its own server: the bridges' `/files/raw`, opencode 2's `/api/fs/read`, and opencode 1.x's `/file/content`, which sends pictures only.
- **`MediaStreamingBackend`**: a bridge hands a player a ticket URL for one file (`POST /files/ticket`) that AVPlayer and mpv stream and seek in without the password. A bridge from before tickets answers nil, and a client then fetches the whole file. `MockBackend` serves `serverFiles`.

## 0.68.0

opencode 2 costs a phone less.

### Changed
- **opencode 2 events are passed over before they are decoded**: one connection carries every session's tokens, so a conversation's stream skips an event that does not name its session, and the session listing skips every event type it does not act on, by a byte search (`SSEvent.mentions`) before any JSON is read. On an iPhone XS the listing alone had been decoding about a second of every thirty-five while another session streamed.
- **`JSONValue` decodes in the order payloads hold their kinds** (strings, objects, arrays, numbers, booleans), so a string no longer pays for three thrown errors. The decoder is strict about kinds, so values are unchanged.
- **An opencode 2 transcript reads its status beside its messages**: the running set, the record and the inbox go out with the first page, and a cut-off turn reuses the inbox it already read.

## 0.67.0

A workflow's agents sit on its card on opencode.

### Added
- **`SubagentSummary.workflowAgentType`**: the type every backend gives an agent a workflow run fanned out (`workflow-subagent`, claude-bridge's word).
- **opencode 2 workflow children**: a child session the workflow runtime tagged (`metadata.workflow`: the run, the call that started it, the agent's label) is a workflow agent with its run id, its spawning call as `toolUseID`, its label as its title and its start time, so a client seats it on the call's card instead of listing it as a nameless subagent.

## 0.66.0

opencode 2 holds a shell too.

### Added
- **`OpenCodeBackend` is a `TerminalHostingBackend`**: on opencode 2 the terminal is opencode's own pty (`/api/pty`, its WebSocket and its resize), spoken in the same `TerminalFrame` wire the bridges send. Positions the server counts in UTF-16 units are kept as the byte positions a `TerminalLink` resumes from, keys leave through the socket the terminal is read on with a character cut in two held back, a quiet connection is pinged, and a closed socket is told apart as a shell that ended, one the server let go, or a drop. The desk travels in the pty's title. opencode 1.x still holds none.
- **`ShellMarks`**: the folder a shell stands in and the program in front, read from the shell's own marks (systemd's OSC 3008, OSC 133, OSC 7, OSC 1337), or by the alternate screen for a shell that marks nothing, so the pane's caption and the folder it follows work on opencode as they do on a bridge.

## 0.65.1

### Changed
- **`MockTerminalWorld`'s shell is bash**: the mock names itself `bash` and refuses an unknown command in bash's words, so a demo shows the shell the author's machines run.

## 0.65.0

A shell a server holds.

### Added
- **`TerminalHostingBackend`** — a server that holds shells for its clients (claude-bridge 1.38+, omp-bridge 0.19+): list, open, read one, close, resize, send input, and the terminal's output as a stream of `TerminalFrame`s read from a byte position. The shell runs on the machine the agent works on and outlives the client that opened it.
- **`TerminalLink`** — one client's hold on one terminal: a stream that drops is asked for again from the byte it reached, so nothing is drawn twice and nothing is missed; keys leave in the order they were pressed, several at a time on a slow connection; a resize sends the last size asked for; a shell that ended and a server that no longer holds it are told apart.
- **`TerminalWire`** — the wire both ends share: `TerminalInfo` (shell, folder, the program in front, size, the desk that opened it), `TerminalOpenRequest`, and `TerminalFrame` with `TerminalFrameReader`, which reads frames out of pieces of any size and skips a kind it does not know.
- **`TerminalHost`** — what a bridge runs: `TerminalHall` and `TerminalSeat` start the account's login shell on a pseudo-terminal with `posix_spawn` (its own session, the terminal as its controlling one, none of the server's descriptors or secrets), keep the end of its output in a ring a late reader is started over from at a safe byte with the modes it missed (`EscapeScanner`), read the shell's folder and the program in front from the process, and close a shell left idle at its prompt.
- **`BackendCapabilities.supportsTerminals`**, from the bridge's `/status`.
- **`MockTerminalWorld`** for `MockBackend`: a shell with no machine under it, for demos and tests.

## 0.64.0

The experts a claude-bridge keeps.

### Added
- **`MachineExperts`** — a server that keeps experts (claude-bridge 1.37+): list, read (optionally proving the bench), create, change, delete and draft an expert (from a conversation or a skill), its skills, notebook (live and retired notes, one note's body), journal and brief, running its guards, starting a task, and a task's debrief: read it, finish the task (the debrief drafts in the background) and decide its proposals.
- **Wire types** — `MachineExpert` with its `ExpertBenchItem`s (proved state, facts and holder), `ExpertGuard`s (metric, latest run, history, `failingSince`), `ExpertNotebookFacts`, `ExpertJournalEntry`, `ExpertTaskRef`; `ExpertDebrief` with its `ExpertProposal`s; `ExpertDraft`, `ExpertChange`, `ExpertTaskRequest`, `ExpertDebriefDecision`, `ExpertSkill`, `ExpertBriefPreview`. Every list is read element by element, so one this client cannot read is left out rather than losing the rest.
- **`BackendCapabilities.supportsExperts`**, from the bridge's `/status`, and **`AgentSession.expertID`**, the expert a conversation is a task of.
- **`MockExperts`** for `MockBackend`: experts, notebooks, journals and debriefs kept in memory for demos and tests.

## 0.63.1

An edit that meets a refusal still puts back the rest of the queue.

### Changed
- **`OpenCodeV2Backend.editQueued` admits every item it took back**, not up to the first one the server refuses, so a request lost on a flaky tailnet costs the message it touched rather than everything queued behind it. The refusal still reaches the caller.

## 0.63.0

opencode 2's queue can be edited and cancelled from any client.

### Added
- **`OpenCodeV2Backend` edits and cancels a waiting prompt.** The inbox has no edit of its own, so a rewrite takes the prompt and everything behind it back out and admits them again in the same order under the same ids, the rewritten one carrying the new words: the queue keeps its place and its identities, and what each item carried — files, agents, skills, its delivery — goes back with it. An edit never wakes the session, so the running turn or the Stop that paused the queue still decides when the queue goes. Cancelling reads the inbox first: an id the server no longer holds has started, and answers `QueueError.alreadyStarted` rather than a cancellation that quietly did nothing.
- **`BackendCapabilities.supportsQueueEdit` for opencode 2**, so the Apple clients offer the edit they already had for a bridge's queue.

### Changed
- **`OC2InboxItem` reads `delivery`**, which a rewrite hands back with the item it belongs to.

## 0.62.0

A stopped answer says so, and opencode 2's turn wait says when the turn ended.

### Added
- **`ChatMessage.isHaltedByHand`.** Whether an answer was stopped by a person, on any machine, read from the finish reason the server recorded (`aborted`, `cancelled`, `interrupted` and the other words for it). A client can treat a stop as the person's own decision rather than a turn that finished.

### Changed
- **opencode 2's wait carries the ending's time.** `TurnWaitResult.endedAt` is the last answer's completion time from the transcript, as claude-bridge and omp-bridge already send, so a card or a notice settled from a wait is dated by the server's clock rather than by when the phone woke to read it.

## 0.61.0

A line the harness wrote is a note, not a prompt.

### Added
- **A bridge message's `notice` becomes a note.** claude-bridge 1.35.0 says beside the sentence it always sent that a message is the harness reporting work back (a background command or agent ending). `ClaudeCodeBackend` turns such a message into the `.workFinished` note opencode 2 already sends, so every client draws a quiet line between turns instead of a prompt in the reader's voice. An older bridge, and a word this Kit does not know, read as before.
- **`ChatMessage.reportsWorkBack`.** Whether a message is the server's note that work the agent left running has ended.

### Changed
- **Work coming back ends the answer before it.** The reducer's test for an answer arriving again under a second id stopped at the last prompt; a harness line used to be one. It now stops at a note that reports work back too, so the answer the agent gives to it is never folded into the one before.

## 0.60.0

A phone can hand a notice it would hold to the bridge that pushes to it, and a desk says when each look happened.

### Added
- **`DeskHeldNotice` and `holdNotice(_:)`.** A device that raises its own notice while its person is at a desk hands it to a claude-bridge 1.33.0 that pushes to it (`POST /push/hold`), which sends it through APNs once they leave; `false` from a bridge that cannot. A protocol requirement, so it dispatches through `any CodingAgentBackend`.
- **`DeskReport.lookedAgo`.** Seconds before the report each look happened, so a bridge never mistakes a look from before a held notice for one after it.
- **`DevicePushRegistration.deviceID`.** The installation, so a bridge applies the device's quiet-at-desk rule to its Live Activities whether or not it can start them.

### Changed
- **`DeskPresence` reads leniently.** One look a server wrote oddly costs only itself, and a look in the same second as a notice counts as after it, since bridges write whole seconds.

## 0.59.0

A desk says when its person is at it, and a phone can stay quiet while they are.

### Added
- **`DeskReport`, `DeskPresence` and three backend calls.** A desktop client reports how long since the last input on its desktop, whether the screen is locked, whether it is leaving and the conversations it had on screen (`reportDesk`, `POST /presence`, false from a bridge that keeps no desks); a device reads what a server knows (`deskPresence`, nil from one that keeps none), merges several servers' answers (`DeskPresence.merged`), judges who is at a desk by its own patience (`occupied(awayAfter:)`) and holds a background wait until nobody is (`deskAwayRequest`, `GET /presence/wait`). claude-bridge 1.32.0 and omp-bridge 0.17.0 answer them; protocol requirements, so they dispatch through `any CodingAgentBackend`.
- **`DevicePushRules.quietAtDesk` and `awayAfter`.** A device asks a bridge to hold its pushes while its person is at a desk and to hand over what is still unread once they leave.

## 0.58.0

A listing says whether a conversation's own turn is open, and a bridge says it starts cards.

### Added
- **`AgentSession.turnOpen`.** claude-bridge's listing has long sent `turnOpen` beside `active`; the Kit now carries it, so a client can tell a conversation running a turn from one whose only activity is agents or background work left running between turns. Nil from a server that does not say.
- **`DevicePushRegistration.Receipt.startsCards`.** claude-bridge 1.31.0 answers a device registration with `startsCards: true` once it holds the device's push-to-start token, so a device knows to hand the token to a bridge that has not taken it yet. Nil from an older bridge.

## 0.57.0

A server can start a Live Activity for a turn the phone did not send.

### Added
- **`LiveActivityStarter`, on `DevicePushRegistration.liveActivity`.** A device hands claude-bridge 1.30.0 its ActivityKit push-to-start token with which installation it is, the profile and the name it gives that machine, whether it follows turns started elsewhere, how many cards may stand at once and the chats it muted, so the bridge can start a card on the phone for a turn sent from a desktop, a queue, a schedule or the machine itself. Nil, as from every device before it, starts nothing.
- **`LiveActivityRegistration.deviceID`.** A card's registration names its installation, so a server pushes one conversation's card to every device following it and never starts a second card where one stands.

## 0.56.0

A Live Activity's server can open the Dynamic Island when a turn ends.

### Added
- **`LiveActivityRegistration.endAlert`.** claude-bridge 1.29.0 reads it and, at the ending it pushes, alerts the card so the Dynamic Island opens on how the turn ended: `"silent"` without a sound, `"sound"` with one, nil (the default, and what every app before it sends) settling the card in place as before. It is left out of the body when nil.

## 0.55.0

A usage window says whether the provider is refusing it.

### Added
- **`UsageQuota.Gauge.refused`.** claude-bridge 1.27.0 reads Anthropic's own verdict off the last response a turn got and sends it beside the window's figure: `true` while requests through the window are refused, `false` while they are answered, even past the cap. A refusal and a reading rounded up to 100 % are the same fraction, so this is what lets a client folding several machines' readings keep a real wall and drop a rounded one. An older bridge, and a window no turn has spoken about, leave it nil, and stored gauges decode as before.

## 0.54.0

A listing row can quote the answer nobody has read yet.

### Added
- **`AgentSession.lastWords`.** claude-bridge 1.26.0 puts the opening of the answer that closed a chat's last turn on its listing row as one plain line (`lastWords`), and only on a row that may still be unread, so a list can say what an agent said instead of only that it finished. The Kit carries it; a server that does not quote, and a row that has been read, leave it nil.

## 0.53.0

A workflow agent knows which run it belongs to.

### Added
- **`SubagentSummary.workflowRunID`.** claude-bridge 1.24.0 names the run that fanned each workflow agent out (`runID` on `GET /sessions/:id/agents`, the `Run ID` its Workflow call answered with), and the Kit carries it, so a client seats every agent on the run that ran it instead of guessing from timestamps. An older bridge names none and the agent decodes as before.

## 0.52.0

A failed turn a bridge kept reads as failed.

### Added
- **`ChatMessage.error` from a bridge's answer.** A message that claude-bridge or omp-bridge serves with an `error` (omp-bridge 0.13.0 keeps the provider's words on a turn that failed — a provider out of credits answering HTTP 402, say) carries it, so a chat opened after its turn failed shows the failed card with its reason instead of a prompt nobody answered. An empty error is none.

### Notes
- omp-bridge 0.13.0 keeps chapters on the same wire as claude-bridge 1.22; `ConversationState.chapters` fills for omp chats with no Kit change.

## 0.51.1

A dropped connection says so in a sentence.

### Fixed
- **`AgentError.connection` carries a sentence, never an error dump.** `HTTPClient` used to put `String(describing:)` of the transport error in it, so a send that dropped on a cellular network read `Not sent — Connection error: Error Domain=NSURLErrorDomain Code=-1005 … UserInfo={_kCFStreamErrorCodeKey=-4, …}` and a connect screen read `Unreachable: Error Domain=…`. `TransportWords.sentence(for:)` names the situation (the connection dropped, the server took too long, this device is offline, nothing is answering at that address, the address could not be found, no secure connection, an unreadable answer) in all ten languages, for `URLError` on every platform and for AsyncHTTPClient and SwiftNIO errors on Linux; the error itself goes to the `http` log. Retryability is unchanged.
- **"The server can't be reached right now." is translated.**

## 0.51.0

A conversation's chapters, from the servers that keep them.

### Added
- **`ConversationChapter`.** One stretch of a conversation under one title: where it began (the person's message, by turn and id), when, who named it (`Namer`: prompt, model, person, agent, schedule, fork, kept; an unknown word reads as `model`) and, once the next began, a one-sentence gist of what it came to.
- **`ConversationState.chapters`**, adopted from `TranscriptSnapshot.chapters` on every read and from `BackendEvent.chapters(_:revision:)` on the stream. claude-bridge 1.22 and later serve them; every other backend leaves the list empty. A list counted lower than one already held (`chaptersRevision`) is never adopted, so a read that left before a rename and lands after it cannot undo it.
- **`MockBackend(chapters:)` and `setChapters(_:for:)`**, and `subscriptionCount`, for demos and tests.

## 0.50.0

A device tells a bridge what it wants to hear about, and a wait can be held until the work is over rather than the turn.

### Added
- **`DevicePushRules` on `DevicePushRegistration`.** The device's notification choices as a bridge reads them: when finished work is news (`settled`, `everyTurn`, `failures`, `never`), the shortest work worth a push, whether approvals and questions are, and the muted chats. Left out, the bridge keeps its own default.
- **`turnWaitRequest(for:until:)` and `TurnWaitUntil`.** `.workSettles` asks claude-bridge and omp-bridge (`until=settled`) to hold the wait until nothing is running, carried or queued for the conversation; `TurnWaitResult.settled` is `true` when the bridge did, and `duration` and `toolCount` then cover the whole stretch of work. A bridge that predates it answers at the turn's end and leaves `settled` out. A protocol requirement with a default, so a call through `any CodingAgentBackend` reaches the Claude backend's own.

## 0.49.0

One event connection per opencode 2 server, and a Claude conversation's window as its agent measures it.

### Added
- **`MeasuredContext` and `ContextMeasuring`.** `ClaudeCodeBackend.measuredContext(for:)` asks claude-bridge (`GET /sessions/:id/context`) what fills a conversation's window, as the Claude Code CLI counts it: system prompt, tools, memory files, skills, agents, messages split by kind, the autocompact buffer, the window size and the auto-compaction threshold. `nil` is *cannot say*; an omp backend never asks.

### Changed
- **opencode 2 shares one `/api/event` connection per server** (`OpenCodeV2EventHub`). Every conversation, watched session and the chat list joins it; a late subscriber is handed the `server.connected` frame it missed; the last to leave hangs up.
- **opencode 2's model catalog is read at most every five minutes per server**, with concurrent reads sharing one request and a failed read not held.

## 0.48.1

### Fixed
- **A transcript held from before the sidecar was known** is read again whole instead of handed back on a 304 without its goal, so the goal chip no longer stays empty after a bridge is upgraded under a running app or its first `/status` read failed.
- **opencode 2's cut-off card survives a liveness read that failed.** The transcript read recorded "nothing cut off" even when it could not tell, and the interruption lookup after it answered from that record and took a real card down.

## 0.48.0

A refresh reads a conversation once, a list that has not moved costs a header, and a turn waiting on its provider says so on every server.

### Added
- **`TranscriptSnapshot.sidecar`** (`TranscriptSidecar`: the goal and the cut-off turn) and **`BackendCapabilities.transcriptCarriesSidecar`**. A bridge that reports `"detail": 1` and opencode 2 answer both beside the messages, so `AgentConversation` asks for neither separately; on a bridge the goal lookup was the whole conversation downloaded a second time, and on opencode 2 the interruption walked the transcript again.
- **Provider retries from the bridges.** A `retry` frame and the session read's `retry` become `BackendEvent.retry` and `TranscriptSnapshot.retry` for Claude Code and omp, the state opencode's retries already fed.

### Changed
- **`ClaudeCodeBackend.listSessions`** reads conditionally and hands back the held rows on a 304; `goal(for:)` goes through the validated transcript read on a bridge that carries the sidecar.
- **A bridge transcript is decoded a message at a time**, so one unreadable message is left out instead of failing every read of its conversation.
- **opencode 2's session list follows its cursor** (up to ten pages); one page of 500 dropped the oldest conversations.
- **An omp machine offers no goals and no background stop**, which its bridge does not have.

### Fixed
- **A superseded stream connection no longer reports itself detached**, which could flip every open chat to reconnecting after a redial.

## 0.47.0

A machine's schedules and the ACP agents a claude-bridge hosts are spoken here.

### Added
- **`MachineScheduling`** (claude-bridge, omp-bridge): a machine's schedules, made, changed, run now and deleted (`MachineSchedule`, `ScheduleRule` with the machine's own next-time arithmetic, `ScheduleRun`, `ScheduleDraft`, `ScheduleChange`); `BackendCapabilities.supportsSchedules` from `/status`.
- **`MachineAgentHosting`** (claude-bridge): the ACP agents a machine runs beside its own — added, proved, installed from the registry, given a brain or a key, signed in over a relayed terminal (`MachineAgent`, `LocalBrain`, `RegistryAgent`, `AgentSignInRelay`, `AgentBrainChoice`); `BackendCapabilities.supportsMachineAgents`.
- **Agent models in the catalog.** A claude-bridge that hosts agents lists their models with `ModelInfo.agentName`, the agent's id as provider, and a turn on one is sent as `agent/model`. `AgentSession.agentID`, `agentName` and `isScheduled` say which agent a conversation is with and whether a schedule made it.
- **`MockBackend`** keeps schedules, agents and a registry in memory for the demo.

### Changed
- **`HTTPClient.send`** has a discardable result.

## 0.46.0

A long conversation no longer rewrites its whole transcript to the phone's flash every half minute.

### Changed
- **A heavy transcript is written no faster than a flash budget allows.** A write replaces the whole file, so a conversation that grew to tens of megabytes cost that much each time `AgentConversation` persisted it: at the thirty-second streaming floor a forty-four-megabyte one wrote a gigabyte in twelve minutes, and iOS reported the app for writing over a gigabyte in a day. A transcript under a megabyte is written as before; a heavier one goes without another write for as long as its weight divided by thirty-two kilobytes a second, mid-stream and at the end of a turn alike, and the write it owes is made when that time is up with the newest transcript rather than dropped (`TranscriptWriteBudget`).

### Added
- **`SessionCache.lastStoredBytes(for:)`**, zero by default. `FileSessionCache` reports what its last write of a transcript put on disk, which is what the conversation spaces its next write by.

## 0.45.0

A bridge can be asked to start over whether or not a newer build is waiting.

### Changed
- **`SelfUpdatingBackend.restartServer()` restarts with or without a build waiting.** `ClaudeCodeBackend` asks `POST /restart`, which a bridge holds behind its own quiet wait exactly as a restart onto a new build, and falls back to `POST /update/restart` only when the bridge answers `404` because it is from before the route. A refusal (`409`) comes back as the status that explains it either way.

## 0.44.0

Coming back to a conversation shows its latest messages after one small read instead of after the whole transcript.

### Added
- **`CodingAgentBackend.recentTranscript(for:limit:)`**, `nil` by default. opencode 2 reads the newest messages and whether a turn is running in two small requests.
- **`AgentConversation` reads the end of a held conversation ahead of the whole of it.** A refetch of a conversation whose older messages are already held (the cache seeded them, or the chat was open a moment ago) asks for the newest thirty beside the full read, before the wait at the process-wide gate, and when the oldest of them is a message already held it shows everything held before that message and the server's account of the rest. A conversation of two thousand messages used to show what an agent said while a phone was away only once every page of it had been read, megabytes of tool output on a mobile link. A tail that does not meet what is held, a backend that cannot read from the end, and a conversation nothing is held for behave as before, and the full read still installs the conversation whichever lands first.

## 0.43.0

A message queued behind a running turn lives on the server, so every client of the conversation shows the same queue and can edit or cancel it.

### Added
- **`AgentConversation.enqueue(_:id:kind:model:reasoningEffort:agent:attachments:)`, `editQueued(id:text:model:reasoningEffort:)`, `cancelQueued(id:)` and `resumeQueue()`.** With nothing running an enqueue starts at once, as a send does, and the result says so; otherwise the prompt waits on the server and the server starts it when its turn comes. The id makes it safe to repeat: a call still out is shared, one that succeeded is answered without a second request, and one whose answer was lost goes out again under the same id, which the server recognises. A prompt that started refuses an edit or a cancel with `QueueError.alreadyStarted` (words for a person in every shipped language) and is dropped from the queue held here.
- **`ConversationState.queue` and `queuePaused`, `BackendEvent.queue(QueueSnapshot)` and `TranscriptSnapshot.queue`.** The queue is always announced whole. A read outranks an event older than it and an event heard while a read or a request was out stands over it, the discipline the conversation already keeps for the rest of what a server says. A state cached before the queue existed still decodes, with an empty queue.
- **`QueuedPrompt`, `QueueSnapshot`, `EnqueuePrompt`, `EnqueueResult`, `QueuedPromptEdit`, `QueueError`.** And on `CodingAgentBackend`, `enqueue(sessionID:prompt:)`, `editQueued(sessionID:id:edit:)`, `cancelQueued(sessionID:id:)` and `resumeQueue(sessionID:)`, which throw `AgentError.unsupported` by default.
- **`BackendCapabilities.supportsServerQueue` and `supportsQueueEdit`**, false by default. Where they are false a client keeps its own device-local queue, as before.
- **Claude Code and oh-my-pi.** Both bridges speak the queue on one wire: `queue` frames, the `queue` and `queuePaused` fields of the session read, and the routes under `/sessions/:id/queue`. The capability is on only when the bridge's `/status` reports `"queue": 1`, read once per server (from a health check or the first transcript read), shared by every backend for that server and read again after ten minutes; a bridge too old to say stays off, and one that could not be asked is asked again rather than written off. A `409 already_started` is `QueueError.alreadyStarted`. A transcript the bridge answers 304 still carries the queue as it is now, read from the queue route, because the validator was made for the transcript.
- **opencode 2.** Its inbox is the queue: the transcript read carries `GET /api/session/:id/inbox`, the stream is seeded with it when a connection opens, and `session.inbox.enqueued`, `delivered` and `cancelled` become `.queue` events (a prompt enqueued while the session is known to be idle is not shown for the milliseconds before it starts). An opencode 2 prompt delivered after a connection opened onto a waiting queue now becomes its message instead of being lost. `supportsQueueEdit` is false, and cancelling, resuming and a queued slash command throw `AgentError.unsupported` because the server has no route for them that this client knows. opencode 1 is unchanged.
- **`MockBackend(serverQueue:)`** keeps a scriptable server queue: `serveQueue`, `announceQueue`, `startQueued`, `serveTranscriptStatus` for busy or idle, idempotent enqueue, a Stop that pauses, and `recordedEnqueues`, `recordedQueueEdits`, `recordedQueueCancels` and `recordedQueueResumes`.

### Changed
- A prompt delivered by opencode 2 now also announces the queue it left, so its `session.inbox.delivered` decodes to a message followed by a `.queue` event.
## 0.42.3

A compaction ends when the server says it has, on every backend.

### Fixed
- **"Compacting" no longer outlives the compaction.** A chat could keep its compaction card, and hold every prompt queued behind it, until the app was restarted. A compaction now ends when the transcript holds its seam even if the finish was never heard; on Claude Code, when the turn it ran in closes; on opencode, when a read says nothing is being summarized, an answer now asked after the transcript it is worked out of so a finished compaction is no longer handed back as running; and in any case after half an hour without a word. A repeated start trailing a finish no longer reopens the card, and a seam that ended one compaction never ends the next.

## 0.42.2

An opencode 2 server's folders open and its levels stick.

### Fixed
- **A folder in the picker opens.** opencode 2 lists a folder relative to the workspace it answered for, so `Dev/android/` under `/home/marcus` was not a path a client could ask again. The listing's own `location` is now the root its entries hang from, and an entry outside it (`../../etc/alsa/`) resolves to its absolute path.
- **A level picked without a model lands on the session.** A chat opened on one desk and continued on another keeps the model the session already carries, and its record now says the level, so the next client no longer reads the server deciding. A level nobody named is never waited for, and the wait for the selection to settle is five short round trips instead of three.

## 0.42.0

A request names how long its cache writes live, so a client can say whether the prompt cache is still held.

### Added
- **`MessageUsage.cacheLifetime`.** An hour when any cache write the request made was cached for an hour, five minutes when that is all there was, and nil when nothing was written (a request that only read the cache says nothing about how long it lives). The claude bridge already sends the two write lifetimes apart on a message's `context` and `usage`; the Kit was adding them back together and dropping the lifetime. Optional and additive: an older bridge, or a transcript saved before this, decodes with it absent.

## 0.41.0

A long conversation is read, kept and refetched in bounded work, so a process that holds many of them stays quick when one stalls.

### Added
- **`AgentConversation.setRefreshPriority(_:)` and `RefreshPriority`.** A conversation says whether it is on screen (`.foreground`), ordinary (`.normal`, the default) or only kept alive to follow a turn (`.background`), and a refetch that is already waiting moves with it.

### Changed
- **One gate for every transcript refetch.** A reconnect, a resync, the stale-turn nudge, record-following and a hub redial all go through `RefreshGate`: two at a time per process, the highest priority first, refetches asked for one conversation while one is queued share it, and a turn is a 20-second lease so a server that has gone quiet cannot hold up the rest. A process that stalls past the stream's 20 seconds used to refetch every conversation it held in the same instant.
- **The reducer's rename check is cheap.** It rejects by byte count before it walks a single grapheme, so rebuilding a 4000-message, 22 MB transcript went from 230 ms to 9 ms. The answer is the old algorithm's on 400 random transcripts. `MessageReducer.revision` counts every event that can change the snapshot.
- **Persisting skips on an unchanged revision** instead of deep-comparing the whole transcript, and the compare and the encode run off the conversation actor. A mid-turn write is still at most every thirty seconds; the interval now restarts on every persist handed to the writer, so a refetch that finds nothing new can delay the next one by up to that long.
- **The cache seed no longer delays the live read.** It decodes beside the refresh and can never overwrite a transcript that has already loaded, an empty one included.
- **`FileSessionCache` prunes itself.** Once per directory per process, off the main path: files untouched for 60 days go, then the least recently used until the directory is under 256 MB. A transcript this process has read or written is never removed, and reading a file counts as using it.
- **`BridgeTranscripts` is bounded by bytes as well as count**: 64 MB of decoded transcripts beside the twelve it already held, the newest always kept; `If-None-Match` handling is unchanged.

## 0.40.0

A client can tell a device that is connected from one that was merely seen, and a refused Tailscale credential from a failed request.

### Added
- **`TailscaleDevice.connectedToControl`.** The Tailscale API's own flag for whether a device is connected right now, decoded from the device listing. `TailnetScanner.scannableDevices` trusts it over `lastSeen`, which only approximates it: a device that slept a minute ago is no longer asked, and one that is awake but quiet no longer drops out of a scan.
- **`TailscaleClient.isRejection(_:)`.** True for a 401 or 403, the two answers that mean the token itself is expired, revoked or mistyped, so a client can tell the person to replace it instead of retrying a request that will fail the same way for as long as the token is kept.

### Changed
- A visionOS device is skipped by the scan like a phone or a TV: it never hosts an agent.

## 0.39.0

A client can tell how far a server's clock is from its own, without asking.

### Added
- **`ServerClockLedger`.** Every answer a server gives carries a `Date` header, and `HTTPClient` now
  notes it: the header names the second the reply was sent, so half a second is added back, and the
  device's side of the reply is the middle of the round trip. `reading(for:)` answers with the
  median skew of the last eight samples a host gave in the last ten minutes (positive when the
  server runs ahead) and nothing for a host that has not answered yet, so a surface can say *no
  reading* instead of *in sync*. A round trip over five seconds is not a measurement and is dropped.
  It costs no request of its own.

## 0.38.0

A voice call has a wire, a machine can say what it cannot do yet, and a pairing link carries a person to a server.

### Added
- **`VoiceKit`.** The wire a voice call speaks between a client and its gateway: versioned JSON control frames, 24 kHz PCM16 audio frames and the gateway's health; the umbrella re-exports it, and the engine can be stopped or need setup, with the gateway saying what it is doing while it loads.
- **`SetupKit`.** The wire a daemon speaks to say what its machine can do and to fix what it cannot: checks with stable ids and facts, and fixes as jobs the machine does or one command the person must run.
- **`PairingKit`.** The `tailscode://connect` pairing link with strict parsing, a pure-Swift QR encoder (versions 1 to 12, all four correction levels) checked against OpenCV's decoder, and a terminal renderer that draws the code in explicit black and white cells so it scans on any theme.

## 0.37.0

A Mac that streams a simulator can be watched, read and touched from any client.

### Added
- **`PreviewKit`.** `PreviewClient` speaks to previewd, the daemon that runs an app on a Mac's simulator: the doctor's checklist and fixes (rows may be marked optional so an extra never reads as a Mac that is not ready), sessions, the picture as a length-prefixed stream of JPEGs with heartbeats so a still screen is not mistaken for a dead link, and the session's own events. `HTTPClient.byteStream` delivers a response body chunk by chunk on both transports, because a picture sent as it changes cannot be read a byte at a time.
- **What the screen has been, and what is on it.** The kept pictures and where two of them differ, a replay of the last seconds, the screen in other appearances, text sizes and directions, and the running app's own views, what is under a point and an audit of contrast, tap targets, cut-off text and missing labels.
- **Touch.** `PreviewClient.touch` sends a tap, a swipe, typed text, a key or the home button, positions as fractions of the picture.

## 0.36.0

A phone back after a long absence reads the present once, and a server can keep what a person decided about a conversation.

### Added
- **Session marks.** `AgentSession` carries `pinned`, `pinnedAt`, `archived` and `readAt` beside `saved`; a server that speaks them always says `pinned` and `archived` (false included), so `reportsMarks` tells *not pinned* from *this server cannot say*. `readAt` is in the server's own clock — the one `updatedAt` is read on — so no device's clock can make a chat read-but-unread. `BackendCapabilities.supportsSessionMarks` and `setSessionMarks(_:_:)` send one patch for however many marks a press touched, each field weighed by `SessionMarkChange.at`, the time the person decided it, so a decision delivered late cannot overrule a later one.

### Fixed
- **Returning to a bridge after a long absence replays nothing.** `BridgeStream` redialled with its `epoch:seq` cursor after a suspension, so claude-bridge replayed up to its whole 8192-frame ring (text deltas and list moves) and every frame was applied as though it were live. A stream that has heard nothing for twenty seconds now drops the cursor, joins at the bridge's head and asks every subscriber to re-read once. A shorter gap is still bridged frame for frame.

## 0.35.1

A Linux binary no longer traps on a resource bundle it was never given.

### Fixed
- **A Linux binary no longer traps the first time the Kit says a sentence.** `AgentText` read its
  String Catalog through SwiftPM's `Bundle.module`, which on Linux is a fatal error whenever the
  resource bundle is not beside the executable, as it never is for an installed binary, so a prompt
  that was only a slash command (the `Agent session` fallback title) killed the desktop client.
  Linux never localizes, so it now answers the English key without touching the accessor.

## 0.35.0

A delegated patch can wait to be read.

### Added
- **Review before a patch lands.** `DelegateOverrides.review` asks a delegate 0.4+ daemon to hold a
  passing patch instead of applying it (sent as `apply: review`, and only when true, so an older
  daemon is sent exactly what it always was). `DelegateRun.delivery` says where the patch went —
  `applied`, `pending` or `discarded` — with `effectiveDelivery` reading a pass from an older
  daemon as applied, and a word this build has never heard as no delivery rather than a failed
  decode. `DelegateClient` gains `patch(runID:)` (the passing attempt's unified diff),
  `apply(runID:)` (lands it unstaged; a tree that moved under it answers 409 with git's reason and
  nothing touched) and `discard(runID:)`. `DelegateEvent` gains `.awaitingReview` and
  `.discarded`; `DelegateCapabilities.supportsReview` reads the daemon's `review` feature.

## 0.34.0

Waiting on a turn without a relay: no APNs key, nothing leaves the tailnet, so a background
`URLSession` this process does not itself drive can hold the request instead.

### Added
- **`TurnWaitRequest`/`TurnWaitResult`.** `CodingAgentBackend` gains `turnWaitRequest(for:)`,
  `turnWaitSupport()` and `turnWaitResult(status:headers:body:sessionID:)`: a self-contained,
  side-effect-free request that answers only once a session's turn ends or needs the person, safe
  to hand to a background session in another process because two of it at once, or a silent
  retry, cost nothing. `TurnWaitResult` decodes leniently — a heartbeat's leading blank line, an
  `ending` this build predates (nil, not a throw), fields neither side has agreed on yet, and an
  `endedAt` with or without fractional seconds — so the wire contract can only ever grow.
  claude-bridge and omp both speak `GET /sessions/:id/wait`, gated on `/status`'s new `turnWait`
  field (missing means too old, never version zero), and a definite reading is held for ten
  minutes rather than asked for again on every arming. opencode 2.x speaks
  `POST /api/experimental/session/:id/wait`, its support found out by probing the route on a
  session id built in opencode's own shape (`ses_` + lowercase alphanumerics — anything else, the
  server rejects before it ever looks a session up) so it cannot exist — a typed
  `SessionNotFoundError` means the route is there, an unmatched path's bundled web UI means it is
  not — and remembered for the backend's life; only a `204` means idle, and the outcome is then
  read off a short transcript tail, the trailing `idle` record's own verdict read first and the
  transcript's shape only guessed at when that record is missing, because a turn the person just
  stopped is deliberately left looking like an ordinary answer (a pending form or permission
  outranks either reading: the loop can be idle *because* it is waiting on the person). opencode
  1.x has no such route in any release and reports `.unavailable(.generation)` — a fact about the
  API generation, never about how old a particular server is. Neither backend ever latches a
  transport failure, a 401 or a 5xx as `.serverTooOld`: `TurnWaitSupport.undetermined` carries
  exactly that — a reading this process could not get just now, asked again next time rather than
  held as a fact about the server. `MockBackend` gets a scriptable wait, for tests that want to
  drive a session through running → running → ended without a server.
- **`DevicePushRegistration.Receipt`.** `registerDeviceTokenReceipt(_:)` reads whether a bridge
  that accepted a device token can actually push to it — claude-bridge answers `{"ok":true}` with
  no APNs key configured at all, so accepting a token was never proof of delivering to it — with
  `nil` from a bridge built before it said either way, which must not be read as `false`.

## 0.33.2

### Fixed
- A Mac build signed ad hoc stops asking for the login password after every install. The login
  keychain files each item under the hash of the code that wrote it, and every ad hoc build has a
  new one, so each install asked again for every saved secret — and "Always Allow" only ever
  allowed the build that was already running. Such a build now keeps its secrets in a file only
  its user can read (`PrivateSecretsFile`: `Application Support/CodingAgentKit/<service>.secrets.json`,
  `0600` in a `0700` folder, replaced whole by a rename). A secret an earlier build left in the
  login keychain is read from there one last time, moved, and removed; a person who declines that
  prompt is not asked again for the rest of the launch. Signed and sandboxed builds keep the
  data-protection keychain and never touch the file.

## 0.33.1

### Fixed
- A password saved on an ad-hoc Mac build is found again. The data-protection keychain refuses such
  a process only on an add (`errSecMissingEntitlement`); a read, update or removal answers
  `errSecItemNotFound` as if it were empty, so the password went into the login keychain and was
  never read back, and every server that needs one was unreachable. Both answers now fall back to
  the login keychain.

## 0.33.0

What a Mac server is allowed to touch, and passwords that stay put on an ad-hoc Mac build.

### Added
- **Machine permissions.** `MachinePermissions` carries the operating-system grants a server's
  agents run under — on a Mac, Full Disk Access, on or off — with the machine's name and the
  server's binary. `PermissionReportingBackend.machinePermissions()` reads them and
  `requestMachinePermission(_:)` asks the machine to open the pane that gives one. claude-bridge
  1.12 answers both; an older bridge answers nil, and a grant or state this build cannot explain
  is left out rather than failing the answer.

### Fixed
- A Mac build signed ad hoc keeps its passwords: the data-protection keychain refuses a process with
  no application identifier, so saves, reads and removals fall back to the login keychain there.

## 0.32.0

What opencode 2 writes for the reader, the provider waits a turn sits out, and a conversation wound
back with the way back still open.

### Added
- **Transcript notes.** `MessagePart.Kind.note(TranscriptNote)` carries the lines a server writes for
  the person reading rather than for the model: a model or agent changing hands once the
  conversation is under way, a turn picked back up after a restart, background work reporting back,
  instructions loaded partway, a move, a skill. opencode 2's records and descriptions arrive as
  notes, live and on re-read under the same ids.
- **Provider waits.** `TurnRetry` names the wait a turn is in between attempts: the attempt, the
  provider's own words, when it asks again and the remedy it offers. It arrives as
  `BackendEvent.retry`, stands on `ConversationState.retry` and `TranscriptSnapshot.retry`, and
  clears on any status, an answering delta or the turn's end. opencode 1 and 2 both report it.
- **Revert.** `BackendCapabilities.supportsRevert`, `CodingAgentBackend.revert(sessionID:to:)` and
  `restoreRevert(sessionID:)`, `AgentConversation.revert(to:)` and `restoreRevert()`. While a revert
  stands, `ConversationState.messages` is the conversation before the boundary and
  `revertedMessages` holds what was set aside. `BackendEvent.revert` stages and clears it and
  `BackendEvent.revertCommitted` makes it final, which a message sent over it also does at once.
  opencode 2 supports it, and the mock backend holds one for the demo world.
- **`TurnInterruption.holdsUnattendedWork`**, and `TurnInterruption.Progress(reading:)` for a turn
  written across several messages.

### Changed
- **opencode 2 reports its own cut-off turns** (`reportsInterruptions`): offered back with
  opencode's own restart line, and let go with a hidden line that settles the turn on every device.
  It also reports session usage from the session record and serves usage analytics.
- **A turn opencode gave up resuming is a failure** in its own words again, not a stop.

## 0.31.2

A conversation that has not changed costs a header to re-read, and every request rides a warm
connection.

### Changed
- **Bridge transcripts are read conditionally.** `ClaudeCodeBackend.transcript(for:)` holds the last
  copy each conversation read, with the tag claude-bridge 1.11 gives it, and sends that tag back as
  `If-None-Match`. An unchanged conversation is answered 304 with no body and the held copy is
  handed back, so the re-read on every open and every reconnect no longer resends megabytes. An
  older bridge sends no tag and is read in full, as before. `HTTPClient.sendConditional(_:ifNoneMatch:)`
  is the transport half.
- **One connection pool per set of deadlines.** Every `HTTPClient(policy:)` with the same policy
  shares one `URLSession`, eight connections to a host, instead of minting a session (and a fresh
  TCP handshake) per backend. Streams keep their own sessions.
- **A refresh sends every read at once.** The interruption and running-compaction reads go out
  beside the transcript, questions and goal instead of after them.
- **`JSONCoding` builds its decoder and encoder once** rather than on every access.

## 0.25.0

The daemon says who it lets in.

### Added
- **`DelegateCapabilities.auth` and `trustsTailnet`.** A daemon from 0.3.0 reports whether it trusts
  the tailnet (`"tailnet"`, the default: a peer on the tailnet or loopback needs no password) or
  asks everyone (`"password"`), so a client asks for a password only when the machine will ask for
  one. Nil from an older daemon.

## 0.24.0

The daemon says what each class decides, and a client can say it before the packet goes.

### Added
- **`DelegateCapabilities.classPolicies` and `modePolicies`.** A daemon from 0.2.0 lists, per class,
  the tier a blank packet starts at, the ceiling it may climb to, the verify command that judges
  it and its attempt budget (`DelegateClassPolicy`, `policy(for:)` falling back to `default`), and
  what conserve and rush do to the ladder — the start shift, the ceiling for verified classes and
  the rung asked about before it is spent (`DelegateModePolicy`). Both decode as empty from an
  older daemon, so nothing that reads capabilities changes shape.
- **A message carries the window's footprint beside its bill, and a model its window.**
  `ChatMessage.context` is what the turn's last request handed the model and got back, and
  `ModelInfo.contextWindow` is how many tokens the model can hold, as the server's catalog states it.

## 0.23.0

A machine can be handed a packet, and the packet comes back as a verified patch.

### Added
- **`DelegateKit` speaks to the delegate daemon.** `DelegateClient` covers the daemon's whole
  surface — health, capabilities, the tier chains with their live health, the run list, one run
  with its attempts, starting a packet, replaying it on another tier, approving or holding an
  escalation, cancelling, and the pass-rate table — over the same `RequestBuilder`/`HTTPClient`
  the bridges use, with Basic auth as user `delegate` on port 4100. `events(runID:)` is the
  run's story as an `AsyncThrowingStream<DelegateEnvelope, Error>`: the stored past first, then
  live, ending itself on `run_finished` so a reader never waits on a run that is over.
- **The wire is decoded into names, not dictionaries.** `DelegatePacket` (the daemon's `class`
  key is `taskClass` here), `DelegateRun`, `DelegateAttempt`, `DelegateStat`, `DelegateTier`,
  `DelegateCapabilities`, and `DelegateEvent` with one case per event kind — and `.unknown(kind:)`
  for a kind this Kit predates, so a newer daemon never breaks an older reader. Nanosecond
  RFC 3339 stamps decode through `DelegateTimestamp`, and `DelegateIdentifier.mint()` makes a
  ULID-shaped id so a packet written on a phone sorts beside one the daemon wrote.

## 0.18.0

A conversation hears the machine's own record, and a turn carries what it took.

### Added
- **A turn carries what it consumed, split by the tiers that price apart.** A total says a turn was
  large; the tiers say what made it large. `MessageUsage` carries input, output, thinking, cache
  read and cache write per assistant turn, and `ChatMessage.duration` carries the wait where the
  server measured it itself — never a second completion stamp, which everything that tells a live
  turn from a settled one reads as an ending.
- **A silent stream follows the server's own record.** opencode's event bus belongs to one process;
  a session another process on that machine is writing grows in the same storage the server reads
  and puts nothing on this connection's wire. The conversation now reads the session record once
  the stream has been quiet for a whole interval, and re-reads the transcript when the record
  moves — a conversation streaming normally never asks, and a backend that cannot answer leaves
  the question unanswered rather than being taken to mean nothing changed.
- **`LocalGit` reads git from the local checkout when the path is here.** opencode has no /git
  routes; a client sitting beside the worktree wears the branch chip by running porcelain locally.
  A remote path answers nil the same way an old bridge does.
- **A listing can say a turn is open, and a catalog can say what it knows.** opencode keeps
  liveness in memory rather than in the session record, so every chat read as settled until it was
  opened. `/session/status` answers it per workspace, `/global/event` carries the transitions so
  the list follows the machine instead of the refresh button, and the command catalog forwards the
  session's directory and publishes `compact` beside the server's own.
- **A server set up by hand is one press from being managed.** A restart that fails because the
  machine was never set up is the offer, not the refusal: `ServeManagerBackend` runs the installer
  on the server through its own pty, waits out the supervisor handover, and proves the machine
  restarts before reporting success.
- **A call that hands its work to the background carries how that work ended.** A Workflow launch or
  a background command answers within milliseconds and then runs for minutes, so the call's own
  status can only ever say that a launch worked — which is a record of something starting and
  nothing anywhere saying it stopped. `ToolCall.background` carries the harness's own report:
  `BackgroundOutcome` with the task id, a terminal status that tells *stopped* apart from *failed*,
  the summary, and the returned value already unwrapped from the JSON the harness writes it as.
  Absent while the work is still out, which is what makes it worth trusting.

### Fixed
- **A summarize that outlives the screen is still reported.** A compaction underway was a fact one
  process happened to remember; leave the conversation and the memory was gone while the machine
  was still rewriting the transcript. The server is asked instead: `runningCompaction(for:)` joins
  the backend protocol, and opencode reads it out of the transcript it already fetched — a marker
  with no summarizing message after it *is* the summarize in flight, with a clock so a failed
  attempt cannot pin "Compacting…" forever.
- **A successful read of the transcript spends unknown.** `.unknown` means nobody has told this
  conversation anything yet — and a successful read of the server's own transcript is being told,
  even when what it says is that nothing is running.

### Changed
- **The status asks go out in the same batches the directory walk uses.** A machine with thirty
  projects would otherwise open thirty sockets at once every time the chat list refreshed.

## 0.17.0

A server can be started over, and a turn its machine killed says so.

### Added
- **`RestartableBackend.restartServer()`.** A long-lived `opencode serve` resolves its providers,
  config and plugins once at startup and never again, and the machine it runs on is one nobody
  present can open a terminal on. opencode has no restart route, so the ask runs the command the
  setup script leaves on the machine, through the login shell, in a pty the server owns; then it
  checks, because a restart that quietly did nothing is the one outcome nobody can act on.
- **A turn whose machine died is a state, not a silence.** opencode records nothing to tell a
  killed turn from a running one, so the transcript alone cannot say. What can is the client that
  watched both sides: a turn that has not moved by a single character across a whole stretch with
  the transport up is a turn whose machine went, and any part arriving at all disqualifies the
  reading, so a slow model is never called dead. The card, the account of how far the work got and
  "pick it back up" are the ones the bridge already had; a server with no resume route is asked
  the prompt again.

## 0.16.0

A server can be trusted to keep itself current, and a restart never takes a turn with it.

### Added
- **`SelfUpdatingBackend.restartServer()`.** A build that landed and was never started used to be a
  dead end wearing the words "restart the bridge there" — a terminal instruction for the one thing
  the machine can do to itself. It loads a binary already on disk, with no fetch and no rebuild.
- **`SelfUpdatingBackend.setAutoUpdate(_:)`.** Unattended updating is a setting on the *machine*
  rather than on whichever device asked, so two clients can never disagree about it and a phone
  nobody opens again does not stop a server updating. Both new methods have protocol-extension
  defaults that throw `unsupported`, so a backend that cannot do either says so rather than
  pretending.
- **`ServerUpdate` says what it could only summarise before.** `obstacle` names the thing in the
  way file by file rather than only describing it, `busy` reports what a restart would destroy
  right now, `automation` carries the machine's own policy and what it is holding off for,
  `canRestart` answers whether one press can finish the job, `waitingSince` and the new `waiting`
  phase make a build held behind a running turn a state rather than a silence, and `toolchain`
  names the Swift that would do the building.

## 0.15.1

A slash command is a turn, and it now carries the turn's model.

### Fixed
- **A command went out with no model.** `runCommand` took only a command and its arguments, so a
  turn a client had picked a model for reached the server carrying nothing and opencode answered
  on its own config default — then wrote that model into the session record, renaming the chat
  after a model nobody chose. `CommandRun` carries the model, the reasoning effort and the agent;
  `AgentConversation.run(_:arguments:model:reasoningEffort:agent:)` and `compact`/`setGoal`/
  `clearGoal` forward them, and the prompt-text fallback builds its `SendPrompt` from the run, so
  a CLI-backed agent stops losing the pick at that boundary too.
- **opencode's command route is not its prompt route, and both differences were wrong.** The model
  is one `providerID/modelID` string there rather than the prompt route's object, so the field
  could never have been populated as it was typed; and `arguments` is required, so every command
  that took none was answered with a 400 that only ever reached a log line. Both shapes are now
  asserted against the body the server validates.

## 0.15.0

Being connected is something the socket says, and a turn the machine cut off is a state a client can read.

### Added
- **`TurnInterruption` reaches the client.** `ConversationState.interruption` carries a turn the
  server's own machine cut off — fetched on every refetch and delivered live as a `BackendEvent`,
  so a client that was not connected when the server noticed still finds out.
  `ClaudeCodeBackend` reads `/sessions/:id/interruption` and posts resume/dismiss;
  `AgentConversation.resumeInterruptedTurn()` / `dismissInterruptedTurn()` drop the record only on
  the server's answer. `InterruptionReading` keeps "nothing was interrupted" and "this server
  cannot say" apart, and only the former may clear a standing card.
- **`BackendEvent.attached`: the transport states that it is open.** Emitted on the bridge's hello,
  on every heartbeat, and to a session subscribing onto a socket somebody else opened.
- **`ConversationState.connectionChangedAt`**, so a surface can say how long a phase has been true.

### Fixed
- **A healthy idle conversation reported "connecting" forever.** `markLive` was reachable only
  from inside the event loop on a non-buffered event, and the bridge's hello and heartbeat frames
  were swallowed by `BridgeStream.handle` before any session subscriber saw them — so a chat
  nobody was talking in heard nothing at all off a perfectly good socket. A chat opened during its
  own first transcript fetch had the same fate for a different reason: the buffer's `continue` sat
  above the `markLive` it needed. Anything off the transport now marks live before the buffer
  decides what to do with it, and a transcript fetch that succeeds upgrades `connecting` to
  `live` — only ever out of `connecting`, so a dropped stream keeps saying `reconnecting`.

## 0.14.1

An opencode chat that lives outside the server's launch project streams again.

### Fixed
- **Live events for sessions rooted outside every known project worktree.** A chat under
  `$HOME` (or any directory the server did not list as a project) still accepted prompts — the
  GPU worked — but the client's `/event` subscription used a nil directory, so the unscoped
  stream stayed silent and the UI never moved. Directory lookup now falls back to
  `GET /session/:id`, caches directories from `listAllSessions`, and a turn is marked running as
  soon as `prompt_async` returns so a dead stream still trips the stale-transcript refresh.

## 0.14.0

A turn that finished having said nothing is a fact the transcript can state.

### Added
- **`ChatMessage.isAnswerless`: the turn that produced nothing at all.** A provider that refuses a
  request mid-stream can end a turn with no words, no tool call, no picture, no error and zero
  tokens — the message carries only the turn's own step markers. Every transcript is built from
  what a turn produced, so that outcome draws nothing anywhere: the status goes from running to
  idle, no failure event is ever emitted, and the whole turn is invisible to a reader who watched
  a spinner stop. The property names it from the message itself — assistant, completed, no error,
  and not one part carrying content — and excludes a turn somebody stopped by hand, whose
  emptiness they already understand. `carriesAnswer` is the same question about content alone.
- **`ChatMessage.finishReason`: the backend's own word for how a turn ended**, verbatim and never
  translated, so a client can quote it rather than guess at it. opencode reports `unknown` for a
  stream that ended without saying why, which is exactly the ending an answerless turn has.

## 0.13.1

A compaction that is still running stays running while a message queues behind it.

### Fixed
- **A prompt sent while a compaction runs no longer ends the compaction — on screen only.** A new
  turn cleared the standing ``CompactionActivity`` outright, so queueing a message behind a
  minutes-long summarize took the "compacting" surface off screen while the machine was still
  compacting, with no event coming until it finished. Only an attempt that is *over* — the failure
  a reader has already been shown — stops being current state when a prompt goes out.

## 0.13.0

A delta that knows which paragraph it belongs to, and a name for a turn the machine cut off.

### Added
- **`TurnInterruption`: the shape a turn killed by the machine reads in.** A backend process that
  dies mid-turn leaves a conversation that looks finished — the prompt is there, no answer
  follows, nothing says one was ever coming — and that is the one ending a client must never
  render as silence. The value carries what the turn had already done before the power went
  (tools, files touched, commands run, how far the answer had got), the prompts that queued behind
  it and never ran, and whether the work has since been picked back up.

### Fixed
- **A delta is written into the block the message is being written into, not into one named by a
  counter.** A claude-bridge delta carries no part id, so the client invented one from a
  per-process counter that any stream gap resets: a fresh decoder meeting a transcript that
  already held `["text", <tool>, "text-1"]` named `"text"`, which exists, and the answer was
  written into the first paragraph, above the tool rows. `partID: nil` now means "the block this
  message is being written into" and the reducer resolves it against the transcript it actually
  holds, which is the only thing that knows.
- **A refetch no longer forgets what arrived while it was out.** An actor is re-entrant across an
  await, so every refresh kept applying events while suspended and then rebuilt them away — the
  stale-turn nudge, the recovery fetch and the reconnect all did. Refreshes buffer and replay
  through one path, a message the stream is writing keeps the version this device has, and where
  the two accounts overlap without either containing the other the buffer is credited with the
  longest opening the server's text already ends with.
- **An opencode session has been naming its model all along, and nobody read it.** The session
  record's own model is mapped through, so a row can say what answered it without a round trip.

## 0.12.0

A server that says what it is running, and what it could not find out.

### Added
- **`ServerUpdate` reports the running binary, not only the checkout.** `version` describes a
  *directory* — it moves when somebody checks out a branch there, and it runs ahead of the process
  for the whole stretch between a build and a restart, which under a machine with no service to
  restart it is permanent. `running`, `builtAt` and `restartRequired` are facts about the program
  that is answering, so a client can say "built, not restarted" instead of calling it current.
- **`ServerUpdate.RemoteCheck`: whether the server consulted the project, and whether that
  worked.** `updateAvailable: false` used to mean four different things a client could not tell
  apart — genuinely current, asked not to check, no checkout to check with, and a fetch that
  failed silently — and only one of them is "up to date". The block carries `checked`, `ok`, when
  it was read, why it failed in words worth showing a person, and the `ref` it compared against,
  so a machine deliberately on a feature branch is not counted as behind everyone else's master.
- **`ServerUpdate.ahead`.** An update is a fast-forward, so a checkout with commits of its own
  cannot take one however willing the rest of the status looks.

### Fixed
- **A phase this version has never heard of no longer discards the whole status.** `Phase` decodes
  through its raw string and falls back to `.idle`, so a newer server naming a new phase degrades
  to "nothing in flight" rather than failing the decode and blanking the surface.

## 0.11.1

### Fixed
- **An agent a conversation spawned is not a conversation.** opencode gives a spawned agent a
  session of its own, parented to the one that spawned it, and it was listed as a chat somebody
  had — the same work present twice, once as the conversation that asked for it and once as a
  chat nobody started. `listAllSessions(knownDirectories:)` is the conversation listing and now
  drops parented sessions in every backend, and the bridge's live session stream never upserts
  one. `listSessions()` stays the server's literal listing, so a subagent's spend is still
  counted where usage is totalled, and `AgentSession.isSubagent` says which is which.

## 0.11.0

What a conversation cost, every session a machine holds, and streaming that stops copying the
answer to grow it.

### Added
- **`SessionSpendReport`: a backend can account for what a conversation cost.** Not the last
  turn's price but the whole conversation, turn by turn, with tokens split by the tier that
  prices them — cache reads are an order of magnitude cheaper than fresh input and cache writes
  cost more than either. The Claude backend reads it from the bridge (which reads the CLI's own
  transcript); every other backend answers nil and the client falls back to what its transcript
  admits. The report carries whether its money was priced or reported, because a subscription
  bills a flat fee and an estimate presented as a bill is a lie.
- **opencode: a complete listing.** opencode scopes `/session` to the project its server was
  launched in, so the plain listing was one project's history presented as the machine's. The
  listing is now a walk — the server's own project, every project it knows, and the directories
  sessions have been seen working in — deduplicated by id, six scopes at a time.
- **opencode: a picture arrives with its bytes**, the same `file` part + raw-bytes fetch the
  bridge already had, instead of images being a bridge-only capability.
- **The demo catalog is a real machine's mix of commands**, so a client's completion UI is
  exercised by realistic namespaces rather than a toy list.

### Fixed
- **An answer is grown, not copied.** Appending a streaming delta did `value + delta` while the
  enum case still held the original, so every arrival reallocated the whole answer — a hundred
  thousand characters arriving in two thousand lumps copied a hundred million characters of
  garbage. The string is taken out of the case first, leaving it uniquely referenced so the
  append is amortized O(1). A tool call's one-line name is also no longer recomputed as if it
  were a summary on every reconfigure.
- **An opencode rate-limit retry is a wall the app can see, not a silence.** opencode parks a
  turn in `session.status` `retry` when a provider quota is spent; the decoder dropped the
  event, so the chat read as an eternal running timer. `retry` now maps to a retryable failure
  carrying the provider's message, which lights the existing quota wall in every client.

## 0.10.0

The release that lets more than one window watch one conversation, and one socket carry a whole
server.

### Added
- **Many observers on one conversation.** `states()` no longer tears down whatever came before it:
  every caller gets its own stream over one shared connection, refcounted so the run loop starts
  with the first observer and stops with the last. A chat window, a second window and a session
  list can watch the same session at once. `reconnect()` re-dials underneath the observers without
  ending anyone's stream — the forced reconnect that calling `states()` twice used to provide.
- **`permissionResolved`.** `pendingPermissions` was the one field in `ConversationState` that
  could not converge; an approval answered on the phone stayed live on the desktop forever.
  Decoded from opencode's replied/rejected/updated shapes, with answered ids remembered so a late
  re-ask cannot resurrect a settled card.
- **`BridgeStream`: one socket per server.** Multiplexes the bridge's proto-2 `/stream` with
  replay, gap detection and a heartbeat watchdog, instead of a connection per session.
- **`SubagentSummary` carries live progress**, so a fan-out can be rendered while it runs.
- **A spend gauge carries its money.** `usedUSD` / `limitUSD` pass through the bridge quota.
- **Per-model effort on opencode.** Effort variants ride the catalog, the send, and the
  transcript, rather than being one setting for every model.
- **Every account the machine holds.** Extra quotas are fetched for all of them, not just the
  first.
- **Ultracode joins the effort menu, Opus 1M joins the catalog.** Ultracode is a mode more than a
  level — the server reads it as xhigh plus standing multi-agent orchestration — so it belongs in
  the same list clients already render.
- **`AuthenticatingBackend` + `ServerAuth`.** Whether the agent behind a server is signed in, and
  the three-step browser sign-in that fixes it when it isn't: `beginSignIn()` returns the URL the
  server printed, `submitSignInCode(_:)` hands back the code it produced. `ClaudeCodeBackend`
  conforms; a bridge without the routes throws `AgentError.unsupported`.
- **`SelfUpdatingBackend`.** A server that can install its own updates: `updateStatus(checkingRemote:)`
  reports the running version, whether the remote is ahead and by which commits, and whether this
  install can move at all; `startUpdate()` asks it to. `ClaudeCodeBackend` conforms — a bridge too
  old to know the route throws `AgentError.unsupported`. `ServerUpdate.phase` follows a run through
  the server's own restart, so a client can keep watching something that stops answering.
- **`health()` reports the bridge's version.** It reads `/status`, which costs the same round trip
  as `/health` and carries what the server is actually running, instead of the constant `"claude"`.

### Fixed
- **Attachment URLs may carry a query string.** `ClaudeCodeBackend.attachmentData` now splits a
  relative bridge URL into path and query items instead of handing the whole string to
  `appendingPathComponent`, which percent-encoded the `?` and 404'd. Lets the bridge address
  attachment bytes by file path (`/files/raw?path=…`) — the shape it uses for a picture the agent
  read — not only by stored attachment name.
- **A bridge upgraded mid-flight reaches running apps.** The proto is re-probed and list streams
  wait for it, instead of a live app staying on the old protocol until relaunch.
- **A person never reads `Error Domain=NSURLErrorDomain`.** Transport failures are turned into
  situations a banner can state.
- **A streaming turn reaches the cache every few seconds**, not only when it goes idle.

### Performance
- **A freshly opened chat pays for its three fetches at once.** Transcript, questions and goal now
  race rather than running in single file; the chat paints when the slowest lands.

## 0.9.0

Attachments, compaction, structured questions, and the sessions of every worktree.

### Added
- **Image and file attachments** for claude-bridge sessions, with `attachmentData` to fetch the
  bytes through the backend and per-model input capabilities on `ModelInfo`.
- **Compaction as a first-class conversation event**, so a client can render the seam instead of
  the summary.
- **Structured questions, server commands and goals** in the Kit.
- **Every worktree's sessions**, not just the server's own.
- **Semantic tool-call summaries** for presentation, and the Kit's own errors and fallbacks spoken
  in the reader's language.
- **A session is live when its agents are**, not only when its own turn is.

### Fixed
- Stale running status surviving a finished turn.

## 0.8.0

### Added
- **Device push registration.** `CodingAgentBackend` gains `registerDeviceToken(_:)` /
  `unregisterDeviceToken(_:)` with a new `DevicePushRegistration` payload (`token`, `environment`),
  mirroring the Live Activity registration pattern: empty no-op defaults so OpenCode/Mock conformers
  are unaffected, and a `ClaudeCodeBackend` implementation posting to the bridge's
  `/push/device` and `/push/device/unregister` routes. Lets an app hand its APNs device token to
  every connected claude-bridge so the server can push turn-end alerts and usage refreshes.

## 0.7.0

Reliability and cross-platform hardening pass. The SDK is now verified building and passing its full
suite on both Linux (swift-corelibs-foundation) and Apple platforms.

### Fixed
- **Linux SSE no longer silently drops events.** The Linux event stream previously ran on
  `mattt/EventSource` with a default 60s idle timeout and hidden auto-reconnect that swallowed the
  `Last-Event-ID` and never told the consumer — so on the claude-bridge's idle-between-turns pattern,
  permission prompts, status transitions, and questions emitted during the gap were lost. Both
  platforms now feed one long-lived transport (Linux: `AsyncHTTPClient` directly; Apple:
  `URLSession.bytes`) through the package's own `SSEParser`, with a 300s inter-byte / 7-day total
  budget, and surface every stream end/error to `AgentConversation` so its reconnect + transcript
  repair runs. `EventSource` is no longer a dependency.
- `AgentConversation` reconnect loop classifies failures: permanent HTTP errors (401/403/404 and
  other non-retryable 4xx) now surface a terminal `.offline` state instead of retrying forever;
  transient/5xx/transport failures keep backoff. A terminal failure can no longer be clobbered by a
  late in-flight refresh.
- Initial-refresh and recovery-refresh races that could double-apply or silently drop streamed text
  deltas are reconciled deterministically.
- `MessageReducer` no longer loses `costUSD`/`totalTokens`/`providerID`/`modelID` when a
  metadata-free streaming update merges into an existing message; `snapshot` is now O(1) between
  mutations.
- Claude bridge event decoding routes text deltas to the currently-streaming text part (previously
  hardcoded to the first part, misplacing text after a tool call); `BRSummary`/`BRSession` tolerate
  missing `model`/`effort`/timestamps so one version-skewed field can't fail the whole session list.
- `SubagentTranscriptBackend` fetches the final transcript tail on completion and stops re-emitting
  the whole transcript every poll.
- opencode `totalTokens` now includes reasoning + cache tokens; `createSession` forwards its title.
- `SSEParser` handles a leading UTF-8 BOM and CR-only line terminators (WHATWG); `RequestBuilder`
  strictly percent-encodes query values (a `+` no longer decodes to a space server-side); Tailscale
  `preferred()` classifies IPv6 literals as addresses, not MagicDNS names.
- Session-cache files are written `0o600` (dir `0o700`) on every platform and, on iOS-family,
  encrypted at rest with `.completeUntilFirstUserAuthentication`.
- `CodingAgentKitApple`: connection-profile `baseURL` strips embedded `user:password@` credentials;
  the Keychain store pins the data-protection keychain with a this-device-only accessibility class;
  profile save/delete are serialized and transactional (no orphaned secret, no passwordless profile
  on partial failure).
- CLI: `codeagent diff`/`files`/`find`/`providers` gate on the backend's real capability flags
  instead of protocol conformance (no more false "(no changes)" on Claude); the send task is
  structured so a prompt can't be silently lost; `CODEAGENT_PASSWORD` avoids exposing the password
  on the command line.

### Added
- `JSONValue.integer(Int64)` — integers above 2^53 survive decode/encode round-trips instead of
  being coerced to `Double`.
- `AgentError.isRetryable` — lets consumers distinguish permanent from transient failures.
- `BridgeEventDecoder` is now `public`.
- `SendPrompt` is `Codable`/`Hashable`/`Sendable`.
- `ClaudeCodeKitTests` target; the suite grew from 43 to 146 tests, adding coverage for the Claude
  decoder/DTOs, SSE edge cases, request building, connection probing, session-cache robustness,
  and conversation failure paths.

## 0.6.7

### Added
- `AgentSession.model` and `AgentSession.reasoningEffort` — sessions now carry the model and effort
  they were created with, mapped from the Claude bridge's session summaries and full sessions. An
  empty effort from the bridge (discovered transcripts don't record one) maps to `nil` rather than
  implying the server default applied.

## 0.6.6

### Added
- Tailnet discovery: `TailscaleClient` (fetch tailnet devices via the Tailscale API, OAuth client
  credentials or raw API token) and `TailnetScanner` — probes every device's addresses and hostname
  on the agent ports (default 4096/4098, up to 16 concurrent probes) and returns ready-to-connect
  `Suggestion`s (backend, version, auth requirement), deduplicated per server with hostname-addressed,
  no-auth entries preferred. Scans now finish in seconds instead of minutes.
- Structured agent questions: `QuestionRequest` plus `answerQuestion`/`rejectQuestion`/
  `pendingQuestions` on the backend protocol and the `supportsQuestions` capability (opencode's
  question tool); `AgentConversation` surfaces them as `ConversationState.pendingQuestions`.
  opencode's `/event` and `/question` calls are now scoped by the session's workspace directory.
- Subagents as a first-class backend surface: `SubagentSummary`, `subagents(for:)` and
  `subagentMessages(sessionID:agentID:)`, the `supportsSubagents` capability, subagent
  active/completed state, and `ToolCall.spawnsSubagent`. The Claude bridge serves sidecar
  transcripts; other backends default to empty.
- Session renaming: `renameSession(_:title:)` + `supportsRenaming` (Claude bridge
  `PATCH /sessions/:id`), and full Claude model/effort coverage (opus/sonnet/haiku/fable aliases,
  low/medium/high/xhigh/max effort — all chosen per prompt via `SendPrompt`).
- File browsing for Claude: `ClaudeCodeBackend` conforms to `FileBrowsingBackend` over the bridge's
  `/files` routes (listing + content; `diff`/`find`/`providers` return empty for now) with
  `supportsFileBrowsing`.
- Live usage: per-message cost/tokens, live `UsageQuota` rate-limit gauges via `usageQuota()`, and
  `additionalUsageQuotas()` for other providers the host is signed into (e.g. Grok via the bridge's
  `/usage/grok`). `sessionUsage(_:)` reads a light `/usage` route with a full-transcript fallback.
- Live Activity hook: `LiveActivityRegistration` + `registerLiveActivity(_:for:)` so a backend can
  register an ActivityKit push token and drive Live Activity updates over APNs while suspended.
- `supportsAbort` and `supportsSessionUsage` on `BackendCapabilities` (opencode sets abort; Claude
  sets both, plus abort via `POST /sessions/:id/abort`).
- Transcript-load phase: `ConversationState.hasLoadedTranscript`/`isLoadingTranscript` distinguish a
  still-loading transcript from a genuinely empty conversation; concurrent session attach.
- Status inference from streaming: `AgentConversation` flips to `.running` on streaming activity
  against an unfinished assistant message (opencode never sends an explicit running status), and the
  opencode decoder maps `step.started` → running.
- Transcript-derived status recovery: after every refresh the transcript corrects a stale status
  (completed last message → idle, visibly-streaming → running), since status events that fired while
  disconnected are gone forever.
- Divergence recovery: a text delta for an unknown part (reconnect gap) triggers a quiet re-fetch
  instead of fabricating a message bubble that starts mid-response.
- Native SSE on Apple platforms: incremental `SSEParser` over `URLSession.bytes` with a dedicated
  stream session whose bounded inter-byte timeout detects half-open sockets (app suspension, dead
  VPN tunnels); Linux keeps `EventSource` + AsyncHTTPClient.
- `AgentSession.isActive` surfaces a live in-progress session; `AgentMarkup.strip` and
  placeholder-title detection (`isPlaceholderTitle`) help clients render and replace backend titles.
- `MockBackend` grows a full demo surface: interactive multi-turn replies, per-session scripts,
  injectable usage quotas, file trees, diffs, and subagent transcripts for previews and demos.

### Changed
- **License changed from MIT to GPL-3.0.**
- Standardized on `ClaudeCodeBackend` (previously `ClaudeSDKBackend` internally). README now accurately describes the claude-bridge structured service for Claude Code support (with `BRIDGE_HOST`/`BRIDGE_PASSWORD`).
- `createSession(title:)` is now `createSession(title:directory:)` so opencode sessions can be opened in a specific working directory; the Claude backend also tracks a per-session directory.
- `BackendFailure` gains optional `detail`; reconnect paths now use `LocalizedError` descriptions where available, and server error messages are surfaced from JSON error bodies.
- `states()` buffers only the newest snapshot (`bufferingNewest(1)`); cache persists are chained so
  writes land in order.

### Fixed
- A new prompt clears the previous turn's `lastFailure` so a stale error banner no longer lingers.
- `ConnectionProbe` retries unreachable probes once and validates the health/status payload shape
  instead of classifying any 200 response as an agent server.
- Tailscale OAuth token exchange form-encodes client credentials correctly (`+`, `&`, `=` in a
  secret no longer corrupt the request body); IPv6 hosts are handled.
- `FileSessionCache` filename sanitizing is collision-free (digest suffix for IDs with disallowed
  characters).
- `ConnectionProfileStore` no longer wipes stored profiles on a transient read failure
  (data-protection lock), and writes the Keychain password before the profile lands on disk.
- Claude bridge messages with duplicate part ids get index suffixes so `messageID:partID` row
  identifiers stay unique while streaming deltas still route to the first part.
- opencode event decoder reads the session id from nested `info`/`part` payloads too, so
  cross-session events are filtered correctly.
- `JSONValue.compactDescription` no longer traps on numbers that exceed `Int` range.
- CLI `send` subscribes to the event stream before sending, so the first tokens of a reply are never
  dropped; SSE hang, URL construction, and dead polling-path bugs fixed.
- Documentation drift around Claude backend (agentapi references and examples corrected to match bridge implementation).

## 0.6.5

### Added
- `BackendCapabilities.supportsForking` and `CodingAgentBackend.forkSession(_:)` (default throws
  unsupported) — branch a session into a new one seeded with the same history. The Claude backend
  forks via `POST /sessions/:id/fork` (bridge `--fork-session`).

## 0.6.4

### Fixed
- Tool input is passed through to `ToolCall.input`, enabling diff rendering of edits.

## 0.6.3

### Added
- `sessionUsage(_:)` + `AgentUsage` — per-turn cost/token usage where the backend reports it
  (Claude bridge).

## 0.6.2

### Added
- Bridge reasoning parts are mapped (Claude extended thinking renders as reasoning parts).

## 0.6.1

### Removed
- Dead agentapi Claude transport (`AgentAPIClient`, TUI-scrape mapping/decoder and their tests) now
  that Claude Code runs through the bridge. The CLI migrates to the bridge.

## 0.6.0

### Added
- Structured Claude Code backend via **claude-bridge**, replacing agentapi TUI-scraping: real
  resumable multi-sessions, token streaming, tool calls, per-turn model/effort, and clear.
- `SendPrompt.reasoningEffort`, threaded through `AgentConversation.send`.
- `ConnectionProbe` detects the bridge.

## 0.5.0

### Added
- `supportsClearing` + `clearConversation` (Claude sends `/clear`); `createSession` clears so a new
  chat starts fresh rather than reopening the persistent session.

### Fixed
- Claude terminal chrome is stripped (banner, status bar, MCP/usage callouts, slash-command echoes,
  ephemeral thinking spinner) so chat rows keep a stable height instead of reflowing on every
  terminal redraw.

## 0.4.0

### Added
- Claude Code model + reasoning-effort selection: `supportsReasoningEffort`, opus/sonnet/haiku model
  aliases and low/medium/high effort levels, each applied immediately as a persistent session
  setting rather than a per-message parameter.

## 0.3.2

### Fixed
- The Claude Code backend honors the basic-auth password (credentials were dropped, so any
  authed server returned 401).

## 0.3.1

### Fixed
- `AgentConversation` loads the existing transcript before streaming, so opening a session with
  prior messages no longer shows empty (the opencode event stream is live-only).

## 0.3.0

### Added
- `CodingAgentBackend.deleteSession(_:)` with a default unsupported implementation; the opencode
  backend implements `DELETE /session/{id}`, `MockBackend` gets a no-op.
- `OpenCodeEventDecoder` and the Claude event decoder are public, usable for replay and tests.

## 0.2.0

Turns the Kit from a networking library into an app foundation: a unified, observable
conversation state; resilient reconnection; and testability without a live server.

### Added
- `ConversationState` + `AgentConversation.states()` — a single `AsyncStream` snapshot
  (messages, status, pending permissions, last failure, connection phase) for a UIKit view
  controller to consume with `for await`.
- Auto-reconnecting event stream: capped exponential backoff + jitter, catch-up refresh via
  `messages(for:)`, and an SSE→polling fallback for the Claude backend.
- `AgentConversation.respond(to:decision:)` and `cancelCurrentTurn()`; permission prompts are now
  surfaced instead of dropped.
- Typed `BackendFailure { message, code, retryable }`.
- `ConnectionPolicy` on `ServerConfig` (request/resource timeouts + reconnect tuning); requests now
  time out instead of hanging on URLSession's 60s default.
- `ConnectionProbe` — classify a URL (ok/authFailed/unreachable/notAnAgentServer) and auto-detect
  the backend. New `codeagent discover`.
- File/image attachments in prompts (`SendPrompt.attachments`, opencode). New `codeagent send --attach`.
- Model discovery on the backend protocol: `availableModels()`, `availableAgents()`,
  `defaultModel()`; `ModelSelection(string:)` / `rawValue` in AgentCore.
- `Codable` across the core models; `FileSessionCache` (pure FileManager/JSON) wired into
  `AgentConversation` for instant cold-start (seed on start, persist on turn boundaries).
- New products: `AgentTestSupport` (`MockBackend` + SSE replay helpers) and `CodingAgentKitApple`
  (`KeychainSecretStore`, `ConnectionProfile`, `ConnectionProfileStore`).

### Changed
- macOS minimum raised to 15 to pair with iOS 18 (enables `Synchronization.Mutex`).
- `BackendEvent.failure` now carries `BackendFailure`; the two event decoders are `public`.

### Fixed
- SSE connection/transport errors are surfaced to the caller instead of hanging forever.
- `AgentConversation` no longer silently drops status/permission/failure events.

## 0.1.0

Initial release: `AgentCore` + `OpenCodeKit` + `ClaudeCodeKit`, the `codeagent` CLI, and the
unified `MessageReducer`. Builds and tests on Linux and Apple; verified live against opencode 1.17.13.
