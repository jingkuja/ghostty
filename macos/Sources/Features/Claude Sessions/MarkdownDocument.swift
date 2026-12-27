import Foundation

/// An editable UTF-8 file. Keep the original bytes for conflict detection while
/// the editor works with LF line endings and no byte order mark.
struct MarkdownDocument {
    enum DocumentError: LocalizedError, Equatable {
        case externallyModified
        case fileTooLarge
        case invalidEncoding
        case linkChanged
        case notRegularFile

        var errorDescription: String? {
            switch self {
            case .externallyModified: return "文件已被其他程序修改或删除。"
            case .fileTooLarge: return "文件超过 4 MiB，无法在此编辑。"
            case .invalidEncoding: return "文件不是有效的 UTF-8 文本，无法编辑。"
            case .linkChanged: return "文件链接的目标已改变，请重新打开文件。"
            case .notRegularFile: return "只能编辑普通文件。"
            }
        }
    }

    private(set) var url: URL
    var text: String

    var isDirty: Bool {
        // Swift string equality considers different Unicode normalizations equal.
        !text.utf8.elementsEqual(savedText.utf8)
    }

    private static let bom = Data([0xEF, 0xBB, 0xBF])
    private var targetURL: URL
    private let hasBOM: Bool
    private let usesCRLF: Bool
    private var savedBytes: Data
    private var savedText: String

    init(url: URL) throws {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        self.url = url
        targetURL = url.resolvingSymlinksInPath()
        guard let size = try Self.fileSize(at: targetURL) else { throw CocoaError(.fileReadNoSuchFile) }
        guard size <= 4 * 1024 * 1024 else { throw DocumentError.fileTooLarge }
        let bytes = try Data(contentsOf: targetURL)
        hasBOM = bytes.starts(with: Self.bom)
        let content = hasBOM ? bytes.dropFirst(Self.bom.count) : bytes
        guard let source = String(data: content, encoding: .utf8) else {
            throw DocumentError.invalidEncoding
        }

        usesCRLF = source.contains("\r\n")
        text = source.replacingOccurrences(of: "\r\n", with: "\n")
        savedText = text
        savedBytes = bytes
    }

    mutating func reload() throws {
        self = try Self(url: url)
    }

    mutating func save(overwrite: Bool = false) throws {
        guard isDirty else { return }
        guard Self.destination(url).resolvingSymlinksInPath().path == targetURL.path else {
            throw DocumentError.linkChanged
        }
        try write(to: targetURL, overwrite: overwrite)
    }

    /// The save panel has already confirmed replacing any existing file.
    mutating func saveAs(to url: URL) throws {
        guard url.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
        let destination = Self.destination(url)
        try write(to: destination, overwrite: true)
        self.url = url
        targetURL = destination
    }

    private mutating func write(to destination: URL, overwrite: Bool) throws {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let source = usesCRLF ? normalized.replacingOccurrences(of: "\n", with: "\r\n") : normalized
        var bytes = hasBOM ? Self.bom : Data()
        bytes.append(contentsOf: source.utf8)

        let size = try Self.fileSize(at: destination)
        if !overwrite {
            guard size == savedBytes.count, try Data(contentsOf: destination) == savedBytes else {
                throw DocumentError.externallyModified
            }
        }
        try bytes.write(to: destination, options: .atomic)
        text = normalized
        savedText = normalized
        savedBytes = bytes
    }

    // Resolve the parent separately even when the file is new or has been deleted.
    private static func destination(_ url: URL) -> URL {
        url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent)
    }

    // Atomic writes replace the last path component. Never write to a symlink,
    // even if it is dangling or the user has requested an overwrite.
    private static func fileSize(at target: URL) throws -> Int? {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: target.path)
            let type = attributes[.type] as? FileAttributeType
            guard type != .typeSymbolicLink else { throw DocumentError.linkChanged }
            guard type == .typeRegular else { throw DocumentError.notRegularFile }
            return attributes[.size] as? Int
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }
}
