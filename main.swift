import AppKit
import MetalKit
import UniformTypeIdentifiers

private let puffSizes: [CGFloat] = [112, 158, 200, 248]
private let centerOfPuff = NSPoint(x: 0.5, y: 0.545)

@MainActor
private func displayForPuff(_ p: NSPoint) -> NSRect {
    func distance(_ screen: NSScreen) -> CGFloat {
        let rect = screen.frame
        let dx = max(rect.minX - p.x, 0, p.x - rect.maxX)
        let dy = max(rect.minY - p.y, 0, p.y - rect.maxY)
        return dx * dx + dy * dy
    }
    return NSScreen.screens.min(by: { distance($0) < distance($1) })?.visibleFrame
        ?? NSRect(x: 0, y: 0, width: 1000, height: 768)
}

private func clampOrigin(_ p: NSPoint, side: CGFloat, area: NSRect) -> NSPoint {
    NSPoint(x: max(area.minX, min(area.maxX - side, p.x)),
            y: max(area.minY, min(area.maxY - side, p.y)))
}

private final class PuffPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    var area: NSRect { displayForPuff(NSPoint(x: frame.midX, y: frame.midY)) }
    private var logicalX: CGFloat?
    func locate(_ p: NSPoint, side: CGFloat, on display: NSRect) {
        logicalX = nil
        let origin = clampOrigin(p, side: side, area: display)
        setFrame(NSRect(origin: origin, size: NSSize(width: side, height: side)), display: true)
    }
    func saveLocation() {
        UserDefaults.standard.set(NSStringFromPoint(frame.origin), forKey: "lastPlacement")
    }
    func goHome() {
        let screen = NSScreen.main?.visibleFrame ?? area
        let side = frame.width
        locate(NSPoint(x: screen.maxX - side - 40, y: screen.minY + 12), side: side, on: screen)
        saveLocation()
    }
    func takeStep(_ delta: CGFloat) -> CGFloat {
        guard delta.isFinite, delta != 0, frame.width > 0 else { return 0 }
        // Cocoa may snap the origin to a device pixel. Keep subpixel motion
        // here, separate from the position deliberately chosen by the user.
        let old = logicalX ?? frame.minX
        let width = frame.width
        let target = NSPoint(x: old + delta * width, y: frame.minY)
        var next = clampOrigin(target, side: width, area: area)
        logicalX = next.x
        let moved = (next.x - old) / width
        let scale = max(1, backingScaleFactor)
        next.x = (next.x * scale).rounded() / scale
        if frame.origin != next { setFrameOrigin(next) }
        return moved
    }
}

