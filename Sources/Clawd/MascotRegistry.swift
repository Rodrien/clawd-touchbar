import Foundation

/// Where mascots are drawn. TouchBarController is the real stage; tests can
/// substitute a recorder.
protocol MascotStage: AnyObject {
    /// `colorSlot` picks the tint (0 = classic orange). Subagents share their
    /// parent session's slot and render smaller.
    func addMascot(id: String, colorSlot: Int, isSubagent: Bool)
    func removeMascot(id: String)
    func set(state: ClawdState, tool: String?, mascot id: String)
}

/// One mascot per live Claude Code session, plus one per running subagent.
///
/// A mascot is created on the first event seen for its session/agent (not only
/// on SessionStart), so sessions already running when the app launches still
/// get one. It is removed on SessionEnd / SubagentStop, or after going quiet
/// for long enough, since a killed terminal never sends SessionEnd.
///
/// When no mascot is live, a single placeholder Clawd stays on stage so the
/// Touch Bar is never empty.
final class MascotRegistry {

    struct Timings {
        /// Session mascots: awaiting → sleeping happens after 30 min of quiet
        /// (StateMachine); after this long they leave the stage entirely.
        var sessionIdleEviction: TimeInterval = 45 * 60
        /// Subagents normally leave on SubagentStop; this covers missed stops.
        var subagentIdleEviction: TimeInterval = 10 * 60
        /// A subagent waiting on a long tool call gets more slack.
        var subagentPendingToolEviction: TimeInterval = 30 * 60
        /// How long a finished subagent stays to show the happy pose.
        var subagentFarewell: TimeInterval = 2.5
        var sweepInterval: TimeInterval = 30
        var machine: StateMachine.Timings = .production
        static let production = Timings()
    }

    static let placeholderId = "placeholder"

    /// Internal tool a subagent calls to return its result. Its PostToolUse is
    /// the last event a subagent emits, so it doubles as an end signal when
    /// SubagentStop isn't hooked.
    private static let handbackTool = "SubagentHandback"

    private struct Key: Hashable {
        let session: String
        let agent: String?

        var id: String { agent.map { "\(session)/\($0)" } ?? session }
    }

    private final class Entry {
        let machine: StateMachine
        var lastEvent: Date
        var leaving = false
        /// Tool named by the latest transition (PreToolUse / PermissionRequest).
        var lastTool: String?
        init(machine: StateMachine, lastEvent: Date) {
            self.machine = machine
            self.lastEvent = lastEvent
        }
    }

    private weak var stage: MascotStage?
    private let timings: Timings
    private let now: () -> Date
    private var entries: [Key: Entry] = [:]
    private var colorSlots: [String: Int] = [:]   // session id → slot
    private var sessionCwds: [String: String] = [:]  // session id → latest cwd
    private var placeholderShown = false
    private var sweepTimer: DispatchSourceTimer?

    init(stage: MascotStage, timings: Timings = .production, now: @escaping () -> Date = Date.init) {
        self.stage = stage
        self.timings = timings
        self.now = now
    }

    var liveMascotIds: [String] { entries.keys.map(\.id).sorted() }

    /// Called whenever a mascot appears, leaves, or changes state, so the menu
    /// bar can track who needs attention.
    var onChange: (() -> Void)?

    /// One row per live session, in colour-slot order (stage order of arrival).
    struct SessionSummary: Equatable {
        let mascotId: String
        let cwd: String?
        let state: ClawdState
        let tool: String?
        let colorSlot: Int
        let subagents: Int
    }

    var sessions: [SessionSummary] {
        let bySession = Dictionary(grouping: entries, by: { $0.key.session })
        return bySession.compactMap { session, group -> SessionSummary? in
            // The session's own mascot speaks for it; if we've only heard from
            // its subagents so far, the first of those stands in.
            guard let lead = group.first(where: { $0.key.agent == nil })
                ?? group.min(by: { $0.key.id < $1.key.id }) else { return nil }
            return SessionSummary(
                mascotId: lead.key.id,
                cwd: sessionCwds[session],
                state: lead.value.machine.currentState,
                tool: lead.value.lastTool,
                colorSlot: colorSlots[session] ?? 0,
                subagents: group.filter { $0.key.agent != nil }.count
            )
        }
        .sorted { $0.colorSlot < $1.colorSlot }
    }

    var needsAttention: Bool { attentionCount > 0 }

    /// Makes the stage match the registry: adds any missing mascot (the stage
    /// ignores ones it already has) and re-sends every current state. Used after
    /// the demo cycle has been driving them all, and when the Touch Bar stage is
    /// rebuilt after menu-bar-only mode.
    func syncStage() {
        for (key, entry) in entries {
            stage?.addMascot(id: key.id, colorSlot: colorSlots[key.session] ?? 0, isSubagent: key.agent != nil)
            stage?.set(state: entry.machine.currentState, tool: entry.lastTool, mascot: key.id)
        }
        if placeholderShown {
            stage?.addMascot(id: Self.placeholderId, colorSlot: 0, isSubagent: false)
            stage?.set(state: .sleeping, tool: nil, mascot: Self.placeholderId)
        }
    }

    /// Sessions currently asking for input (permission, question, plan).
    var attentionCount: Int { sessions.filter { $0.state == .asking }.count }

