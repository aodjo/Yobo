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
