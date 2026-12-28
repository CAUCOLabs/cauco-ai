# Security Policy

CAUCO AI is a developer preview. Security reports are welcome, especially reports involving local file access, artifact handling, project traversal, Foundation Models tool calls, or the VS Code integration.

## Responsible disclosure

Do not publish exploit details, credentials, private files, or a working proof of concept in a public issue. First ask the repository maintainers for a private reporting channel. This project does not currently publish a dedicated security email address or external disclosure portal, so do not invent or assume one.

If no private reporting channel is available, open a minimal public issue requesting secure coordination and do not include sensitive technical details. Include only the information needed for a maintainer to contact you through the repository's available collaboration channel.

Useful reports include the affected commit or release, macOS/Xcode version, reproduction steps, impact, and a minimal sanitized test case. Allow maintainers reasonable time to investigate before public disclosure.

## Current security boundaries

- The macOS application uses the App Sandbox and user-selected read/write file access. A selected project is accessed through a security-scoped bookmark.
- Project traversal stays below the selected root, skips symbolic links, excludes common secret names and binary files, and enforces file-count and byte limits. These checks are boundaries, not a guarantee that every file is safe to trust.
- Conversations and generated artifacts are stored locally through SwiftData, UserDefaults, and application-support directories. Local storage can still be read by users or other software with appropriate access to the machine.
- VS Code communication is restricted to the IPv4 loopback interface and uses a per-session token. Treat pairing tokens as credentials and do not share them.
- Editor context, project files, attachments, and generated content may contain untrusted instructions or sensitive data. Review what is attached to a conversation and never treat generated content as trusted code.
- Python and TypeScript validation is intended for static checks. Generated source is not treated as an application to run, and validation does not establish runtime safety.
- Apple Foundation Models availability and behavior are controlled by the host operating system and model runtime. Local inference does not guarantee absolute security or correctness.

## Safe handling

Use a test project with non-sensitive data when reproducing issues. Redact tokens, credentials, private source, personal information, and filesystem paths before sharing diagnostics. Review generated files before opening, executing, importing, or distributing them.
