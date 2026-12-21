import SwiftData
import SwiftUI
import UIKit

struct ConversationDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let conversation: Conversation
    @State private var selectedPhoto: IdentifiableImage?

    var body: some View {
        ZStack {
            Color.mayaBackground.ignoresSafeArea()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(conversation.sortedMessages) { message in
                            MessageBubbleView(message: message) { uiImage in
                                selectedPhoto = IdentifiableImage(image: uiImage)
                            }
                            .id(message.id)
                        }
                    }
                    .padding(16)
                }
                .onAppear {
                    if let lastID = conversation.sortedMessages.last?.id {
                        proxy.scrollTo(lastID, anchor: .bottom)
                    }
                }
            }
        }
        .navigationTitle(conversation.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) {
                    modelContext.delete(conversation)
                    try? modelContext.save()
                    dismiss()
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                }
                .accessibilityLabel("Supprimer la conversation")
            }
        }
        .sheet(item: $selectedPhoto) { item in
            ZStack {
                Color.black.ignoresSafeArea()
                Image(uiImage: item.image)
                    .resizable()
                    .scaledToFit()
                    .padding()
            }
        }
    }
}

private struct IdentifiableImage: Identifiable {
    let id = UUID()
    let image: UIImage
}

private struct MessageBubbleView: View {
    let message: Message
    let onTapImage: (UIImage) -> Void

    private var isUser: Bool {
        message.role == .user
    }

    var body: some View {
        HStack {
            if isUser {
                Spacer(minLength: 44)
            }

            VStack(alignment: isUser ? .trailing : .leading, spacing: 6) {
                if let imageData = message.imageData, let uiImage = UIImage(data: imageData) {
                    Button {
                        onTapImage(uiImage)
                    } label: {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: 220, maxHeight: 180)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Color.mayaCardBorder, lineWidth: 0.8)
                            )
                    }
                    .buttonStyle(.plain)
                }

                Text(message.content)
                    .font(.body)
                    .foregroundStyle(isUser ? Color.white : Color.primary)
                    .textSelection(.enabled)

                Text(message.createdAt, format: .dateTime.hour().minute())
                    .font(.caption2)
                    .foregroundStyle(isUser ? Color.white.opacity(0.8) : Color.secondary)
                    .monospacedDigit()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                isUser ? Color.mayaAccent : Color.mayaCard,
                in: RoundedRectangle(cornerRadius: 16)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(isUser ? Color.clear : Color.mayaCardBorder, lineWidth: 0.8)
            )

            if !isUser {
                Spacer(minLength: 44)
            }
        }
    }
}
