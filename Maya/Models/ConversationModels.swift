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
    var category: String = "général"
    var speakerName: String = ""
    var createdAt: Date

    init(
        id: UUID = UUID(),
        fact: String,
        category: String = "général",
        speakerName: String = "",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.fact = fact
        self.category = category
        self.speakerName = speakerName
        self.createdAt = createdAt
    }
}

@Model
final class VoiceProfile {
    var id: UUID
    var name: String
    var relationship: String = ""
    var embeddingData: Data
    var sampleCount: Int
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        relationship: String = "",
        embedding: [Float],
        sampleCount: Int = 1,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.relationship = relationship
        self.embeddingData = SpeakerFeatureExtractor.encodeEmbedding(embedding)
        self.sampleCount = sampleCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var embedding: [Float] {
        get { SpeakerFeatureExtractor.decodeEmbedding(embeddingData) }
        set { embeddingData = SpeakerFeatureExtractor.encodeEmbedding(newValue) }
    }

    var snapshot: VoiceProfileSnapshot {
        VoiceProfileSnapshot(
            id: id,
            name: name,
            relationship: relationship,
            embedding: embedding,
            sampleCount: sampleCount
        )
    }
}

@Model
final class MealEntry {
    var id: UUID
    var name: String
    var mealType: String = "Repas"
    var calories: Int = 0
    var proteinGrams: Int = 0
    var carbsGrams: Int = 0
    var fatGrams: Int = 0
    var ingredientsSummary: String = ""
    @Attribute(.externalStorage)
    var imageData: Data?
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        mealType: String = "Repas",
        calories: Int = 0,
        proteinGrams: Int = 0,
        carbsGrams: Int = 0,
        fatGrams: Int = 0,
        ingredientsSummary: String = "",
        imageData: Data? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.mealType = mealType
        self.calories = calories
        self.proteinGrams = proteinGrams
        self.carbsGrams = carbsGrams
        self.fatGrams = fatGrams
        self.ingredientsSummary = ingredientsSummary
        self.imageData = imageData
        self.createdAt = createdAt
    }

    /// Ready-to-paste summary formatted cleanly for manual entry into Google Health / Fitbit.
    var googleHealthCopyText: String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "fr_FR")
        df.dateFormat = "d MMM HH:mm"
        let stamp = df.string(from: createdAt)
        var parts = ["\(mealType) (\(stamp)) — \(name) : \(calories) kcal"]
        parts.append("Protéines : \(proteinGrams) g | Glucides : \(carbsGrams) g | Lipides : \(fatGrams) g")
        if !ingredientsSummary.isEmpty {
            parts.append("Ingrédients : \(ingredientsSummary)")
        }
        return parts.joined(separator: "\n")
    }
}

@Model
final class SavedSpot {
    var id: UUID
    var label: String
    var address: String
    var latitude: Double
    var longitude: Double
    var notes: String = ""
    @Attribute(.externalStorage)
    var imageData: Data?
    var createdAt: Date

    init(
        id: UUID = UUID(),
        label: String = "Voiture",
        address: String,
        latitude: Double,
        longitude: Double,
        notes: String = "",
        imageData: Data? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.label = label
        self.address = address
        self.latitude = latitude
        self.longitude = longitude
        self.notes = notes
        self.imageData = imageData
        self.createdAt = createdAt
    }
}

@Model
final class HabitEntry {
    var id: UUID
    var habitType: String
    var quantity: Double
    var unit: String
    var note: String = ""
    var createdAt: Date

    init(
        id: UUID = UUID(),
        habitType: String,
        quantity: Double = 1,
        unit: String = "",
        note: String = "",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.habitType = habitType
        self.quantity = quantity
        self.unit = unit
        self.note = note
        self.createdAt = createdAt
    }
}

@Model
final class SavedPlace {
    var id: UUID
    var name: String
    var address: String
    var latitude: Double
    var longitude: Double
    var radiusMeters: Double = 150
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        address: String,
        latitude: Double,
        longitude: Double,
        radiusMeters: Double = 150,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.address = address
        self.latitude = latitude
        self.longitude = longitude
        self.radiusMeters = radiusMeters
        self.createdAt = createdAt
    }
}
