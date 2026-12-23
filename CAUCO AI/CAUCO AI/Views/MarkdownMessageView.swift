import SwiftUI
import Markdown
import AppKit
import HighlightSwift

struct MarkdownMessageView: View {
    let content: String
    var textSize: Double = 15

    private var document: Markdown.Document {
        Markdown.Document(parsing: MarkdownNormalizer.normalize(content))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(content, forType: .string)
                } label: {
                    Label("Copy response", systemImage: "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Copy complete response")
            }
            ForEach(
                Array(document.children.enumerated()),
                id: \.offset
            ) { _, node in
                if let block = node as? CodeBlock {
                    CodeBlockView(
                        language: block.language ?? "Plain text",
                        code: block.code,
                        textSize: textSize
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
                        .padding(.top, 6)
                } else if let table = node as? Markdown.Table {
                    MarkdownTableView(table: table, textSize: textSize)
                } else if let list = node as? Markdown.UnorderedList {
                    MarkdownListView(items: Array(list.children).compactMap { $0 as? Markdown.ListItem }, ordered: false, startIndex: 1, textSize: textSize)
                } else if let list = node as? Markdown.OrderedList {
                    MarkdownListView(items: Array(list.children).compactMap { $0 as? Markdown.ListItem }, ordered: true, startIndex: list.startIndex, textSize: textSize)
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
            return .system(size: textSize * 1.75)
        case 2:
            return .system(size: textSize * 1.5)
        case 3:
            return .system(size: textSize * 1.3)
        case 4:
            return .system(size: textSize * 1.15)
        case 5:
            return .system(size: textSize)
        default:
            return .system(size: textSize * 0.9)
        }
    }

    private func formattedText(
        _ text: String
    ) -> AttributedString {
        (try? AttributedString(
            markdown: text,
            options: .init(
                interpretedSyntax: .full
            )
        )) ?? AttributedString(text)
    }
}

private struct MarkdownListView: View {
    let items: [Markdown.ListItem]
    let ordered: Bool
    let startIndex: UInt
    var depth = 0
    let textSize: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .top, spacing: 8) {
                    Text(ordered ? "\(startIndex + UInt(index))." : "•")
                        .frame(width: ordered ? 24 : 14, alignment: .trailing)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(item.children.enumerated()), id: \.offset) { _, child in
                            if let nested = child as? Markdown.UnorderedList {
                                MarkdownListView(items: Array(nested.children).compactMap { $0 as? Markdown.ListItem }, ordered: false, startIndex: 1, depth: depth + 1, textSize: textSize)
                            } else if let nested = child as? Markdown.OrderedList {
                                MarkdownListView(items: Array(nested.children).compactMap { $0 as? Markdown.ListItem }, ordered: true, startIndex: nested.startIndex, depth: depth + 1, textSize: textSize)
                            } else {
                                Text(markdownAttributed(child.format()))
                                    .font(.system(size: textSize))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                .padding(.leading, CGFloat(depth) * 18)
            }
        }
    }
}

private func markdownAttributed(_ text: String) -> AttributedString {
    let normalized = MarkdownNormalizer.normalizeInlineHTML(text)
    return (try? AttributedString(markdown: normalized, options: .init(interpretedSyntax: .full))) ?? AttributedString(normalized)
}

private struct MarkdownTableView: View {
    let table: Markdown.Table
    let textSize: Double

    private var header: [Markdown.Table.Cell] { Array(table.head.cells) }
    private var rows: [[Markdown.Table.Cell]] { table.body.rows.map { Array($0.cells) } }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                row(header, isHeader: true)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, cells in
                    row(cells, isHeader: false)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.secondary.opacity(0.25))
            }
        }
    }

    @ViewBuilder
    private func row(_ cells: [Markdown.Table.Cell], isHeader: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(cells.enumerated()), id: \.offset) { index, cell in
                Text(inline(cell.plainText))
                    .font(.system(size: textSize, weight: isHeader ? .bold : .regular))
                    .multilineTextAlignment(alignment(for: index))
                    .frame(minWidth: 110, idealWidth: 150, maxWidth: 280, alignment: alignment(for: index) == .leading ? .leading : .center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(isHeader ? Color.secondary.opacity(0.12) : Color.clear)
                    .overlay(alignment: .trailing) { Divider() }
            }
        }
        .overlay(alignment: .bottom) { Divider() }
    }

    private func alignment(for index: Int) -> TextAlignment {
        guard index < table.columnAlignments.count,
              let value = table.columnAlignments[index] else { return .leading }
        switch value {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }

    private func inline(_ text: String) -> AttributedString {
        let normalized = MarkdownNormalizer.normalizeInlineHTML(text)
        return (try? AttributedString(markdown: normalized, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(normalized)
    }
}

private struct CodeBlockView: View {
    let language: String
    let code: String
    let textSize: Double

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
                    .font(.system(size: max(11, textSize * 0.87), design: .monospaced))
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
