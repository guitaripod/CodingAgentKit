import Foundation

public actor AgentConversation {
    public nonisolated let backend: any CodingAgentBackend
    public let sessionID: String

    private let policy: ConnectionPolicy
    private let cache: SessionCache?

    private var reducer: MessageReducer
    private var status: BackendStatus = .unknown
    private var pendingPermissions: [PermissionRequest] = []
    private var pendingQuestions: [QuestionRequest] = []
    private var transcriptQuestions: [QuestionRequest] = []
    private var resolvedQuestionIDs: Set<String> = []
    private var lastFailure: BackendFailure?
    private var connection: ConnectionPhase = .connecting
    private var connectionChangedAt = Date()
    private var loadedTranscript = false
    /// Whether the server itself has said the whole conversation. A cache seed and a tail are
    /// pictures this device already had or was handed; neither is the server's own account of the
    /// whole of it, and a conversation holding only those is still owed a read.
    private var readFromServer: Bool { serverInstalls > 0 }
    /// The newest messages shown before any conversation has been installed, painted from one
    /// small read so a chat opened onto a long transcript shows its end at once instead of waiting
    /// for every page above it. Nil once the cache or the server has said the whole of it; the
    /// cache splices this back on top of itself rather than replacing the newest with the older.
    private var provisionalTail: [ChatMessage]?
    /// How many times the server's own transcript has been installed. A tail asked for before a
    /// read has nothing to add to the read's answer when the read got there first, and this is how
    /// it knows that the account it holds is no longer the newest one.
    private var serverInstalls = 0
    /// When this conversation last proved that the picture it holds still begins where the
    /// server's conversation begins — by reading the whole of it, or by asking for its first record
    /// alone. A read that only appends to the end cannot prove that: it says nothing about the
    /// messages above the join, which is exactly what a conversation rewritten by a compaction
    /// changes and what a chat would otherwise carry wrong for the life of the conversation.
    private var pictureVerifiedAt: Date?
    /// Whether the server's own record of the session has moved since the last read. A record that
    /// advanced, answered by a read whose end says nothing did, is a message rewritten above the
    /// join — the one thing a suffix read and a tail read cannot see — and that read is answered
    /// from the whole conversation instead.
    private var recordAdvanced = false
    /// Whether this conversation has been opened or redialled since it last read the server. A
    /// reopen paints the end of the conversation before the read that follows it, which on a slow
    /// link is the difference between a chat that opens and one that sits on a placeholder.
    private var reopened = true
    /// Whether words may have been written that the stream never brought here: the conversation was
    /// opened, dialled again, lost its socket for a while, or was told that the stream lost its
    /// place. The next read brings all of them at once.
    private var isBehind = true
    /// See ``ConversationState/catchUps``.
    private var catchUps = 0
    private var goal: SessionGoal?
    private var compaction: CompactionActivity?
    /// How many seams the transcript held when the running compaction began — the count its own
    /// seam has to exceed. See ``settleCompactionAgainstTranscript()``.
    private var seamsWhenCompactionBegan: Int?
    /// Whether events held back during a refetch are being applied. A transcript read while they
    /// were held already reflects whatever they announced, so it is no account of the conversation
    /// as it stood when they happened.
    private var replayingBufferedEvents = false
    /// When a running compaction last ended, by any road, on this client's clock. See
    /// ``isTailOfCompactionJustEnded()``.
    private var compactionEndedAt: Date?
    /// The seams the transcript held when the last compaction ended. They answered that one, so
    /// the time rule in ``settleCompactionAgainstTranscript()`` never lets one of them end the
    /// next — a `/compact` typed seconds after an automatic compaction, announced while a re-read
    /// was in flight, would otherwise be ended at once by the seam the first one left.
    private var seamsAnsweredBefore: Set<String> = []
    private var interruption: TurnInterruption?
    private var backgroundWork: BackgroundWork?
    private var retry: TurnRetry?
    private var revert: SessionRevert?
    /// The server's word on whether this conversation can be wound back, once a read carried
    /// one. Until then, and from a server that never says, the backend's capability stands.
    private var servedCanRevert: Bool?
    private var queue: [QueuedPrompt] = []
    private var queuePaused = false
    private var chapters: [ConversationChapter] = []
    private var chaptersRevision = 0
    /// How many queue announcements the stream has made, so that a request which was answered
    /// while the stream spoke can tell the stream's account was written after its own.
    private var queueEventCount = 0
    /// Prompts handed to the server's queue, by id, and whether each started at once. A repeat of
    /// one of them is answered from here without a second request.
    private var enqueued: [String: Bool] = [:]
    private var enqueuedOrder: [String] = []
    private var enqueuesInFlight: [String: Task<EnqueueResult, Error>] = [:]
    /// The stop a person asked for and the server has not yet been seen to carry out.
    private var pendingStop: PendingStop?
    /// When a prompt last left without an answer, so nobody can say whether the server has it.
    private var promptLostAt: Date?

    private var streamTask: Task<Void, Never>?
    private var persistTask: Task<Void, Never>?
    private var lastStreamPersist = Date.distantPast
    private var lastPersistBytes = 0
    private var trailingPersist: Task<Void, Never>?
    private var persistedStamp: PersistStamp?
    private let persistLedger = PersistLedger()
    private var reducerEpoch = 0
    private var subscribers: [UUID: AsyncStream<ConversationState>.Continuation] = [:]
    private var generation = 0
    private var resolvedPermissionIDs: Set<String> = []

    private var refreshInFlight = false
    private var bufferedEvents: [BackendEvent] = []
    private var refreshChain: Task<Error?, Never>?
    private var queuedRefresh: QueuedRefresh?
    private let refreshPriorityBox = RefreshPriorityBox()
    private var refreshGate = RefreshGate.shared
    private var now: @Sendable () -> Date = { Date() }
    private var recoveryRefreshInFlight = false
    private var droppedDeltaDuringRecovery = false
    private var reachedTerminal = false
    private var lastEventAt = Date()
    private var lastRecordSeen: Date?

    private static let maxRecoveryRefreshPasses = 3
    private static let staleTurnThreshold: TimeInterval = 45
    private static let staleTurnCheckInterval: Duration = .seconds(15)

    public init(
        backend: any CodingAgentBackend,
        sessionID: String,
        seed: [ChatMessage] = [],
        policy: ConnectionPolicy = .default,
        cache: SessionCache? = nil
    ) {
        self.backend = backend
        self.sessionID = sessionID
        self.policy = policy
        self.cache = cache
        self.reducer = MessageReducer(agentType: backend.agentType, messages: seed)
        self.loadedTranscript = !seed.isEmpty
    }

    public var messages: [ChatMessage] { reducer.snapshot }

    /// Where this conversation's refetches stand when several are waiting their turn. A process
    /// runs only a couple of transcript reads at once, so the conversation on screen should say
    /// so and one kept alive in the background should say that too. Changing it moves a refetch
    /// that is already waiting.
    public var refreshPriority: RefreshPriority { refreshPriorityBox.priority }

    public func setRefreshPriority(_ priority: RefreshPriority) {
        refreshPriorityBox.priority = priority
    }

    func useRefreshGate(_ gate: RefreshGate) {
        refreshGate = gate
    }

    /// Replaces the clock that decides whether a compaction report trails the finish of the one
    /// before it and whether a picture of the conversation still needs checking against the server,
    /// so a test can move time instead of waiting for it.
    func useClock(_ clock: @escaping @Sendable () -> Date) {
        now = clock
    }

    public var state: ConversationState {
        let transcript = reducer.snapshot
        let boundary = revert.flatMap { Self.revertBoundary(of: $0, in: transcript) }
        let stopped = pendingStop != nil
        return ConversationState(
            messages: boundary.map { Array(transcript[..<$0]) } ?? transcript,
            status: stopped ? .idle : status,
            pendingPermissions: stopped ? [] : pendingPermissions,
            pendingQuestions: stopped ? [] : openQuestions,
            lastFailure: lastFailure,
            connection: connection,
            hasLoadedTranscript: loadedTranscript,
            goal: goal,
            compaction: stopped && backend.capabilities.compactionRunsAsTurn ? nil : compaction,
            interruption: interruption,
            connectionChangedAt: connectionChangedAt,
            backgroundWork: backgroundWork,
            retry: stopped ? nil : retry,
            revert: revert,
            revertedMessages: boundary.map { Array(transcript[$0...]) } ?? [],
            canRevert: servedCanRevert ?? backend.capabilities.supportsRevert,
            queue: queue,
            queuePaused: queuePaused,
            chapters: chapters,
            catchUps: catchUps
        )
    }

    /// Takes a chapter list unless one counted higher is already held: a read that left before a
    /// rename was announced and lands after it carries the older list, and must not undo it.
    private func adoptChapters(_ list: [ConversationChapter], revision: Int) {
        guard revision >= chaptersRevision else { return }
        chaptersRevision = revision
        chapters = list
    }

    /// Where a standing revert cuts the transcript: at the message it names, or, when that record
    /// is one this transcript does not draw, at the first message written after it. Ids that sort
    /// by time share a prefix, and only then is "after" a comparison of names.
    static func revertBoundary(of revert: SessionRevert, in transcript: [ChatMessage]) -> Int? {
        if let exact = transcript.firstIndex(where: { $0.id == revert.messageID }) { return exact }
        guard let underscore = revert.messageID.firstIndex(of: "_") else { return nil }
        let prefix = revert.messageID[...underscore]
        guard transcript.allSatisfy({ $0.id.hasPrefix(prefix) }) else { return nil }
        return transcript.firstIndex { $0.id > revert.messageID }
    }

    /// A stream of full conversation snapshots, updated as events arrive and the connection
    /// changes. Auto-reconnects with backoff.
    ///
    /// Every caller gets its own stream over one shared connection: a desktop window, a second
    /// window on the same session, and a session list can all observe at once, and the backend
    /// sees one subscriber. The run loop starts with the first observer and stops with the last.
    /// Calling this again is no longer how a client forces a reconnect — see ``reconnect()``.
    public func states() -> AsyncStream<ConversationState> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(
            of: ConversationState.self, bufferingPolicy: .bufferingNewest(1))
        subscribers[id] = continuation
        continuation.yield(state)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        startStreamIfNeeded()
        return stream
    }

    /// Drops one observer, tearing the connection down only when the last one leaves — otherwise
    /// closing a second window would end the first window's stream.
    private func removeSubscriber(_ id: UUID) {
        subscribers[id] = nil
        guard subscribers.isEmpty else { return }
        stop()
    }

    private func startStreamIfNeeded() {
        guard streamTask == nil else { return }
        bumpGeneration()
        let currentGeneration = generation
        streamTask = Task { [weak self] in
            await self?.runLoop(generation: currentGeneration)
        }
    }

    /// A run loop that returned must not leave its finished task looking like a live
    /// subscription — `startStreamIfNeeded` guards on `streamTask == nil`, so a terminal failure
    /// that kept the stale handle would make every later ``states()`` call subscribe to a stream
    /// nothing feeds, forever. Clearing it lets the next observer dial fresh; an observer that
    /// raced in between the finish and this cleanup gets the redial immediately.
    private func clearStreamTask(generation gen: Int) {
        guard gen == generation else { return }
        streamTask = nil
        if !subscribers.isEmpty { startStreamIfNeeded() }
    }

    /// Drops the current connection and dials again immediately, without disturbing any observer.
    ///
    /// A suspended app resumes holding a socket that looks alive and delivers nothing, so coming
    /// back to the foreground has to force a fresh stream. That used to be a side effect of calling
    /// ``states()`` a second time; now that a second call is a second observer, the reconnect has
    /// to be asked for.
    public func reconnect() {
        guard !subscribers.isEmpty else { return }
        bumpGeneration()
        let currentGeneration = generation
        streamTask?.cancel()
        streamTask = Task { [weak self] in
            await self?.runLoop(generation: currentGeneration)
        }
    }

    /// Moves to a new generation and abandons the refetches queued behind the old one.
    ///
    /// A refetch answers a question about the stream that asked for it, and a generation bump means
    /// that stream is gone. Left in the chain, the superseded refetch is worse than useless: the new
    /// run loop's own initial refresh queues behind a request nobody is cancelling, which can run to
    /// the policy's request timeout, and every event of the freshly dialled stream is held back for
    /// that whole window — the transcript sits at the old text and then arrives in one burst, which
    /// a client's reveal adopts whole rather than plays out.
    private func bumpGeneration() {
        generation += 1
        reopened = true
        refreshChain?.cancel()
        refreshChain = nil
        queuedRefresh = nil
    }

    /// Whether anything is currently observing — a supervisor uses this to decide when a session
    /// may be released.
    public var hasObservers: Bool { !subscribers.isEmpty }

    /// A new prompt starts a fresh turn, so the previous turn's failure is no
    /// longer current state — without this, one failed turn leaves a sticky
    /// `lastFailure` that clients re-surface after every later success.
    public func send(
        _ text: String,
        model: ModelSelection? = nil,
        reasoningEffort: String? = nil,
        agent: String? = nil,
        attachments: [PromptAttachment] = [],
        peers: [PeerRosterEntry]? = nil
    ) async throws {
        await letTheStopArrive()
        lastFailure = nil
        forgetFinishedCompaction()
        do {
            try await backend.send(
                SendPrompt(
                    text: text, model: model, reasoningEffort: reasoningEffort, agent: agent,
                    attachments: attachments, peers: peers),
                to: sessionID)
        } catch {
            if Self.leavesDeliveryUnknown(error) { promptLostAt = now() }
            throw error
        }
        promptLostAt = nil
        pendingStop = nil
        // prompt_async returns before the turn streams. Mark busy so a dead event stream still
        // trips the stale-turn refresh (which re-reads the transcript) instead of sitting idle
        // forever while the server works.
        status = .running
        if let standing = revert { commitRevert(at: standing.messageID) }
        emit()
    }

    /// A new prompt ends the *last* compaction's standing, never a running one. Compacting is
    /// minutes of work on the server and a prompt sent meanwhile is queued behind it rather than
    /// replacing it, so dropping the activity wholesale took the "compacting" surface off screen
    /// the moment someone queued a message — while the machine was still compacting, with nothing
    /// left to say so and no event coming until it finished. Only an attempt that is over — a
    /// failure the reader has already been shown — stops being current state here.
    private func forgetFinishedCompaction() {
        guard compaction?.isRunning != true else { return }
        compaction = nil
    }

    /// Takes the server's word for a compaction, so opening the conversation again — on this
    /// device or another — brings the card back with it, and a compaction the server says is over
    /// takes it down. A compaction is minutes of work that no client's memory outlives, and on a
    /// backend where summarizing is not a turn nothing else on screen says the transcript is being
    /// rewritten.
    ///
    /// An answer is adopted wherever it comes from. A nil is news only from a backend that can
    /// tell (``BackendCapabilities/reportsRunningCompaction``): for every other it is what the
    /// backend says when it cannot, and treating that as "nothing is happening" would take the card
    /// off screen at the first refresh of a compaction the stream had just reported. Where it is
    /// news, it ends a compaction the stream is still holding as running — the finish that was
    /// never heard — once the read has had time to see a compaction the stream announced a moment
    /// ago. A failure already shown is never overwritten: that attempt is over, and the marker it
    /// left behind is not a second one starting.
    ///
    /// An answer older than the seam the transcript already holds is not adopted either. It
    /// describes a compaction the transcript has since finished, and adopting it would start one
    /// nothing is left to end.
    private func adoptRunningCompaction(_ activity: CompactionActivity?) {
        guard let activity else {
            guard backend.capabilities.reportsRunningCompaction,
                let running = compaction, running.isRunning,
                Date().timeIntervalSince(running.startedAt) > Self.compactionReadGrace
            else { return }
            endCompaction()
            readTheSeamTheCompactionLeft()
            return
        }
        guard compaction?.isRunning != false else { return }
        guard compaction?.startedAt != activity.startedAt else { return }
        guard !seamHasLanded(since: activity.startedAt) else { return }
        compaction = activity
        seamsWhenCompactionBegan = landedSeams()
    }

    /// How long a compaction the stream announced is believed over a transcript read that does not
    /// show it yet. The server writes the marker before it says anything, so a read that misses it
    /// began before the announcement reached this client; the window only has to cover that read.
    private static let compactionReadGrace: TimeInterval = 5

    /// How far apart two clocks may be and still agree on whether a seam came after a compaction
    /// began. The compaction's start is stamped by the client (or by the server, for one adopted
    /// from a read) and the seam's by the server, so the comparison has to forgive the difference.
    private static let compactionClockSkew: TimeInterval = 15

    /// The longest a compaction is believed to be running without a word from the server. A
    /// summarize is minutes — the slowest on record is a million-token context at a minute and a
    /// half, and the bridges stop waiting at fifteen — so a card older than this belongs to a
    /// compaction whose end was lost with the connection that carried it.
    private static let compactionCeiling: TimeInterval = 30 * 60

    private func endCompaction() {
        compaction = nil
        seamsWhenCompactionBegan = nil
        noteCompactionEnded()
    }

    /// A compaction's seam is written where the compaction stood in the conversation, and never at
    /// the end of it: a read that continues from the newest message cannot bring it back, so a card
    /// that ends on the stream's word alone would come down and leave the chat with no trace that
    /// anything was summarized. Ended during a read, the read has the seam already; ended between
    /// them, this is the read that draws it.
    private func readTheSeamTheCompactionLeft() {
        guard connection == .live, !reachedTerminal, !refreshInFlight else { return }
        scheduleRecoveryRefresh(generation: generation)
    }

    private func noteCompactionEnded() {
        compactionEndedAt = now()
        seamsAnsweredBefore = Set(landedSeamMessages().map(\.id))
    }

    /// How long after a compaction ends a report that one has started is taken for the tail of the
    /// one that just did. A bridge repeats its `compacting` status while a summary streams, and a
    /// repeat that trails the finish would put back a card nothing is left to take down. Two
    /// seconds is longer than any trail and shorter than anyone can begin another compaction.
    private static let compactionTailWindow: TimeInterval = 2

    private func isTailOfCompactionJustEnded() -> Bool {
        guard let ended = compactionEndedAt else { return false }
        return now().timeIntervalSince(ended) < Self.compactionTailWindow
    }

    /// The transcript outranks the stream on whether a compaction is still running.
    ///
    /// A compaction is minutes of work, and the one event that ends it is easy to miss: a phone
    /// suspended while the server summarized, a stream that reconnected past the finish, a
    /// backend whose finish was never sent. Every client gates its own send queue on the
    /// activity, so a compaction nobody closed is a conversation that quietly stops sending — the
    /// prompts pile up as queued behind a summarize that ended an hour ago, and the card saying so
    /// stays until the chat is opened afresh. The seam is the compaction's own product, written
    /// into the transcript by every backend that compacts, so a compaction is over once the
    /// transcript holds a seam that is its own, whatever was heard.
    ///
    /// A seam is its own in either of two ways. The transcript holds more of them than it did when
    /// the compaction began. But when it began before the conversation was read there is no such
    /// count to take: a count taken from the transcript that read brought in could already hold the
    /// seam, and then no later seam would ever exceed it. A compaction with no count is ended by a
    /// seam written at or after the moment it began instead, which needs none.
    ///
    /// A seam counts once its message is complete where the backend says when a message is
    /// complete — opencode streams the summary into the seam's message, and a compaction that
    /// ends the moment its summary starts is a card that goes down while the machine is still
    /// writing. A backend that never stamps completion counts every seam it has.
    ///
    /// A compaction no seam has answered after ``compactionCeiling`` is over as well: whatever
    /// became of it, the server stopped summarizing long before.
    private func settleCompactionAgainstTranscript() {
        guard let running = compaction, running.isRunning else { return }
        if Date().timeIntervalSince(running.startedAt) > Self.compactionCeiling {
            endCompaction()
            return
        }
        if let began = seamsWhenCompactionBegan {
            if landedSeams() > began { endCompaction() }
        } else if seamHasLanded(since: running.startedAt, excludingAnswered: true) {
            endCompaction()
        }
    }

    private func landedSeamMessages() -> [ChatMessage] {
        let reportsCompletion = backend.capabilities.reportsMessageCompletion
        return reducer.snapshot.filter { message in
            guard !reportsCompletion || message.completedAt != nil else { return false }
            return message.parts.contains { part in
                if case .compaction = part.kind { return true }
                return false
            }
        }
    }

    private func landedSeams() -> Int { landedSeamMessages().count }

    /// Whether the transcript holds a finished seam written at or after `moment`, allowing for the
    /// clocks of the two ends disagreeing by ``compactionClockSkew``. With `excludingAnswered`,
    /// a seam that already ended an earlier compaction does not count.
    private func seamHasLanded(since moment: Date, excludingAnswered: Bool = false) -> Bool {
        let earliest = moment.addingTimeInterval(-Self.compactionClockSkew)
        return landedSeamMessages().contains { message in
            guard !excludingAnswered || !seamsAnsweredBefore.contains(message.id) else {
                return false
            }
            return message.createdAt >= earliest
        }
    }

    /// Ends a running compaction when the server says the turn it ran in is over. Where
    /// summarizing is a turn (``BackendCapabilities/compactionRunsAsTurn``) the turn closing is the
    /// server's own word that nothing is being summarized any more, and it is the only word a
    /// compaction that failed without saying so, was stopped, or died with its process ever gives.
    private func settleCompactionAgainstTurnEnd() {
        guard backend.capabilities.compactionRunsAsTurn, compaction?.isRunning == true else {
            return
        }
        endCompaction()
    }

    public func respond(to permission: PermissionRequest, decision: PermissionDecision) async throws
    {
        try await backend.respond(to: permission, decision: decision)
        resolvedPermissionIDs.insert(permission.id)
        pendingPermissions.removeAll { $0.id == permission.id }
        emit()
    }

    /// Stops the turn that is running, and shows it stopped from the press.
    ///
    /// The word that a turn has ended comes down the event stream behind everything the turn said,
    /// which on a phone's link is seconds after the server ended it. So the stop is this
    /// conversation's to say first: every ``state`` reads idle, with nothing left to approve, until
    /// the server confirms it. A stop the server refuses, or that never reaches it, throws and puts
    /// the turn back on screen as it stands. A message sent meanwhile waits for the stop to arrive,
    /// so it can never be the turn that is stopped.
    ///
    /// Asking again while a stop is out shares its answer. With `keepingPeers` the runs the turn
    /// started on other models go on (``PeerHostingBackend``); a backend that hosts none stops the
    /// turn the ordinary way.
    public func cancelCurrentTurn(keepingPeers: Bool = false) async throws {
        if let pendingStop, !pendingStop.answered { return try await pendingStop.request.value }
        let backend = backend
        let sessionID = sessionID
        let promptMayStillLand = promptLostAt.map {
            now().timeIntervalSince($0) < Self.lostPromptWindow
        } ?? false
        let request = Task { try await Self.requestStop(backend, sessionID, keepingPeers: keepingPeers) }
        let asked = PendingStop(request: request)
        pendingStop = asked
        emit()
        do {
            try await request.value
        } catch {
            if pendingStop?.id == asked.id {
                pendingStop = nil
                emit()
            }
            throw error
        }
        guard pendingStop?.id == asked.id else { return }
        pendingStop?.answered = true
        if status != .running, !promptMayStillLand {
            pendingStop = nil
            emit()
            return
        }
        Task { [weak self] in
            if promptMayStillLand { await self?.stopThePromptIfItLands(asked.id) }
            try? await Task.sleep(for: Self.stopConfirmation)
            await self?.settleUnconfirmedStop(asked.id)
        }
    }

    /// One stop asked of the server, from the press until the server is seen to be idle.
    private struct PendingStop {
        let id = UUID()
        let request: Task<Void, Error>
        var answered = false
        /// A newer prompt is on its way, and the turn it opens is not the one that was stopped.
        var superseded = false
    }

    private static func requestStop(
        _ backend: any CodingAgentBackend, _ sessionID: String, keepingPeers: Bool
    ) async throws {
        if keepingPeers, let hosting = backend as? any PeerHostingBackend {
            try await hosting.abortKeepingPeers(sessionID: sessionID)
        } else {
            try await backend.abort(sessionID: sessionID)
        }
    }

    /// How long a stop the server accepted is shown before the server is asked whether it happened.
    /// Longer than a bridge gives a turn that will not close before it ends its process.
    private static let stopConfirmation: Duration = .seconds(9)
    private static let lostPromptWindow: TimeInterval = 30
    private static let lostPromptChecks: [Duration] = [
        .milliseconds(250), .milliseconds(750), .milliseconds(1500),
    ]

    private static func leavesDeliveryUnknown(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        guard case AgentError.connection = error else { return false }
        return true
    }

    /// Holds a new prompt until a stop that is still on its way has been answered, whatever the
    /// answer, so the two cannot change places on the road.
    private func letTheStopArrive() async {
        guard let pendingStop else { return }
        self.pendingStop?.superseded = true
        guard !pendingStop.answered else { return }
        _ = await pendingStop.request.result
    }

    /// A prompt taken back on its way may still reach the server after the stop did, and would then
    /// run to its end with nobody expecting it. The server is asked a few times, and the turn it
    /// opened is stopped as well.
    private func stopThePromptIfItLands(_ id: UUID) async {
        for pause in Self.lostPromptChecks {
            try? await Task.sleep(for: pause)
            guard pendingStop?.id == id, pendingStop?.superseded == false else { return }
            guard (try? await backend.revision(for: sessionID))?.running == true else { continue }
            guard pendingStop?.id == id, pendingStop?.superseded == false else { return }
            try? await backend.abort(sessionID: sessionID)
            return
        }
    }

    /// The server took the stop and nothing has said the turn ended: the word was lost, or the turn
    /// goes on. The server's own account is read before the claim is let go, so a turn that did end
    /// is never shown running again on the way.
    private func settleUnconfirmedStop(_ id: UUID) async {
        guard pendingStop?.id == id else { return }
        await refreshQuietly(generation: generation)
        guard pendingStop?.id == id else { return }
        pendingStop = nil
        emit()
    }

    /// Hands a prompt to the server's queue. With nothing running it starts at once, as a
    /// ``send(_:model:reasoningEffort:agent:attachments:)`` does, and the result says so;
    /// otherwise it waits on the server behind the running turn, where every client of the
    /// conversation sees it and the server starts it when its turn comes.
    ///
    /// `id` is the prompt's name on the server. Calling again with the same id is always safe: a
    /// call that is still out is shared, one that already succeeded is answered without another
    /// request, and one whose answer was lost goes out again under the same id, which the server
    /// recognises. Keep the id for as long as the prompt might be retried.
    ///
    /// Throws ``AgentError/unsupported(_:)`` on a backend without a server queue
    /// (``BackendCapabilities/supportsServerQueue``); a client keeps its own queue there.
    @discardableResult
    public func enqueue(
        _ text: String,
        id: String = UUID().uuidString,
        kind: QueuedPrompt.Kind = .prompt,
        model: ModelSelection? = nil,
        reasoningEffort: String? = nil,
        agent: String? = nil,
        attachments: [PromptAttachment] = []
    ) async throws -> EnqueueResult {
        if let started = enqueued[id] {
            return EnqueueResult(started: started, queue: queueSnapshot)
        }
        if let pending = enqueuesInFlight[id] { return try await pending.value }
        pendingStop?.superseded = true
        let standing = pendingStop.flatMap { $0.answered ? nil : $0.request }
        let backend = backend
        let sessionID = sessionID
        let request = EnqueuePrompt(
            id: id, kind: kind,
            prompt: SendPrompt(
                text: text, model: model, reasoningEffort: reasoningEffort, agent: agent,
                attachments: attachments))
        let task = Task {
            _ = await standing?.result
            return try await backend.enqueue(sessionID: sessionID, prompt: request)
        }
        enqueuesInFlight[id] = task
        let heard = queueEventCount
        defer { enqueuesInFlight[id] = nil }
        let result = try await task.value
        adoptEnqueue(result, id: id, heardBefore: heard)
        return result
    }

    /// Takes the server's answer to an enqueue, once however many callers waited on it.
    ///
    /// The answer is the queue as the server had it when it took the prompt. If the stream has
    /// announced a queue since this request went out, that announcement was written after the
    /// answer or alongside it, so it stands and the answer is not allowed to put an older queue
    /// over it; the server announces every change, so a prompt the stream's account leaves out
    /// is announced next.
    private func adoptEnqueue(_ result: EnqueueResult, id: String, heardBefore: Int) {
        guard enqueued[id] == nil else { return }
        enqueued[id] = result.started
        enqueuedOrder.append(id)
        if enqueuedOrder.count > Self.enqueueMemory {
            enqueued[enqueuedOrder.removeFirst()] = nil
        }
        if queueEventCount == heardBefore { adoptQueue(result.queue) }
        if result.started {
            lastFailure = nil
            forgetFinishedCompaction()
            pendingStop = nil
            status = .running
            if let standing = revert { commitRevert(at: standing.messageID) }
        }
        emit()
    }

    private static let enqueueMemory = 64

    /// Changes a prompt still waiting in the server's queue. A prompt that has started, or is
    /// gone, throws ``QueueError/alreadyStarted``; it is dropped from the queue held here at the
    /// same time, since it is no longer waiting whichever it was.
    public func editQueued(
        id: String, text: String? = nil, model: ModelSelection? = nil,
        reasoningEffort: String? = nil
    ) async throws {
        let heard = queueEventCount
        do {
            let snapshot = try await backend.editQueued(
                sessionID: sessionID, id: id,
                edit: QueuedPromptEdit(
                    text: text, model: model, reasoningEffort: reasoningEffort))
            adoptAnswer(snapshot, heardBefore: heard)
        } catch QueueError.alreadyStarted {
            dropFromQueue(id)
            throw QueueError.alreadyStarted
        }
    }

    /// Takes a prompt out of the server's queue. An id the server no longer holds is not an
    /// error, so asking again after a lost answer is safe; a prompt that has started throws
    /// ``QueueError/alreadyStarted`` and leaves the queue held here without it.
    public func cancelQueued(id: String) async throws {
        let heard = queueEventCount
        do {
            adoptAnswer(try await backend.cancelQueued(sessionID: sessionID, id: id), heardBefore: heard)
        } catch QueueError.alreadyStarted {
            dropFromQueue(id)
            throw QueueError.alreadyStarted
        }
    }

    /// Lifts the pause a Stop left on the queue. The server starts the head if the conversation
    /// is idle and says so on the stream.
    public func resumeQueue() async throws {
        let heard = queueEventCount
        adoptAnswer(try await backend.resumeQueue(sessionID: sessionID), heardBefore: heard)
    }

    private var queueSnapshot: QueueSnapshot { QueueSnapshot(items: queue, paused: queuePaused) }

    private func adoptQueue(_ snapshot: QueueSnapshot) {
        queue = snapshot.items
        queuePaused = snapshot.paused
    }

    /// A queue the stream announced while a request was out is newer than the request's answer,
    /// and stands over it.
    private func adoptAnswer(_ snapshot: QueueSnapshot, heardBefore: Int) {
        if queueEventCount == heardBefore { adoptQueue(snapshot) }
        emit()
    }

    private func dropFromQueue(_ id: String) {
        queue.removeAll { $0.id == id }
        emit()
    }

    /// Winds the conversation back to `messageID`: that message and everything after it are set
    /// aside, and the files the agent changed since are put back. A running turn is stopped first,
    /// because a server will not rewrite a conversation it is still writing; the stop takes a
    /// moment to land, so a refusal for being busy is asked again for as long as the stop could
    /// plausibly take rather than handed to the person as if their press had failed.
    public func revert(to messageID: String) async throws {
        var stopped = status == .running
        if stopped { try? await backend.abort(sessionID: sessionID) }
        var attempt = 0
        while true {
            do {
                revert = try await backend.revert(sessionID: sessionID, to: messageID)
                status = .idle
                retry = nil
                emit()
                return
            } catch let error as AgentError {
                guard case .http(status: 409, _) = error, attempt < Self.revertBusyAttempts else {
                    throw error
                }
                if !stopped {
                    stopped = true
                    try? await backend.abort(sessionID: sessionID)
                }
                attempt += 1
                try await Task.sleep(for: Self.revertBusyPause)
            }
        }
    }

    /// Undoes the standing revert: the messages it set aside come back into effect and the files
    /// return to how the agent left them. The card comes down on the server's word, so a refusal
    /// leaves the revert standing and says why.
    public func restoreRevert() async throws {
        try await backend.restoreRevert(sessionID: sessionID)
        revert = nil
        emit()
    }

    /// Makes a revert final in the transcript held here, as the server makes it final in its own:
    /// the messages from `messageID` on are dropped and the conversation reads whole again.
    ///
    /// A message sent while a revert stands is what makes it final, so the send makes it final here
    /// at once rather than leaving the banner up until the stream says so, and the stream then
    /// says so about a boundary already gone. Only the revert standing here is cut where it was
    /// drawn; any other boundary is cut only at a message of that exact name, because by then the
    /// message that made it final may already be in the transcript, sorting after the boundary as
    /// every later message does.
    private func commitRevert(at messageID: String) {
        let transcript = reducer.snapshot
        let boundary =
            revert?.messageID == messageID
            ? Self.revertBoundary(of: SessionRevert(messageID: messageID), in: transcript)
            : transcript.firstIndex { $0.id == messageID }
        if let boundary {
            for message in transcript[boundary...] {
                reducer.apply(.messageRemoved(messageID: message.id))
            }
        }
        if revert?.messageID == messageID { revert = nil }
        persist()
    }

    private static let revertBusyAttempts = 20
    private static let revertBusyPause: Duration = .milliseconds(250)

    /// Runs a server-side slash command. Like ``send(_:model:reasoningEffort:agent:attachments:)``
    /// this starts a fresh turn, so a previous failure stops being current state and the run
    /// carries the same model, effort and agent a typed message would. Unlike a send it does not
    /// mark the conversation busy: a backend with a command endpoint dispatches without waiting
    /// for the server to accept it, so a turn is only claimed once the server's own stream says
    /// one started — which it does within a frame of the dispatch landing.
    public func run(
        _ command: AgentCommand,
        arguments: String? = nil,
        model: ModelSelection? = nil,
        reasoningEffort: String? = nil,
        agent: String? = nil
    ) async throws {
        lastFailure = nil
        forgetFinishedCompaction()
        try await backend.runCommand(
            CommandRun(
                command: command, arguments: arguments, model: model,
                reasoningEffort: reasoningEffort, agent: agent),
            in: sessionID)
        emit()
    }

    /// Replaces the conversation so far with a summary of it, freeing the context window.
    /// `instructions` steers what the summary must keep. The transcript is untouched — only what
    /// the agent carries forward changes — and the backend reports the boundary it left behind as
    /// a ``Compaction`` part in the transcript.
    public func compact(
        instructions: String? = nil, model: ModelSelection? = nil, reasoningEffort: String? = nil
    ) async throws {
        let trimmed = instructions?.trimmingCharacters(in: .whitespacesAndNewlines)
        try await run(
            AgentCommand(name: "compact", details: "", source: .builtin),
            arguments: (trimmed?.isEmpty ?? true) ? nil : trimmed, model: model,
            reasoningEffort: reasoningEffort)
    }

    /// Sets the standing goal. The agent acknowledges it and starts working immediately, so this
    /// is a turn like any other.
    public func setGoal(
        _ condition: String, model: ModelSelection? = nil, reasoningEffort: String? = nil
    ) async throws {
        try await run(
            AgentCommand(name: "goal", details: "", source: .builtin), arguments: condition,
            model: model, reasoningEffort: reasoningEffort)
    }

    /// Abandons the standing goal early. A goal that has been met clears itself.
    public func clearGoal(
        model: ModelSelection? = nil, reasoningEffort: String? = nil
    ) async throws {
        try await run(
            AgentCommand(name: "goal", details: "", source: .builtin), arguments: "clear",
            model: model, reasoningEffort: reasoningEffort)
    }

    public func answer(_ question: QuestionRequest, answers: [[String]]) async throws {
        try await backend.answerQuestion(question, answers: answers)
        resolve(question)
    }

    public func reject(_ question: QuestionRequest) async throws {
        try await backend.rejectQuestion(question)
        resolve(question)
    }

    /// Settles a question the client answered on its own — a backend whose
    /// ``BackendCapabilities/answersQuestionsByMessage`` is set is answered by
    /// the ordinary send path, so the card must stop asking without a second,
    /// unqueued message going out behind it.
    public func markAnswered(_ question: QuestionRequest) {
        resolve(question)
    }

    /// A question read out of the transcript stays in the transcript — an ask
    /// answered from here is never given a tool result, and one answered in the
    /// terminal that spawned it may not be either. Remembering what was settled
    /// keeps a resolved card from reappearing on the next refresh.
    private func resolve(_ question: QuestionRequest) {
        resolvedQuestionIDs.insert(question.id)
        pendingQuestions.removeAll { $0.id == question.id }
        transcriptQuestions.removeAll { $0.id == question.id }
        emit()
    }

    /// Questions the user still has to decide: whatever the backend pushed or
    /// the transcript implies, minus everything already answered or dismissed.
    private var openQuestions: [QuestionRequest] {
        var seen = Set<String>()
        return (pendingQuestions + transcriptQuestions).filter {
            !resolvedQuestionIDs.contains($0.id) && seen.insert($0.id).inserted
        }
    }

    /// Re-reads the transcript for an ask-the-user tool call still waiting on an
    /// answer. Cheap enough to run on every structural update, which is what
    /// makes a question asked mid-turn appear without its own event.
    private func syncTranscriptQuestions() {
        guard capabilitiesSupportQuestions else { return }
        transcriptQuestions = backend.pendingQuestions(
            in: reducer.snapshot, sessionID: sessionID)
    }

    private var capabilitiesSupportQuestions: Bool { backend.capabilities.supportsQuestions }

    /// Re-reads the transcript from the server and reports what went wrong if it could not. Takes
    /// the same buffered path every other refetch does, so a refresh asked for while an answer is
    /// streaming keeps the words that arrived during it.
    public func refresh() async throws {
        if let error = await refreshSerialized(generation: generation) { throw error }
    }

    /// A goal lookup must never fail a transcript refresh — a server too old to report goals just
    /// leaves the chip absent.
    private func fetchGoal() async -> SessionGoal? {
        guard backend.capabilities.supportsGoals else { return nil }
        return try? await backend.goal(for: sessionID)
    }

    /// Whether this server is holding a turn its machine cut off. Asked on every refetch, which is
    /// also the first thing a client does on opening a conversation — the interruption is noticed
    /// by the server while it is starting back up, so nobody is watching when it happens.
    ///
    /// A server that cannot answer throws, and throwing must not clear a card that is already up:
    /// only an answer of "nothing was interrupted" does that.
    private func fetchInterruption() async -> InterruptionReading {
        do {
            return .answered(try await backend.interruption(for: sessionID))
        } catch {
            return .cannotSay
        }
    }

    /// Picks the interrupted turn back up. The card comes down on the server's word, not on the
    /// press: a resume that the server refused leaves the offer exactly where it was.
    ///
    /// A server with no route for it still has the words: the prompt is in the transcript, so the
    /// turn is asked again rather than refused. That is the whole of what "picking it up" can mean
    /// on a machine that kept no memory of the work — and it is what a person would otherwise do
    /// by hand, from the same evidence, with more steps.
    ///
    /// A conflict is the one answer that proves this device's card is stale, and it must never be
    /// a dead end: the record is re-read from the server before the refusal is rethrown, so the
    /// card the person is looking at corrects itself or comes down in the same breath as the
    /// sentence explaining why their press was refused. The error carries the server's own body,
    /// which is where that sentence comes from — this side never substitutes one.
    public func resumeInterruptedTurn() async throws {
        let cutOff = interruption
        do {
            try await backend.resumeInterruption(sessionID: sessionID)
        } catch let error as AgentError {
            switch Self.refusal(error) {
            case .routeMissing:
                try await resendInterruptedPrompt(cutOff)
                interruption = nil
                emit()
                return
            case .conflict:
                await adoptServersInterruption()
                throw error
            case .other:
                throw error
            }
        }
        await adoptAcceptedResume(cutOff)
    }

    /// Lets the interrupted turn go. The record goes; nothing in the transcript changes.
    ///
    /// A server that never held the record has nothing to forget, and a card this client put up
    /// on its own is this client's to take down — so its refusal is not an error to show anyone.
    /// A conflict here says the record is already gone, which is what the press asked for: the
    /// server's own state is adopted and the card comes down, rather than a failure being reported
    /// for having got what was wanted.
    public func dismissInterruptedTurn() async throws {
        do {
            try await backend.dismissInterruption(sessionID: sessionID)
        } catch let error as AgentError {
            switch Self.refusal(error) {
            case .routeMissing:
                break
            case .conflict:
                await adoptServersInterruption()
                return
            case .other:
                throw error
            }
        }
        interruption = nil
        emit()
    }

    /// What a refused press means for the card.
    ///
    /// Three answers, and only one of them is a failure to report. A route the server does not have
    /// is an old bridge, which the prompt in the transcript can stand in for. A conflict is proof
    /// this device is out of date, which is a thing to correct. Everything else — a machine that
    /// went away, a server that broke — is the person's to see.
    private enum PressRefusal {
        case routeMissing
        case conflict
        case other
    }

    /// A 404 is two answers wearing one status: a bridge too old to have the route at all, and this
    /// bridge saying it no longer knows the session. They are told apart by whether the body names
    /// a reason, because only the second is written by code that knows what was asked.
    private static func refusal(_ error: AgentError) -> PressRefusal {
        switch error {
        case .unsupported:
            return .routeMissing
        case .http(status: 404, let body):
            return reasonCode(in: body) == nil ? .routeMissing : .conflict
        case .http(status: 409, _):
            return .conflict
        default:
            return .other
        }
    }

    private static func reasonCode(in body: String) -> String? {
        guard let data = body.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let code = object["reason"] as? String, !code.isEmpty
        else { return nil }
        return code
    }

    /// Replaces the card with whatever the server actually holds, which is the whole of what a
    /// conflict is worth: the record comes back corrected — already being picked up — or gone. A
    /// server that cannot answer leaves the card standing, on the same rule every other read of it
    /// follows: only an answer clears a card, never a failure to get one.
    private func adoptServersInterruption() async {
        guard case .answered(let cut) = await fetchInterruption() else { return }
        interruption = cut
        emit()
    }

    /// What an accepted press leaves on screen.
    ///
    /// Not nothing: a card that vanishes the instant it is pressed leaves a person unable to tell
    /// whether it worked, and the record is not finished — the server holds it, stamped, until the
    /// resumed turn produces something. So the server's own account is re-read and adopted, and
    /// where it cannot be re-read the acceptance is itself the server having said yes, which is
    /// what stamps the card this side. Only an answer of "nothing is interrupted" takes it down.
    private func adoptAcceptedResume(_ cutOff: TurnInterruption?) async {
        if case .answered(let cut) = await fetchInterruption() {
            interruption = cut
        } else if let cutOff, cutOff.resumedAt == nil {
            interruption = cutOff.resumed(at: Date())
        }
        emit()
    }

    /// The old-bridge path: the machine kept no memory of the work, so the words that started it
    /// are sent again.
    private func resendInterruptedPrompt(_ cutOff: TurnInterruption?) async throws {
        guard let prompt = cutOff?.prompt, !prompt.isEmpty else {
            throw AgentError.unsupported("interruption")
        }
        try await send(prompt)
    }

    private func fetchQuestions() async -> [QuestionRequest] {
        (try? await backend.pendingQuestions(for: sessionID)) ?? []
    }

    /// The history fetch and the event-stream connection race concurrently to overlap their
    /// latencies, so events start arriving before there is a transcript to fold them into. They are
    /// buffered rather than applied and reconciled against the snapshot once it lands — the same
    /// path every later refetch takes, because every refetch has the same race inside it. Live
    /// events with no fetch out apply directly.
    ///
    /// Every dial reads the transcript beside it, not only the first. A stream that dropped was
    /// dropped for a while, and whatever the server said in that while is in its transcript and
    /// nowhere else — so the redial and the re-read go out together, and the events the new stream
    /// delivers before the read lands are held and folded on top of it. Reading first and dialling
    /// after left a window between the two that nothing covered: a turn ending inside it was a
    /// conversation that stayed busy forever, with every later prompt queued behind it.
    private func runLoop(generation gen: Int) async {
        defer { clearStreamTask(generation: gen) }
        let watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.staleTurnCheckInterval)
                await self?.nudgeIfStale(generation: gen)
            }
        }
        defer { watchdog.cancel() }
        let recordInterval = policy.sessionRecordInterval
        let record = Task { [weak self] in
            await self?.baselineServerRecord(generation: gen)
            while !Task.isCancelled {
                try? await Task.sleep(for: recordInterval)
                await self?.followServerRecord(generation: gen)
            }
        }
        defer { record.cancel() }
        recoveryRefreshInFlight = false
        droppedDeltaDuringRecovery = false
        reachedTerminal = false
        lastEventAt = Date()
        lastRecordSeen = nil
        openingRetry?.cancel()
        openingRetry = nil
        openingRetries = 0
        let seeding = Task { [weak self] in
            await self?.seedFromCache(generation: gen)
        }
        defer { seeding.cancel() }

        var attempt = 0

        while gen == generation && !Task.isCancelled {
            setConnection(attempt == 0 ? .connecting : .reconnecting, generation: gen)
            isBehind = true
            refreshInFlight = true
            bufferedEvents = []
            let opening = Task { [weak self] in
                await self?.refreshQuietly(generation: gen)
            }
            do {
                for try await event in backend.events(for: sessionID) {
                    guard gen == generation else {
                        opening.cancel()
                        return
                    }
                    // A shared transport says when its socket has gone: the subscription is
                    // intact and the socket is being dialled again underneath it, so this is a
                    // phase to show rather than a stream to drop.
                    if case .detached = event {
                        isBehind = true
                        setConnection(.reconnecting, generation: gen)
                        continue
                    }
                    // Anything arriving off the transport proves the transport, whether or not
                    // there is a transcript to fold it into yet. Marking live only on the far
                    // side of the buffer meant a chat opened during its own first fetch stayed
                    // "connecting" until something was said in it.
                    attempt = 0
                    markLive(generation: gen)
                    if case .attached = event { continue }
                    if refreshInFlight {
                        bufferedEvents.append(event)
                        continue
                    }
                    apply(event, generation: gen)
                }
            } catch {
                guard gen == generation else {
                    opening.cancel()
                    return
                }
                let failure = Self.failure(from: error)
                guard failure.retryable else {
                    opening.cancel()
                    lastFailure = failure
                    reachedTerminal = true
                    setConnection(.offline, generation: gen)
                    finish(generation: gen)
                    return
                }
                setFailure(failure, generation: gen)
            }

            await opening.value
            guard gen == generation && !Task.isCancelled else { return }

            attempt += 1
            if let maxAttempts = policy.maxReconnectAttempts, attempt > maxAttempts {
                setConnection(.offline, generation: gen)
                finish(generation: gen)
                return
            }

            setConnection(.reconnecting, generation: gen)
            let delay = policy.backoffDelay(
                attempt: attempt - 1, jitterFraction: .random(in: 0...1))
            try? await Task.sleep(for: delay)
        }
    }

    /// Folds everything that streamed during a refetch onto the snapshot it just installed, and
    /// reopens the live path. Whether the fetch succeeded or failed, the events it held back are
    /// the only copy anyone has, so every ending drains — onto the new transcript when one landed,
    /// onto the old one when none did.
    ///
    /// A stream that failed for good is the exception, and takes its buffered events with it: the
    /// transcript it left is the last thing anyone can vouch for, and folding half a turn onto it
    /// would show a state the server never reported.
    private func drainBufferedEvents(generation gen: Int, alreadyFolded: [String: Int] = [:]) {
        let buffered = bufferedEvents
        refreshInFlight = false
        bufferedEvents = []
        guard !buffered.isEmpty, !reachedTerminal else { return }
        markLive(generation: gen)
        var credit = alreadyFolded
        replayingBufferedEvents = true
        defer { replayingBufferedEvents = false }
        for event in buffered {
            guard let owing = unfolded(event, against: &credit) else { continue }
            apply(owing, generation: gen)
        }
        settleCompactionAgainstTranscript()
    }

    /// What is left of a held-back event once the refetch is credited with the part of it that
    /// already reached the transcript by another road.
    ///
    /// Only messages this device had never seen are ever credited, and for those the server's
    /// version and the buffer overlap without either containing the other: the answer began before
    /// the stream was dialled, so its head exists only in the snapshot, and it went on after the
    /// server built its reply, so its tail exists only here. Text is a length, so the overlap is a
    /// length too — the buffer pays the credit off character by character and starts landing where
    /// the server's account stops. A message upsert stops replacing parts while a credit stands,
    /// since the shell the stream repeats mid-turn carries none and would empty the answer.
    private func unfolded(_ event: BackendEvent, against credit: inout [String: Int])
        -> BackendEvent?
    {
        switch event {
        case .messageUpserted(let message, true) where (credit[message.id] ?? 0) > 0:
            return .messageUpserted(message, replaceParts: false)
        case .partTextDelta(let messageID, let partID, let delta):
            guard let owed = credit[messageID], owed > 0 else { return event }
            let length = delta.count
            credit[messageID] = max(0, owed - length)
            guard length > owed else { return nil }
            return .partTextDelta(
                messageID: messageID, partID: partID, delta: String(delta.dropFirst(owed)))
        default:
            return event
        }
    }

    /// Gives the messages the buffer is still writing back to the stream, over the versions of them
    /// the refetch just installed.
    ///
    /// A message an answer is being typed into is a moving target, and the server's snapshot of one
    /// is only a claim about where it had got to when it answered — tailscode-server folds every delta
    /// it broadcasts into the partial message it serves, so its snapshot already carries text this
    /// buffer is about to replay, and a backend that stores parts as they stream is no different.
    /// Replaying the buffer on top of the server's version therefore writes the same sentence
    /// twice, and dropping the buffer instead loses whatever only the stream saw. Restoring what
    /// this device held when the fetch went out — and only for the messages the buffer actually
    /// addresses — makes the result exactly what we had plus everything that arrived, once,
    /// without anyone having to know what a delta means to the backend that sent it.
    ///
    /// A message the buffer addresses that this device never held has no version to protect, and it
    /// is the one case where the buffer cannot simply be believed: opening a chat on a turn already
    /// in flight dials the stream first and asks for the transcript second, so the deltas that
    /// arrive in between are both held here and folded into the answer the server gives — and
    /// replaying them writes that stretch twice. Where the server turned out to hold the message,
    /// its version is the whole of it and the held text is named as already folded; where it did
    /// not, nothing but the buffer has ever seen the message and every event lands.
    private func restoreMessagesTheStreamIsWriting(from preRefresh: [ChatMessage]) -> [String: Int] {
        let addressed = bufferedMessageIDs()
        guard !addressed.isEmpty else { return [:] }
        let held = Set(preRefresh.map(\.id))
        for message in preRefresh where addressed.contains(message.id) {
            reducer.apply(.messageUpserted(message, replaceParts: true))
        }
        var credit: [String: Int] = [:]
        for message in reducer.snapshot
        where addressed.contains(message.id) && !held.contains(message.id) {
            let overlap = Self.overlap(
                of: bufferedText(for: message.id), alreadyIn: Self.text(of: message))
            if overlap > 0 { credit[message.id] = overlap }
        }
        return credit
    }

    /// How much of what the buffer is holding for a message the refetch already accounts for.
    ///
    /// Both sides are a prefix of the same answer, and neither contains the other: the server's
    /// copy starts at the beginning of the turn, which happened before the stream was dialled, and
    /// the buffer runs on past the moment the server composed its reply. What they share is where
    /// they meet — the longest opening of the buffer that the server's text already ends with — and
    /// that is a thing to be found rather than counted, since nothing here knows how much of the
    /// server's account predates the buffer entirely.
    ///
    /// Found in one pass over both (Knuth, Morris and Pratt's failure table): trying every length
    /// in turn walked the buffer once for each, which on a long answer held the conversation for
    /// the better part of a second.
    static func overlap(of buffered: String, alreadyIn served: String) -> Int {
        let opening = Array(buffered)
        guard !opening.isEmpty else { return 0 }
        var fallback = [Int](repeating: 0, count: opening.count)
        var matched = 0
        for index in opening.indices.dropFirst() {
            while matched > 0, opening[index] != opening[matched] { matched = fallback[matched - 1] }
            if opening[index] == opening[matched] { matched += 1 }
            fallback[index] = matched
        }
        matched = 0
        for character in served.suffix(opening.count) {
            while matched > 0, matched == opening.count || character != opening[matched] {
                matched = fallback[matched - 1]
            }
            if character == opening[matched] { matched += 1 }
        }
        return matched
    }

    private static func text(of message: ChatMessage) -> String {
        message.parts.reduce(into: "") { joined, part in
            if case .text(let text) = part.kind { joined += text }
        }
    }

    private func bufferedText(for messageID: String) -> String {
        bufferedEvents.reduce(into: "") { joined, event in
            if case .partTextDelta(let id, _, let delta) = event, id == messageID {
                joined += delta
            }
        }
    }

    /// The messages the held-back events name. Everything else in the snapshot is the server's to
    /// state, and a refetch exists to be believed about it.
    private func bufferedMessageIDs() -> Set<String> {
        var ids: Set<String> = []
        for event in bufferedEvents {
            switch event {
            case .messageUpserted(let message, _):
                ids.insert(message.id)
            case .partUpserted(let messageID, _), .partTextDelta(let messageID, _, _),
                .partRemoved(let messageID, _), .messageRemoved(let messageID):
                ids.insert(messageID)
            default:
                break
            }
        }
        return ids
    }

    private func markLive(generation gen: Int) {
        guard connection != .live else { return }
        lastFailure = nil
        setConnection(.live, generation: gen)
    }

    /// The server answered a request, which is proof it is reachable even though it may not have
    /// said anything on the socket yet.
    ///
    /// Only ever an upgrade out of ``ConnectionPhase/connecting``: a stream that has dropped is
    /// genuinely reconnecting and must keep saying so, and nothing here may talk a terminal
    /// failure back into looking healthy. What it fixes is the opening moment — a transcript that
    /// loaded, priced and drew its branch off a server that is plainly answering, under a label
    /// still claiming to be dialling it.
    private func markAnswered(generation gen: Int) {
        guard connection == .connecting else { return }
        setConnection(.live, generation: gen)
    }

    /// Builds a failure from a stream/refresh error, classifying its retryability so the reconnect
    /// loop can stop hammering a permanently-failing endpoint. Non-``AgentError`` errors default to
    /// retryable, preserving backoff for unrecognised transport faults.
    /// The banner never shows a raw error dump. A transport error's `describing` is a paragraph
    /// of `Error Domain=NSURLErrorDomain …` — that goes in `detail` for the log; the message a
    /// person sees names the situation in one clause.
    private static func failure(from error: Error) -> BackendFailure {
        let retryable = (error as? AgentError)?.isRetryable ?? true
        var message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        if let urlError = error as? URLError {
            message = urlError.localizedDescription
        }
        if message.count > 120 || message.contains("Error Domain") || message.contains("Code=") {
            message = AgentText.string("The server can't be reached right now.")
        }
        return BackendFailure(
            message: message, retryable: retryable, detail: String(describing: error))
    }

    /// A turn that claims to be running while its events have stopped arriving is either a slow
    /// model or a stream that died without saying so — a socket kept alive by heartbeats delivers
    /// nothing for this session and trips no other watchdog, and the reader is left watching half
    /// an answer forever. The transcript on the server is whole either way, so a quiet refetch is
    /// the one move that is free when the turn is merely slow and healing when it is not.
    private func nudgeIfStale(generation gen: Int) async {
        guard gen == generation, status == .running || !readFromServer, connection == .live,
            !refreshInFlight, !recoveryRefreshInFlight,
            Date().timeIntervalSince(lastEventAt) > Self.staleTurnThreshold
        else { return }
        let before = CutOffTurn.fingerprint(reducer.snapshot)
        lastEventAt = Date()
        await refreshQuietly(generation: gen)
        noticeCutOffTurn(matching: before, generation: gen)
    }

    /// Where the server's record stood when this connection opened, so the first advance after it
    /// is an advance rather than a first sighting. Taken beside the opening transcript fetch rather
    /// than after it: a write that lands between the two readings is one this notices next tick,
    /// where a baseline taken a whole interval later would have swallowed it.
    private func baselineServerRecord(generation gen: Int) async {
        guard gen == generation, lastRecordSeen == nil else { return }
        let reading: SessionRevision?
        do { reading = try await backend.revision(for: sessionID) } catch { return }
        guard gen == generation, lastRecordSeen == nil else { return }
        lastRecordSeen = reading?.updatedAt
    }

    /// A stream is silent for two reasons and only one of them is nothing happening.
    ///
    /// An event stream carries the turns the server ran for the process holding it: opencode's bus
    /// is per-process, so a session another process on that machine is writing — `opencode run`
    /// under a benchmark script, a second serve, an agent somebody left working in a terminal —
    /// grows in the same storage this server reads and puts nothing at all on this wire. Nothing
    /// says the turn is running, so no watchdog for a running turn fires either, and the transcript
    /// sits exactly where the last event left it until a person leaves the chat and comes back,
    /// which is a refetch by another name.
    ///
    /// So a conversation follows the server's own record rather than the events it happened to be
    /// told: once the stream has been quiet for a whole interval, the record says when the session
    /// was last written to, and an advance is re-read. A conversation streaming normally never asks
    /// — every event pushes the quiet window out — and a backend that cannot answer leaves the
    /// question where it was rather than concluding that nothing changed.
    ///
    /// The record may also say whether a turn is open, and that word outranks whatever the stream
    /// last said: a turn end this connection never heard leaves `running` standing forever
    /// otherwise, with every later prompt queued behind a turn that ended an hour ago, and a turn
    /// another device started leaves `idle` standing just as long. A turn the record says is open
    /// is adopted outright; one it says is over is re-read, so the transcript's own account of
    /// how it ended is what settles it.
    private func followServerRecord(generation gen: Int) async {
        let quiet = policy.sessionRecordInterval.timeInterval
        guard gen == generation, connection == .live, !reachedTerminal,
            !refreshInFlight, !recoveryRefreshInFlight,
            Date().timeIntervalSince(lastEventAt) >= quiet
        else { return }
        let reading: SessionRevision?
        do { reading = try await backend.revision(for: sessionID) } catch { return }
        guard gen == generation, let reading else { return }
        var reread = false
        if let running = reading.running {
            if running, status != .running {
                status = .running
                emit()
            } else if !running, status == .running {
                reread = true
            }
        }
        if reading.backgroundWork != backgroundWork {
            backgroundWork = reading.backgroundWork
            emit()
        }
        if let updatedAt = reading.updatedAt {
            if let seen = lastRecordSeen, updatedAt > seen {
                lastRecordSeen = updatedAt
                recordAdvanced = true
                reread = true
            } else if !readFromServer, lastFailure?.retryable != false {
                reread = true
            } else if lastRecordSeen == nil {
                lastRecordSeen = updatedAt
            }
        }
        guard reread else { return }
        await refreshQuietly(generation: gen)
    }

    /// A turn that did not move by a character across a whole quiet stretch, on a server that
    /// cannot report its own interruptions, is a turn whose machine went — and the nudge that just
    /// re-read it has already paid for the evidence, so noticing costs nothing extra.
    ///
    /// A server that reports its own is left alone: it knows what this can only infer, and two
    /// answers to one question is how a card ends up contradicting itself.
    private func noticeCutOffTurn(matching before: CutOffTurn.Fingerprint?, generation gen: Int) {
        guard gen == generation, !backend.capabilities.reportsInterruptions, interruption == nil,
            retry == nil, status == .running, connection == .live, !refreshInFlight, let before,
            CutOffTurn.fingerprint(reducer.snapshot) == before,
            let cutOff = CutOffTurn.read(reducer.snapshot, detectedAt: Date())
        else { return }
        interruption = cutOff
        status = .idle
        emit()
    }

    private func apply(_ event: BackendEvent, generation gen: Int) {
        guard gen == generation else { return }
        // A frame this Kit has no reading of is not the session speaking: a server's own
        // keepalive lands here, and counting it as activity would keep every quiet-stream defence
        // — the stale-turn nudge, the record follow — from ever firing while the socket is fine.
        if case .unknown = event { return }
        lastEventAt = Date()
        switch event {
        case .partTextDelta(let messageID, let partID, _):
            if reducer.canAddress(messageID: messageID, partID: partID) {
                reducer.apply(event)
            } else {
                scheduleRecoveryRefresh(generation: gen)
            }
            if status != .running, impliesRunning(event) { status = .running }
            retry = nil
        case .messageUpserted, .partUpserted, .partRemoved, .messageRemoved:
            reducer.apply(event)
            syncTranscriptQuestions()
            settleCompactionAgainstTranscript()
            if status != .running, impliesRunning(event) { status = .running }
            persistDuringStream()
        case .status(let value):
            status = value
            retry = nil
            if value != .running, pendingStop?.answered == true { pendingStop = nil }
            if value == .idle || value == .stable {
                settleCompactionAgainstTurnEnd()
                persist()
            }
        case .goal(let value):
            goal = value
        case .compaction(let value):
            let wasRunning = compaction?.isRunning == true
            if value?.isRunning == true, !wasRunning, isTailOfCompactionJustEnded() { break }
            compaction = value
            if value?.isRunning == true, !wasRunning {
                seamsWhenCompactionBegan =
                    loadedTranscript && !replayingBufferedEvents ? landedSeams() : nil
            }
            if wasRunning, value?.isRunning != true { noteCompactionEnded() }
            /// A compaction that just ended rewrote the transcript on the server: the summary
            /// message the stream delivered is not the seam the transcript wants, so re-read the
            /// authoritative messages once the dust settles rather than leaving the raw summary
            /// where the seam belongs.
            if wasRunning, value == nil { scheduleRecoveryRefresh(generation: gen) }
        case .interruption(let value):
            interruption = value
        case .backgroundWork(let value):
            backgroundWork = value
        case .retry(let value):
            retry = value
            if value != nil { status = .running }
        case .revert(let value):
            revert = value
        case .revertCommitted(let messageID):
            commitRevert(at: messageID)
        case .chapters(let list, let revision):
            adoptChapters(list, revision: revision)
        case .queue(let snapshot):
            queueEventCount += 1
            adoptQueue(snapshot)
        case .attached:
            markLive(generation: gen)
        case .detached:
            setConnection(.reconnecting, generation: gen)
        case .resync:
            isBehind = true
            scheduleRecoveryRefresh(generation: gen)
        case .permission(let request):
            guard !resolvedPermissionIDs.contains(request.id) else { break }
            if !pendingPermissions.contains(where: { $0.id == request.id }) {
                pendingPermissions.append(request)
            }
        case .permissionResolved(let requestID):
            resolvedPermissionIDs.insert(requestID)
            pendingPermissions.removeAll { $0.id == requestID }
        case .question(let request):
            if !pendingQuestions.contains(where: { $0.id == request.id }) {
                pendingQuestions.append(request)
            }
        case .questionResolved(let requestID):
            resolvedQuestionIDs.insert(requestID)
            pendingQuestions.removeAll { $0.id == requestID }
            transcriptQuestions.removeAll { $0.id == requestID }
        case .failure(let failure):
            lastFailure = failure
            retry = nil
            if status == .running { status = .idle }
        case .unknown:
            break
        }
        emit()
    }

    /// Live streaming activity on an unfinished assistant message means a turn
    /// is in flight — some backends (opencode) never send an explicit running
    /// status, so it has to be inferred or clients never see a busy state.
    /// Backends that never stamp `completedAt` (tailscode-server) get no upsert
    /// inference at all: there a nil `completedAt` is meaningless, and a late
    /// message upsert landing after the terminal idle would re-arm a running
    /// state that nothing could ever clear again. Text deltas still count —
    /// they only flow while tokens actually stream.
    private func impliesRunning(_ event: BackendEvent) -> Bool {
        switch event {
        case .partTextDelta:
            return reducer.snapshot.last?.role == .assistant
        case .messageUpserted(let message, _):
            guard backend.capabilities.reportsMessageCompletion else { return false }
            return message.role == .assistant && message.completedAt == nil
        case .partUpserted(let messageID, _):
            guard backend.capabilities.reportsMessageCompletion else { return false }
            guard let message = reducer.snapshot.last(where: { $0.id == messageID }) else {
                return false
            }
            return message.role == .assistant && message.completedAt == nil
        default:
            return false
        }
    }

    /// A delta the transcript cannot place means it diverged from the server's (e.g. a reconnect
    /// gap): a delta that names a part we don't have, and equally a delta that names only a message
    /// we don't have, since the block it belongs to is a question only that message can answer.
    /// Applying either would fabricate a bubble that starts mid-response, so drop it and re-fetch
    /// instead. A drop that lands while a recovery fetch is already in flight is recorded so the
    /// fetch reruns and converges rather than silently losing the delta.
    private func scheduleRecoveryRefresh(generation gen: Int) {
        guard !recoveryRefreshInFlight else {
            droppedDeltaDuringRecovery = true
            return
        }
        recoveryRefreshInFlight = true
        Task { [weak self] in
            await self?.recoveryRefresh(generation: gen)
        }
    }

    /// Re-fetches the transcript, then repeats while deltas kept dropping during the fetch — each
    /// pass narrows the gap to a single roundtrip so a burst of deltas for a still-missing part
    /// can't leave a permanent hole. Bounded so a continuously-streaming turn can't refetch forever;
    /// any residual gap heals at the next full part/message upsert.
    private func recoveryRefresh(generation gen: Int) async {
        var passes = 0
        repeat {
            droppedDeltaDuringRecovery = false
            await refreshQuietly(generation: gen)
            guard gen == generation else { break }
            passes += 1
        } while droppedDeltaDuringRecovery && passes < Self.maxRecoveryRefreshPasses
        recoveryRefreshInFlight = false
    }

    /// The transcript is the source of truth after a refresh: status events
    /// that fired while we were disconnected are gone forever, so a completed
    /// or visibly-streaming last message must correct a stale status.
    ///
    /// It also spends `.unknown`. That word means one thing — nobody has told this conversation
    /// anything yet — and a successful read of the server's own transcript is being told, even
    /// when what it says is that nothing is running. Leaving it standing made a watcher that had
    /// heard the whole story indistinguishable from one that had just subscribed, and a listing
    /// that cannot report a turn of its own then had nothing left to fall back on. The one case
    /// this decides rather than reads is a transcript ending at the user's message: a turn adopted
    /// mid-flight from another machine settles as idle until its first assistant line lands.
    ///
    /// A server that says outright whether a turn is open is believed over the shape of its
    /// transcript. That is the only way a backend that never stamps completion can be settled at
    /// all: on tailscode-server every assistant message looks the same finished or half-written, so
    /// a turn end the stream lost — a phone asleep for the one frame that mattered — used to leave
    /// the conversation busy forever, and a turn another device started left it idle just as long.
    private func deriveStatusFromTranscript(reported: BackendStatus?) {
        defer { if status == .unknown { status = .idle } }
        if let reported {
            switch reported {
            case .running:
                if status != .running { status = .running }
            case .idle, .stable:
                if status == .running { status = .idle }
            case .unknown:
                break
            }
            return
        }
        guard let last = reducer.snapshot.last, last.role == .assistant else { return }
        if last.completedAt != nil {
            if status == .running { status = .idle }
        } else if last.isStreaming, interruption?.turnID != last.id {
            if status != .running { status = .running }
        }
    }

    /// Paints what the cache holds while the server is being asked, never in front of it: the read
    /// of a cache file can be tens of megabytes, and the live transcript is not made to wait for
    /// it. A transcript that has landed since is newer than anything the cache can say.
    ///
    /// The end of the conversation may already be on screen from ``adoptRecentTail``, which says in
    /// one small read what the cache takes tens of megabytes to say. The cache is still the better
    /// picture — it is the whole conversation and the tail is not — so it is installed over it, with
    /// the tail spliced back on top, because a read that restores the beginning must not take the
    /// newest messages away to do it.
    private func seedFromCache(generation gen: Int) async {
        guard let cache, reducer.snapshot.isEmpty || provisionalTail != nil else { return }
        let cached = await cache.messages(for: sessionID)
        guard gen == generation, !Task.isCancelled, !cached.isEmpty, !loadedTranscript,
            reducer.snapshot.isEmpty || provisionalTail != nil
        else { return }
        let tail = provisionalTail
        provisionalTail = nil
        installReducer(
            MessageReducer(
                agentType: backend.agentType,
                messages: tail.flatMap { Self.splice($0, onto: cached) } ?? cached))
        catchUps += 1
        loadedTranscript = true
        syncTranscriptQuestions()
        emit()
    }

    /// How many of the newest messages are read ahead of the whole transcript. Enough that
    /// whatever happened while a phone was away is inside them; a gap longer than this is simply
    /// left to the full read.
    private static let recentTailLimit = 30

    /// Shows the end of the conversation without waiting for the whole of it.
    ///
    /// A client coming back to a conversation it already holds — the cache seeded it, or it was
    /// open until a moment ago — is waiting for the last few messages, and the full read has to
    /// walk every page from the first message to reach them, which on a long conversation is
    /// megabytes. The newest are asked for beside it, and when the oldest of them is a message
    /// already held, everything held before it is still true and the server's account of the
    /// rest replaces what was held after it. A tail that does not meet what is held has more new
    /// messages than it reads, and it is shown on its own rather than spliced: what is held above
    /// it is what the reader opened the chat to get past. The full read installs the same
    /// conversation a moment later whichever of them lands first, and while it is out the events
    /// the stream delivers are held for it as ever, so nothing here touches them.
    ///
    /// A chat this device holds nothing for is the case the tail matters most in and the case it
    /// used to be refused in: the transcript on screen was the cache's, and a chat opened for the
    /// first time — or on a cache that had been pruned — had no cache to seed it, so its only read
    /// was the whole conversation from its first message. Its end is now painted from the tail
    /// alone. So is the end of a conversation that moved further than a tail reaches, where the
    /// alternative was the held transcript — which is what the reader was already looking at and
    /// what the chat was opened to get past. Both are marked provisional: the cache may still be
    /// the better picture and the full read still owns the final word.
    ///
    /// The tail is not asked for again once the server has said the whole of it, and one whose
    /// read was overtaken by that read adds nothing.
    private func adoptRecentTail(generation gen: Int, catchingUp: Bool) async {
        let installs = serverInstalls
        guard paintsTheEndFirst else { return }
        guard
            let tail = try? await backend.recentTranscript(
                for: sessionID, limit: Self.recentTailLimit),
            !Task.isCancelled, gen == generation, !reachedTerminal, serverInstalls == installs,
            !tail.messages.isEmpty
        else { return }
        let joined = Self.splice(tail.messages, onto: reducer.snapshot)
        let shown = joined ?? tail.messages
        installReducer(MessageReducer(agentType: backend.agentType, messages: shown))
        if catchingUp { catchUps += 1 }
        provisionalTail = joined == nil ? shown : nil
        deriveStatusFromTranscript(reported: tail.status)
        retry = status == .running ? tail.retry : nil
        syncTranscriptQuestions()
        emit()
    }

    /// What is held before the tail's first message, then the tail. Nil when the tail does not
    /// begin on a message that is held, because then there may be messages between the two that
    /// neither side knows of.
    static func splice(_ tail: [ChatMessage], onto held: [ChatMessage]) -> [ChatMessage]? {
        guard let first = tail.first, let joint = held.firstIndex(where: { $0.id == first.id })
        else { return nil }
        return Array(held[..<joint]) + tail
    }

    /// What is held up to and including the anchor, then what the server wrote after it. Nil when
    /// the anchor is not held — the conversation was rewritten under this client, and only the
    /// whole read can say what it is now.
    static func joining(
        _ suffix: [ChatMessage], after anchor: String, onto held: [ChatMessage]
    ) -> [ChatMessage]? {
        guard let joint = held.firstIndex(where: { $0.id == anchor }) else { return nil }
        return Array(held[...joint]) + suffix
    }

    /// What a read answered: the server's own snapshot, the conversation to install when the
    /// answer was only part of it, and whether the answer proved the picture still begins where the
    /// server's conversation does.
    private struct TranscriptReading {
        var snapshot: TranscriptSnapshot
        var messages: [ChatMessage]?
        var verifies = false
    }

    /// How often a conversation proves that the picture it holds still begins where the server's
    /// conversation begins. A suffix read only says what was written after the newest message and a
    /// tail only says the end, so neither can notice a conversation rewritten above them. The proof
    /// is the conversation's first record, not the whole of it: on a long one the whole is the read
    /// this exists to avoid.
    private static let pictureCheckInterval: TimeInterval = 600

    /// The message a suffix read should continue from, or nil when what is held is not a prefix of
    /// the server's conversation and the read has to reach further back.
    ///
    /// Only a transcript the server itself gave is a prefix: a cache seed and a conversation with a
    /// revert standing on it are pictures of part of the conversation, and a compaction under way is
    /// rewriting what the prefix means. A newest message still being written is not an anchor
    /// either — its parts keep arriving under the same id, so nothing after it can be the whole of
    /// what changed — which is why a turn in flight is followed by its end rather than from its
    /// anchor. A picture no read has checked against the beginning of the server's conversation for
    /// ``pictureCheckInterval`` is not an anchor either, though its end can still be read.
    private func suffixAnchor(held: [ChatMessage]) -> String? {
        guard readFromServer, revert == nil, compaction?.isRunning != true,
            !recoveryRefreshInFlight,
            let newest = held.last, newest.completedAt != nil,
            let pictureVerifiedAt,
            now().timeIntervalSince(pictureVerifiedAt) < Self.pictureCheckInterval
        else { return nil }
        return newest.id
    }

    /// Whether the end of the conversation may stand for this refresh. A standing revert, a
    /// compaction under way and a recovery read are the cases only the whole conversation can say
    /// what happened in, and they are the cases that ask for it. So is a chat holding nothing but
    /// the end it was just painted with: that is a conversation whose beginning this device has
    /// never had, and reading only its end again would keep every message above it unread.
    private var endCanBeReadAlone: Bool {
        revert == nil && compaction?.isRunning != true && !recoveryRefreshInFlight
            && !reachedTerminal && provisionalTail == nil
    }

    private var pictureNeedsChecking: Bool {
        guard let pictureVerifiedAt else { return true }
        return now().timeIntervalSince(pictureVerifiedAt) >= Self.pictureCheckInterval
    }

    /// Whether this refresh shows the end of the conversation before it reads it. A chat with
    /// nothing from the server yet, one whose transcript a read displaced, a chat being opened or
    /// redialled, and the cases only the whole conversation can answer are all owed that paint.
    /// A refresh that follows a record advance is not: the read it makes is the end already, and a
    /// tail beside it is thirty records spent saying what the read is about to say.
    private var paintsTheEndFirst: Bool {
        !readFromServer || provisionalTail != nil || reopened || !endCanBeReadAlone
    }

    /// Reads the conversation, asking only for what is new when this device already holds it.
    ///
    /// A reopen, a reconnect and a record advance each used to walk the whole conversation from its
    /// first message — tens to hundreds of megabytes on a long one over a phone's link — to learn
    /// that a turn had written two more, or that a turn being written had written one more part. A
    /// chat holding a transcript the server itself gave it asks from the newest message it has
    /// instead: one request, and an empty answer when nothing has happened. The newest message
    /// itself is the one case a suffix cannot start at, and there the end is read and spliced onto
    /// what is held, which costs a tail rather than a conversation. An anchor the server no longer
    /// holds is the opposite case: the conversation was rewritten above what this device has, and
    /// only the whole of it can say what it is now. So is a record that moved and an end that says
    /// nothing did, and a beginning that no longer checks out.
    ///
    /// A backend whose whole read costs only the difference is always asked for the whole: the
    /// server compares every message, so its answer is exact where a spliced end is a good guess.
    private func readTranscript(behind held: [ChatMessage]) async throws -> TranscriptReading {
        if backend.capabilities.transcriptReadsDifferences {
            return TranscriptReading(
                snapshot: try await backend.transcript(for: sessionID), verifies: true)
        }
        if let anchor = suffixAnchor(held: held) {
            guard let suffix = try? await backend.transcript(for: sessionID, after: anchor),
                let joined = Self.joining(suffix.messages, after: anchor, onto: held)
            else {
                return TranscriptReading(
                    snapshot: try await backend.transcript(for: sessionID), verifies: true)
            }
            return TranscriptReading(snapshot: suffix, messages: joined)
        }
        if let read = await readTheEnd(behind: held) {
            guard recordAdvanced, read.messages == held else { return read }
            recordAdvanced = false
            return TranscriptReading(
                snapshot: try await backend.transcript(for: sessionID), verifies: true)
        }
        return TranscriptReading(
            snapshot: try await backend.transcript(for: sessionID), verifies: true)
    }

    /// The end of the conversation, spliced onto what is held, when that is enough to bring the
    /// chat up to date — and the one small read that proves the beginning of it is still the
    /// server's, which is due whenever nothing has proved that for ``pictureCheckInterval``.
    ///
    /// A turn still being written is read from the record before it: what the server has of that
    /// turn is what it wrote after a message this device holds, which is a handful of records and
    /// joins exactly. Only a turn the server has written nothing of yet falls through to its end,
    /// and a tail that does not begin on a message this device holds — more new messages than it
    /// reads, or a conversation rewritten under the client — is left to the whole read, which is
    /// the only thing that can say what the conversation is now.
    ///
    /// The beginning is checked after the end has been read, not before: a conversation rewritten
    /// while both were out is then judged on the newest of what this device has, and the end it
    /// just read is thrown away rather than kept under a check that was answered first.
    private func readTheEnd(behind held: [ChatMessage]) async -> TranscriptReading? {
        guard endCanBeReadAlone, let first = held.first?.id else { return nil }
        let read: TranscriptReading?
        if let turn = await readTheTurnBeingWritten(behind: held) {
            read = turn
        } else {
            read = await readTheTail(behind: held)
        }
        guard let read else { return nil }
        guard !pictureNeedsChecking else {
            guard (try? await backend.transcriptStillBegins(with: first, for: sessionID)) == true
            else { return nil }
            return TranscriptReading(
                snapshot: read.snapshot, messages: read.messages, verifies: true)
        }
        return read
    }

    /// The newest messages, spliced onto what is held, when the tail begins on a message this
    /// device already has.
    private func readTheTail(behind held: [ChatMessage]) async -> TranscriptReading? {
        guard
            let tail = try? await backend.recentTranscript(
                for: sessionID, limit: Self.recentTailLimit),
            !tail.messages.isEmpty, let joined = Self.splice(tail.messages, onto: held)
        else { return nil }
        return TranscriptReading(snapshot: tail, messages: joined)
    }

    /// What the server has of a turn that is still being written, read from the newest message
    /// before it. A newest message still being written is not an anchor — its parts keep arriving
    /// under the same id — but the record before it is, and everything the server wrote after that
    /// one is that turn as it stands. Without this a streaming turn was the whole conversation,
    /// read again every ten seconds of every turn.
    private func readTheTurnBeingWritten(behind held: [ChatMessage]) async -> TranscriptReading? {
        guard let anchor = held.last(where: { $0.completedAt != nil })?.id,
            anchor != held.last?.id,
            let suffix = try? await backend.transcript(for: sessionID, after: anchor),
            !suffix.messages.isEmpty,
            let joined = Self.joining(suffix.messages, after: anchor, onto: held)
        else { return nil }
        return TranscriptReading(snapshot: suffix, messages: joined)
    }

    /// A refetch nobody asked for, so a failure is a banner rather than a thrown error.
    ///
    /// A conversation holding no transcript has had one read and nothing else is coming: the
    /// events that would have healed it were spent before this chat was opened, and a session
    /// that has finished never advances its record. Left at that, the chat sits on whatever the
    /// screen happened to have until the reader leaves and opens it again — which is the re-entry
    /// this is here to remove. So a read that failed with nothing to show for it is tried again on
    /// its own, twice, before the failure is allowed to be the last word.
    private func refreshQuietly(generation gen: Int) async {
        guard let error = await refreshSerialized(generation: gen),
            !(error is CancellationError), gen == generation, !reachedTerminal
        else { return }
        await putBackWhatTheFailedReadDisplaced(generation: gen)
        lastFailure = Self.failure(from: error)
        emit()
        scheduleOpeningRetry(generation: gen)
    }

    /// A tail that could not be joined to what was held took the held transcript off the screen to
    /// put the newest messages on it. That trade is worth making while a read is on its way, and
    /// not worth keeping when the read fails: the cache still holds the conversation this device
    /// last had, so it goes back, and the retry still owns the claim that nothing has been read.
    private func putBackWhatTheFailedReadDisplaced(generation gen: Int) async {
        guard provisionalTail != nil, !readFromServer, let cache else { return }
        let cached = await cache.messages(for: sessionID)
        guard gen == generation, !Task.isCancelled, provisionalTail != nil, !readFromServer,
            !cached.isEmpty
        else { return }
        provisionalTail = nil
        installReducer(MessageReducer(agentType: backend.agentType, messages: cached))
        syncTranscriptQuestions()
        emit()
    }

    /// How long a conversation that never got its transcript waits before asking again, and how
    /// many times. Long enough that a socket still being dialled has a chance, short enough that a
    /// reader who notices the delay sees it end without leaving the chat.
    private static let openingRetryDelays: [Duration] = [.seconds(1), .seconds(4)]

    private var openingRetry: Task<Void, Never>?
    private var openingRetries = 0

    private func scheduleOpeningRetry(generation gen: Int) {
        guard !readFromServer, openingRetry == nil,
            openingRetries < Self.openingRetryDelays.count
        else { return }
        let delay = Self.openingRetryDelays[openingRetries]
        openingRetries += 1
        openingRetry = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled else { return }
            await self.forgetOpeningRetry()
            await self.refreshQuietly(generation: gen)
        }
    }

    private func forgetOpeningRetry() {
        openingRetry = nil
    }

    /// Refetches run one at a time, in the order they were asked for.
    ///
    /// Two overlapping fetches each rebuild the transcript from their own snapshot, so the slower
    /// one silently undoes the newer one, and neither can say which of the buffered events the
    /// other already folded in. Queued, the buffer belongs to exactly one fetch at a time and every
    /// later fetch is strictly newer than everything replayed before it. The queue carries the
    /// caller's cancellation through to the request, so closing a chat still abandons its load.
    ///
    /// A refetch that has not gone out yet is shared by whoever asks for one in the meantime: it
    /// will read the server later than every one of them asked, so it answers them all, and a
    /// burst of triggers — a resync, a stale nudge and a record advance landing together — costs
    /// one read of the conversation rather than one each. It is abandoned only when every one of
    /// them has gone.
    private func refreshSerialized(generation gen: Int) async -> Error? {
        let queued: QueuedRefresh
        if let waiting = queuedRefresh, waiting.generation == gen, waiting.join() {
            queued = waiting
        } else {
            let previous = refreshChain
            let fresh = QueuedRefresh(generation: gen)
            fresh.task = Task { [weak self] () -> Error? in
                _ = await previous?.value
                return await self?.performRefresh(generation: gen, queued: fresh) ?? nil
            }
            queuedRefresh = fresh
            refreshChain = fresh.task
            queued = fresh
        }
        return await withTaskCancellationHandler {
            await queued.task.value
        } onCancel: {
            queued.leave()
        }
    }

    /// Re-reads the transcript and folds back whatever streamed while the read was out.
    ///
    /// An actor is re-entrant across `await`: the run loop keeps delivering events through the
    /// fetch, and every one of them applied in that window would be thrown away by the rebuild that
    /// follows — the whole reason a turn watched during a refetch used to lose the middle of its
    /// answer. So the events are held instead and replayed on top of the snapshot; a fetch that
    /// failed installs nothing and replays them onto the transcript that was already there.
    ///
    /// The fetches ride concurrently: the transcript, the questions, the goal and the
    /// interruption. On a bridge answering a heavy machine, or a phone reaching it through a relay,
    /// each round trip can cost real time, and paying them in sequence is what made a freshly
    /// opened chat sit on its placeholder. A server whose transcript read already answers the goal
    /// and the interruption (``BackendCapabilities/transcriptCarriesSidecar``) is asked neither
    /// separately: on a bridge the goal lookup was the whole conversation downloaded a second time.
    ///
    /// The running compaction is the one question asked after the transcript is in, never beside
    /// it. A backend works the answer out of the transcript it reads (opencode), so asked beside the
    /// read it still held the answer from the read before, and a compaction that ended in between
    /// was handed back as running — adopted with no seam left to end it.
    ///
    /// A message the stream is actively writing belongs to the stream, so the snapshot may not
    /// install its version of one — see ``restoreMessagesTheStreamIsWriting(from:)``.
    ///
    /// A generation that is no longer the current one leaves everything exactly as it found it —
    /// the buffer and the hold on live events belong to the run loop that replaced it, which is
    /// re-reading the transcript itself. The check is made again here, after the queue has been
    /// waited on, so a refetch a reconnect superseded while it sat in the chain never goes out.
    ///
    /// The newest messages are asked for before that wait, not after it: they are a small read, and
    /// the gate exists to keep the large ones from piling up, so a conversation on screen is not
    /// made to queue behind other conversations' transcripts for the last few messages of its own.
    ///
    /// The read waits for its turn at the process-wide ``RefreshGate`` first, so many
    /// conversations asking at once (a stalled process waking up) are read a few at a time, the
    /// one on screen first. Events keep applying while it waits, and the transcript they are
    /// folded onto is the one in place when the read goes out.
    private func performRefresh(generation gen: Int, queued: QueuedRefresh) async -> Error? {
        guard gen == generation else { return nil }
        let tailStartedBehind = serverInstalls
        let tailCatchesUp = isBehind
        let tailing = Task { [weak self] in
            await self?.adoptRecentTail(generation: gen, catchingUp: tailCatchesUp)
        }
        defer { if serverInstalls != tailStartedBehind { tailing.cancel() } }
        let permit: RefreshGate.Permit
        do {
            permit = try await refreshGate.acquire(priority: refreshPriorityBox)
        } catch {
            guard gen == generation else { return error }
            drainBufferedEvents(generation: gen)
            return error
        }
        defer { permit.release() }
        guard gen == generation else { return nil }
        queued.markStarted()
        refreshInFlight = true
        let catchingUp = isBehind
        isBehind = false
        var caughtUp = false
        defer { if catchingUp, !caughtUp { isBehind = true } }
        let preRefresh = reducer.snapshot
        do {
            let carried = backend.capabilities.transcriptCarriesSidecar
            async let questionsFetch = fetchQuestions()
            async let goalFetch = carried ? nil : fetchGoal()
            async let cutOffFetch = carried ? InterruptionReading.cannotSay : fetchInterruption()
            let read = try await readTranscript(behind: preRefresh)
            recordAdvanced = false
            let snapshot = read.snapshot
            let compacting = try? await backend.runningCompaction(for: sessionID)
            let questions = await questionsFetch
            var goal = await goalFetch
            var cutOff = await cutOffFetch
            if let sidecar = snapshot.sidecar {
                goal = backend.capabilities.supportsGoals ? sidecar.goal : nil
                cutOff = .answered(sidecar.interruption)
            } else if carried {
                async let lateGoal = fetchGoal()
                async let lateCutOff = fetchInterruption()
                (goal, cutOff) = await (lateGoal, lateCutOff)
            }
            guard gen == generation else { return nil }
            guard !reachedTerminal else {
                drainBufferedEvents(generation: gen)
                return nil
            }
            let toInstall = read.messages ?? snapshot.messages
            let nothingNew =
                toInstall == reducer.snapshot || (read.messages != nil && toInstall == preRefresh)
            if !nothingNew {
                installReducer(
                    MessageReducer(
                        agentType: backend.agentType,
                        messages: toInstall.keepingStorage(of: reducer.snapshot)))
            }
            let folded = restoreMessagesTheStreamIsWriting(from: preRefresh)
            caughtUp = true
            if catchingUp { catchUps += 1 }
            loadedTranscript = true
            reopened = false
            provisionalTail = nil
            serverInstalls += 1
            openingRetries = 0
            if read.verifies { pictureVerifiedAt = now() }
            deriveStatusFromTranscript(reported: snapshot.status)
            backgroundWork = snapshot.backgroundWork
            retry = status == .running ? snapshot.retry : nil
            revert = snapshot.revert
            if let served = snapshot.canRevert { servedCanRevert = served }
            if let chapters = snapshot.chapters {
                adoptChapters(chapters, revision: snapshot.chaptersRevision)
            }
            if let served = snapshot.queue { adoptQueue(served) }
            if let asked = snapshot.permissions {
                pendingPermissions = asked.filter { !resolvedPermissionIDs.contains($0.id) }
            }
            if capabilitiesSupportQuestions { pendingQuestions = questions }
            syncTranscriptQuestions()
            if backend.capabilities.supportsGoals { self.goal = goal }
            if case .answered(let cut) = cutOff { interruption = cut }
            adoptRunningCompaction(compacting)
            if snapshot.status == .idle || snapshot.status == .stable {
                settleCompactionAgainstTurnEnd()
            }
            settleCompactionAgainstTranscript()
            lastFailure = nil
            markAnswered(generation: gen)
            drainBufferedEvents(generation: gen, alreadyFolded: folded)
            persist()
            emit()
            return nil
        } catch {
            guard gen == generation else { return error }
            drainBufferedEvents(generation: gen)
            return error
        }
    }

    /// How long a turn may stream between writes of its transcript. A write is the whole
    /// conversation, encoded and replaced — a long working session is megabytes — so at five
    /// seconds a phone left streaming wrote over a gigabyte a day and iOS said so in a diagnostic.
    /// A transcript heavy enough to matter is spaced further by what it weighs
    /// (`TranscriptWriteBudget`): at thirty seconds a forty-megabyte one still wrote a gigabyte in
    /// twelve minutes of streaming. The turn's own end writes at once while the transcript is
    /// light, and a relaunch mid-turn re-reads the server, so the cache only has to be recent, not
    /// current.
    private static let streamPersistInterval: TimeInterval = 30

    /// A turn can stream for an hour; a cache written only at idle restores an hour stale. Every
    /// half minute of applied events reaches disk, so a relaunch mid-turn reopens on content from
    /// the turn rather than on the last completed one.
    private func persistDuringStream() {
        guard Date().timeIntervalSince(lastStreamPersist) > Self.streamPersistInterval else {
            return
        }
        persist()
    }

    /// Chains onto the previous persist so writes reach the cache in order;
    /// a cancelled predecessor may still complete, but never after this one. A transcript the
    /// cache already holds is not sent again: a refetch that found nothing new used to rewrite the
    /// whole conversation to say so.
    ///
    /// Whether it is the same is answered in two steps. A reducer that has not been touched since
    /// its transcript was last handed over is the same by its revision alone, which costs nothing.
    /// A transcript rebuilt from a refetch is compared with the last one written, a walk over every
    /// message, and that walk runs with the write rather than on this actor.
    private func persist() {
        guard let cache else { return }
        let stamp = PersistStamp(epoch: reducerEpoch, revision: reducer.revision)
        guard stamp != persistedStamp else { return }
        let wait = TranscriptWriteBudget.wait(
            sinceLastWrite: Date().timeIntervalSince(lastStreamPersist), lastBytes: lastPersistBytes)
        guard wait <= 0 else {
            persistLater(after: wait)
            return
        }
        trailingPersist?.cancel()
        trailingPersist = nil
        persistedStamp = stamp
        lastStreamPersist = Date()
        let snapshot = reducer.snapshot
        let sessionID = sessionID
        let ledger = persistLedger
        persistTask = Task { [previous = persistTask, weak self] in
            await previous?.value
            guard !Task.isCancelled else { return }
            guard await ledger.admit(snapshot) else { return }
            await cache.store(snapshot, for: sessionID)
            let bytes = await cache.lastStoredBytes(for: sessionID)
            await self?.noteWritten(bytes)
        }
    }

    private func noteWritten(_ bytes: Int) {
        lastPersistBytes = bytes
    }

    /// One write of whatever the transcript is by then, when the budget lets the next one out.
    /// Asking again while it waits changes nothing: the write that comes takes the newest.
    private func persistLater(after wait: TimeInterval) {
        guard trailingPersist == nil else { return }
        trailingPersist = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            await self?.persistWhenDue()
        }
    }

    private func persistWhenDue() {
        trailingPersist = nil
        persist()
    }

    private func installReducer(_ replacement: MessageReducer) {
        reducer = replacement
        reducerEpoch += 1
    }

    private func setConnection(_ phase: ConnectionPhase, generation gen: Int) {
        guard gen == generation else { return }
        guard phase != connection else { return }
        connection = phase
        connectionChangedAt = Date()
        emit()
    }

    private func setFailure(_ failure: BackendFailure, generation gen: Int) {
        guard gen == generation else { return }
        lastFailure = failure
        emit()
    }

    private func emit() {
        let snapshot = state
        for continuation in subscribers.values { continuation.yield(snapshot) }
    }

    private func finish(generation gen: Int) {
        guard gen == generation else { return }
        for continuation in subscribers.values { continuation.finish() }
        subscribers.removeAll()
    }

    private func stop() {
        streamTask?.cancel()
        streamTask = nil
        persistTask?.cancel()
        persistTask = nil
        trailingPersist?.cancel()
        trailingPersist = nil
        for continuation in subscribers.values { continuation.finish() }
        subscribers.removeAll()
    }
}

