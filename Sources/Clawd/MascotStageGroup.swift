import Foundation

/// Fans the registry's mascots out to several stages (Touch Bar, desktop pet).
/// Each stage ignores calls while it isn't showing, and catches up through
/// `MascotRegistry.syncStage()` when it appears.
final class MascotStageGroup: MascotStage {
    private let stages: [MascotStage]

    init(_ stages: [MascotStage]) {
        self.stages = stages
    }

    func addMascot(id: String, colorSlot: Int, isSubagent: Bool) {
        for stage in stages { stage.addMascot(id: id, colorSlot: colorSlot, isSubagent: isSubagent) }
    }

    func removeMascot(id: String) {
        for stage in stages { stage.removeMascot(id: id) }
    }

    func set(state: ClawdState, tool: String?, mascot id: String) {
        for stage in stages { stage.set(state: state, tool: tool, mascot: id) }
    }
}
