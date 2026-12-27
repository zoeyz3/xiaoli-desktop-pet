import AppKit

@MainActor
final class ChatLibrary: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private let store: ChatStore
    var onChange: (() -> Void)?
    private lazy var panel = buildPanel()
    private lazy var tabs = NSSegmentedControl(labels: ["记住的事", "聊天记录"], trackingMode: .selectOne,
                                               target: self, action: #selector(reload))
    private let table = NSTableView()
    private let hint = NSTextField(wrappingLabelWithString: "")
    private let empty = NSTextField(labelWithString: "")
    private lazy var editButton = NSButton(title: "修改…", target: self, action: #selector(edit))
    private lazy var removeButton = NSButton(title: "忘记这条…", target: self, action: #selector(remove))
    private lazy var clearButton = NSButton(title: "全部清空…", target: self, action: #selector(clear))
    private let effect = "将删除这条记忆的来源对话。其他旧对话保留在本机，不再发给模型。"
    private var notes = [ChatNote]()
    private var rows = [NSAttributedString]()
    private var showingNotes: Bool { tabs.selectedSegment == 0 }
    private var selected: ChatNote? {
        guard showingNotes, notes.indices.contains(table.selectedRow) else { return nil }
        return notes[table.selectedRow]
    }

    init(store: ChatStore) { self.store = store; super.init() }

    func refreshIfVisible() {
        if panel.isVisible && panel.attachedSheet == nil { reload() }
    }

    func show(near anchor: NSWindow) {
        NSApp.activate(ignoringOtherApps: true)
        if !panel.isVisible {
            let area = anchor.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? anchor.frame
            let w = panel.frame.width, h = panel.frame.height
            let x = anchor.frame.midX < area.midX ? anchor.frame.maxX + 12 : anchor.frame.minX - w - 12
            panel.setFrameOrigin(NSPoint(x: max(area.minX, min(area.maxX - w, x)),
                                         y: max(area.minY, min(area.maxY - h, anchor.frame.midY - h/2))))
        }
        reload()
        panel.makeKeyAndOrderFront(nil)
    }

    private func buildPanel() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 500, height: 464),
                        styleMask: [.titled, .closable], backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.level = .floating
        p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        p.title = "小栗的记忆"
        let host = p.contentView!
        let icon = NSImageView(frame: NSRect(x: 23, y: 410, width: 32, height: 32))
        icon.image = NSImage(systemSymbolName: "heart.text.square.fill", accessibilityDescription: nil)
        icon.contentTintColor = .systemOrange
        icon.imageScaling = .scaleProportionallyUpOrDown
        let title = NSTextField(labelWithString: "小栗的记忆")
        title.font = .systemFont(ofSize: 19, weight: .semibold)
        title.frame = NSRect(x: 64, y: 412, width: 165, height: 27)
        tabs.frame = NSRect(x: 254, y: 410, width: 224, height: 31)
        tabs.selectedSegment = 0
        let scroll = NSScrollView(frame: NSRect(x: 24, y: 118, width: 452, height: 274))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        table.frame = NSRect(origin: .zero, size: scroll.contentSize)
        table.autoresizingMask = [.width]
        table.headerView = nil
        table.style = .plain
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let column = NSTableColumn(identifier: .init("text"))
        column.width = scroll.contentSize.width - table.intercellSpacing.width
        table.addTableColumn(column)
        table.delegate = self
        table.dataSource = self
        scroll.documentView = table
        empty.frame = NSRect(x: 32, y: 244, width: 436, height: 24)
        empty.alignment = .center
        empty.textColor = .secondaryLabelColor
        hint.frame = NSRect(x: 24, y: 58, width: 452, height: 46)
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        clearButton.frame = NSRect(x: 17, y: 16, width: 112, height: 32)
        removeButton.frame = NSRect(x: 246, y: 16, width: 136, height: 32)
        editButton.frame = NSRect(x: 384, y: 16, width: 98, height: 32)
        for item in [icon, title, tabs, scroll, empty, hint, clearButton, removeButton, editButton] {
            host.addSubview(item)
        }
        return p
    }

    @objc private func reload() {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy 年 M 月 d 日  HH:mm"
        func item(_ date: Date, _ text: String) -> NSAttributedString {
            let line = NSMutableAttributedString(string: formatter.string(from: date) + "\n",
                attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium),
                             .foregroundColor: NSColor.secondaryLabelColor])
            line.append(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 14)]))
            return line
        }
        do {
            notes = try store.notes()
            if showingNotes {
                rows = notes.map { item($0.date, $0.text) }
                hint.stringValue = "相关记忆可能随消息发送。修改或忘记时，" + effect
                empty.stringValue = "聊天时可以说「请记住，我喜欢大海」。"
            } else {
                rows = try store.history(limit: .max).map { item($0.date, "我    " + $0.user + "\n小栗    " + $0.reply) }
                hint.stringValue = "近期对话可能随消息发送。清空聊天记录会保留「记住的事」。全部清空仅删除本机的聊天和记忆。"
                empty.stringValue = "这里还没有聊天记录。"
            }
            empty.isHidden = !rows.isEmpty
            clearButton.isEnabled = try !rows.isEmpty || !notes.isEmpty || !store.history(limit: 1).isEmpty
        } catch {
            notes = []; rows = []
            empty.isHidden = false
            empty.stringValue = error.localizedDescription
            clearButton.isEnabled = false
        }
        editButton.isHidden = !showingNotes
        removeButton.title = showingNotes ? "忘记这条…" : "清空聊天记录…"
        table.deselectAll(nil)
        table.reloadData()
        if !rows.isEmpty { table.scrollRowToVisible(showingNotes ? 0 : rows.count - 1) }
        updateButtons()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        let area = NSSize(width: 406, height: CGFloat.greatestFiniteMagnitude)
        return ceil(rows[row].boundingRect(with: area, options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 22
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let field = NSTextField(wrappingLabelWithString: "")
        field.attributedStringValue = rows[row]
        field.maximumNumberOfLines = 0
        return field
    }
    func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }
    private func updateButtons() {
        editButton.isEnabled = selected != nil
        removeButton.isEnabled = showingNotes ? selected != nil : !rows.isEmpty
    }

    private func confirm(_ title: String, _ detail: String, action: String,
                         editor: NSView? = nil, change: @escaping () throws -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: action).hasDestructiveAction = true
        alert.accessoryView = editor
        alert.beginSheetModal(for: panel) { [weak self] response in
            guard let self, response == .alertSecondButtonReturn else { return }
            do {
                try change()
                self.reload()
                self.onChange?()
            } catch {
                NSAlert(error: error).beginSheetModal(for: self.panel)
            }
        }
    }

    @objc private func edit() {
        guard let note = selected else { return }
        let field = NSTextField(wrappingLabelWithString: note.text)
        field.isEditable = true
        field.isSelectable = true
        field.isBezeled = true
        field.drawsBackground = true
        field.frame = NSRect(x: 0, y: 0, width: 338, height: 110)
        confirm("修改这条记忆？", "请输入 1 到 100 个字。保存后，" + effect, action: "保存修改", editor: field) { [store] in
            let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            try ChatBrain.validate(text)
            guard (1...100).contains(text.count) else {
                throw NSError(domain: "ChatLibrary", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "记忆应为 1 到 100 个字，原内容未更改。"])
            }
            if text != note.text { try store.edit(id: note.id, text: text) }
        }
    }
    @objc private func remove() {
        if showingNotes {
            guard let note = selected else { return }
            confirm("忘记这件事？", note.text + "\n\n" + effect, action: "忘记") { [store] in
                try store.forget(id: note.id)
            }
        } else {
            confirm("清空所有聊天记录？", "将删除本机全部聊天记录，保留记忆。此操作无法撤销。",
                    action: "清空聊天记录") { [store] in try store.clearHistory() }
        }
    }
    @objc private func clear() {
        confirm("清空聊天和记忆？", "将删除本机全部聊天记录和记住的事，无法撤销。不会删除服务商端的数据，也不会更改毛色或聊天设置。",
                action: "全部清空") { [store] in try store.clear() }
    }
}
