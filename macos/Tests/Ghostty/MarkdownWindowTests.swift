import AppKit
import Testing
@testable import Ghostty

@MainActor
struct MarkdownWindowTests {
    private func command(_ key: String, in window: NSWindow) throws -> Bool {
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: key,
            charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0
        ))
        return window.performKeyEquivalent(with: event)
    }

    @Test func previewEditSaveAndClose() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("项目说明.md")
        let source = "# 项目说明\n\n**运行中**"
        try Data(source.utf8).write(to: url)
        MarkdownWindow.open(url)
        let window = try #require(NSApp.windows.compactMap { $0 as? MarkdownWindow }.first {
            $0.representedURL == url
        })
        defer { if window.isVisible { window.close() } }
        let preview = try #require(window.firstResponder as? NSTextView)
        #expect(!preview.isEditable)
        #expect(preview.string.hasPrefix("项目说明"))
        #expect(preview.string.contains("运行中"))
        MarkdownWindow.open(url, editing: true)
        let editor = try #require(window.firstResponder as? NSTextView)
        #expect(editor.isEditable)
        #expect(editor.string == source)
        editor.insertText("New\n", replacementRange: NSRange(location: 0, length: 0))
        #expect(window.isDocumentEdited)
        MarkdownWindow.open(url)
        #expect(editor.string == "New\n" + source)
        #expect(try command("e", in: window))
        #expect(window.firstResponder === preview)
        #expect(preview.string.hasPrefix("New"))
        #expect(try command("s", in: window))
        #expect(!window.isDocumentEdited)
        #expect(try String(contentsOf: url, encoding: .utf8) == "New\n" + source)
        guard !window.isDocumentEdited else { return }
        #expect(try command("w", in: window))
        #expect(!window.isVisible)

        MarkdownWindow.open(url)
        let reopened = try #require(NSApp.windows.compactMap { $0 as? MarkdownWindow }.first {
            $0.representedURL == url && $0.isVisible
        })
        defer { if reopened.isVisible { reopened.close() } }
        let text = try #require(reopened.firstResponder as? NSTextView)
        try Data("# 新版本".utf8).write(to: url, options: .atomic)
        MarkdownWindow.open(url)
        #expect(text.string == "新版本")
        #expect(try command("f", in: reopened))
        #expect(text.enclosingScrollView?.isFindBarVisible == true)
        let escape = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: reopened.windowNumber, context: nil, characters: "\u{1B}",
            charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53
        ))
        reopened.sendEvent(escape)
        #expect(reopened.isVisible)
        #expect(text.enclosingScrollView?.isFindBarVisible == false)
        reopened.sendEvent(escape)
        #expect(!reopened.isVisible)
    }
}
