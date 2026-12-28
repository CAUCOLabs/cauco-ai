# CAUCO AI Architecture

CAUCO AI is a native macOS Swift/SwiftUI application that uses Apple Foundation Models for local assistant sessions. The current repository is a developer preview; roadmap items are not architectural guarantees or implemented features.

## Main components

- `ContentView` and the SwiftUI views provide the desktop interface, conversation controls, attachment handling, artifact cards, preview, export, and VS Code connection controls.
- `FoundationModelSessionManager` owns `LanguageModelSession` instances per conversation, applies system and user instructions, measures context, reduces history when needed, and streams model responses.
- `NativeToolRegistry` registers the calculator, document, source-file, and tabular generation tools for a session.
- `DocumentGenerationTool` validates structured document arguments and delegates rendering to `DocumentGenerationService`. The service writes local CSV/TSV, PDF, text, Markdown, HTML, XML, RTF, JSON, and ZIP artifacts with format-specific validation.
- `GeneratedArtifactRegistry` tracks artifacts per conversation and per turn. `GeneratedArtifactContentRecovery` restricts recovery and revision to supported textual formats and authorized artifact locations.
- `ConversationRepository` and `ConversationPersistence` use SwiftData with CloudKit disabled. Conversation messages, metadata, and Foundation Models transcript data are explicitly saved locally.
- `DocumentIndexService` stores project and attachment fragments in a local SQLite database using FTS5 and searches bounded chunks for relevant context.
- `LocalProjectWorkspace` manages a user-selected project root, security-scoped bookmark restoration, safe relative paths, file exclusions, and traversal limits.
- `VSCodeIntegrationService` runs an authenticated loopback Network connection and exchanges newline-delimited JSON context messages with the companion extension in `vscode-extension/`.

## Local inference flow

1. A conversation obtains or restores a session identified by its conversation ID.
2. The session is created with Apple Foundation Models and the registered native tools.
3. The manager measures prompt and transcript tokens, reserves generation capacity, and bounds or reduces history when necessary.
4. The prompt is streamed through `LanguageModelSession`.
5. Tool calls are validated and executed locally. Generated artifacts are registered with the conversation and surfaced in the UI.

The application checks the host model's availability. It does not provide a fallback cloud inference service.

## Conversation persistence

SwiftData stores conversations and ordered messages in a local model container with CloudKit disabled. Message metadata can include attachments, tool executions, and generated-artifact records. The Foundation Models transcript is encoded and stored with the conversation so a session can be restored. Explicit repository saves are used; callers do not rely on autosave.

## Artifacts and revision

Document and source tools validate filenames, shapes, content, and format-specific constraints before writing. PDF generation uses a local Core Graphics/Core Text renderer and validates the resulting PDF with PDFKit. Source generation applies strict Python or TypeScript checks when the required local tooling is available. Revision is limited to formats supported by `GeneratedArtifactContentRecovery`; generated source should still be reviewed before use.

## Local project indexing

The project workspace is selected by the user. Files are walked below the authorized root, with symlinks, common secret names, binary extensions, excluded directories, oversized files, and traversal limits handled explicitly. Readable files are converted to attachments, split into bounded chunks, and indexed in SQLite FTS5. Retrieval is scoped to the conversation or project identifier and is subject to the context budget.

## VS Code integration

The app starts a loopback listener and creates a per-session token. The extension connects to `127.0.0.1` using the endpoint and token supplied by the app. Requests and responses are newline-delimited JSON. The extension sends the active document, selection, language, file path, and workspace metadata after authentication. Messages are size-bounded and invalid tokens or malformed messages are rejected. The repository currently contains the extension source, not a published packaged extension.

## Context and security limits

Foundation Models impose a host-provided context size. CAUCO AI measures prompt and transcript tokens, reserves generation capacity, and may reduce transcript history to fit. This bounds context; it does not guarantee model accuracy or preserve every historical detail.

The App Sandbox, user-selected file access, root/path checks, secret-name exclusions, byte/file limits, local-only VS Code endpoint, session tokens, artifact authorization, and static-only source validation are current controls. They reduce risk but do not make untrusted documents, model output, generated code, credentials, or local storage safe by default.
