import AppKit
import Security

struct ChatProfile: Sendable {
    let endpoint: URL
    let model: String
    let key: String
}

enum ChatSetupError: LocalizedError {
    case missing, invalidKey, invalidModel, changedAddress, keychain(OSStatus)
    var errorDescription: String? {
        switch self {
        case .missing: return "请先在聊天设置里选择服务商并填写 API 密钥。"
        case .invalidKey: return "请只粘贴密钥本身，不要带空格、换行或 Bearer。"
        case .invalidModel: return "请填写服务商提供的模型 ID。"
        case .changedAddress: return "服务地址已改变，请填写这个地址对应的新密钥。"
        case .keychain(errSecUserCanceled): return "已取消访问钥匙串。"
        case .keychain: return "无法访问本机钥匙串，请解锁后重试。"
        }
    }
}

protocol ChatVault {
    func read() throws -> Data
    func replace(_ data: Data) throws
    func delete() throws
}

// One active profile. Keep the destination inside the protected record as
// well, so changing a preference cannot redirect an existing credential.
private struct LoginKeychain: ChatVault {
    private var query: [String:Any] {
        let service = (Bundle.main.bundleIdentifier ?? "io.github.zoeyz3.xiaoli-puff") + ".chat"
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service, kSecAttrAccount as String: "chat-api"]
    }
    func read() throws -> Data {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let result = SecItemCopyMatching(search as CFDictionary, &item)
        if result == errSecItemNotFound { throw ChatSetupError.missing }
        guard result == errSecSuccess, let data = item as? Data else { throw ChatSetupError.keychain(result) }
        return data
    }
    func replace(_ data: Data) throws {
        let changes: [String:Any] = [kSecValueData as String: data, kSecAttrLabel as String: "小栗 · 聊天 API"]
        var result = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        if result == errSecItemNotFound {
            result = SecItemAdd(query.merging(changes) { _, new in new } as CFDictionary, nil)
        }
        guard result == errSecSuccess else { throw ChatSetupError.keychain(result) }
    }
    func delete() throws {
        let result = SecItemDelete(query as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw ChatSetupError.keychain(result) }
    }
}

@MainActor
final class ChatAccount {
    private let settingsKey = "xiaoli.chat.provider"
    private let prefs: UserDefaults
    private let vault: any ChatVault
    private struct Secret: Codable {
        let address: String
        let key: String
    }
    init(prefs: UserDefaults = .standard, vault: (any ChatVault)? = nil) {
        self.prefs = prefs
        self.vault = vault ?? LoginKeychain()
    }
    var info: (address:String, model:String)? {
        guard let config = prefs.dictionary(forKey: settingsKey),
              let address = config["endpoint"] as? String, let model = config["model"] as? String,
              let url = try? ChatAPI.validatedEndpoint(address), !model.isEmpty else { return nil }
        return (url.absoluteString, model)
    }
    func load() throws -> ChatProfile {
        guard let info else { throw ChatSetupError.missing }
        let endpoint = try ChatAPI.validatedEndpoint(info.address)
        let data = try vault.read()
        guard let secret = try? JSONDecoder().decode(Secret.self, from: data), !secret.key.isEmpty,
              secret.address == endpoint.absoluteString else { throw ChatSetupError.changedAddress }
        return ChatProfile(endpoint: endpoint, model: info.model, key: secret.key)
    }
    func save(address: String, model: String, key: String) throws {
        let endpoint = try ChatAPI.validatedEndpoint(address.trimmingCharacters(in: .whitespacesAndNewlines))
        let url = endpoint.absoluteString
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 160, !name.contains(where: { $0.isWhitespace }),
              !name.lowercased().hasPrefix("sk-"), value.isEmpty || value != name else {
            throw ChatSetupError.invalidModel
        }
        if value.isEmpty {
            guard let existing = info else { throw ChatSetupError.missing }
            guard existing.address == url else { throw ChatSetupError.changedAddress }
        } else {
            guard value.utf8.count <= 4096, value.utf8.allSatisfy({ (33...126).contains($0) }),
                  !url.contains(value) else { throw ChatSetupError.invalidKey }
            try vault.replace(JSONEncoder().encode(Secret(address: url, key: value)))
        }
        prefs.set(["endpoint": url, "model": name], forKey: settingsKey)
    }
    func remove() throws {
        try vault.delete()
        prefs.removeObject(forKey: settingsKey)
    }
}

