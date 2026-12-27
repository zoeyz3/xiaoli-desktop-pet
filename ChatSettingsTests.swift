import Foundation

// All secrets and destinations here are synthetic. No real Keychain calls.
@main
enum ChatSettingsTests {
    private final class MemoryVault: ChatVault {
        var item: Data?
        var reads = 0
        var locked = false
        func read() throws -> Data {
            reads += 1
            guard let item else { throw ChatSetupError.missing }
            return item
        }
        func replace(_ data: Data) throws {
            if locked { throw ChatSetupError.keychain(-1) }
            item = data
        }
        func delete() throws {
            if locked { throw ChatSetupError.keychain(-1) }
            item = nil
        }
    }
    @MainActor static func main() throws {
        let suite = "XiaoliSettingsTests." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        let vault = MemoryVault()
        let account = ChatAccount(prefs: prefs, vault: vault)
        let address = "https://one.invalid/v1/chat/completions"
        let other = "https://two.invalid/v1/chat/completions"
        let key = UUID().uuidString
        func rejected(_ action: () throws -> Void) {
            do { try action(); preconditionFailure("Expected rejection") } catch {}
        }
        precondition(account.info == nil)
        rejected { try account.save(address: address, model: "model", key: "") }
        rejected { try account.save(address: address, model: key, key: key) }
        rejected { try account.save(address: address, model: "model", key: "bad\nheader") }
        rejected { try account.save(address: "http://one.invalid/chat", model: "model", key: key) }
        try account.save(address: address, model: "first", key: key)
        let first = prefs.persistentDomain(forName: suite)!
        precondition(!String(describing: first).contains(key) && vault.item != nil)
        try account.save(address: address, model: "second", key: "")
        precondition(account.info?.model == "second" && vault.reads == 0)
        rejected { try account.save(address: other, model: "second", key: "") }
        let loaded = try account.load()
        precondition(loaded.endpoint.absoluteString == address && loaded.key == key)
        vault.locked = true
        rejected { try account.save(address: other, model: "model", key: UUID().uuidString) }
        rejected { try account.remove() }
        precondition(account.info?.address == address)
        prefs.set(["endpoint": other, "model": "second"], forKey: "xiaoli.chat.provider")
        rejected { _ = try account.load() }
        vault.locked = false
        try account.remove()
        precondition(account.info == nil && vault.item == nil)
        print("Passed · profile validation, key separation, address binding, write failure, removal")
    }
}
