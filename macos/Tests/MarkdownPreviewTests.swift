import AppKit
import Testing
@testable import Ghostty

@Suite
@MainActor
struct MarkdownPreviewTests {
    @Test func recognizesMarkdownExtensions() {
        for ext in ["md", "MARKDOWN", "mdown", "mkd", "MDX"] {
            #expect(MarkdownPreview.isMarkdown("/tmp/文档.\(ext)"))
        }
        #expect(!MarkdownPreview.isMarkdown("notes.md.txt"))
    }

    @Test func paragraphsAndInlineStyles() throws {
        let text = MarkdownPreview.render("""
        # 一级
        ## 二级

        中文
        换行

        two
        words

        > 引用

        3. 第三
        4. 第四

        - [x] 完成

        **bold** *italic* `inline`
        """)
        #expect(text.string.contains("中文换行\ntwo words"))
        #expect(text.string.contains("▎ 引用"))
        #expect(text.string.contains("3.  第三\n4.  第四"))
        #expect(text.string.contains("☑  完成"))
        func font(_ word: String) throws -> NSFont {
            let range = (text.string as NSString).range(of: word)
            try #require(range.location != NSNotFound)
            return try #require(text.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont)
        }
        let first = try font("一级")
        let second = try font("二级")
        let body = try font("中文")
        #expect(first.pointSize > second.pointSize && second.pointSize > body.pointSize)
        #expect(try font("bold").fontDescriptor.symbolicTraits.contains(.bold))
        #expect(try font("italic").fontDescriptor.symbolicTraits.contains(.italic))
        #expect(try font("inline").isFixedPitch)
    }

    @Test func yamlAndCodeRemainLiteral() {
        let text = MarkdownPreview.render("---\r\ntitle: *literal*\r\n---\r\n# Title\n\n```md\n# source\n```")
        #expect(text.string == "---\ntitle: *literal*\n---\nTitle\n# source")
        let style = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        #expect(style?.textBlocks.first?.contentWidth == 100)
    }

    @Test func tablePreservesEmptyColumns() {
        let text = MarkdownPreview.render("""
        | A | B | C |
        |---|---|---|
        |   | 值 |   |
        """)
        #expect(text.string == "A\nB\nC\n\n值\n\n")
        let style = text.attribute(.paragraphStyle, at: 7, effectiveRange: nil) as? NSParagraphStyle
        let cell = style?.textBlocks.first as? NSTextTableBlock
        #expect(cell?.startingColumn == 1)
        #expect(cell?.table.numberOfColumns == 3)
    }

    @Test func permitsOnlySafeExplicitLinks() {
        let text = MarkdownPreview.render("""
        [site](https://example.org) [web](http://example.org) [email](mailto:hi@example.org)
        [file](file:///etc/hosts) [other](custom:run) [local](./relative.md)
        ![alt](https://example.org/image) <b>word</b>

        <script>ignored()</script>
        """)
        var schemes = [String]()
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, _, _ in
            if let link = attributes[.link] as? URL, let scheme = link.scheme { schemes.append(scheme) }
            #expect(attributes[.attachment] == nil)
        }
        #expect(schemes == ["https", "http", "mailto"])
        #expect(text.string.contains("alt word"))
        #expect(!text.string.contains("ignored()"))
    }
}
