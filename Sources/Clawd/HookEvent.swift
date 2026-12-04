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
