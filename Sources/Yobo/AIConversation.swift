import Foundation

struct AIConversation: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var updatedAt: Date
    var messages: [AIMessage]

    var title: String {
        String((messages.first(where: { $0.role == "user" })?.content ?? "새 대화")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(48))
    }
}

extension AIConversation {
    /**
     * Groups consecutive history entries by their last activity, newest first.
     *
     * A gap longer than thirty minutes starts another group. This presentation
     * never combines messages or changes the identifiers used for continuation.
     *
     * @param {AIConversation[]} conversations - Completed local conversations.
     * @returns {AIConversation[][]} Nonempty groups in descending activity order.
     * @example
     * let groups = AIConversation.sessions(conversations)
     */
    static func sessions(_ conversations: [AIConversation]) -> [[AIConversation]] {
        let idleLimit: TimeInterval = 30 * 60
        var groups: [[AIConversation]] = []
        for item in conversations.sorted(by: { $0.updatedAt > $1.updatedAt }) {
            if let previous = groups.last?.last, previous.updatedAt.timeIntervalSince(item.updatedAt) <= idleLimit {
                groups[groups.count - 1].append(item)
            } else {
                groups.append([item])
            }
        }
        return groups
    }
}
