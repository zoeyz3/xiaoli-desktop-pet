import Foundation

@main enum ChatStoreTests {
    enum TestError: Error { case failed(String) }
    static func main() throws {
        func check(_ value: Bool, _ name: String) throws {
            guard value else { throw TestError.failed(name) }
        }
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("xiaoli-memory-" + UUID().uuidString)
        let file = folder.appendingPathComponent("chat.sqlite")
        defer { try? files.removeItem(at: folder) }
        let ocean = "上次用户和妈妈去了厦门，风吹走了帽子。"
        let nickname = "用户希望被称呼为小贝。"
        let code = "'; DROP TABLE notes; --\u{0}🌰"
        do {
            let initial = try ChatStore(url: file)
            try check(try initial.notes().isEmpty, "new store")
            for (url, mode) in [(file, 0o600), (folder, 0o700)] {
                let attrs = try files.attributesOfItem(atPath: url.path)
                try check(attrs[.posixPermissions] as? Int == mode, "file mode")
            }
            try initial.append(user: "去厦门", reply: "嗯嗯", note: ocean)
            try initial.append(user: "你还记得帽子吗", reply: "记得呀", note: "  " + ocean + "\n")
            try initial.append(user: "叫我小贝", reply: "好！", note: nickname)
            try initial.append(user: "Tea", reply: "一起喝", note: "I prefer Earl Grey tea.")
            try initial.append(user: "随便聊聊", reply: "帽子", note: " \n")
            try initial.append(user: code, reply: code, note: nil)
        }
        let store = try ChatStore(url: file)
        try check(try store.notes().count == 3, "deduplicated after reopen")
        try check(try store.recent(limit: 2).map(\.user) == ["随便聊聊", code], "recent order and escaping")
        try check(try store.history(limit: -10).isEmpty, "invalid limit")
        try check(try store.relevant(to: "明天又要去厦门啦", limit: 2).map(\.text) == [ocean], "place")
        try check(try store.relevant(to: "我叫什么名字呀", limit: 1).first?.text == nickname, "nickname")
        try check(try store.relevant(to: "Tea?", limit: 1).first?.text.contains("Grey") == true, "English")
        try check(try store.relevant(to: "你还记得什么？", limit: 2).count == 2, "general recall")
        try check(try store.relevant(to: "今天天气真好", limit: 5).isEmpty, "unrelated")
        try check(try store.relevant(to: "", limit: 2).isEmpty, "empty query")
        print("Passed · file modes, persistence, deduplication, escaping, bounded recall, relevance")

        let id = try store.notes().first { $0.text == ocean }!.id
        do {
            try store.edit(id: id, text: "   ")
            throw TestError.failed("empty edit accepted")
        } catch let error as TestError { throw error }
        catch { /* expected */ }
        try check(try store.recent(limit: 20).count == 6, "invalid edit preserved context")
        try store.edit(id: id, text: "其实是在青岛散步。")
        try check(try store.recent(limit: 20).isEmpty, "old replies excluded")
        try check(try store.history(limit: 20).count == 4, "both original sources removed")
        try check(try store.relevant(to: "去厦门", limit: 5).isEmpty, "old note no longer matched")
        try check(try store.relevant(to: "青岛", limit: 5).first?.id == id, "edited note available")
        try store.append(user: "你好", reply: "嗨", note: nil)
        try check(try store.recent(limit: 20).count == 1, "new conversation")
        let nameID = try store.notes().first { $0.text == nickname }!.id
        try store.forget(id: nameID)
        try check(try store.notes().count == 2, "one forgotten")
        try check(try store.recent(limit: 20).isEmpty, "no stale context")
        try check(try store.history(limit: 20).map(\.user) == ["Tea", "随便聊聊", code, "你好"], "local history")
        try store.clearHistory()
        try check(try store.history(limit: 1).isEmpty, "cleared turns")
        try check(try store.notes().count == 2, "retained notes")
        try store.append(user: "今天", reply: "嗯", note: "今天去看海")
        try store.clear()
        let reopened = try ChatStore(url: file)
        try check(try reopened.history(limit: 2).isEmpty && reopened.notes().isEmpty, "erased on disk")
        print("Passed · edit, forget, stale context isolation, local-only history, clear")
    }
}