/// How often a transcript of a given weight may be written. A write replaces the whole file, so
/// the bytes a conversation costs a phone's flash are its weight times its writes, and iOS reports
/// an app that writes more than a gigabyte in a day. Light transcripts are not limited here at
/// all; a heavy one is spaced so that it averages no more than `bytesPerSecond` however long its
/// turn streams, and the write it owes is made when that time is up rather than dropped.
enum TranscriptWriteBudget {
    static let bytesPerSecond = 32_000.0
    static let freeBelow = 1_048_576

    /// How long a transcript this heavy goes without another write.
    static func quiet(after bytes: Int) -> TimeInterval {
        bytes < freeBelow ? 0 : Double(bytes) / bytesPerSecond
    }

    /// How much longer a write must wait, `elapsed` seconds after one of `lastBytes`.
    static func wait(sinceLastWrite elapsed: TimeInterval, lastBytes: Int) -> TimeInterval {
        max(0, quiet(after: lastBytes) - elapsed)
    }
}

/// Which transcript a reducer was holding when it was last handed to the cache.
private struct PersistStamp: Equatable, Sendable {
    let epoch: Int
    let revision: UInt64
}

/// What the cache was last given, kept where the writer can reach it without the conversation.
private final class PersistLedger: @unchecked Sendable {
    private let lock = NSLock()
    private var written: [ChatMessage]?

