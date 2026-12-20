import SwiftData
import XCTest
@testable import Maya

final class SwiftDataPersistenceTests: XCTestCase {
    @MainActor
    func testCreateFetchAndCascadeDeleteConversations() throws {
        let schema = Schema([Conversation.self, Message.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext

        let conv = Conversation(title: "Météo Paris")
        let t1 = Date(timeIntervalSince1970: 1000)
        let t2 = Date(timeIntervalSince1970: 1005)

        let m1 = Message(role: .user, content: "Quel temps fait-il ?", createdAt: t1, imageData: Data([1, 2, 3]), conversation: conv)
        let m2 = Message(role: .assistant, content: "Il fait beau !", createdAt: t2, conversation: conv)
        conv.messages.append(m1)
        conv.messages.append(m2)

        context.insert(conv)
        try context.save()

        let fetched = try context.fetch(FetchDescriptor<Conversation>())
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched[0].sortedMessages.map(\.content), ["Quel temps fait-il ?", "Il fait beau !"])
        XCTAssertTrue(fetched[0].hasPhotos)
        XCTAssertEqual(fetched[0].previewText, "Il fait beau !")

        context.delete(conv)
        try context.save()

        let remainingConvs = try context.fetch(FetchDescriptor<Conversation>())
        let remainingMessages = try context.fetch(FetchDescriptor<Message>())
        XCTAssertTrue(remainingConvs.isEmpty)
        XCTAssertTrue(remainingMessages.isEmpty)
    }
}
