import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import AppKit
import PDFKit
import os
import CryptoKit

enum ComposerMode: Equatable {
    case normal
    case readOnlyEditor
    case editSelection
}

enum ComposerSubmissionRoute: Equatable {
    case normalConversation
    case readOnlyEditor
    case editSelection
    case invalidEditSelection
}

enum AutomaticComposerIntent: Equatable { case ordinary, readOnlyEditor, explicitEdit }

func canonicalWorkspaceRoot(_ path: String) -> String { URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path }
func activeConversationForSelection(_ selection: Set<UUID>, current: UUID?) -> UUID? {
    selection.count == 1 ? selection.first : current
}
func activeConversationForSelection(_ selection: Set<UUID>, conversationIDs: Set<UUID>, current: UUID?) -> UUID? {
    guard selection.count == 1, let candidate = selection.first, conversationIDs.contains(candidate) else { return current }
    return candidate
}
func contextMenuConversationIDs(selected: Set<UUID>, target: UUID) -> Set<UUID> {
    selected.contains(target) ? selected : [target]
}
func workspaceAuthorizationMatches(context: VSCodeContext, authorizedRoot: String?) -> Bool {
    guard let authorizedRoot, !authorizedRoot.isEmpty, let filePath = context.filePath, !context.workspaceRoot.isEmpty else { return false }
    let root = canonicalWorkspaceRoot(authorizedRoot); let workspace = canonicalWorkspaceRoot(context.workspaceRoot); let file = canonicalWorkspaceRoot(filePath)
    return root == workspace && (file == root || file.hasPrefix(root.hasSuffix("/") ? root : root + "/"))
}