private final class TalkButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class PuffHand: NSView {
    weak var pet: PuffView?
    var showMenu: (() -> NSMenu)?
    var onPhoto: ((URL) -> Void)?
    var onDouble: (() -> Void)?
    var onDragStart: (() -> Void)?
    var onChat: (() -> Void)?
    var onRelocate: (() -> Void)?
    private let talk = TalkButton()
    func installTalkButton() {
        talk.frame = NSRect(x: bounds.width - 31, y: 4, width: 26, height: 23)
        talk.autoresizingMask = [.minXMargin, .maxYMargin]
        talk.title = ""
        talk.image = NSImage(systemSymbolName:"ellipsis", accessibilityDescription:nil)
        talk.contentTintColor = NSColor(srgbRed:0.48, green:0.27, blue:0.12, alpha:1)
        talk.imagePosition = .imageOnly
        talk.isBordered = false
        talk.wantsLayer = true
        talk.layer?.cornerRadius = 11
        talk.layer?.backgroundColor = NSColor(srgbRed:1, green:0.96, blue:0.88, alpha:0.99).cgColor
        talk.layer?.borderColor = NSColor(srgbRed:0.8, green:0.58, blue:0.32, alpha:0.42).cgColor
        talk.layer?.borderWidth = 0.8
        talk.toolTip = "和小栗聊聊"
        talk.setAccessibilityLabel("和小栗聊聊")
        talk.target = self
        talk.action = #selector(talkNow)
        talk.isHidden = true
        addSubview(talk)
    }
    @objc private func talkNow() { onChat?() }
    private var panel: PuffPanel? { window as? PuffPanel }
    private var tracking: NSTrackingArea?
    private var hover = false
    private var hold: (start: NSPoint, origin: NSPoint)?
    private var moved = false
    var isHolding: Bool { hold != nil }
    var passThrough = false
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let next = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect,
            .mouseEnteredAndExited, .mouseMoved], owner: self, userInfo: nil)
        addTrackingArea(next)
        tracking = next
    }
    private func normalized(_ point: NSPoint) -> NSPoint {
        let p = convert(point, from: nil)
        return NSPoint(x: p.x / max(1, bounds.width), y: p.y / max(1, bounds.height))
    }
    private func overPet(_ p: NSPoint) -> Bool {
        let dx = p.x - centerOfPuff.x, dy = p.y - centerOfPuff.y
        return dx * dx + dy * dy < 0.385 * 0.385
    }
    private func emit(_ kind: String, _ p: NSPoint) {
        pet?.interact(kind, x: min(1, max(0, p.x)), y: min(1, max(0, p.y)))
    }
    private func leave() {
        if hover { emit("leave", centerOfPuff) }
        hover = false
        talk.isHidden = true
    }
    private func track(_ p: NSPoint, motion: Bool) {
        guard let panel, hold == nil else { return }
        let over = overPet(p)
        // Keep a continuous route to the small button, even at the largest size.
        let reaching = hover && p.x > 0.58 && p.x <= 1 && p.y >= 0 && p.y < 0.38
        let inside = !passThrough && (over || reaching)
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        guard inside else { leave(); return }
        talk.isHidden = false
        if over && (motion || !hover) { emit("move", p) }
        hover = true
    }
    // Local hit testing continues while the window's transparent margins
    // pass clicks through. No event taps or global input monitors.
    @objc func checkHitArea() {
        guard let panel, hold == nil else { return }
        if passThrough {
            leave()
            if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
        } else {
            track(normalized(panel.mouseLocationOutsideOfEventStream), motion: false)
        }
    }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) {
        track(normalized(event.locationInWindow), motion: true)
    }
    override func mouseExited(with event: NSEvent) {
        if hold == nil { checkHitArea() }
    }
    override func mouseDown(with event: NSEvent) {
        guard let panel, !passThrough else { return }
        let p = normalized(event.locationInWindow)
        guard overPet(p) else { checkHitArea(); return }
        hold = (panel.convertPoint(toScreen: event.locationInWindow), panel.frame.origin)
        moved = false
        hover = true
        emit("down", p)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let panel, let hold else { return }
        let cursor = panel.convertPoint(toScreen: event.locationInWindow)
        let dx = cursor.x - hold.start.x, dy = cursor.y - hold.start.y
        guard moved || dx * dx + dy * dy >= 9 else { return }
        if !moved { onDragStart?() }
        moved = true
        let origin = NSPoint(x: hold.origin.x + dx, y: hold.origin.y + dy)
        panel.locate(origin, side: panel.frame.width, on: displayForPuff(cursor))
        onRelocate?()
        emit("drag", normalized(panel.convertPoint(fromScreen: cursor)))
    }
    override func mouseUp(with event: NSEvent) {
        guard hold != nil else { return }
        if moved { panel?.saveLocation() }
        hold = nil
        let double = !moved && event.clickCount == 2
        emit(moved ? "drop" : (double ? "wake" : "tap"), normalized(event.locationInWindow))
        if double { onDouble?() }
        moved = false
        checkHitArea()
    }
    override func scrollWheel(with event: NSEvent) {
        let p = normalized(event.locationInWindow)
        guard !passThrough, hold == nil, overPet(p), event.momentumPhase.isEmpty,
              max(abs(event.scrollingDeltaY), abs(event.scrollingDeltaX)) >= 0.8 else { return }
        emit("tickle", p)
    }
    private let photoOptions: [NSPasteboard.ReadingOptionKey: Any] = [
        .urlReadingFileURLsOnly: true,
        .urlReadingContentsConformToTypes: [UTType.image.identifier]
    ]
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let p = normalized(sender.draggingLocation)
        guard !passThrough, overPet(p),
              sender.draggingSourceOperationMask.contains(.copy),
              sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: photoOptions)
        else { emit("sniffEnd", p); return [] }
        emit("sniff", p)
        return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        emit("sniffEnd", centerOfPuff)
    }
    override func draggingEnded(_ sender: NSDraggingInfo) {
        emit("sniffEnd", centerOfPuff)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { emit("sniffEnd", centerOfPuff) }
        guard draggingUpdated(sender) == .copy,
              let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                              options: photoOptions) as? [URL],
              let url = urls.first else { return false }
        onPhoto?(url)
        return true
    }
    override func rightMouseDown(with event: NSEvent) {
        guard !passThrough, hold == nil, let menu = showMenu?() else { return }
        leave()
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}

