import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import AppKit
import PDFKit

struct ContentView: View {
    @State private var viewModel: ChatViewModel
    let settings: AppSettings

    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showingDeleteConfirmation = false
    @State private var conversationToDelete: UUID?
    @State private var showingRename = false
    @State private var renameText = ""
    @State private var showingFileImporter = false
    @State private var pasteMonitor: Any?
    @State private var previewArtifact: GeneratedArtifact?
    @State private var saveError: Error?
    init(modelContext: ModelContext, settings: AppSettings, sessionManager: FoundationModelSessionManager) {
        self.settings = settings
        let viewModel = ChatViewModel(modelContext: modelContext, sessionManager: sessionManager)
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(
                    min: 180,
                    ideal: 220,
                    max: 300
                )
        } detail: {
            chatPanel
        }
        .navigationSplitViewStyle(.balanced)
        .preferredColorScheme(settings.appearance == .system ? nil : settings.appearance == .dark ? .dark : .light)
        .frame(minWidth: 850, minHeight: 550)
        .sheet(item: $previewArtifact) { artifact in ArtifactPreviewView(artifact: artifact) }
        .alert("Delete conversation?", isPresented: $showingDeleteConfirmation) {
            Button("Delete", role: .destructive) {
                if let id = conversationToDelete { viewModel.deleteConversation(id) }
            }
            Button("Cancel", role: .cancel) { conversationToDelete = nil }
        } message: {
            Text("This conversation and its local history will be deleted.")
        }
        .alert("Rename conversation", isPresented: $showingRename) {
            TextField("Conversation name", text: $renameText)
            Button("Rename") { viewModel.renameCurrentConversation(to: renameText) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Save As failed", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
            Button("OK", role: .cancel) { saveError = nil }
        } message: {
            Text(saveError?.localizedDescription ?? "The file could not be exported.")
        }
    }

