import AppKit

/// Converts Foundation's Markdown intents into native TextKit paragraphs. Only
/// explicitly selected attributes reach the view, never HTML or image attachments.
enum MarkdownPreview {
    static func isMarkdown(_ path: String) -> Bool {
        ["md", "markdown", "mdown", "mkd", "mdx"].contains((path as NSString).pathExtension.lowercased())
    }

    @MainActor
    static func render(_ markdown: String) -> NSAttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible)
        guard let document = try? AttributedString(markdown: source(markdown), options: options) else {
            return NSAttributedString(string: markdown, attributes: [.font: NSFont.systemFont(ofSize: 16),
                                                                    .foregroundColor: NSColor.labelColor])
        }
        var renderer = Renderer()
        for run in document.runs {
            renderer.append(String(document[run.range].characters), run: run)
        }
        renderer.endParagraph()
        return renderer.output
    }

    /// Indent YAML front matter as literal code, including its delimiters.
    private static func source(_ markdown: String) -> String {
        let text = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        guard text.hasPrefix("---\n") else { return text }
        let lines = text + "\n"
        guard let end = lines.range(of: "\n---\n") else { return text }
        let header = lines[..<end.upperBound].dropLast()
        return "    " + header.replacingOccurrences(of: "\n", with: "\n    ") + "\n\n" + lines[end.upperBound...]
    }

    @MainActor
    private struct Renderer {
        let output = NSMutableAttributedString()
        private var previous: PresentationIntent?
        private var paragraph = NSMutableParagraphStyle()
        private var size: CGFloat = 16
        private var weight: NSFont.Weight = .regular
        private var color = NSColor.labelColor
        private var code = false
        private var softBreak = false
        private var endsInCJK = false
        private var markedItems: Set<Int> = []
        private var tableID: Int?
        private var table = NSTextTable()
        private var rowID: Int?
        private var tableRow = 0
        private var nextColumn = 0

        mutating func append(_ value: String, run: AttributedString.Runs.Run) {
            let inline = run.inlinePresentationIntent ?? []
            guard !inline.contains(.inlineHTML), !inline.contains(.blockHTML) else { return }
            var text = value
            if previous != run.presentationIntent || output.length == 0 {
                startParagraph(run.presentationIntent?.components ?? [], text: &text)
                previous = run.presentationIntent
                softBreak = false
            }

            // A source line break between CJK characters isn't a word boundary.
            if inline.contains(.softBreak) {
                softBreak = true
                return
            }
            if softBreak && !(endsInCJK && Self.isCJK(text.unicodeScalars.first)) {
                output.append(NSAttributedString(string: " ", attributes: [
                    .font: NSFont.systemFont(ofSize: size), .paragraphStyle: paragraph
                ]))
            }
            softBreak = false
            endsInCJK = Self.isCJK(text.unicodeScalars.last)
            if code, text.hasSuffix("\n") { text.removeLast() }
            if inline.contains(.lineBreak) { text = "\u{2028}" }
            if run.imageURL != nil, text == "\u{FFFC}" { text = "图片" }

            let bold = inline.contains(.stronglyEmphasized)
            var font = code || inline.contains(.code)
                ? NSFont.monospacedSystemFont(ofSize: size - 1, weight: bold ? .bold : weight)
                : NSFont.systemFont(ofSize: size, weight: bold ? .bold : weight)
            if inline.contains(.emphasized) {
                font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            }
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: color, .paragraphStyle: paragraph
            ]
            if inline.contains(.code) { attributes[.backgroundColor] = NSColor.quaternaryLabelColor }
            if inline.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let url = run.link, let scheme = url.scheme?.lowercased(),
               scheme == "mailto" || (["http", "https"].contains(scheme) && url.host?.isEmpty == false) {
                attributes[.link] = url
                attributes[.foregroundColor] = NSColor.linkColor
            }
            output.append(NSAttributedString(string: text, attributes: attributes))
        }

        private static func isCJK(_ scalar: Unicode.Scalar?) -> Bool {
            guard let scalar else { return false }
            return switch scalar.value {
            case 0x2E80...0x9FFF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFF00...0xFF60, 0x20000...0x3FFFD: true
            default: false
            }
        }

        mutating func endParagraph(before components: [PresentationIntent.IntentType]? = nil) {
            if output.length > 0, components != nil || rowID != nil {
                output.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: paragraph]))
            }
            // TextKit paints the code background through the block's margin.
            // A short unstyled line keeps adjacent shaded blocks separate.
            if code, let components, components.contains(where: {
                switch $0.kind {
                case .table, .codeBlock: true
                default: false
                }
            }) {
                let gap = NSMutableParagraphStyle()
                gap.minimumLineHeight = 8
                gap.maximumLineHeight = 8
                output.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: gap]))
            }
            if let rowID, components?.contains(where: { $0.identity == rowID }) != true {
                fillEmptyCells(until: table.numberOfColumns)
                self.rowID = nil
                nextColumn = 0
            }
        }

        private mutating func startParagraph(_ components: [PresentationIntent.IntentType], text: inout String) {
            endParagraph(before: components)
            paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 4
            paragraph.paragraphSpacing = 10
            size = 16
            weight = .regular
            color = .labelColor
            code = false
            var prefix = ""
            var ordered = false
            var alignments: [PresentationIntent.TableColumn] = []

            // Containers are innermost first. Apply the outer styles first and
            // keep a hanging indent for wrapped lines in lists and quotations.
            for component in components.reversed() {
                switch component.kind {
                case .header(let level):
                    size = [28, 23, 20, 18, 17, 16][min(6, max(1, level)) - 1]
                    weight = .semibold
                    paragraph.paragraphSpacingBefore = output.length == 0 ? 0 : 12
                case .blockQuote:
                    prefix += "▎ "
                    color = .secondaryLabelColor
                case .orderedList:
                    ordered = true
                case .unorderedList:
                    ordered = false
                case .listItem(let ordinal):
                    paragraph.paragraphSpacing = 5
                    if markedItems.insert(component.identity).inserted {
                        if text.hasPrefix("[ ] ") || text.hasPrefix("[x] ") || text.hasPrefix("[X] ") {
                            prefix += text.hasPrefix("[ ] ") ? "☐  " : "☑  "
                            text.removeFirst(4)
                        } else {
                            prefix += ordered ? "\(ordinal).  " : "•  "
                        }
                    } else {
                        paragraph.firstLineHeadIndent += 20
                    }
                case .codeBlock:
                    code = true
                    size = 15
                    paragraph.lineSpacing = 2
                    paragraph.paragraphSpacing = 0
                    let block = NSTextBlock()
                    block.setContentWidth(100, type: .percentage)
                    block.backgroundColor = .quaternaryLabelColor
                    block.setWidth(10, type: .absolute, for: .padding)
                    block.setWidth(5, type: .absolute, for: .margin)
                    paragraph.textBlocks = [block]
                case .thematicBreak:
                    color = .separatorColor
                    paragraph.alignment = .center
                    text = "━━━━━━━━━━━━"
                case .table(let columns):
                    alignments = columns
                    if tableID != component.identity {
                        tableID = component.identity
                        table = NSTextTable()
                        table.numberOfColumns = columns.count
                        table.collapsesBorders = true
                        table.setContentWidth(100, type: .percentage)
                    }
                case .tableHeaderRow:
                    rowID = component.identity
                    tableRow = 0
                    weight = .semibold
                case .tableRow(let index):
                    rowID = component.identity
                    tableRow = index
                case .tableCell(let column):
                    size = 15
                    fillEmptyCells(until: column)
                    paragraph = tableCell(column: column)
                    nextColumn = column + 1
                    if alignments.indices.contains(column) {
                        switch alignments[column].alignment {
                        case .center: paragraph.alignment = .center
                        case .right: paragraph.alignment = .right
                        default: break
                        }
                    }
                default:
                    break
                }
            }
            paragraph.headIndent = paragraph.firstLineHeadIndent
            if !prefix.isEmpty {
                let markerFont = NSFont.systemFont(ofSize: 16, weight: .medium)
                paragraph.headIndent += (prefix as NSString).size(withAttributes: [.font: markerFont]).width
                output.append(NSAttributedString(string: prefix, attributes: [
                    .paragraphStyle: paragraph, .font: markerFont, .foregroundColor: NSColor.secondaryLabelColor
                ]))
            }
        }

        // Foundation omits empty cells. TextKit needs one paragraph per cell
        // or whole rows shift when an empty cell starts or ends a row.
        private mutating func fillEmptyCells(until column: Int) {
            while nextColumn < column {
                output.append(NSAttributedString(string: "\n", attributes: [
                    .paragraphStyle: tableCell(column: nextColumn)
                ]))
                nextColumn += 1
            }
        }

        private func tableCell(column: Int) -> NSMutableParagraphStyle {
            let cell = NSTextTableBlock(table: table, startingRow: tableRow, rowSpan: 1,
                                        startingColumn: column, columnSpan: 1)
            cell.setWidth(7, type: .absolute, for: .padding)
            cell.setWidth(0.5, type: .absolute, for: .border)
            cell.setBorderColor(.separatorColor)
            if tableRow == 0 { cell.backgroundColor = .quaternaryLabelColor }
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 2
            style.textBlocks = [cell]
            return style
        }
    }
}
