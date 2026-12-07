import Foundation

/// Parsed Claude Code hook event. Field shapes were captured empirically on
/// 2026-05-31 — see `TouchBar_Clawd_ideation/docs/u0-hook-schema-findings.md`
/// for the schema notes (notably: `tool_response` not `tool_result`, `Stop` has
/// no `reason` field, `PostToolUse` does NOT fire on tool failure).
enum HookEvent {
    case sessionStart(SessionStart)
    case userPromptSubmit(UserPromptSubmit)
    case preToolUse(PreToolUse)
    case postToolUse(PostToolUse)
    case notification(Notification)
    case stop(Stop)
    case sessionEnd(SessionEnd)
    case subagentStart(SubagentLifecycle)
    case subagentStop(SubagentLifecycle)
    case postToolUseFailure(PostToolUseFailure)
    case stopFailure(StopFailure)
    case permissionRequest(PermissionRequest)
    case preCompact(Compact)
    case postCompact(Compact)
    case unknown(name: String)

    var name: String {
        switch self {
        case .sessionStart: return "SessionStart"
        case .userPromptSubmit: return "UserPromptSubmit"
        case .preToolUse: return "PreToolUse"
        case .postToolUse: return "PostToolUse"
        case .notification: return "Notification"
        case .stop: return "Stop"
        case .sessionEnd: return "SessionEnd"
        case .subagentStart: return "SubagentStart"
        case .subagentStop: return "SubagentStop"
        case .postToolUseFailure: return "PostToolUseFailure"
        case .stopFailure: return "StopFailure"
        case .permissionRequest: return "PermissionRequest"
        case .preCompact: return "PreCompact"
        case .postCompact: return "PostCompact"
        case .unknown(let n): return n
        }
    }

    struct SessionStart: Codable {
        let sessionId: String
        let source: String?
        let model: String?
        enum CodingKeys: String, CodingKey {
            case sessionId = "session_id"
            case source, model
        }
    }

    struct UserPromptSubmit: Codable {
        let sessionId: String
        let prompt: String
        enum CodingKeys: String, CodingKey {
            case sessionId = "session_id"
            case prompt
        }
    }

    struct PreToolUse: Codable {
        let sessionId: String
        let toolName: String
        let toolUseId: String
        enum CodingKeys: String, CodingKey {
            case sessionId = "session_id"
            case toolName = "tool_name"
            case toolUseId = "tool_use_id"
        }
    }

    struct PostToolUse: Codable {
        let sessionId: String
        let toolName: String
        let toolUseId: String
        let durationMs: Int?
        enum CodingKeys: String, CodingKey {
            case sessionId = "session_id"
            case toolName = "tool_name"
            case toolUseId = "tool_use_id"
            case durationMs = "duration_ms"
        }
    }

    struct Notification: Codable {
        let sessionId: String
        let notificationType: String
        let message: String?
        enum CodingKeys: String, CodingKey {
            case sessionId = "session_id"
            case notificationType = "notification_type"
            case message
        }
    }

    struct Stop: Codable {
        let sessionId: String
        let stopHookActive: Bool?
        enum CodingKeys: String, CodingKey {
            case sessionId = "session_id"
            case stopHookActive = "stop_hook_active"
        }
    }

    struct SessionEnd: Codable {
        let sessionId: String
        let reason: String?
        enum CodingKeys: String, CodingKey {
            case sessionId = "session_id"
            case reason
        }
    }

    /// Shared shape of SubagentStart / SubagentStop. Which subagent it is comes
    /// from `HookContext.agentId`.
    struct SubagentLifecycle: Codable {
        let sessionId: String
        enum CodingKeys: String, CodingKey {
            case sessionId = "session_id"
        }
    }