@MainActor
final class ChatSettings: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    private let account = ChatAccount()
    private let options = [
        ("请选择服务商", "", ""),
        ("DeepSeek", "https://api.deepseek.com/chat/completions", "deepseek-flash"),
        ("OpenAI", "https://api.openai.com/v1/chat/completions", "gpt-5.4-mini"),
        ("自定义 · 兼容 Chat Completions", "", "")
    ]
    private var panel: NSPanel?
    private lazy var provider = NSPopUpButton(frame: .zero, pullsDown: false)
    private lazy var address = NSTextField()
    private lazy var model = NSTextField()
    private lazy var secret = NSSecureTextField()
    private lazy var feedback = NSTextField(wrappingLabelWithString: "")
    private lazy var forget = NSButton(title: "移除配置…", target: self, action: #selector(remove))
    private lazy var portal = NSButton(title: "去官网获取密钥 ↗", target: self, action: #selector(openPortal))
    var onChange: (() -> Void)?
    var isConfigured: Bool { account.info != nil }
    var providerLabel: String {
        guard let info = account.info else { return "" }
        return URL(string: info.address)?.host ?? ""
    }
    func load() throws -> ChatProfile { try account.load() }

    func show(near anchor: NSWindow) {
        if panel == nil { panel = buildPanel() }
        guard let panel else { return }
        NSApp.activate(ignoringOtherApps: true)
        if !panel.isVisible {
            let info = account.info
            let id = info.map { saved in
                options.firstIndex(where: { $0.1 == saved.address }) ?? options.count - 1
            } ?? 0
            provider.selectItem(at: id)
            selectProvider()
            if let info {
                address.stringValue = info.address
                model.stringValue = info.model
                updateHint()
            }
            forget.isHidden = !isConfigured
            let area = anchor.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? anchor.frame
            let w = panel.frame.width, h = panel.frame.height
            let x = anchor.frame.midX < area.midX ? anchor.frame.maxX + 12 : anchor.frame.minX - w - 12
            panel.setFrameOrigin(NSPoint(x: max(area.minX, min(area.maxX - w, x)),
                                         y: max(area.minY, min(area.maxY - h, anchor.frame.midY - h/2))))
        }
        panel.makeKeyAndOrderFront(nil)
    }

    private func buildPanel() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 412),
                        styleMask: [.titled, .closable], backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.level = .floating
        p.title = "小栗 · 聊天设置"
        p.delegate = self
        p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let host = p.contentView!
        func label(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat,
                   size: CGFloat = 13, weight: NSFont.Weight = .regular,
                   color: NSColor = .labelColor) {
            let item = NSTextField(wrappingLabelWithString: text)
            item.frame = NSRect(x: x, y: y, width: width, height: height)
            item.font = .systemFont(ofSize: size, weight: weight)
            item.textColor = color
            host.addSubview(item)
        }
        let icon = NSImageView(frame: NSRect(x: 22, y: 356, width: 33, height: 33))
        icon.image = NSImage(systemSymbolName: "bubble.left.and.bubble.right.fill", accessibilityDescription: nil)
        icon.contentTintColor = .systemOrange
        icon.imageScaling = .scaleProportionallyUpOrDown
        host.addSubview(icon)
        label("连接聊天服务", x: 65, y: 358, width: 365, height: 27, size: 19, weight: .semibold)
        label("发送时，服务商会收到你的消息、近期对话和相关记忆。服务商可能按用量收费。保存设置不会发起请求。",
              x: 24, y: 302, width: 432, height: 46, size: 13)
        let rows: [(String, NSControl)] = [("服务商", provider), ("完整地址", address), ("模型 ID", model), ("API 密钥", secret)]
        for (i, row) in rows.enumerated() {
            let y = CGFloat(265 - i*40)
            label(row.0, x: 24, y: y+2, width: 82, height: 20, weight: .medium)
            let field = row.1
            field.setAccessibilityLabel(row.0)
            field.frame = NSRect(x: 108, y: y, width: 348, height: 26)
            if let input = field as? NSTextField {
                input.bezelStyle = .roundedBezel
                input.lineBreakMode = .byTruncatingMiddle
                input.usesSingleLineMode = true
                input.cell?.isScrollable = true
                input.font = .systemFont(ofSize: 13)
            }
            host.addSubview(field)
        }
        provider.addItems(withTitles: options.map { $0.0 })
        provider.target = self
        provider.action = #selector(selectProvider)
        address.placeholderString = "https://…/v1/chat/completions"
        address.delegate = self
        model.placeholderString = "服务商提供的模型名称"
        label("密钥只保存在这台 Mac 的钥匙串中。",
              x: 24, y: 114, width: 273, height: 21, size: 12, color: .secondaryLabelColor)
        portal.isBordered = false
        portal.contentTintColor = .linkColor
        portal.font = .systemFont(ofSize: 12)
        portal.frame = NSRect(x: 310, y: 113, width: 145, height: 25)
        host.addSubview(portal)
        feedback.frame = NSRect(x: 24, y: 67, width: 432, height: 42)
        feedback.font = .systemFont(ofSize: 12)
        feedback.textColor = .systemRed
        host.addSubview(feedback)
        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelPanel))
        let save = NSButton(title: "保存设置", target: self, action: #selector(saveProfile))
        cancel.keyEquivalent = "\u{1b}"
        save.keyEquivalent = "\r"
        forget.frame = NSRect(x: 17, y: 16, width: 110, height: 32)
        cancel.frame = NSRect(x: 269, y: 16, width: 84, height: 32)
        save.frame = NSRect(x: 354, y: 16, width: 108, height: 32)
        for button in [forget,cancel,save] { host.addSubview(button) }
        p.initialFirstResponder = provider
        return p
    }

    @objc private func openPortal() {
        let links = [1: "https://platform.deepseek.com/api_keys", 2: "https://platform.openai.com/api-keys"]
        guard let link = links[provider.indexOfSelectedItem], let url = URL(string: link) else { return }
        NSWorkspace.shared.open(url)
    }
    @objc private func selectProvider() {
        let index = provider.indexOfSelectedItem
        guard options.indices.contains(index) else { return }
        let choice = options[index]
        portal.isHidden = index != 1 && index != 2
        address.stringValue = choice.1
        address.isEditable = index == options.count - 1
        address.isSelectable = index != 0
        model.stringValue = choice.2
        model.isEnabled = index != 0
        secret.isEnabled = index != 0
        updateHint()
        if panel?.isVisible == true {
            panel?.makeFirstResponder(address.isEditable ? address : secret)
        }
    }
    func controlTextDidChange(_ obj: Notification) {
        if obj.object as? NSTextField === address { updateHint() }
    }
    private func updateHint() {
        secret.stringValue = ""
        feedback.stringValue = ""
        let same = account.info?.address == address.stringValue
        secret.placeholderString = same ? "已保存，留空可继续使用原密钥" : "请粘贴该服务商的 API 密钥"
    }
    func windowWillClose(_ notification: Notification) {
        panel?.makeFirstResponder(nil)
        secret.stringValue = ""
    }
    @objc private func cancelPanel() { panel?.close() }
    @objc private func saveProfile() {
        guard provider.indexOfSelectedItem > 0 else {
            feedback.stringValue = "请选择聊天服务商。"
            return
        }
        do {
            try account.save(address: address.stringValue, model: model.stringValue, key: secret.stringValue)
            panel?.close()
            onChange?()
        } catch { feedback.stringValue = error.localizedDescription }
    }
    @objc private func remove() {
        guard let panel else { return }
        let alert = NSAlert()
        alert.messageText = "移除聊天配置和本机密钥？"
        alert.informativeText = "聊天记录和记忆会保留。再次配置服务后就能继续聊天。"
        alert.addButton(withTitle: "移除")
        alert.addButton(withTitle: "取消")
        alert.beginSheetModal(for: panel) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            do {
                try self.account.remove()
                self.panel?.close()
                self.onChange?()
            } catch { self.feedback.stringValue = error.localizedDescription }
        }
    }
}