    private var sidebar: some View {
        List {
            Section("Conversations") {
                ForEach(viewModel.conversations) { conversation in
                    HStack {
                        Label(conversation.title, systemImage: conversation.id == viewModel.conversationID ? "bubble.left.fill" : "bubble.left")
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if !viewModel.isGenerating {
                            Menu {
                                if conversation.id == viewModel.conversationID {
                                    Button("Rename") {
                                        renameText = conversation.title
                                        showingRename = true
                                    }
                                }
                                Button("Delete", role: .destructive) {
                                    conversationToDelete = conversation.id
                                    showingDeleteConfirmation = true
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                            }
                            .menuStyle(.borderlessButton)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { viewModel.selectConversation(conversation.id) }
                    .padding(.vertical, 3)
                    .listRowBackground(
                        conversation.id == viewModel.conversationID
                            ? RoundedRectangle(cornerRadius: 7).fill(Color.accentColor.opacity(0.14))
                            : nil
                    )
                    .opacity(viewModel.isGenerating && conversation.id != viewModel.conversationID ? 0.5 : 1)
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("CAUCO AI")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { viewModel.newConversation() } label: {
                    Image(systemName: "square.and.pencil")
                }
                .disabled(viewModel.isGenerating)
                .help("New conversation")
            }
        }
    }

    private var chatPanel: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()

                Circle()
                    .fill(viewModel.isModelAvailable ? Color.green : Color.red)
                    .frame(width: 8, height: 8)

                Text(viewModel.isModelAvailable ? "Local model ready" : "Local model unavailable")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let contextUsageText = viewModel.contextUsageText {
                    Text(contextUsageText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if viewModel.isGenerating, let toolActivityText = viewModel.toolActivityText {
                    Label(toolActivityText, systemImage: "function")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()

            Divider()

            if viewModel.messages.isEmpty {
                welcomeView
            } else {
                conversationView
            }

            Divider()

            composer
        }
    }

    private var welcomeView: some View {
        VStack(spacing: 16) {
            Image(systemName: "sparkles")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(.secondary)

            Text("How can I help you?")
                .font(.system(size: 28, weight: .semibold))

            Text(viewModel.isModelAvailable
                 ? "Private. Local. Intelligent."
                 : "The Apple local model is unavailable. Enable and install Foundation Models in macOS Settings, then reopen CAUCO AI.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 430)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var conversationView: some View {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        ForEach(viewModel.messages) { message in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(message.isUser ? "You" : "CAUCO AI")
                                    .font(.system(size: settings.textSize * 0.8, weight: .bold))
                                    .foregroundStyle(.secondary)

                                if message.isUser {
                                    VStack(alignment: .leading, spacing: 6) {
                                        if !message.attachments.isEmpty { attachmentLabels(message.attachments) }
                                    Text(message.content)
                                        .font(.system(size: settings.textSize))
                                    }
                                        .textSelection(.enabled)
                                        .frame(
                                            maxWidth: .infinity,
                                            alignment: .leading
                                        )
                                } else {
                                    let calculatorExecutions = message.toolExecutions.filter { $0.serverName == nil }
                                    if !calculatorExecutions.isEmpty {
                                        DisclosureGroup("Calculator activity") {
                                            ForEach(calculatorExecutions) { execution in
                                                Text(execution.expression.map { "\($0) = \(execution.result)" } ?? "\(execution.left) \(execution.operation) \(execution.right) = \(execution.result)")
                                                    .font(.system(size: settings.textSize * 0.8, design: .monospaced))
                                            }
                                        }
                                        .foregroundStyle(.secondary)
                                    }
                                    // Generated files are already available through the artifact card.
                                    // Do not render a second, context-heavy copy of their contents.
                                    if message.artifacts.isEmpty {
                                        MarkdownMessageView(
                                            content: message.content,
                                            textSize: settings.textSize
                                        )
                                    }
                                    if !message.artifacts.isEmpty { artifactCards(message.artifacts) }
                                }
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

    }

    @ViewBuilder private func artifactCards(_ artifacts: [GeneratedArtifact]) -> some View {
        VStack(alignment: .leading, spacing: 6) { ForEach(artifacts) { artifact in
            HStack { Button { previewArtifact = artifact } label: { HStack { Image(systemName: artifact.format == "pdf" ? "doc.richtext" : artifact.format == "zip" ? "archivebox" : "doc.text"); VStack(alignment: .leading) { Text(artifact.displayFilename).font(.caption).fontWeight(.semibold); Text("\(artifact.format.uppercased()) · \(artifact.byteCount) bytes").font(.caption2).foregroundStyle(.secondary) }; Spacer() } }.buttonStyle(.plain).help("Preview \(artifact.displayFilename)"); Button("Open") { NSWorkspace.shared.open(URL(fileURLWithPath: artifact.localPath)) }.buttonStyle(.borderless).help("Open with the associated application"); if GeneratedArtifactContentRecovery.supports(format: artifact.format) { Button("Revise") { viewModel.selectArtifactForEditing(artifact) }.buttonStyle(.borderless).help("Revise \(artifact.displayFilename) in chat") }; Button("Save As") { saveArtifact(artifact) }.buttonStyle(.borderless).help("Save a copy of \(artifact.displayFilename)") }
            .padding(8).background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        } }
    }
    private func saveArtifact(_ artifact: GeneratedArtifact) { let panel = NSSavePanel(); panel.nameFieldStringValue = artifact.displayFilename; panel.canCreateDirectories = true; if panel.runModal() == .OK, let target = panel.url { do { try FileManager.default.copyItem(at: URL(fileURLWithPath: artifact.localPath), to: target) } catch { saveError = error } } }


    private var composer: some View {
        VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 12) {
                if let artifact = viewModel.selectedArtifact {
                    HStack { Image(systemName: "pencil.and.outline"); Text("Revising \(artifact.displayFilename)").font(.caption); Spacer(); Button("Cancel") { viewModel.clearSelectedArtifact() }.buttonStyle(.borderless) }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Selected artifact \(artifact.displayFilename) for revision")
                }
                if !viewModel.pendingAttachments.isEmpty { attachmentLabels(viewModel.pendingAttachments, removable: true) }
                ForEach(viewModel.attachmentGroups) { group in
                    DisclosureGroup("\(group.sourceName) · \(group.attachments.count) documents") {
                        HStack { Text("Document hierarchy").font(.caption).foregroundStyle(.secondary); Spacer(); Button("Remove", role: .destructive) { viewModel.removeAttachmentGroup(group.id) }.buttonStyle(.borderless) }
                        ForEach(group.entries) { entry in
                            HStack { Toggle(isOn: Binding(get: { entry.selected }, set: { viewModel.setGroupEntrySelected(entry.id, groupID: group.id, selected: $0) })) { Text(entry.path).lineLimit(1) }.toggleStyle(.checkbox); Spacer(); Text(entry.status.rawValue).foregroundStyle(entry.status == .failed ? .red : .secondary) }
                        }
                    }.font(.caption)
                }
                TextField(
                    "Ask anything...",
                    text: $viewModel.prompt,
                    axis: .vertical
                )
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .lineLimit(2...8)
                .onChange(of: viewModel.prompt) { viewModel.convertLongPromptIfNeeded() }
                .onSubmit {
                    viewModel.sendMessage()
                }

                HStack {
                    Button { showingFileImporter = true } label: {
                        Image(systemName: "paperclip")
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isGenerating)
                    .help("Attach files")
                    Spacer()

                    Button {
                        viewModel.sendMessage()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 30))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(
                        viewModel.isGenerating ||
                        !viewModel.isModelAvailable ||
                        viewModel.prompt.trimmingCharacters(
                            in: .whitespacesAndNewlines
                        ).isEmpty
                    )
                    .help("Send message (Command + Return)")
                }
            }
            .padding(16)
            .padding(.bottom, 2)
            .background(
                .quaternary.opacity(0.35),
                in: RoundedRectangle(cornerRadius: 18)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(.secondary.opacity(0.2))
            }

            Text("Powered by Apple Foundation Models")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: 800)
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .fileImporter(isPresented: $showingFileImporter, allowedContentTypes: [.pdf, .plainText, .json, .xml, .commaSeparatedText, .sourceCode, .html, .rtf, .zip, .data], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { viewModel.addAttachments(from: urls) }
            if case .failure(let error) = result { viewModel.errorMessage = error.localizedDescription }
        }
        .dropDestination(for: URL.self) { urls, _ in
            viewModel.addAttachments(from: urls)
            return true
        }
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            for provider in providers {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                    guard let data, let path = String(data: data, encoding: .utf8), let url = URL(string: path) else { return }
                    Task { @MainActor in viewModel.addAttachments(from: [url]) }
                }
            }
            return true
        }
        .onPasteCommand(of: [.image]) { _ in
            if let image = NSPasteboard.general.readObjects(forClasses: [NSImage.self])?.first as? NSImage { viewModel.addClipboardImage(image) }
        }
        .onAppear {
            guard pasteMonitor == nil else { return }
            let model = viewModel
            pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "v" else { return event }
                let pasteboard = NSPasteboard.general
                if let image = pasteboard.readObjects(forClasses: [NSImage.self])?.first as? NSImage { model.addClipboardImage(image); return nil }
                if let url = pasteboard.readObjects(forClasses: [NSURL.self])?.first as? NSURL { model.addAttachments(from: [url as URL]); return nil }
                return event
            }
        }
        .onDisappear {
            if let pasteMonitor { NSEvent.removeMonitor(pasteMonitor); self.pasteMonitor = nil }
        }
    }

    @ViewBuilder
    private func attachmentLabels(_ attachments: [ChatAttachment], removable: Bool = false) -> some View {
        HStack(spacing: 6) {
            ForEach(attachments) { attachment in
                HStack(spacing: 4) {
                    if let data = attachment.thumbnailData, let image = NSImage(data: data) { Image(nsImage: image).resizable().scaledToFill().frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 4)) }
                    Image(systemName: attachment.contentType.hasPrefix("public.image") ? "photo" : "doc.text")
                    Text(attachment.filename).lineLimit(1)
                    if removable { Button { viewModel.removePendingAttachment(attachment.id) } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain) }
                }
                .font(.caption)
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(.secondary.opacity(0.12), in: Capsule())
            }
        }
    }
}

private struct ArtifactPreviewView: View {
    let artifact: GeneratedArtifact
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack { Text(artifact.displayFilename).font(.headline); Spacer(); Button("Done") { dismiss() } }
                .padding()
            Divider()
            if artifact.format.lowercased() == "pdf" {
                PDFArtifactView(url: URL(fileURLWithPath: artifact.localPath))
            } else if let text = try? String(contentsOf: URL(fileURLWithPath: artifact.localPath), encoding: .utf8) {
                ScrollView { Text(text).font(.system(.body, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
            } else {
                ContentUnavailableView("Preview unavailable", systemImage: "doc.questionmark", description: Text("This artifact cannot be displayed as text."))
            }
        }
        .frame(minWidth: 650, minHeight: 500)
    }
}

private struct PDFArtifactView: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> PDFView { let view = PDFView(); view.autoScales = true; view.document = PDFDocument(url: url); return view }
    func updateNSView(_ nsView: PDFView, context: Context) { nsView.document = PDFDocument(url: url) }
}

#Preview {
    let container = try! ConversationPersistence.makeContainer()
    let settings = AppSettings()
    ContentView(modelContext: container.mainContext, settings: settings,
                sessionManager: FoundationModelSessionManager(settings: settings))
}
