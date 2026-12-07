import Foundation

/// Maps incoming Claude Code hook events to ClawdState transitions with timing.
///
/// Plan reference: requirements R5-R11. Timing rules are derived from the
/// plan's "Implementation Units" section for U5 plus the U0.1 empirical finding
/// that PostToolUse does NOT fire on tool failure (so we infer failure from
/// "Stop arrived without PostToolUse since the last PreToolUse").
///
/// The state machine is intentionally simple: a switch over (currentState, event)
/// with auto-cancelling transient timers for states that auto-transition (waking
/// → idle after 2s; happy/error → idle/sleeping after 3s).
final class StateMachine {

    /// Auto-transition timings. Configurable so tests can use short intervals.
    struct Timings {
        var wakingToIdle: TimeInterval = 2.0
        var happyToIdle: TimeInterval = 3.0
        var errorToSleeping: TimeInterval = 3.0
        /// A failed tool call mid-turn: show the error, then go back to thinking
        /// because Claude carries on and reacts to the failure.
        var toolErrorToThinking: TimeInterval = 3.0
        /// v2: how long Clawd waits in `.awaiting` (post-Stop, ready for user)
        /// before falling through to `.sleeping`. Default 30 min — long enough that
        /// "back from coffee" doesn't see the wrong state; short enough that a
        /// machine left overnight doesn't burn cycles on the walking animation.
        var awaitingToSleeping: TimeInterval = 1800.0
        static let production = Timings()
    }

    /// v2: signature widened to carry an optional tool name. PreToolUse threads
    /// `tool_name` through; everything else passes nil. SpriteAnimator uses this
    /// to pick a tool-specific sprite during `.working` while preserving the
    /// existing round-robin pool for unknown tools.
    private let setState: (ClawdState, String?) -> Void
    private let timings: Timings
    private(set) var currentState: ClawdState = .sleeping

    /// "Pending tool" tracking — tool_use_ids added on PreToolUse, removed on
    /// PostToolUse. A set rather than a flag so parallel tool calls in one turn
    /// don't mask each other. Stop arriving with any still pending implies the
    /// turn ended in tool failure.
    private var pendingToolIds: Set<String> = []
    var hasPendingTool: Bool { !pendingToolIds.isEmpty }

    private var transientTimer: DispatchSourceTimer?

    /// v2.3: tools that block on user input rather than on system work. PreToolUse
    /// for these routes to `.asking` (not `.working`), and skips the pending-tool
    /// flag so that a slow user reply doesn't get misclassified as a tool failure.
    /// AskUserQuestion → Claude asks the user to choose. ExitPlanMode → Claude
    /// asks the user to approve a plan.
    private static let blockingTools: Set<String> = ["AskUserQuestion", "ExitPlanMode"]

    /// Pseudo tool name passed to the stage during compaction so SpriteAnimator
    /// can show the sweeping sprite.
    static let compactTool = "Compact"

    init(timings: Timings = .production, setState: @escaping (ClawdState, String?) -> Void) {
        self.timings = timings
        self.setState = setState
    }

