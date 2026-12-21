import Foundation
import SwiftData

public enum MessageRole: String, Codable, Sendable {
    case user
    case assistant
}

@Model
final class Conversation {
    var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    @Relationship(deleteRule: .cascade, inverse: \Message.conversation)
    var messages: [Message]

    init(
        id: UUID = UUID(),
        title: String = "Nouvelle conversation",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        messages: [Message] = []
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messages = messages
    }

    var sortedMessages: [Message] {
        messages.sorted { $0.createdAt < $1.createdAt }
    }

    var hasPhotos: Bool {
        messages.contains { $0.imageData != nil }
    }

    var previewText: String {
        if let last = sortedMessages.last {
            return last.content
        }
        return "Conversation vide"
    }
}

@Model
final class Message {
    var id: UUID
    var roleRawValue: String
    var content: String
    var createdAt: Date
    @Attribute(.externalStorage)
    var imageData: Data?
    var conversation: Conversation?

    init(
        id: UUID = UUID(),
        role: MessageRole,
        content: String,
        createdAt: Date = Date(),
        imageData: Data? = nil,
        conversation: Conversation? = nil
    ) {
        self.id = id
        self.roleRawValue = role.rawValue
        self.content = content
        self.createdAt = createdAt
        self.imageData = imageData
        self.conversation = conversation
    }

    var role: MessageRole {
        get { MessageRole(rawValue: roleRawValue) ?? .user }
        set { roleRawValue = newValue.rawValue }
    }
}

@Model
final class MayaNote {
    var id: UUID
    var title: String
    var body: String
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        title: String,
        body: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

@Model
final class MayaMemory {
    var id: UUID
    var fact: String
    var createdAt: Date

    init(
        id: UUID = UUID(),
        fact: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.fact = fact
        self.createdAt = createdAt
    }
}
