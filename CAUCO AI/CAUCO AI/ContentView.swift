import SwiftUI

struct ContentView: View {
    @State private var viewModel = ChatViewModel()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("CAUCO AI")
                    .font(.headline)

                Spacer()

                Circle()
                    .fill(viewModel.isModelAvailable ? Color.green : Color.red)
                    .frame(width: 8, height: 8)

                Text(viewModel.isModelAvailable ? "Local model ready" : "Unavailable")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding()

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        ForEach(viewModel.messages) { message in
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

                        if let errorMessage = viewModel.errorMessage {
                            Text(errorMessage)
                                .foregroundStyle(.red)
                        }

                        Color.clear
                            .frame(height: 1)
                            .id("bottom")
                    }
                    .padding(24)
                }
                .onChange(of: viewModel.messages) {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }

            Divider()

            HStack {
                TextField("Ask anything...", text: $viewModel.prompt)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        viewModel.sendMessage()
                    }

                Button {
                    viewModel.sendMessage()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 24))
                }
                .buttonStyle(.plain)
                .disabled(
                    viewModel.isGenerating ||
                    !viewModel.isModelAvailable ||
                    viewModel.prompt.trimmingCharacters(
                        in: .whitespacesAndNewlines
                    ).isEmpty
                )
            }
            .padding()
        }
        .frame(minWidth: 700, minHeight: 500)
    }
}

#Preview {
    ContentView()
}
