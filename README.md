# CAUCO AI

**An open-source, local-first AI workspace for macOS.**

*Your AI. Your machine. Your data.*

CAUCO AI is a native macOS assistant powered by Apple Foundation Models. It brings on-device AI inference, document generation and developer tooling into a single desktop application, without requiring an external inference server or cloud API key.

**Status:** Developer Preview --- under active development.

[![Visual Studio Marketplace](https://img.shields.io/visual-studio-marketplace/v/CAUCOLabs.cauco-ai-connect?label=VS%20Code%20Marketplace)](https://marketplace.visualstudio.com/items?itemName=CAUCOLabs.cauco-ai-connect)

CAUCO AI Connect is officially available on the [Visual Studio Marketplace](https://marketplace.visualstudio.com/items?itemName=CAUCOLabs.cauco-ai-connect).

![CAUCO AI application overview](docs/screenshots/overview.png)

## Features

-   On-device AI inference through Apple Foundation Models.
-   Native Swift and SwiftUI interface with persistent conversations.
-   Downloadable documents and source files, with artifact preview and export.
-   Revision of supported text-based artifacts.
-   Static source code validation for Python and TypeScript, when the required local
    tools are available.
-   Local project indexing and context retrieval.
-   Authenticated VS Code integration for active documents, selections and unsaved
    editor content.

### Document generation

Generate downloadable files directly from a conversation and save them locally.

![PDF generation and export](docs/screenshots/document-generation.png)

### VS Code integration

Connect CAUCO AI to VS Code, attach an active document or selection, and ask questions about the source code without leaving your local development environment. The integration automatically synchronizes the active editor and selection, including unsaved editor content, for analysis in CAUCO AI. It also supports controlled selection editing: CAUCO AI proposes a validated change, and the user explicitly approves whether to apply it.

![VS Code editor context integration](docs/screenshots/vscode-integration.png)

## Download and VS Code installation

The current v0.2.0 Developer Preview native application is available as source code under the Apache License 2.0. A signed and notarized macOS DMG is planned for a future release once Developer ID signing and notarization are available.

Install CAUCO AI Connect from the VS Code Extensions panel by searching for **CAUCO AI Connect**, published by CAUCO Labs. You can also install it from the command line:

``` bash
code --install-extension CAUCOLabs.cauco-ai-connect
```

The extension requires a compatible native CAUCO AI v0.2.0 Developer Preview build from this current repository. The original v0.1.0 native application release predates this integration and is not compatible with CAUCO AI Connect.

## Requirements

-   A Mac compatible with Apple Intelligence and the Apple Foundation Models
    framework.
-   macOS 27.3 or later on Apple silicon, matching the current Xcode project
    deployment target.
-   Apple Intelligence enabled, with the on-device model available.
-   Xcode with an SDK that supports the macOS 27.3 deployment target, for building
    from source.
-   VS Code for optional editor integration.
-   CAUCO AI Connect for VS Code, installed from the [Visual Studio Marketplace](https://marketplace.visualstudio.com/items?itemName=CAUCOLabs.cauco-ai-connect).
-   Local Python and TypeScript tooling for their respective source validation
    features.

## Build from source

From the repository root, open the Xcode project:

``` bash
open "CAUCO AI/CAUCO AI.xcodeproj"
```

Select the **CAUCO AI** scheme, configure development signing if required, and
build and run the macOS application. The same Debug build can be started from
the command line:

``` bash
xcodebuild -project "CAUCO AI/CAUCO AI.xcodeproj" \\
  -scheme "CAUCO AI" -configuration Debug -sdk macosx build
```

The built application is placed in Xcode's DerivedData products directory. The
Developer Preview does not currently include a DMG; public binary distribution
will follow with Developer ID signing and notarization.

The companion VS Code extension source is located in `vscode-extension/`. After
installing CAUCO AI Connect, use CAUCO AI's VS Code connection control to start
pairing. The app supplies an authenticated loopback endpoint and session token;
the extension connects only to `127.0.0.1` and synchronizes the active document,
selection and workspace metadata after authentication. Workspace authorization is
required before edits can be applied, and edits are limited to an explicitly
authorized selection or workspace according to the permission chosen in CAUCO AI.

## Architecture

----------------------------------------------------------------------------------------------------
  Component                           Technology
----------------------------------- ----------------------------------------------------------------
  Desktop application                 Swift, SwiftUI

  Local inference                     Apple Foundation Models

  Project context                     SQLite FTS5 and bounded context retrieval

  Editor integration                  VS Code extension and authenticated loopback
                                      TCP communication

  Source validation                   Local static analysis and compiler tools
----------------------------------------------------------------------------------------------------

## Privacy and security

AI inference is designed to run on-device through Apple Foundation Models. CAUCO AI
does not require an external inference service or cloud API key for its local
assistant functionality. Conversations and generated artifacts are stored locally
using the app's local persistence and application-support directories. Project
access is user-selected, and editor context is exchanged through an authenticated
loopback connection.

Apple Foundation Models availability is controlled by macOS and Apple Intelligence
on the host Mac. The application cannot provide the model when that runtime is
unavailable.

Local processing is not a guarantee of absolute security. Review generated content and code before using it, and grant filesystem access only to projects you intend to work with.

## Known limitations

-   Local model accuracy varies, particularly for complex programming tasks and long
    documents.
-   The available model context limits how much source material can be processed at
    once.
-   Generated documents may omit requested content or contain factual and formatting
    errors.
-   Static validation does not establish runtime correctness or software safety.
-   VS Code editing is controlled and requires explicit workspace authorization and
    user approval for a proposed selection change.
-   Public distribution and compatibility across supported Mac configurations are
    still being prepared.

## Roadmap

-   Improved project context retrieval and long-running development workflows.
-   More reliable document generation and source code assistance.
-   Expanded image understanding and local integrations.
-   Improved release packaging, compatibility testing and documentation.

The directions above are planned improvements; the controlled VS Code editing
workflow described above is currently available.

## Contributing

Contributions from developers, researchers and designers interested in local-first AI, native macOS software, developer tooling and privacy-oriented architecture are welcome.

Open an issue to report a bug, propose an improvement or discuss a significant architectural change. Pull requests should be focused, explain their motivation and include relevant tests where applicable.

## License

CAUCO AI is licensed under the [Apache License 2.0](LICENSE).
