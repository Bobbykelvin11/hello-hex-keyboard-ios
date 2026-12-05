import Foundation

/// Linux-testable policy: invented/template replies are never used offline.
enum AIFallbacks {
    static let needsKeyNotice = "Add a free AI key in HelloHex to get smart replies"

    static let inventedActions: Set<String> = ["reply", "compose", "summarize", "translate"]

    /// True when this action must not run a template or invented fallback without an AI engine.
    static func blocksInventedOutput(_ action: String) -> Bool { inventedActions.contains(action) }

    /// Offline path for actions that would invent a reply or summary: always nil.
    static func offline(action: String, text: String) -> String? {
        _ = text
        if blocksInventedOutput(action) { return nil }
        return nil
    }
}