@MainActor
private final class PuffApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var panel: PuffPanel!
    private var hand: PuffHand!
    private var pet: PuffView!
    private var status: NSStatusItem!
    private var hitTimer: Timer?
    private var menuShown = false
    private let prefs = UserDefaults.standard
    private let pebble = Pebble()
    private var photoTask: Task<Void, Never>?
    private var conversation: ChatBubble!

    func applicationDidFinishLaunching(_ note: Notification) {
        guard let device = MTLCreateSystemDefaultDevice() else {
            let alert = NSAlert()
            alert.messageText = "毛团暂时无法启动"
            alert.informativeText = "此窗口需要可用的 Metal 图形设备。"
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        prefs.register(defaults: ["petSize": 158, "allowRoam": true])
        let side = puffSizes.first(where: { $0 == CGFloat(prefs.integer(forKey: "petSize")) }) ?? 158
        let rect = NSRect(x: 0, y: 0, width: side, height: side)
        panel = PuffPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: false)
        panel.title = "小栗 · 毛团"
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.acceptsMouseMovedEvents = true
        panel.isMovableByWindowBackground = false
        let host = NSView(frame: rect)
        panel.contentView = host
        pet = PuffView(frame: rect, device: device)
        pet.autoresizingMask = [.width, .height]
        pet.allowRoam = prefs.bool(forKey: "allowRoam")
        host.addSubview(pet)
        hand = PuffHand(frame: rect)
        hand.autoresizingMask = [.width, .height]
        hand.pet = pet
        conversation = ChatBubble(host: panel)
        conversation.onMood = { [weak self] in self?.tell($0) }
        hand.installTalkButton()
        hand.onChat = { [weak self] in self?.chat() }
        hand.onRelocate = { [weak self] in self?.placeBubble() }
        hand.showMenu = { [weak self] in self?.makeMenu() ?? NSMenu() }
        hand.registerForDraggedTypes([.fileURL])
        hand.onDouble = { [weak self] in self?.play() }
        hand.onDragStart = { [weak self] in self?.pebble.stop() }
        hand.onPhoto = { [weak self] url in self?.feed(url) }
        pebble.onEvent = { [weak self] event, side in
            self?.pet.interact(event, x: side < 0 ? 0 : 1, y: 0.78)
        }
        host.addSubview(hand)
        pet.stepWindow = { [weak self] delta in
            guard let self, self.pet.allowRoam, !self.hand.isHolding, !self.menuShown,
                  !self.conversation.isVisible else { return 0 }
            return self.panel.takeStep(delta)
        }
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.title = "毛团"
        status.button?.toolTip = "点省略号聊天 · 双击玩石子 · 按住抱抱 · 拖入照片喂颜色"
        status.menu = makeMenu()
        if let raw = prefs.string(forKey: "lastPlacement") {
            let p = NSPointFromString(raw)
            panel.locate(p, side: side, on: displayForPuff(NSPoint(x: p.x + side/2, y: p.y + side/2)))
        } else {
            panel.goHome()
        }
        panel.orderFrontRegardless()
        hand.checkHitArea()
        let timer = Timer(timeInterval: 1.0 / 32.0, target: hand!, selector: #selector(PuffHand.checkHitArea),
                          userInfo: nil, repeats: true)
        timer.tolerance = 0.005
        RunLoop.main.add(timer, forMode: .common)
        hitTimer = timer
        installEditMenu()
    }

    // Accessory apps have no nib. Supply text editing shortcuts for the
    // field editor, including paste in the secure API settings field.
    private func installEditMenu() {
        let bar = NSMenu()
        bar.addItem(withTitle: "小栗", action: nil, keyEquivalent: "").submenu = NSMenu()
        let edit = NSMenu(title:"编辑")
        bar.addItem(withTitle:"编辑", action:nil, keyEquivalent:"").submenu = edit
        for (label, selector, key) in [("剪切",#selector(NSText.cut(_:)),"x"),
                                      ("复制",#selector(NSText.copy(_:)),"c"),
                                      ("粘贴",#selector(NSText.paste(_:)),"v"),
                                      ("全选",#selector(NSText.selectAll(_:)),"a")] {
            edit.addItem(withTitle:label, action:selector, keyEquivalent:key)
        }
        NSApp.mainMenu = bar
    }
    private func placeBubble() {
        if conversation?.isVisible == true { conversation.position() }
    }
    func applicationDidChangeScreenParameters(_ note: Notification) {
        guard let panel else { return }
        pebble.stop()
        panel.locate(panel.frame.origin, side: panel.frame.width, on: panel.area)
        placeBubble()
    }
    func applicationWillTerminate(_ note: Notification) {
        hitTimer?.invalidate()
        photoTask?.cancel()
        conversation?.hide()
        pebble.stop()
    }
    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        func add(_ label: String, _ selector: Selector, _ tag: Int = 0) {
            let item = menu.addItem(withTitle: label, action: selector, keyEquivalent: "")
            item.target = self
            item.tag = tag
        }
        add("和小栗聊聊…", #selector(chat))
        add("小栗的记忆…", #selector(memories))
        add("聊天 API 设置…", #selector(configure))
        menu.addItem(.separator())
        add("玩石子（双击）", #selector(play), 3)
        add("喂一张照片…", #selector(choosePhoto))
        add("恢复奶油色", #selector(clearCoat), 4)
        let hints = menu.addItem(withTitle: "怎么和它玩", action: nil, keyEquivalent: "")
        let guide = NSMenu()
        for text in ["按住一秒抱抱，松手让它弹起来", "在身上滚动鼠标，或用双指滑动挠痒",
                     "分几次摸同一边，它会记得", "双击抛石子，点石子传回去", "把照片拖到身上，它会记住最近两种颜色"] {
            guide.addItem(withTitle: text, action: nil, keyEquivalent: "")
        }
        hints.submenu = guide
        menu.addItem(.separator())
        add("轻跳一下", #selector(jump))
        add("打个盹", #selector(nap))
        add("叫醒", #selector(wake))
        add("自己散步", #selector(toggleRoam), 1)
        menu.addItem(.separator())
        for (index, size) in puffSizes.enumerated() {
            add(["迷你", "小号", "中号", "大号"][index], #selector(resizePet(_:)), Int(size))
        }
        menu.addItem(.separator())
        add("回到角落", #selector(home))
        add("鼠标穿透", #selector(togglePass), 2)
        menu.addItem(.separator())
        add("退出毛团", #selector(quit))
        return menu
    }
    func menuWillOpen(_ menu: NSMenu) {
        menuShown = true
        menu.item(withTag: 1)?.state = pet.allowRoam ? .on : .off
        menu.item(withTag: 2)?.state = hand.passThrough ? .on : .off
        menu.item(withTag: 3)?.title = pebble.isPlaying ? "收起石子（双击）" : "玩石子（双击）"
        menu.item(withTag: 4)?.isHidden = !pet.hasColors
        for size in puffSizes {
            menu.item(withTag: Int(size))?.state = panel.frame.width == size ? .on : .off
        }
    }
    func menuDidClose(_ menu: NSMenu) { menuShown = false }
    private func tell(_ action: String) {
        pet.interact(action, x: centerOfPuff.x, y: centerOfPuff.y)
    }
    @objc private func chat() {
        pebble.stop()
        conversation.show()
    }
    @objc private func memories() { conversation.showLibrary() }
    @objc private func configure() { conversation.showSettings() }
    @objc private func jump() { tell("jump") }
    @objc private func nap() { conversation.hide(); pebble.stop(); tell("nap") }
    @objc private func wake() { tell("wake") }
    @objc private func play() {
        if pebble.isPlaying { pebble.stop(); return }
        if hand.passThrough { togglePass() }
        pebble.start(near: panel)
    }
    @objc private func choosePhoto() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.image]
        picker.prompt = "喂给小栗"
        picker.message = "小栗只在本机提取照片的颜色，最多记住最近两种颜色。"
        NSApp.activate(ignoringOtherApps: true)
        picker.begin { [weak self] response in
            if response == .OK, let url = picker.url { self?.feed(url) }
        }
    }
    private func feed(_ url: URL) {
        photoTask?.cancel()
        photoTask = Task { [weak self] in
            let color = await Task.detached(priority: .userInitiated) { PhotoSnack.color(at: url) }.value
            guard !Task.isCancelled, let self else { return }
            self.photoTask = nil
            guard let color else {
                let alert = NSAlert()
                alert.messageText = "小栗没尝到颜色"
                alert.informativeText = "换一张本机上的照片试试。支持常见的 JPEG、PNG 和 HEIC 等格式，文件需在 32 MB、6400 万像素以内。"
                alert.runModal()
                return
            }
            self.pebble.stop()
            self.pet.taste(color)
        }
    }
    @objc private func clearCoat() {
        photoTask?.cancel()
        photoTask = nil
        pet.taste(nil)
    }
    @objc private func toggleRoam() {
        pet.allowRoam.toggle()
        prefs.set(pet.allowRoam, forKey: "allowRoam")
    }
    @objc private func togglePass() {
        pebble.stop()
        hand.passThrough.toggle()
        hand.checkHitArea()
    }
    @objc private func resizePet(_ sender: NSMenuItem) {
        pebble.stop()
        let side = CGFloat(sender.tag)
        let origin = NSPoint(x: panel.frame.midX - side/2, y: panel.frame.minY)
        panel.locate(origin, side: side, on: panel.area)
        placeBubble()
        prefs.set(sender.tag, forKey: "petSize")
        panel.saveLocation()
        hand.checkHitArea()
    }
    @objc private func home() {
        pebble.stop()
        hand.passThrough = false
        panel.goHome()
        placeBubble()
        panel.orderFrontRegardless()
        hand.checkHitArea()
    }
    @objc private func quit() { NSApp.terminate(nil) }
}

MainActor.assumeIsolated {
    let puffApplication = NSApplication.shared
    let puffDelegate = PuffApp()
    puffApplication.setActivationPolicy(.accessory)
    puffApplication.delegate = puffDelegate
    withExtendedLifetime(puffDelegate) { puffApplication.run() }
}
