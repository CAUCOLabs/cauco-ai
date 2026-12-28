# Contributing to CAUCO AI

Thank you for helping improve CAUCO AI, a native macOS workspace built around local-first workflows.

## Development requirements

- Apple silicon Mac compatible with Apple Intelligence and Apple Foundation Models.
- macOS 27.3 or later.
- Xcode with an SDK that supports the project's macOS 27.3 deployment target.
- VS Code is optional and is only needed when working on the companion integration.
- Python 3 or TypeScript tooling is optional and is required only for the corresponding source-validation paths.

The project uses Swift, SwiftUI, SwiftData, Apple Foundation Models, SQLite FTS5, PDFKit/Core Text, Network framework, and Swift Package Manager dependencies resolved by the Xcode project.

## Build locally

From the repository root:

```bash
xcodebuild -project "CAUCO AI/CAUCO AI.xcodeproj" \
  -scheme "CAUCO AI" -configuration Debug -sdk macosx build
```

You can also open `CAUCO AI/CAUCO AI.xcodeproj` in Xcode, select the **CAUCO AI** scheme, configure development signing if needed, and run the macOS app.

## Run deterministic tests

```bash
xcodebuild -project "CAUCO AI/CAUCO AI.xcodeproj" \
  -scheme "CAUCO AI" -configuration Debug -sdk macosx test
```

For reproducible local diagnostics, use an explicit `-derivedDataPath` and, when needed, explicit Swift and Clang module-cache paths. Do not treat generated artifacts or local application data as source fixtures unless a test explicitly requires them.

## Issues and pull requests

Issues should include a concise description, reproduction steps, expected behavior, actual behavior, and relevant macOS/Xcode versions. Do not include secrets, private source, credentials, or unredacted personal data.

Pull requests should be focused and explain their motivation. Prefer small, verifiable changes accompanied by deterministic tests. Keep unrelated formatting or refactoring out of the same change. A useful pull request should describe the validation performed and any platform or Foundation Models availability assumptions.

Contributions are welcome in Swift and SwiftUI, Foundation Models integration, document and artifact workflows, VS Code integration, security hardening, testing, accessibility, and visual design. New behavior should distinguish implemented functionality from future or experimental work.
