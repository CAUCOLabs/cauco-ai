import SwiftUI
import FoundationModels

struct ContentView: View {
    @State private var prompt = ""
    @State private var messages: [ChatMessage] = []
    @State private var isGenerating = false
    @State private var errorMessage: String?
    @State private var session = LanguageModelSession(
        model: SystemLanguageModel.default
    )

    private var model: SystemLanguageModel {
        SystemLanguageModel.default
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("CAUCO AI")
                    .font(.headline)

                Spacer()

                Circle()
                    .fill(model.isAvailable ? Color.green : Color.red)
                    .frame(width: 8, height: 8)

                Text(model.isAvailable ? "Local model ready" : "Unavailable")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding()

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        ForEach(messages) { message in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(message.isUser ? "You" : "CAUCO AI")
                                    .font(.caption.bold())
                                    .foregroundStyle(.secondary)

                                Text(message.content)
                                    .textSelection(.enabled)
                                    .frame(
                                        maxWidth: .infinity,
                                        alignment: .leading
                                    )
                            }
                            .id(message.id)
                        }

                        if let errorMessage {
                            Text(errorMessage)
                                .foregroundStyle(.red)
                        }

                        Color.clear
                            .frame(height: 1)
                            .id("bottom")
                    }
                    .padding(24)
                }
                .onChange(of: messages) {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }

            Divider()

            HStack {
                TextField("Ask anything...", text: $prompt)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        sendMessage()
                    }

                Button {
                    sendMessage()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 24))
                }
                .buttonStyle(.plain)
                .disabled(
                    isGenerating ||
                    !model.isAvailable ||
                    prompt.trimmingCharacters(
                        in: .whitespacesAndNewlines
                    ).isEmpty
                )
            }
            .padding()
        }
        .frame(minWidth: 700, minHeight: 500)
    }

    private func sendMessage() {
        let input = prompt.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        guard !input.isEmpty,
              !isGenerating,
              model.isAvailable else {
            return
        }

        prompt = ""
        errorMessage = nil
        isGenerating = true

        messages.append(
            ChatMessage(content: input, isUser: true)
        )

        let responseID = UUID()

        messages.append(
            ChatMessage(
                id: responseID,
                content: "",
                isUser: false
            )
        )

        Task { @MainActor in
            defer { isGenerating = false }

            do {
                let stream = session.streamResponse(to: input)

                for try await partial in stream {
                    if let index = messages.firstIndex(
                        where: { $0.id == responseID }
                    ) {
                        messages[index].content = partial.content
                    }
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct ChatMessage: Identifiable, Equatable {
    var id = UUID()
    var content: String
    let isUser: Bool
}

#Preview {
    ContentView()
}
