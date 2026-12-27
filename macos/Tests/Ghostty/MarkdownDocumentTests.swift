import Foundation
import Testing
@testable import Ghostty

@Suite
struct MarkdownDocumentTests {
    private typealias Failure = MarkdownDocument.DocumentError

    private func withFile(_ content: String, _ test: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("草稿.md")
        try Data(content.utf8).write(to: url)
        try test(url)
    }

    @Test func keepsBOMAndCRLF() throws {
        try withFile("\u{FEFF}# 标题\r\n正文\r\n\r\n") { url in
            var document = try MarkdownDocument(url: url)
            #expect(document.text == "# 标题\n正文\n\n")
            #expect(!document.isDirty)
            document.text = "# 修改\r\n正文\n\n"
            try document.save()
            #expect(!document.isDirty)
            #expect(try Data(contentsOf: url) == Data("\u{FEFF}# 修改\r\n正文\r\n\r\n".utf8))
        }
    }

    @Test func keepsMissingFinalNewlineAndDetectsUnicodeChanges() throws {
        try withFile("a\né") { url in
            var document = try MarkdownDocument(url: url)
            document.text = "a\ne\u{301}"
            #expect(document.isDirty)
            try document.save()
            #expect(try Data(contentsOf: url) == Data("a\ne\u{301}".utf8))
        }
    }

    @Test func detectsSameSizeChangesAndAllowsConfirmedOverwrite() throws {
        try withFile("old") { url in
            var document = try MarkdownDocument(url: url)
            document.text = "draft"
            try Data("new".utf8).write(to: url)
            #expect(throws: Failure.externallyModified) { try document.save() }
            #expect(document.isDirty)
            #expect(try Data(contentsOf: url) == Data("new".utf8))
            try document.save(overwrite: true)
            #expect(try Data(contentsOf: url) == Data("draft".utf8))
            #expect(!document.isDirty)
        }
    }

    @Test func deletedFileNeedsConfirmationToRecreate() throws {
        try withFile("") { url in
            var document = try MarkdownDocument(url: url)
            document.text = "draft"
            try FileManager.default.removeItem(at: url)
            #expect(throws: Failure.externallyModified) { try document.save() }
            #expect(!FileManager.default.fileExists(atPath: url.path))
            try document.save(overwrite: true)
            #expect(try Data(contentsOf: url) == Data("draft".utf8))
        }
    }

    @Test func reloadCommitsOnlyValidContent() throws {
        try withFile("old") { url in
            var document = try MarkdownDocument(url: url)
            document.text = "draft"
            try Data([0xFF]).write(to: url)
            #expect(throws: Failure.invalidEncoding) { try document.reload() }
            #expect(document.text == "draft")
            #expect(document.isDirty)
            try Data("new".utf8).write(to: url)
            try document.reload()
            #expect(document.text == "new")
            #expect(!document.isDirty)
        }
    }

    @Test func saveAsSwitchesDestinationOnlyAfterSuccess() throws {
        try withFile("old") { url in
            var document = try MarkdownDocument(url: url)
            let copy = url.appendingPathExtension("copy")
            try document.saveAs(to: copy)
            #expect(document.url == copy)
            #expect(try Data(contentsOf: copy) == Data("old".utf8))
            document.text = "new"
            #expect(throws: Failure.notRegularFile) { try document.saveAs(to: url.deletingLastPathComponent()) }
            #expect(document.isDirty)
            try document.save()
            #expect(try Data(contentsOf: copy) == Data("new".utf8))
            #expect(try Data(contentsOf: url) == Data("old".utf8))
        }
    }

    @Test func preservesLinksAndRejectsRetargeting() throws {
        try withFile("old") { url in
            let manager = FileManager.default
            let link = url.appendingPathExtension("link")
            try manager.createSymbolicLink(at: link, withDestinationURL: url)
            var document = try MarkdownDocument(url: link)
            document.text = "new"
            try document.save()
            #expect(try manager.destinationOfSymbolicLink(atPath: link.path) == url.path)
            #expect(try Data(contentsOf: url) == Data("new".utf8))
            try manager.removeItem(at: link)
            let other = url.appendingPathExtension("other")
            try Data("other".utf8).write(to: other)
            try manager.createSymbolicLink(at: link, withDestinationURL: other)
            document.text = "draft"
            #expect(throws: Failure.linkChanged) { try document.save(overwrite: true) }
            #expect(throws: Failure.linkChanged) { try document.saveAs(to: link) }
            #expect(try Data(contentsOf: other) == Data("other".utf8))
            #expect(try Data(contentsOf: url) == Data("new".utf8))
        }
    }

    @Test func rejectsDirectoriesAndOversizedFiles() throws {
        try withFile("") { url in
            #expect(throws: Failure.notRegularFile) { try MarkdownDocument(url: url.deletingLastPathComponent()) }
            try Data(repeating: 0x61, count: 4 * 1024 * 1024 + 1).write(to: url)
            #expect(throws: Failure.fileTooLarge) { try MarkdownDocument(url: url) }
        }
    }

    @Test func neverReplacesDanglingLink() throws {
        try withFile("old") { url in
            var document = try MarkdownDocument(url: url)
            let manager = FileManager.default
            let missing = url.appendingPathExtension("missing")
            try manager.removeItem(at: url)
            try manager.createSymbolicLink(at: url, withDestinationURL: missing)
            document.text = "draft"
            #expect(throws: Failure.linkChanged) { try document.save(overwrite: true) }
            #expect(try manager.destinationOfSymbolicLink(atPath: url.path) == missing.path)
            #expect(!manager.fileExists(atPath: missing.path))
        }
    }
}
