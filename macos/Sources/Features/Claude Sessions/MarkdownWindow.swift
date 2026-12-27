import AppKit

/// A document window owns its draft independently of the terminal or SFTP connection
/// that opened it. Closing the window never sends keystrokes to the shell.
final class MarkdownWindow: NSWindow, NSWindowDelegate, NSTextViewDelegate {
    private static var documents: Set<MarkdownWindow> = []

    static func open(_ url: URL, editing: Bool = false, remoteTitle: String? = nil) {
        do {
            if remoteTitle == nil, let existing = localWindow(for: url) {
                if !existing.file.isDirty {
                    let previous = existing.file.text
                    try existing.file.reload()
                    if !previous.utf8.elementsEqual(existing.file.text.utf8) {
                        existing.editor.string = existing.file.text
                        existing.editor.undoManager?.removeAllActions()
                        existing.previewNeedsUpdate = true
                    }
                }
                existing.makeKeyAndOrderFront(nil)
                existing.setEditing(editing || existing.editing)
                return
            }

            let window = try MarkdownWindow(document: MarkdownDocument(url: url), remoteTitle: remoteTitle)
            documents.insert(window)
            window.setEditing(editing || window.file.text.isEmpty)
            window.makeKeyAndOrderFront(nil)
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "无法打开“\(url.lastPathComponent)”"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    private static func localWindow(for url: URL) -> MarkdownWindow? {
        let target = url.standardizedFileURL.resolvingSymlinksInPath()
        return documents.first {
            $0.remoteTitle == nil && $0.file.url.standardizedFileURL.resolvingSymlinksInPath() == target
        }
    }

    static func confirmQuit() -> Bool {
        documents.allSatisfy { $0.confirmClose() }
    }

    private var file: MarkdownDocument
    private var remoteTitle: String?
    private let editor = NSTextView(usingTextLayoutManager: false)
    private let preview = NSTextView(usingTextLayoutManager: false)
    private let mode = NSSegmentedControl(labels: ["预览", "编辑"], trackingMode: .selectOne, target: nil, action: nil)
    private let status = NSTextField(labelWithString: "")
    private let saveButton = NSButton(title: "保存", target: nil, action: nil)
    private var previewNeedsUpdate = true
    private var editing: Bool { mode.selectedSegment == 1 }
    private var activeView: NSTextView { editing ? editor : preview }

    init(document: MarkdownDocument, remoteTitle: String? = nil) {
        self.file = document
        self.remoteTitle = remoteTitle
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 840, height: 660),
            styleMask: [.titled, .resizable, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        isReleasedWhenClosed = false
        isRestorable = false
        tabbingMode = .disallowed
        delegate = self
        contentMinSize = NSSize(width: 470, height: 300)
        if !setFrameUsingName("GhosttyMarkdown") { center() }
        setFrameAutosaveName("GhosttyMarkdown")

        mode.target = self
        mode.action = #selector(switchMode)
        mode.toolTip = "切换预览和编辑（⌘E）"
        mode.setWidth(58, forSegment: 0)
        mode.setWidth(58, forSegment: 1)
        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.lineBreakMode = .byTruncatingMiddle
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        saveButton.target = self
        saveButton.action = #selector(saveChanges)
        saveButton.toolTip = "保存（⌘S） · 另存为（⇧⌘S）"
        let find = NSButton(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "查找")!,
                            target: self, action: #selector(showFind))
        find.bezelStyle = .rounded
        find.toolTip = "查找（⌘F）"
        let done = NSButton(title: "关闭  ⎋", target: self, action: #selector(performClose(_:)))
        done.toolTip = "关闭文档（Esc 或 ⌘W）"
        let bar = NSStackView(views: [mode, status, NSView(), find, saveButton, done])
        bar.spacing = 10
        bar.orientation = .horizontal
        bar.alignment = .centerY
        let divider = NSBox()
        divider.boxType = .separator
        let content = contentView!
        for view in [bar, divider] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            bar.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            divider.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 10),
            divider.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: content.trailingAnchor)
        ])
        for view in [preview, editor] {
            let scroll = NSScrollView()
            scroll.translatesAutoresizingMaskIntoConstraints = false
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            content.addSubview(scroll)
            NSLayoutConstraint.activate([
                scroll.topAnchor.constraint(equalTo: divider.bottomAnchor),
                scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
                scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor)
            ])
            view.isEditable = view === editor
            view.isRichText = view === preview
            view.isSelectable = true
            view.usesFindBar = true
            view.isAutomaticLinkDetectionEnabled = false
            view.isVerticallyResizable = true
            view.isHorizontallyResizable = false
            view.autoresizingMask = [.width]
            view.textContainer?.widthTracksTextView = true
            view.textContainerInset = NSSize(width: 26, height: 22)
            scroll.documentView = view
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        editor.defaultParagraphStyle = paragraph
        editor.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        editor.textColor = .textColor
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticDataDetectionEnabled = false
        editor.string = document.text
        editor.delegate = self
        updateStatus()
    }

    @objc private func switchMode() {
        setEditing(editing)
    }

    private func setEditing(_ value: Bool) {
        mode.selectedSegment = value ? 1 : 0
        if !value && previewNeedsUpdate {
            preview.textStorage?.setAttributedString(MarkdownPreview.render(file.text))
            previewNeedsUpdate = false
        }
        editor.enclosingScrollView?.isHidden = !value
        preview.enclosingScrollView?.isHidden = value
        makeFirstResponder(activeView)
    }

    func textDidChange(_ notification: Notification) {
        file.text = editor.string
        previewNeedsUpdate = true
        if file.isDirty != isDocumentEdited { updateStatus() }
    }

    private func updateStatus() {
        let dirty = file.isDirty
        isDocumentEdited = dirty
        let remote = remoteTitle != nil
        title = remoteTitle ?? file.url.lastPathComponent
        representedURL = remote ? nil : file.url
        saveButton.title = remote ? "另存到本机…" : "保存"
        saveButton.isEnabled = remote || dirty
        let location = remote ? "远程副本" : file.url.deletingLastPathComponent().lastPathComponent
        status.stringValue = dirty ? "未保存" : location
        status.toolTip = remote ? "修改只能另存到本机" : file.url.path.abbreviatingHome
    }

    @objc private func showFind() {
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        activeView.performTextFinderAction(item)
    }

    @objc private func saveChanges() { _ = save() }

    private func save(asCopy: Bool = false) -> Bool {
        do {
            if asCopy || remoteTitle != nil {
                let panel = NSSavePanel()
                panel.nameFieldStringValue = file.url.lastPathComponent
                if remoteTitle == nil { panel.directoryURL = file.url.deletingLastPathComponent() }
                guard panel.runModal() == .OK, let url = panel.url else { return false }
                if let other = Self.localWindow(for: url), other !== self {
                    let alert = NSAlert()
                    alert.messageText = "该文件已在另一个窗口打开，请选择其他位置。"
                    alert.runModal()
                    return false
                }
                try file.saveAs(to: url)
                remoteTitle = nil
            } else {
                do {
                    try file.save()
                } catch MarkdownDocument.DocumentError.externallyModified {
                    let alert = NSAlert()
                    alert.messageText = "“\(title)”已被其他程序修改或删除"
                    alert.informativeText = "可以另存为新文件，或用当前内容覆盖磁盘上的版本。"
                    alert.addButton(withTitle: "另存为…")
                    alert.addButton(withTitle: "取消").keyEquivalent = "\u{1B}"
                    alert.addButton(withTitle: "覆盖").hasDestructiveAction = true
                    switch alert.runModal() {
                    case .alertFirstButtonReturn: return save(asCopy: true)
                    case .alertThirdButtonReturn: try file.save(overwrite: true)
                    default: return false
                    }
                }
            }
            updateStatus()
            return true
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
    }

    private func confirmClose() -> Bool {
        guard file.isDirty else { return true }
        makeKeyAndOrderFront(nil)
        let alert = NSAlert()
        alert.messageText = "要保存对“\(title)”的修改吗？"
        alert.informativeText = remoteTitle == nil ? "不保存将丢失本次修改。" : "修改只能另存到本机，远程文件保持不变。"
        alert.addButton(withTitle: remoteTitle == nil ? "保存" : "另存到本机…")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1B}"
        alert.addButton(withTitle: "不保存").hasDestructiveAction = true
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { confirmClose() }

    func windowWillClose(_ notification: Notification) {
        Self.documents.remove(self)
    }

    @IBAction func close(_ sender: Any?) { performClose(sender) }
    @IBAction func closeWindow(_ sender: Any?) { performClose(sender) }
    @IBAction func closeTab(_ sender: Any?) { performClose(sender) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if flags == [.command, .shift], key == "s" {
            _ = save(asCopy: true)
            return true
        }
        if flags == .command {
            switch key {
            case "s": saveChanges()
            case "w": performClose(nil)
            case "e": setEditing(!editing)
            case "f": showFind()
            case "x" where firstResponder === editor: editor.cut(nil)
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        // Let the input method dismiss its candidates before closing a document.
        if event.type == .keyDown, event.keyCode == 53,
           event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
           (firstResponder as? NSTextView)?.hasMarkedText() != true {
            if let scroll = activeView.enclosingScrollView, scroll.isFindBarVisible {
                scroll.isFindBarVisible = false
                makeFirstResponder(activeView)
            } else {
                performClose(nil)
            }
            return
        }
        super.sendEvent(event)
    }
}