    /// Handle one hook event. Cancels any pending transient transition and
    /// applies the event's state mapping. Idempotent (re-firing the same event
    /// re-triggers any transient timer, which is fine for v1).
    func handle(event: HookEvent) {
        cancelTransient()

        switch event {

        case .sessionStart:
            // R5: SessionStart → waking, settle to idle within 2s.
            transition(to: .waking)
            scheduleTransient(after: timings.wakingToIdle, to: .idle)

        case .userPromptSubmit:
            // R6: UserPromptSubmit (no PreToolUse yet) → thinking.
            // Start of a new turn — clear any stale pending-tool flag.
            pendingToolIds.removeAll()
            transition(to: .thinking)

        case .preToolUse(let payload):
            // v2.3: blocking-on-user tools (AskUserQuestion, ExitPlanMode) route to
            // `.asking` so Clawd visibly signals "needs your input" — same semantic
            // as a permission prompt. We deliberately do NOT set hasPendingTool for
            // these: a slow user reply isn't a tool failure.
            if Self.blockingTools.contains(payload.toolName) {
                transition(to: .asking, tool: payload.toolName)
            } else {
                // R7: PreToolUse → working. Mark pending tool for Stop-failure detection.
                // v2: thread tool name through so SpriteAnimator can pick a tool-specific
                // sprite (Bash → typing, Write/Edit → building, Read → idle-reading).
                pendingToolIds.insert(payload.toolUseId)
                transition(to: .working, tool: payload.toolName)
            }

        case .postToolUse(let payload):
            // R8: tool success → happy → idle after 3s.
            // (PostToolUse only fires on success — see U0.1 finding 2.)
            pendingToolIds.remove(payload.toolUseId)
            transition(to: .happy)
            scheduleTransient(after: timings.happyToIdle, to: .idle)

        case .notification(let payload):
            // v2.3: permission_prompt now routes to `.asking` (unified with blocking
            // tool calls). The `.notification` state stays in the enum for future use
            // (other Anthropic notification types — currently no-op as in v1).
            if payload.notificationType == "permission_prompt" {
                transition(to: .asking)
            }

        case .stop:
            if hasPendingTool {
                // R9 (revised): Stop without preceding PostToolUse → tool failure.
                // Show error briefly, then transition to sleeping.
                pendingToolIds.removeAll()
                transition(to: .error)
                scheduleTransient(after: timings.errorToSleeping, to: .sleeping)
            } else {
                // v2: clean Stop → awaiting (Claude finished, your turn). Falls
                // through to sleeping only after a sustained idle window. v1
                // routed straight to sleeping, which read as "session over" at
                // the exact moment the user was supposed to type the next prompt.
                transition(to: .awaiting)
                scheduleTransient(after: timings.awaitingToSleeping, to: .sleeping)
            }

        case .postToolUseFailure(let payload):
            // Precise failure signal (when hooked). Clear this call so the Stop
            // that ends the turn isn't counted as a second failure.
            if let id = payload.toolUseId {
                pendingToolIds.remove(id)
            } else {
                pendingToolIds.removeAll()
            }
            if payload.isInterrupt == true {
                // User pressed Esc or rejected the call: not an error, it's
                // simply their turn now.
                transition(to: .awaiting)
                scheduleTransient(after: timings.awaitingToSleeping, to: .sleeping)
            } else {
                transition(to: .error)
                scheduleTransient(after: timings.toolErrorToThinking, to: .thinking)
            }

        case .stopFailure:
            // Turn died on an API error (rate limit, auth, server). Show the
            // error, then settle on awaiting: the next move is the user's.
            pendingToolIds.removeAll()
            transition(to: .error)
            scheduleTransient(after: timings.errorToSleeping, to: .awaiting)

        case .permissionRequest(let payload):
            // Same "needs your response" signal as a permission_prompt
            // Notification, but fires reliably and carries the tool name. The
            // tool stays pending: it hasn't run yet.
            transition(to: .asking, tool: payload.toolName)

        case .preCompact:
            // Compaction isn't a tool call, so it is not tracked as pending.
            transition(to: .working, tool: Self.compactTool)

        case .postCompact:
            transition(to: .happy)
            scheduleTransient(after: timings.happyToIdle, to: .idle)

        case .subagentStart:
            transition(to: .waking)
            scheduleTransient(after: timings.wakingToIdle, to: .idle)

        case .subagentStop:
            // The subagent handed its result back. MascotRegistry removes the
            // mascot shortly after, so no follow-up transition is scheduled.
            pendingToolIds.removeAll()
            transition(to: .happy)

        case .sessionEnd:
            pendingToolIds.removeAll()
            transition(to: .sleeping)

        case .unknown:
            // Forward-compat: unknown event types do not change state.
            break
        }
    }

    private func transition(to newState: ClawdState, tool: String? = nil) {
        currentState = newState
        setState(newState, tool)
    }

    private func scheduleTransient(after seconds: TimeInterval, to state: ClawdState) {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + seconds)
        timer.setEventHandler { [weak self] in
            guard let self = self else { return }
            self.currentState = state
            self.setState(state, nil)
            self.transientTimer = nil
        }
        timer.resume()
        transientTimer = timer
    }

    private func cancelTransient() {
        transientTimer?.cancel()
        transientTimer = nil
    }
}
