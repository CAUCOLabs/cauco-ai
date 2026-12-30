# CAUCO AI v0.2.0 Developer Preview

CAUCO AI v0.2.0 is a source-based Developer Preview for a local-first macOS AI workspace.

## Highlights

- Explicit cross-conversation historical retrieval for bringing prior conversation context into the current workflow.
- Conversation organization into projects for a more structured workspace.
- Automatic VS Code synchronization of the active editor and selection, including unsaved editor content.
- Controlled selection editing with explicit approval or direct application within an authorized workspace.
- Persistent workspace editing permissions across conversations within the authorized workspace.
- Official CAUCO AI Connect 0.1.0 availability on the [Visual Studio Marketplace](https://marketplace.visualstudio.com/items?itemName=CAUCOLabs.cauco-ai-connect).
- Local-first privacy through on-device processing and authenticated loopback communication with VS Code.

## Limitations

- This is a source-based Developer Preview.
- No notarized DMG or signed distribution installer is included.
- Automatic reconnection is implemented but has not been manually validated for this release.
- Editing is limited to selected regions within the configured authorization policy; autonomous multi-file editing is not supported.
- File saving remains controlled by VS Code.
