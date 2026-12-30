# CAUCO AI Connect

Connect VS Code to the native CAUCO AI macOS application over authenticated
loopback communication. No external server or cloud account is used.

## Requirements

- macOS and VS Code 1.80 or newer
- The native CAUCO AI macOS application

The native application is currently distributed as a source-based Developer
Preview. This extension cannot operate by itself.

## Installation and pairing

Install the VSIX in VS Code, launch the native CAUCO AI app, and use its VS
Code pairing action. Approve the `vscode://CAUCOLabs.cauco-ai-connect/connect`
request if VS Code asks. Pairing uses an authenticated loopback connection.

## Features

- Analyze the active document, including unsaved editor content, without a selection.
- Analyze the actual active selection when one exists.
- Request controlled selection edits with strict document, version, range and
  content validation.
- Choose read-only, ask-before-editing, or explicitly authorized workspace edits
  in the native application.

## Permissions and privacy

Read-only mode never modifies files. Ask-before-editing shows a native VS Code
diff and requires approval. Authorized workspace edits are limited to the
explicitly authorized workspace and preserve VS Code's undo and unsaved state.
The extension communicates only with the paired native app over IPv4 loopback;
it does not execute terminals, save files automatically, or provide unrestricted
filesystem access. Context is retrieved from the current editor on demand.

## Limitations

The native macOS app is required. Virtual documents, diff previews, output
channels and unsupported editor schemes are not eligible for editing. A fresh
pairing is required when the native app invalidates the pairing session.

## Transition from the development extension

The public extension ID is `CAUCOLabs.cauco-ai-connect`. The previous
development build used `undefined_publisher.cauco-local-context` and must not
remain active alongside this extension.

Before installing CAUCO AI Connect, disable or uninstall the old
`cauco-local-context` development extension from VS Code's Extensions view.
Then install CAUCO AI Connect and start pairing from the native CAUCO AI app.
The native app now opens the new `vscode://CAUCOLabs.cauco-ai-connect/connect`
authority. Do not keep both extensions enabled, because both can register URI
handlers and the old extension can receive an outdated pairing link.

The existing command IDs remain `cauco.connect` and `cauco.disconnect`.