func automaticComposerIntent(_ input: String, hasEditorContext: Bool) -> AutomaticComposerIntent {
    let value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let explicitEdit = value.range(of: #"^(please\s+|can you\s+|could you\s+|por favor\s+|puedes\s+|podrías\s+)?(edit|change|replace|remove|delete|fix|refactor|rename|update|modify|apply|haz|cambia|reemplaza|elimina|borra|corrige|refactoriza|renombra|actualiza|modifica)\b.+"#, options: .regularExpression) != nil
    if explicitEdit { return .explicitEdit }
    guard hasEditorContext else { return .ordinary }
    let readOnlyPhrase = value.hasSuffix("?") || value.contains("how would") || value.contains("how do") || value.contains("explain") || value.contains("review") || value.contains("show me") || value.contains("what if") || value.contains("qué pasaría") || value.contains("cómo funciona") || value.contains("explica") || value.contains("revisa") || value.contains("muéstrame") || value.contains("que pasaria")
    if readOnlyPhrase { return .readOnlyEditor }
    let codeRelated = ["this", "esto", "selection", "selección", "seleccion", "code", "código", "codigo", "function", "función", "funcion", "line", "línea", "linea", "file", "archivo", "selected", "seleccionado"].contains { value.contains($0) }
    guard codeRelated else { return .ordinary }
    return .readOnlyEditor
}

func composerSubmissionRoute(mode: ComposerMode, hasValidSelection: Bool, hasFreshContext: Bool) -> ComposerSubmissionRoute {
    switch mode {
    case .normal: return .normalConversation
    case .readOnlyEditor: return .readOnlyEditor
    case .editSelection: return hasValidSelection && hasFreshContext ? .editSelection : .invalidEditSelection
    }
}

func composerEditSubmissionIsEnabled(mode: ComposerMode, modelAvailable: Bool) -> Bool {
    mode == .editSelection || modelAvailable
}

struct ContentView: View {
    private static let sendLogger = Logger(subsystem: "com.cauco.ai", category: "EditorSend")
    @State private var viewModel: ChatViewModel
    let settings: AppSettings
    let sessionManager: FoundationModelSessionManager

    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showingDeleteConfirmation = false
    @State private var conversationsToDelete = Set<UUID>()
    @State private var showingRename = false
    @State private var renameText = ""
    @State private var conversationToRename: UUID?
    @State private var showingFileImporter = false
    @State private var showingProjectImporter = false
    @State private var pasteMonitor: Any?
    @State private var previewArtifact: GeneratedArtifact?
    @State private var saveError: Error?
    @StateObject private var vscodeIntegration = VSCodeIntegrationService()
    @State private var editorContextAttached = false
    @State private var editorContextIdentity: String?
    @State private var composerMode: ComposerMode = .normal
    @State private var isEditingSelection = false
    @State private var editProgressText: String?
    @State private var editingContext: VSCodeContext?
    @State private var isRefreshingEditorContext = false
    @State private var selectedConversationIDs = Set<UUID>()
    @State private var activeConversationID: UUID?
    @State private var showingNewProject = false
    @State private var projectName = ""
    @State private var projectToRename: UUID?
    @State private var projectToDelete: UUID?
    @State private var showingVSCodePopover = false
    init(modelContext: ModelContext, settings: AppSettings, sessionManager: FoundationModelSessionManager) {
        self.settings = settings
        self.sessionManager = sessionManager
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
                viewModel.deleteConversations(conversationsToDelete)
                conversationsToDelete.removeAll()
            }
            Button("Cancel", role: .cancel) { conversationsToDelete.removeAll() }
        } message: {
            Text("\(conversationsToDelete.count) conversation\(conversationsToDelete.count == 1 ? "" : "s") and local histor\(conversationsToDelete.count == 1 ? "y" : "ies") will be deleted.")
        }
        .alert("Rename conversation", isPresented: $showingRename) {
            TextField("Conversation name", text: $renameText)
            Button("Save") { if let id = conversationToRename { viewModel.renameConversation(id, to: renameText) }; conversationToRename = nil }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Save As failed", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
            Button("OK", role: .cancel) { saveError = nil }
        } message: {
            Text(saveError?.localizedDescription ?? "The file could not be exported.")
        }
    }

    private var sidebar: some View {
        List(selection: $selectedConversationIDs) {
            Section("Projects") {
                ForEach(viewModel.projects) { project in
                    projectSection(project)
                    .contextMenu { projectMenu(project) }
                }
            }
            Section("Chat History") {
                ungroupedConversationRows
            }
        }
        .onChange(of: selectedConversationIDs) { _, ids in
            // Only conversation rows navigate. Project folder IDs are not conversation IDs.
            let conversationIDs = Set(viewModel.conversations.map(\.id))
            guard let id = activeConversationForSelection(ids, conversationIDs: conversationIDs, current: activeConversationID), id != activeConversationID else { return }
            activeConversationID = id
            cancelEditorMode()
            viewModel.selectConversation(id)
        }
        .listStyle(.sidebar)
        .navigationTitle("CAUCO AI")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { cancelEditorMode(); viewModel.newConversation() } label: { Image(systemName: "square.and.pencil") }
                    .disabled(viewModel.isGenerating).help("New conversation")
            }
        }
        .alert("New Project", isPresented: $showingNewProject) {
            TextField("Project name", text: $projectName)
            Button("Create") { viewModel.createProject(name: projectName, conversationIDs: selectedConversationIDs); projectName = "" }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename Project", isPresented: Binding(get: { projectToRename != nil }, set: { if !$0 { projectToRename = nil } })) {
            TextField("Project name", text: $projectName)
            Button("Rename") { if let id = projectToRename { viewModel.renameProject(id, name: projectName) }; projectToRename = nil }
            Button("Cancel", role: .cancel) { projectToRename = nil }
        }
        .confirmationDialog("Delete Project", isPresented: Binding(get: { projectToDelete != nil }, set: { if !$0 { projectToDelete = nil } }), titleVisibility: .visible) {
            Button("Delete folder only") { if let id = projectToDelete { viewModel.deleteProject(id, includingConversations: false) }; projectToDelete = nil }
            Button("Delete folder and conversations", role: .destructive) { if let id = projectToDelete { viewModel.deleteProject(id, includingConversations: true) }; projectToDelete = nil }
            Button("Cancel", role: .cancel) { projectToDelete = nil }
        } message: { Text("Deleting conversations permanently removes their messages and transcripts. Physical source files are not affected.") }
    }

    private var ungroupedConversationRows: some View {
        let conversations: [ChatViewModel.ConversationSummary] = viewModel.conversations.filter { $0.projectID == nil }
        return conversationRows(conversations)
    }

    private func projectSection(_ project: ConversationProjectSummary) -> some View {
        let conversations: [ChatViewModel.ConversationSummary] = viewModel.conversations.filter { summary in
            summary.projectID == project.id
        }
        return DisclosureGroup(project.name) {
            conversationRows(conversations)
        }
    }

    private func conversationRows(_ conversations: [ChatViewModel.ConversationSummary]) -> some View {
        ForEach(conversations) { conversation in
            conversationRow(conversation)
                .tag(conversation.id)
        }
    }

    @ViewBuilder private func conversationRow(_ conversation: ChatViewModel.ConversationSummary) -> some View {
                    HStack {
                        Label(conversation.title, systemImage: conversation.id == viewModel.conversationID ? "bubble.left.fill" : "bubble.left")
                            .lineLimit(1)
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                    .contextMenu { conversationMenu(conversation) }
                    .padding(.vertical, 3)
                    .listRowBackground(
                        selectedConversationIDs.contains(conversation.id) || conversation.id == viewModel.conversationID
                            ? RoundedRectangle(cornerRadius: 7).fill(Color.accentColor.opacity(0.14))
                            : nil
                    )
                    .opacity(viewModel.isGenerating && conversation.id != viewModel.conversationID ? 0.5 : 1)
    }

    @ViewBuilder private func conversationMenu(_ conversation: ChatViewModel.ConversationSummary) -> some View {
        // A secondary click on an unselected row must not act on an unrelated batch.
        let ids = contextMenuConversationIDs(selected: selectedConversationIDs, target: conversation.id)
        if ids.count == 1 {
            Button("Rename Chat") { renameText = conversation.title; conversationToRename = conversation.id; showingRename = true }
        }
        Button("New Project from Selection") { selectedConversationIDs = Set(ids); showingNewProject = true }
        Menu("Move to Project") { ForEach(viewModel.projects) { project in Button(project.name) { viewModel.move(Set(ids), to: project.id) } } }
        if conversation.projectID != nil { Button("Remove from Project") { viewModel.move(Set(ids), to: nil) } }
        Divider()
        Button(ids.count > 1 ? "Delete Selected Chats" : "Delete Chat", role: .destructive) { conversationsToDelete = ids; showingDeleteConfirmation = true }
    }

    @ViewBuilder private func projectMenu(_ project: ConversationProjectSummary) -> some View {
        Button("Rename Project") { projectName = project.name; projectToRename = project.id }
        Button("New Chat in Project") { viewModel.newConversation() }
        Divider()
        Button("Delete Project", role: .destructive) { projectToDelete = project.id }
    }

    private var chatPanel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Menu {
                    Button("Open Project Folder") { showingProjectImporter = true }
                    if viewModel.projectWorkspace != nil {
                        Button("Refresh Project") { viewModel.refreshProject() }
                        if let status = viewModel.projectStatus { Text(status) }
                        Divider()
                        Button("Close Project", role: .destructive) { viewModel.closeProject() }
                    }
                } label: {
                    Label(viewModel.projectWorkspace?.root.lastPathComponent ?? "No project", systemImage: "folder")
                        .font(.headline)
                        .lineLimit(1)
                }
                .menuStyle(.borderlessButton)
                .help("Project management")
                Spacer()
                Button { showingVSCodePopover.toggle() } label: {
                    Label(vscodeIntegration.context == nil ? "VS Code" : "VS Code connected", systemImage: "curlybraces.square")
                        .font(.caption)
                        .foregroundStyle(vscodeIntegration.context == nil ? .secondary : .primary)
                }
                .buttonStyle(.borderless)
                .help("VS Code connection")
                .popover(isPresented: $showingVSCodePopover, arrowEdge: .top) { vscodePopover }
                Label(viewModel.isModelAvailable ? "Local model" : "Model unavailable", systemImage: viewModel.isModelAvailable ? "circle.fill" : "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(viewModel.isModelAvailable ? Color.secondary : Color.orange)
                if viewModel.isGenerating, let toolActivityText = viewModel.toolActivityText {
                    Label(toolActivityText, systemImage: "function")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let editProgressText { Label(editProgressText, systemImage: "pencil.and.outline").font(.caption2).foregroundStyle(.secondary) }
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
            if let errorMessage = viewModel.errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 430)
            }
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

    private func submitMessage() {
        Self.sendLogger.info("submit mode=\(String(describing: self.composerMode), privacy: .public) refreshing=\(self.isRefreshingEditorContext, privacy: .public)")
        if viewModel.selectedArtifact != nil {
            viewModel.sendMessage()
            return
        }
        let input = viewModel.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        switch automaticComposerIntent(input, hasEditorContext: vscodeIntegration.context != nil) {
        case .explicitEdit:
            guard viewModel.isModelAvailable else {
                viewModel.errorMessage = "The local model is unavailable. Editing cannot proceed."
                return
            }
            guard !isRefreshingEditorContext else { viewModel.errorMessage = "VS Code context is still refreshing. Try again."; return }
            editVSCodeSelection(target: vscodeIntegration.context)
            return
        case .readOnlyEditor:
            guard !isRefreshingEditorContext else { viewModel.errorMessage = "VS Code context is still refreshing. Try again."; return }
            Task { @MainActor in
                // Read-only analysis always follows the current editor. A cached context is
                // only a UI attachment; passing it as a target turns an empty document
                // selection into a strict (and invalid) range request.
                do { viewModel.sendMessage(editorContext: try await vscodeIntegration.requestFreshContext()) }
                catch { viewModel.errorMessage = error.localizedDescription }
            }
            return
        case .ordinary: break
        }
        guard editorContextAttached else { viewModel.sendMessage(); return }
        guard !isRefreshingEditorContext else { Self.sendLogger.info("submit blocked refreshing=true"); return }
        guard let attachedIdentity = editorContextIdentity, let current = vscodeIntegration.context,
              attachedIdentity == editorIdentity(current) else {
            Self.sendLogger.error("submit identity validation failed attachedPresent=\(self.editorContextIdentity != nil, privacy: .public) currentPresent=\(self.vscodeIntegration.context != nil, privacy: .public)")
            viewModel.errorMessage = "The VS Code document or selection changed. Remove and attach the current context again."
            return
        }
        Self.sendLogger.info("submit identity validated")
        Self.sendLogger.info("send lock acquired; entering ChatViewModel.sendMessage")
        viewModel.sendMessage(editorContext: current)
        Self.sendLogger.info("send lock released")
    }

    private func editVSCodeSelection(target: VSCodeContext? = nil) {
        let instruction = viewModel.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty else { viewModel.errorMessage = "Describe the requested selection change first."; return }
        guard !isEditingSelection else { return }
        isEditingSelection = true
        editProgressText = "Retrieving VS Code context…"
        viewModel.appendPersistedMessage(ChatMessage(content: instruction, isUser: true))
        viewModel.prompt = ""
        Task { @MainActor in
            defer { isEditingSelection = false; editProgressText = nil }
            do {
                // Metadata is intentionally content-free. Always re-read the live editor before editing.
                let context = try await vscodeIntegration.requestFreshContext()
                guard context.hasSelection,
                      let uri = context.documentURI, URL(string: uri)?.scheme == "file",
                      let version = context.documentVersion,
                      let sl = context.selectionStartLine, let sc = context.selectionStartCharacter,
                      let el = context.selectionEndLine, let ec = context.selectionEndCharacter,
                      let language = context.language else { throw NSError(domain: "CAUCO AI Edit", code: 3, userInfo: [NSLocalizedDescriptionKey: "Select a nonempty source region in a file-backed VS Code document."]) }
                guard settings.vscodeEditPermission != .readOnly else { throw NSError(domain: "CAUCO AI Edit", code: 6, userInfo: [NSLocalizedDescriptionKey: "VS Code editing is disabled by the Read only permission."]) }
                guard settings.vscodeEditPermission != .allowWorkspaceEdits || workspaceAuthorizationMatches(context: context, authorizedRoot: settings.authorizedVSCodeWorkspaceRoot) else { throw NSError(domain: "CAUCO AI Edit", code: 7, userInfo: [NSLocalizedDescriptionKey: "This VS Code file is outside the authorized workspace."]) }
                editProgressText = "Generating replacement…"
                let hash = SHA256.hash(data: Data(context.selection.utf8)).map { String(format: "%02x", $0) }.joined()
                let prompt = """
                Replace only the selected source region. Return only replacement source text, with no Markdown fences or commentary. Preserve syntax and intent. Language: \(language).
                User instruction: \(instruction)
                Selected source:
                \(context.selection)
                Bounded surrounding document context:
                \(String(context.document.prefix(12_000)))
                """
                let result = try await sessionManager.generateRegionReplacement(for: viewModel.conversationID, prompt: prompt)
                guard result.replacementText.utf8.count <= 200_000 else { throw NSError(domain: "CAUCO AI Edit", code: 1, userInfo: [NSLocalizedDescriptionKey: "The proposed replacement is too large."]) }
                guard result.replacementText != context.selection || instruction.range(of: #"(?i)\b(delete|remove|elimina|borrar|borra)\b"#, options: .regularExpression) != nil else { throw NSError(domain: "CAUCO AI Edit", code: 2, userInfo: [NSLocalizedDescriptionKey: "The proposed replacement does not change the selected text."]) }
                editProgressText = "Waiting for approval in VS Code"
                let outcome = await vscodeIntegration.proposeEdit(conversationID: viewModel.conversationID, uri: uri, version: version, startLine: sl, startCharacter: sc, endLine: el, endCharacter: ec, originalHash: hash, replacement: result.replacementText, permission: settings.vscodeEditPermission, authorizedWorkspaceRoot: settings.authorizedVSCodeWorkspaceRoot, freshWorkspaceRoot: context.workspaceRoot)
                switch outcome {
                case .accepted:
                    let filename = URL(string: uri)?.lastPathComponent ?? context.filePath ?? "selected file"
                    let region = "L\(sl + 1):\(sc + 1)–L\(el + 1):\(ec + 1)"
                    let before = context.selection.replacingOccurrences(of: "\n", with: " ↵ ")
                    let after = result.replacementText.replacingOccurrences(of: "\n", with: " ↵ ")
                    viewModel.appendPersistedMessage(ChatMessage(content: "Edit applied successfully\n\nFile: \(filename)\nRegion: \(region)\n\nBefore: `\(before)`\nAfter: `\(after)`\n\nStatus: Accepted and applied in VS Code.", isUser: false))
                case .rejected(let reason): viewModel.appendPersistedMessage(ChatMessage(content: "Edit rejected in VS Code: \(reason)", isUser: false)); viewModel.prompt = instruction
                case .cancelled: viewModel.appendPersistedMessage(ChatMessage(content: "Edit cancelled. No changes were applied.", isUser: false)); viewModel.prompt = instruction
                case .stale(let reason): viewModel.appendPersistedMessage(ChatMessage(content: "Edit became stale: \(reason)", isUser: false)); viewModel.prompt = instruction
                case .timedOut: viewModel.appendPersistedMessage(ChatMessage(content: "Edit timed out while waiting for VS Code approval. VS Code was asked to release the pending proposal; the final document state was not confirmed.", isUser: false)); viewModel.prompt = instruction
                case .failed(let reason): viewModel.appendPersistedMessage(ChatMessage(content: "Edit failed: \(reason)\nNo changes were applied.", isUser: false)); viewModel.prompt = instruction
                }
            } catch {
                viewModel.prompt = instruction
                viewModel.errorMessage = error.localizedDescription
            }
        }
    }

    private func editorIdentity(_ context: VSCodeContext) -> String {
        "\(context.workspaceRoot)|\(context.filePath ?? "(untitled)")|\(context.hasSelection ? "selection" : "document")"
    }

    private func cancelEditorMode() {
        vscodeIntegration.cancelPendingProposal()
        editorContextAttached = false
        editorContextIdentity = nil
        editingContext = nil
        composerMode = .normal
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
                if let context = vscodeIntegration.context {
                    let filename = context.filePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "VS Code"
                    Text("VS Code · \(filename) · \(context.hasSelection ? "selection" : "document")")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Picker("VS Code editing", selection: Binding(get: { settings.vscodeEditPermission }, set: { newValue in
                    if newValue == .allowWorkspaceEdits, let context = vscodeIntegration.context, !context.workspaceRoot.isEmpty { settings.authorizedVSCodeWorkspaceRoot = canonicalWorkspaceRoot(context.workspaceRoot) }
                    else if newValue == .allowWorkspaceEdits { viewModel.errorMessage = "Connect VS Code to authorize a workspace."; return }
                    if newValue != .allowWorkspaceEdits { settings.authorizedVSCodeWorkspaceRoot = nil }
                    settings.vscodeEditPermission = newValue
                })) { ForEach(VSCodeEditPermission.allCases) { Text($0.label).tag($0) } }.pickerStyle(.menu).font(.caption2).labelsHidden().help("VS Code editing permission")
                if let artifact = viewModel.selectedArtifact {
                    HStack { Image(systemName: "pencil.and.outline"); Text("Revising \(artifact.displayFilename)").font(.caption); Spacer(); Button("Cancel") { viewModel.clearSelectedArtifact() }.buttonStyle(.borderless) }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Selected artifact \(artifact.displayFilename) for revision")
                }
                if !viewModel.pendingAttachments.isEmpty { attachmentLabels(viewModel.pendingAttachments, removable: true) }
                if editorContextAttached, let context = vscodeIntegration.context {
                    HStack {
                        Image(systemName: context.hasSelection ? "text.quote" : "doc.text")
                        Text("VS Code · \(context.filePath?.split(separator: "/").last.map(String.init) ?? "untitled") · \(context.language ?? "unknown")").font(.caption).lineLimit(1)
                        Spacer(); Text(context.hasSelection ? "selection" : "document").font(.caption2).foregroundStyle(.secondary)
                        Button { vscodeIntegration.cancelPendingProposal(); editorContextAttached = false; editorContextIdentity = nil } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).help("Remove VS Code context")
                    }.padding(8).background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                }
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
                    submitMessage()
                }

                HStack {
                    Button { showingFileImporter = true } label: {
                        Image(systemName: "paperclip")
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isGenerating)
                    .help("Attach files")
                    if vscodeIntegration.context != nil { Text("⌘↩ uses the current VS Code context").font(.caption2).foregroundStyle(.secondary) }
                    if composerMode == .editSelection, let context = vscodeIntegration.context {
                        Label("Editing \(URL(fileURLWithPath: context.filePath ?? "selection").lastPathComponent)", systemImage: "pencil.and.outline").font(.caption)
                        Button("Cancel") { cancelEditorMode() }.buttonStyle(.borderless)
                    }
                    Spacer()

                    Button {
                        submitMessage()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 30))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(
                        viewModel.isGenerating || isEditingSelection ||
                        !composerEditSubmissionIsEnabled(mode: composerMode, modelAvailable: viewModel.isModelAvailable) ||
                        viewModel.prompt.trimmingCharacters(
                            in: .whitespacesAndNewlines
                        ).isEmpty
                    )
                    .help("Send message (Command + Return)")
                    if isEditingSelection { ProgressView().controlSize(.small).help("Editing selected VS Code source") }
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

            contextIndicator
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
        .fileImporter(isPresented: $showingProjectImporter, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { viewModel.openProjectFolder(url) }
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
        .onChange(of: vscodeIntegration.context) { _, context in
            if context == nil { cancelEditorMode() }
            else if editorContextAttached { editorContextIdentity = context.map(editorIdentity) }
        }
    }

    private var vscodePopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("VS Code", systemImage: "curlybraces.square").font(.headline)
            Label(vscodeIntegration.status, systemImage: vscodeIntegration.context == nil ? "circle" : "checkmark.circle.fill")
                .foregroundStyle(vscodeIntegration.context == nil ? Color.secondary : Color.green)
            if let context = vscodeIntegration.context {
                VStack(alignment: .leading, spacing: 4) {
                    Text(context.workspaceName).font(.caption).fontWeight(.semibold)
                    Text(context.filePath ?? "No active file").font(.caption).foregroundStyle(.secondary)
                    Text(context.language ?? "Unknown language").font(.caption2).foregroundStyle(.secondary)
                }
            }
            HStack {
                if vscodeIntegration.context == nil { Button("Connect") { vscodeIntegration.connectAutomatically() } }
                else { Button("Disconnect", role: .destructive) { vscodeIntegration.stop() } }
                Button("Refresh context") { refreshVSCodeContext() }.disabled(vscodeIntegration.context == nil || isRefreshingEditorContext)
            }
            Button("Open VS Code") { vscodeIntegration.connectAutomatically() }
            DisclosureGroup("Advanced pairing") {
                if !vscodeIntegration.pairingCode.isEmpty {
                    HStack { Text(vscodeIntegration.pairingCode).font(.caption2).textSelection(.enabled); Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(vscodeIntegration.pairingCode, forType: .string) }.buttonStyle(.borderless) }
                } else { Text("Pairing details appear when a connection is started.").font(.caption2).foregroundStyle(.secondary) }
            }
        }.padding(16).frame(width: 300)
    }

    private func attachVSCodeContext() {
        guard !isRefreshingEditorContext else { return }
        isRefreshingEditorContext = true
        Task { @MainActor in
            defer { isRefreshingEditorContext = false }
            do {
                let fresh = try await vscodeIntegration.requestFreshContext()
                editorContextAttached = true
                composerMode = .readOnlyEditor
                editingContext = nil
                editorContextIdentity = editorIdentity(fresh)
            } catch {
                viewModel.errorMessage = error.localizedDescription
            }
        }
    }

    private func refreshVSCodeContext() {
        guard !isRefreshingEditorContext else { return }
        isRefreshingEditorContext = true
        Task { @MainActor in
            defer { isRefreshingEditorContext = false }
            do {
                _ = try await vscodeIntegration.requestFreshContext()
            } catch {
                viewModel.errorMessage = error.localizedDescription
            }
        }
    }

    private var contextIndicator: some View {
        Group {
            if let text = viewModel.contextUsageText {
                let values = text.split(separator: "/").compactMap({ Int($0.filter(\.isNumber)) })
                if values.count == 2 {
                let fraction = min(1, Double(values[0]) / Double(max(1, values[1])))
                ProgressView(value: fraction)
                    .frame(width: 110)
                    .tint(fraction > 0.9 ? .orange : .accentColor)
                    .help("Context usage: \(values[0]) of \(values[1]) tokens")
                    .accessibilityLabel("Context usage \(values[0]) of \(values[1]) tokens")
                }
            }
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