    func start() {
        showPlaceholderIfEmpty()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + timings.sweepInterval, repeating: timings.sweepInterval)
        timer.setEventHandler { [weak self] in self?.sweep() }
        timer.resume()
        sweepTimer = timer
    }

    func stop() {
        sweepTimer?.cancel()
        sweepTimer = nil
    }

    func handle(event: HookEvent, context: HookContext) {
        let key = Key(session: context.sessionId, agent: context.agentId)
        if case .sessionEnd = event {
            removeSession(context.sessionId)
            return
        }
        // Subagents may run in their own worktree; the parent's cwd is the one
        // that identifies its terminal, so only use theirs as a first guess.
        if let cwd = context.cwd, !cwd.isEmpty,
           context.agentId == nil || sessionCwds[context.sessionId] == nil {
            sessionCwds[context.sessionId] = cwd
        }

        let entry = entries[key] ?? addEntry(for: key)
        entry.lastEvent = now()
        entry.machine.handle(event: event)

        guard key.agent != nil else { return }
        let finished: Bool
        switch event {
        case .subagentStop: finished = true
        case .postToolUse(let p): finished = p.toolName == Self.handbackTool
        default: finished = false
        }
        if finished { scheduleFarewell(key) }
    }

    /// Session to jump to when a mascot (or its menu row) is tapped. A tapped
    /// mascot resolves to its session (subagents to their parent). A tap that
    /// misses every mascot picks the session that most needs the user: one
    /// asking for input, then one that just finished, then any lone session.
    func focusTarget(tappedMascot id: String?) -> SessionFocuser.Target? {
        if let id, let key = entries.keys.first(where: { $0.id == id }),
           let target = target(for: key.session) {
            return target
        }
        let sessions = entries.filter { $0.key.agent == nil }
        for wanted in [ClawdState.asking, .error, .awaiting] {
            if let hit = sessions.first(where: { $0.value.machine.currentState == wanted }),
               let target = target(for: hit.key.session) {
                return target
            }
        }
        let live = Set(entries.keys.map(\.session))
        if live.count == 1, let only = live.first { return target(for: only) }
        return nil
    }

    private func target(for session: String) -> SessionFocuser.Target? {
        sessionCwds[session].map { SessionFocuser.Target(sessionId: session, cwd: $0) }
    }

    /// Evicts mascots that have gone quiet. Exposed for tests.
    func sweep() {
        let t = now()
        for (key, entry) in entries where !entry.leaving {
            let limit: TimeInterval
            if key.agent == nil {
                limit = timings.sessionIdleEviction
            } else if entry.machine.hasPendingTool {
                limit = timings.subagentPendingToolEviction
            } else {
                limit = timings.subagentIdleEviction
            }
            if t.timeIntervalSince(entry.lastEvent) >= limit {
                remove(key)
            }
        }
    }

    // MARK: - Private

    private func addEntry(for key: Key) -> Entry {
        hidePlaceholder()
        let id = key.id
        let machine = StateMachine(timings: timings.machine) { [weak self] state, tool in
            guard let self else { return }
            self.entries[key]?.lastTool = tool
            self.stage?.set(state: state, tool: tool, mascot: id)
            self.onChange?()
        }
        let entry = Entry(machine: machine, lastEvent: now())
        entries[key] = entry
        stage?.addMascot(id: id, colorSlot: colorSlot(for: key.session), isSubagent: key.agent != nil)
        return entry
    }

    private func scheduleFarewell(_ key: Key) {
        guard let entry = entries[key], !entry.leaving else { return }
        entry.leaving = true
        DispatchQueue.main.asyncAfter(deadline: .now() + timings.subagentFarewell) { [weak self] in
            // Only remove the entry we scheduled for, not a newer one under the same key.
            guard let self, self.entries[key] === entry else { return }
            self.remove(key)
        }
    }

    private func removeSession(_ session: String) {
        for key in entries.keys where key.session == session {
            remove(key)
        }
    }

    private func remove(_ key: Key) {
        guard entries.removeValue(forKey: key) != nil else { return }
        stage?.removeMascot(id: key.id)
        if !entries.keys.contains(where: { $0.session == key.session }) {
            colorSlots[key.session] = nil
            sessionCwds[key.session] = nil
        }
        showPlaceholderIfEmpty()
        onChange?()
    }

    /// Lowest slot not held by another live session, so the first session keeps
    /// the classic orange and colours get reused as sessions come and go.
    private func colorSlot(for session: String) -> Int {
        if let slot = colorSlots[session] { return slot }
        let taken = Set(colorSlots.values)
        let slot = (0...).first { !taken.contains($0) }!
        colorSlots[session] = slot
        return slot
    }

    private func showPlaceholderIfEmpty() {
        guard entries.isEmpty, !placeholderShown else { return }
        placeholderShown = true
        stage?.addMascot(id: Self.placeholderId, colorSlot: 0, isSubagent: false)
        stage?.set(state: .sleeping, tool: nil, mascot: Self.placeholderId)
    }

    private func hidePlaceholder() {
        guard placeholderShown else { return }
        placeholderShown = false
        stage?.removeMascot(id: Self.placeholderId)
    }
}
