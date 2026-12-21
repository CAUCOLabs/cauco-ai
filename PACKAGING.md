# Local CAUCO AI distribution

Run the reproducible local packaging workflow from the repository root:

```bash
./scripts/package_release.sh
```

The script creates:

- `dist/CAUCO AI.app`
- `dist/CAUCO-AI-1.0.dmg`
- `dist/signature.txt`

To install locally, open the DMG in Finder and drag `CAUCO AI.app` to
`Applications`. The first launch may require the normal macOS user approval for
a locally signed or unsigned application. This workflow does not disable
Gatekeeper or SIP and does not claim notarization.

Runtime requirements are macOS 27.3 or later on Apple Silicon with the native
Foundation Models runtime available. The app uses the existing App Sandbox,
SwiftData local store, UserDefaults preferences, and bundled Markdown and
HighlightSwift resources. Existing conversation data is not modified by the
packaging workflow.
