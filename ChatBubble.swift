import AppKit

private final class TalkPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var dismiss: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { dismiss?() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "w" {
            dismiss?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private final class BubblePaper: NSView {
    var upward = false
    var tail: CGFloat = 0
    override var isOpaque: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.clear(bounds)
        let cream = NSColor(srgbRed: 1, green: 0.983, blue: 0.948, alpha: 1)
        let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 11), xRadius: 19, yRadius: 19)
        cream.setFill()
        box.fill()
        let y = upward ? bounds.height - 13 : 13
        let point = NSBezierPath()
        point.move(to: NSPoint(x: tail - 12, y: y))
        point.curve(to: NSPoint(x: tail + 12, y: y),
                    controlPoint1: NSPoint(x: tail, y: upward ? y + 15 : y - 15),
                    controlPoint2: NSPoint(x: tail, y: upward ? y + 15 : y - 15))
        point.close()
        point.fill()
    }
}

@MainActor
final class ChatBubble: NSObject, NSTextFieldDelegate {
    private let host: NSPanel
    private let window: TalkPanel
    private let paper = BubblePaper()
    private let settings = ChatSettings()
    private let api: ChatAPI
    private let composer = NSTextField()
    private let reply = NSTextView()
    private let scroll = NSScrollView()
    private let status = NSTextField(labelWithString: "")
    private let privateMode = NSButton(checkboxWithTitle: "临时聊天", target: nil, action: nil)
    private let submit = NSButton()
    private let setup = NSButton()
    private let book = NSButton()
    private let gear = NSButton()
    private let ink = NSColor(srgbRed: 0.25, green: 0.18, blue: 0.15, alpha: 1)
    private let cocoa = NSColor(srgbRed: 0.51, green: 0.31, blue: 0.19, alpha: 1)
    private let accent = NSColor(srgbRed: 0.79, green: 0.35, blue: 0.15, alpha: 1)
    private var db: ChatStore?
    private var library: ChatLibrary?
    private var task: Task<Void, Never>?
    private var temporaryTurns = [ChatTurn]()
    private var isTemporary: Bool { privateMode.state == .on }
    var isVisible: Bool { window.isVisible }
    var onMood: ((String) -> Void)?