    /// A tool call that failed (or was interrupted). Fires instead of
    /// PostToolUse, so it is the precise version of the "Stop with a tool still
    /// pending" inference. Everything but `session_id` is optional so a schema
    /// tweak can't make the whole event unparseable.
    struct PostToolUseFailure: Codable {
        let sessionId: String
        let toolName: String?
        let toolUseId: String?
        let error: String?
        let isInterrupt: Bool?
        enum CodingKeys: String, CodingKey {
            case sessionId = "session_id"
            case toolName = "tool_name"
            case toolUseId = "tool_use_id"
            case error
            case isInterrupt = "is_interrupt"
        }
    }

    /// The turn ended on an API error (rate limit, auth, server error, ...)
    /// rather than a clean Stop.
    struct StopFailure: Codable {
        let sessionId: String
        let error: String?
        enum CodingKeys: String, CodingKey {
            case sessionId = "session_id"
            case error
        }
    }

    /// Claude Code is about to show a permission dialog for a tool call.
    struct PermissionRequest: Codable {
        let sessionId: String
        let toolName: String?
        enum CodingKeys: String, CodingKey {
            case sessionId = "session_id"
            case toolName = "tool_name"
        }
    }

    /// Shared shape of PreCompact / PostCompact. `trigger` is "manual" or "auto".
    struct Compact: Codable {
        let sessionId: String
        let trigger: String?
        enum CodingKeys: String, CodingKey {
            case sessionId = "session_id"
            case trigger
        }
    }

    /// Envelope used to peek at `hook_event_name` before decoding the full payload.
    private struct Envelope: Decodable {
        let hookEventName: String
        enum CodingKeys: String, CodingKey { case hookEventName = "hook_event_name" }
    }

    /// Parse a raw hook payload (JSON sent over stdin by Claude Code → curl → our listener).
    /// Unknown `hook_event_name` values become `.unknown(name:)` rather than throwing —
    /// forward-compat with future Anthropic hook additions.
    static func parse(json data: Data) throws -> HookEvent {
        let decoder = JSONDecoder()
        let envelope = try decoder.decode(Envelope.self, from: data)
        switch envelope.hookEventName {
        case "SessionStart":     return .sessionStart(try decoder.decode(SessionStart.self, from: data))
        case "UserPromptSubmit": return .userPromptSubmit(try decoder.decode(UserPromptSubmit.self, from: data))
        case "PreToolUse":       return .preToolUse(try decoder.decode(PreToolUse.self, from: data))
        case "PostToolUse":      return .postToolUse(try decoder.decode(PostToolUse.self, from: data))
        case "Notification":     return .notification(try decoder.decode(Notification.self, from: data))
        case "Stop":             return .stop(try decoder.decode(Stop.self, from: data))
        case "SessionEnd":       return .sessionEnd(try decoder.decode(SessionEnd.self, from: data))
        case "SubagentStart":    return .subagentStart(try decoder.decode(SubagentLifecycle.self, from: data))
        case "SubagentStop":     return .subagentStop(try decoder.decode(SubagentLifecycle.self, from: data))
        case "PostToolUseFailure": return .postToolUseFailure(try decoder.decode(PostToolUseFailure.self, from: data))
        case "StopFailure":      return .stopFailure(try decoder.decode(StopFailure.self, from: data))
        case "PermissionRequest": return .permissionRequest(try decoder.decode(PermissionRequest.self, from: data))
        case "PreCompact":       return .preCompact(try decoder.decode(Compact.self, from: data))
        case "PostCompact":      return .postCompact(try decoder.decode(Compact.self, from: data))
        default:                 return .unknown(name: envelope.hookEventName)
        }
    }
}

/// Fields common to every hook payload that say *who* the event belongs to.
/// `agentId` / `agentType` are present only on events fired from inside a
/// subagent (Agent tool, forks, workflow agents); the parent session's own
/// events omit them. Used to route each event to its own mascot.
struct HookContext: Decodable, Equatable {
    let sessionId: String
    let agentId: String?
    let agentType: String?
    let cwd: String?

    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id"
        case agentId = "agent_id"
        case agentType = "agent_type"
        case cwd
    }

    static func parse(json data: Data) throws -> HookContext {
        try JSONDecoder().decode(HookContext.self, from: data)
    }
}
