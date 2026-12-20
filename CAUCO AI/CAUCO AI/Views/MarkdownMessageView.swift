import SwiftUI
import Markdown
import AppKit
import HighlightSwift

struct MarkdownMessageView: View {
    let content: String

    private var document: Markdown.Document {
        Markdown.Document(parsing: content)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(
                Array(document.children.enumerated()),
                id: \.offset
            ) { _, node in
                if let block = node as? CodeBlock {
                    CodeBlockView(
                        language: block.language ?? "Plain text",
                        code: block.code
                    )
                } else if let heading = node as? Markdown.Heading {
                    Text(formattedText(heading.plainText))
                        .font(headingFont(heading.level))
                        .fontWeight(.semibold)
                        .textSelection(.enabled)
                        .frame(
                            maxWidth: .infinity,
                            alignment: .leading
                        )
                        .padding(.top, 4)
                } else {
                    Text(formattedText(node.format()))
                        .textSelection(.enabled)
                        .frame(
                            maxWidth: .infinity,
                            alignment: .leading
                        )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1:
            return .system(size: 26)
        case 2:
            return .system(size: 22)
        case 3:
            return .system(size: 19)
        case 4:
            return .system(size: 17)
        case 5:
            return .system(size: 15)
        default:
            return .system(size: 13)
        }
    }

    private func formattedText(
        _ text: String
    ) -> AttributedString {
        (try? AttributedString(
            markdown: text,
            options: .init(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        )) ?? AttributedString(text)
    }
}

private struct CodeBlockView: View {
    let language: String
    let code: String

    @Environment(\.colorScheme) private var colorScheme
    @State private var highlight = Highlight()
    @State private var highlightedCode: AttributedString?

    private struct HighlightInput: Equatable {
        let code: String
        let language: String
        let isDark: Bool
    }

    private var highlightInput: HighlightInput {
        HighlightInput(
            code: code,
            language: language,
            isDark: colorScheme == .dark
        )
    }

    private var displayedCode: AttributedString {
        if let highlightedCode,
           String(highlightedCode.characters) == code {
            return highlightedCode
        }

        return AttributedString(code)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(
                        code,
                        forType: .string
                    )
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .help("Copy code")
            }
            .padding(12)
            .background(Color.secondary.opacity(0.10))

            Divider()

            ScrollView(.horizontal) {
                Text(displayedCode)
                    .font(.system(size: 13, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(14)
                    .task(id: highlightInput) {
                        let input = highlightInput

                        do {
                            try await Task.sleep(
                                nanoseconds: 100_000_000
                            )

                            guard !Task.isCancelled else {
                                return
                            }

                            let result = try await highlight.attributedText(
                                input.code,
                                language: input.language.lowercased(),
                                colors: input.isDark
                                    ? .dark(.github)
                                    : .light(.github)
                            )

                            guard !Task.isCancelled else {
                                return
                            }

                            var restoredResult = result
                            let resultText = String(result.characters)

                            if resultText + "\n" == input.code {
                                restoredResult.append(
                                    AttributedString("\n")
                                )
                            }

                            highlightedCode = restoredResult
                        } catch {
                            guard !Task.isCancelled else {
                                return
                            }

                            highlightedCode = nil
                        }
                    }
            }
        }
        .background(Color.secondary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.secondary.opacity(0.2))
        }
    }
}