    init(host: NSPanel, api: ChatAPI = ChatAPI()) {
        self.host = host
        self.api = api
        let rect = NSRect(x: 0, y: 0, width: 342, height: 216)
        window = TalkPanel(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        super.init()
        window.title = "和小栗聊聊"
        window.level = .floating
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.appearance = NSAppearance(named: .aqua)
        paper.frame = rect
        window.contentView = paper
        window.dismiss = { [weak self] in self?.hide() }
        settings.onChange = { [weak self] in
            guard let self else { return }
            if !self.isVisible && self.settings.isConfigured { self.show(); return }
            self.resetConversation()
            if self.isVisible { self.focus() }
        }
        build()
    }

    private func build() {
        let title = NSTextField(labelWithString: "小栗")
        title.frame = NSRect(x: 19, y: 168, width: 63, height: 22)
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = cocoa
        paper.addSubview(title)
        func action(_ button: NSButton, _ name: String, _ symbol: String, _ x: CGFloat,
                    _ width: CGFloat, _ selector: Selector) {
            button.isBordered = false
            button.title = width > 34 ? " " + name : ""
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.imagePosition = width > 34 ? .imageLeading : .imageOnly
            button.font = .systemFont(ofSize: 12)
            button.contentTintColor = cocoa
            button.toolTip = name
            button.setAccessibilityLabel(name)
            button.target = self
            button.action = selector
            button.frame = NSRect(x: x, y: 166, width: width, height: 28)
            paper.addSubview(button)
        }
        action(book, "记忆", "book.closed", 200, 55, #selector(showLibrary))
        action(gear, "API 设置", "gearshape", 263, 28, #selector(showSettings))
        action(NSButton(), "收起", "xmark", 297, 28, #selector(hide))

        scroll.frame = NSRect(x: 19, y: 98, width: 304, height: 64)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        reply.frame = scroll.contentView.bounds
        reply.textContainer?.widthTracksTextView = true
        reply.textContainer?.lineFragmentPadding = 0
        reply.isEditable = false
        reply.isSelectable = true
        reply.isVerticallyResizable = true
        reply.isHorizontallyResizable = false
        reply.autoresizingMask = [.width]
        reply.drawsBackground = false
        reply.font = .systemFont(ofSize: 14)
        reply.textColor = ink
        scroll.documentView = reply
        paper.addSubview(scroll)

        let pad = NSView(frame: NSRect(x: 14, y: 51, width: 314, height: 39))
        pad.wantsLayer = true
        pad.layer?.cornerRadius = 14
        pad.layer?.borderColor = NSColor(srgbRed: 0.91, green: 0.82, blue: 0.71, alpha: 1).cgColor
        pad.layer?.borderWidth = 0.8
        pad.layer?.backgroundColor = NSColor.white.cgColor
        paper.addSubview(pad)
        composer.frame = NSRect(x: 12, y: 8, width: 250, height: 22)
        composer.isBordered = false
        composer.drawsBackground = false
        composer.focusRingType = .none
        composer.font = .systemFont(ofSize: 14)
        composer.textColor = ink
        composer.usesSingleLineMode = true
        composer.cell?.isScrollable = true
        (composer.cell as? NSTextFieldCell)?.sendsActionOnEndEditing = false
        composer.placeholderString = "想跟小栗说什么？"
        composer.setAccessibilityLabel("给小栗的消息")
        composer.delegate = self
        composer.target = self
        composer.action = #selector(send)
        pad.addSubview(composer)
        action(submit, "发送", "arrow.up.circle.fill", 0, 31, #selector(send))
        submit.frame = NSRect(x: 291, y: 55, width: 31, height: 31)
        submit.imageScaling = .scaleProportionallyUpOrDown
        submit.contentTintColor = accent

        setup.frame = pad.frame
        setup.isBordered = false
        setup.wantsLayer = true
        setup.layer?.backgroundColor = accent.cgColor
        setup.layer?.cornerRadius = 13
        setup.attributedTitle = NSAttributedString(string: "选择服务商，设置 API", attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white])
        setup.target = self
        setup.action = #selector(showSettings)
        paper.addSubview(setup)

        privateMode.frame = NSRect(x: 18, y: 21, width: 92, height: 23)
        privateMode.font = .systemFont(ofSize: 12)
        privateMode.target = self
        privateMode.action = #selector(changeMode)
        privateMode.toolTip = "仍会发给服务商。只带本次临时对话，收起气泡即清除。"
        paper.addSubview(privateMode)
        status.frame = NSRect(x: 110, y: 23, width: 210, height: 18)
        status.font = .systemFont(ofSize: 11)
        status.textColor = cocoa
        status.alignment = .right
        status.lineBreakMode = .byTruncatingMiddle
        paper.addSubview(status)
    }

    func position() {
        guard let screen = host.screen else { return }
        let area = screen.visibleFrame
        let box = host.frame
        let size = paper.bounds.size
        let above = box.maxY - 0.12 * box.height
        let upward = above + size.height > area.maxY
        let x = min(area.maxX - size.width - 6, max(area.minX + 6, box.midX - size.width / 2))
        let y = upward ? box.minY + 0.08 * box.height - size.height : above
        paper.upward = upward
        paper.tail = min(size.width - 27, max(27, box.midX - x))
        paper.needsDisplay = true
        window.setFrameOrigin(NSPoint(x:x, y:max(area.minY, min(area.maxY - size.height, y))))
        window.invalidateShadow()
    }

    func show() {
        if !isVisible {
            resetConversation()
            position()
            onMood?("listen")
        }
        focus()
    }

    private func focus() {
        NSApp.activate(ignoringOtherApps:true)
        window.makeKeyAndOrderFront(nil)
        if settings.isConfigured && task == nil { window.makeFirstResponder(composer) }
    }

    @objc func hide() {
        guard isVisible else { return }
        cancel()
        window.makeFirstResponder(nil)
        window.orderOut(nil)
        temporaryTurns.removeAll()
        composer.stringValue = ""
        reply.string = ""
        onMood?("quiet")
    }

    func control(_ control:NSControl, textView:NSTextView, doCommandBy selector:Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            hide()
            return true
        }
        return false
    }

    private func say(_ message:String) {
        reply.string = message
        reply.scrollToBeginningOfDocument(nil)
    }

    private func resetConversation() {
        cancel()
        composer.stringValue = ""
        temporaryTurns.removeAll()
        let configured = settings.isConfigured
        composer.superview?.isHidden = !configured
        submit.isHidden = !configured
        setup.isHidden = configured
        privateMode.isHidden = !configured
        refreshStatus()
        if !configured {
            say("嗨，我是小栗。先选一个聊天服务，就可以跟我说说今天的事了。")
        } else if isTemporary {
            say("这一小会儿只聊眼前的事。收起后本机不留记录，消息仍会发给服务商。")
        } else {
            say("我在呢。想让我记牢一件事，可以说「记住……」。")
        }
    }
    private func refreshStatus(saved: Bool = false) {
        let host = settings.providerLabel
        status.stringValue = host.isEmpty ? "密钥保存在 Mac 钥匙串" : (saved ? "已记下 · " : "发给 ") + host
        status.toolTip = host.isEmpty ? nil : "由 " + host + " 处理消息。聊天服务可能收费。"
    }
    @objc private func changeMode() {
        let draft = isTemporary ? composer.stringValue : ""
        resetConversation()
        composer.stringValue = draft
        focus()
    }

    @objc func showSettings() {
        guard task == nil else { return }
        settings.show(near: isVisible ? window : host)
    }

    private func store() throws -> ChatStore {
        if let db { return db }
        guard let opened = try? ChatStore() else { throw ChatProblem.storage }
        db = opened
        return opened
    }

    @objc func showLibrary() {
        guard task == nil else { return }
        do {
            if library == nil {
                library = try ChatLibrary(store: store())
                library?.onChange = { [weak self] in self?.resetConversation() }
            }
            library?.show(near: isVisible ? window : host)
        } catch {
            if !isVisible { show() }
            say(error.localizedDescription)
        }
    }

    private func setBusy(_ busy: Bool) {
        composer.isEnabled = !busy
        book.isEnabled = !busy
        gear.isEnabled = !busy
        privateMode.isEnabled = !busy
        submit.image = NSImage(systemSymbolName: busy ? "stop.circle.fill" : "arrow.up.circle.fill",
                               accessibilityDescription: nil)
        submit.toolTip = busy ? "停止等待" : "发送"
        submit.setAccessibilityLabel(submit.toolTip)
        if !busy && window.isKeyWindow { window.makeFirstResponder(composer) }
    }
    private func cancel() {
        guard let task else { return }
        task.cancel()
        self.task = nil
        setBusy(false)
        onMood?("calm")
    }

    @objc private func send() {
        if task != nil {
            cancel()
            say("已停止等待。这条消息可能已经到达服务商。")
            return
        }
        guard settings.isConfigured else { showSettings(); return }
        let text = composer.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let temporary = isTemporary
        do {
            try ChatBrain.validate(text)
            let turns = temporary ? temporaryTurns : try store().recent(limit:4)
            let notes = temporary ? [] : try store().relevant(to:text,limit:3)
            let messages = ChatBrain.messages(text:text, turns:turns, notes:notes, temporary:temporary)
            let profile = try settings.load()
            setBusy(true)
            refreshStatus()
            say("让我想一想…")
            onMood?("think")
            task = Task { [weak self, api] in
                do {
                    let raw = try await api.complete(endpoint:profile.endpoint, model:profile.model,
                                                     key:profile.key, messages:messages)
                    guard !Task.isCancelled, let self else {return}
                    let answer = try ChatBrain.decode(raw,user:text,temporary:temporary)
                    self.receive(answer, text:text, temporary:temporary)
                } catch {
                    guard !Task.isCancelled, let self else {return}
                    self.task=nil
                    self.setBusy(false)
                    self.onMood?("calm")
                    self.say(error.localizedDescription)
                }
            }
        } catch { say(error.localizedDescription) }
    }
    private func receive(_ answer:ChatReply, text:String, temporary:Bool) {
        task=nil
        composer.stringValue=""
        setBusy(false)
        say(answer.text)
        onMood?(answer.mood)
        if temporary {
            temporaryTurns.append(ChatTurn(id:0,user:text,reply:answer.text,date:Date()))
            temporaryTurns=Array(temporaryTurns.suffix(4))
        } else {
            do {
                try store().append(user:text,reply:answer.text,note:answer.note)
                library?.refreshIfVisible()
                refreshStatus(saved: answer.note != nil)
            } catch { status.stringValue="本次对话未能保存在本机" }
        }
    }
}