    /// Whether `snapshot` differs from the last one admitted, and if it does, remembers it. The
    /// comparison walks every message, so it is asynchronous to run off the conversation's actor.
    func admit(_ snapshot: [ChatMessage]) async -> Bool {
        let previous = lock.withLock { written }
        if let previous, previous == snapshot { return false }
        lock.withLock { written = snapshot }
        return true
    }
}

/// A refetch that is waiting for its turn, and how many callers are waiting on it.
final class QueuedRefresh: @unchecked Sendable {
    let generation: Int
    nonisolated(unsafe) var task: Task<Error?, Never>!

    private let lock = NSLock()
    private var waiters = 1
    private var started = false
    private var abandoned = false

    init(generation: Int) {
        self.generation = generation
    }

    /// Adds a caller if the refetch can still answer it: it has not gone out and has not been
    /// given up.
    func join() -> Bool {
        lock.withLock {
            guard !started, !abandoned else { return false }
            waiters += 1
            return true
        }
    }

    func markStarted() {
        lock.withLock { started = true }
    }

    /// Removes a caller, and cancels the refetch when it was the last one, as closing a chat
    /// always has abandoned its load.
    func leave() {
        let cancel = lock.withLock { () -> Bool in
            waiters -= 1
            guard waiters <= 0 else { return false }
            abandoned = true
            return true
        }
        if cancel { task.cancel() }
    }
}
