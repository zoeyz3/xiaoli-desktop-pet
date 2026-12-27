import Foundation
import SQLite3

struct ChatTurn: Sendable {
    let id: Int64
    let user: String
    let reply: String
    let date: Date
}

struct ChatNote: Sendable {
    let id: Int64
    let text: String
    let date: Date
}

/// One connection, used serially. Only recent() and relevant() supply model context.
final class ChatStore {
    private let db: OpaquePointer
    private enum Value { case number(Int64), text(String), time(Double) }
    private enum Failure: LocalizedError {
        case database, emptyNote, missingNote, duplicateNote
        var errorDescription: String? {
            switch self {
            case .database: return "读写本机聊天记录失败，请检查磁盘空间和文件权限。"
            case .emptyNote: return "记忆内容不能为空。"
            case .missingNote: return "这条记忆已被删除。"
            case .duplicateNote: return "小栗已经记住这句话了。原来的记忆没有更改。"
            }
        }
    }

    init(url: URL? = nil) throws {
        let files = FileManager.default
        let file: URL
        if let url {
            guard url.isFileURL else { throw Failure.database }
            file = url
        } else {
            let base = try files.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                     appropriateFor: nil, create: true)
            file = base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "io.github.zoeyz3.xiaoli-puff")
                .appendingPathComponent("chat.sqlite")
        }
        let folder = file.deletingLastPathComponent()
        try files.createDirectory(at: folder, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        if url == nil { try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        // macOS aliases /var and /tmp. Resolve the directory, but never a database symlink.
        guard let absolute = realpath(folder.path, nil) else { throw Failure.database }
        defer { free(absolute) }
        let path = String(cString: absolute) + "/" + file.lastPathComponent
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw Failure.database
        }
        db = handle
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        let schema = """
        PRAGMA secure_delete=ON;
        PRAGMA foreign_keys=ON;
        CREATE TABLE IF NOT EXISTS notes (
            id INTEGER PRIMARY KEY AUTOINCREMENT, text TEXT NOT NULL UNIQUE, created REAL NOT NULL
        );
        CREATE TABLE IF NOT EXISTS turns (
            id INTEGER PRIMARY KEY AUTOINCREMENT, user TEXT NOT NULL, reply TEXT NOT NULL,
            created REAL NOT NULL, note_id INTEGER REFERENCES notes(id) ON DELETE CASCADE,
            in_context INTEGER NOT NULL DEFAULT 1
        );
        CREATE INDEX IF NOT EXISTS note_sources ON turns(note_id);
        CREATE INDEX IF NOT EXISTS recent_turns ON turns(in_context, id);
        """
        guard sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK else { throw Failure.database }
    }
    deinit { sqlite3_close(db) }

    private func run(_ sql: String, _ values: [Value] = [], row: ((OpaquePointer) -> Void)? = nil) throws {
        var raw: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &raw, nil) == SQLITE_OK, let statement = raw else {
            throw Failure.database
        }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let code: Int32
            switch value {
            case let .number(n): code = sqlite3_bind_int64(statement, index, n)
            case let .time(t): code = sqlite3_bind_double(statement, index, t)
            case let .text(s):
                let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                code = sqlite3_bind_text(statement, index, s, Int32(s.utf8.count), copy)
            }
            guard code == SQLITE_OK else { throw Failure.database }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row?(statement)
            case SQLITE_DONE: return
            case SQLITE_CONSTRAINT: throw Failure.duplicateNote
            default: throw Failure.database
            }
        }
    }

    private static func string(_ row: OpaquePointer, _ column: Int32) -> String {
        let data = sqlite3_column_text(row, column)
        let count = Int(sqlite3_column_bytes(row, column))
        return String(decoding: UnsafeBufferPointer(start: data, count: count), as: UTF8.self)
    }

    private func transaction(_ change: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try change()
            try run("COMMIT")
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    func append(user: String, reply: String, note: String?) throws {
        let text = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let date = Value.time(Date().timeIntervalSince1970)
        try transaction {
            if !text.isEmpty {
                try run("""
                    INSERT INTO notes(text, created) VALUES(?, ?)
                    ON CONFLICT(text) DO UPDATE SET created=excluded.created
                    """, [.text(text), date])
            }
            try run("""
                INSERT INTO turns(user, reply, created, note_id)
                VALUES(?, ?, ?, (SELECT id FROM notes WHERE text=?))
                """, [.text(user), .text(reply), date, .text(text)])
        }
    }

    private func turns(limit: Int, contextOnly: Bool) throws -> [ChatTurn] {
        guard limit > 0 else { return [] }
        let filter = contextOnly ? "WHERE in_context=1" : ""
        var items = [ChatTurn]()
        try run("SELECT id,user,reply,created FROM turns \(filter) ORDER BY id DESC LIMIT ?",
                [.number(Int64(limit))]) { row in
            items.append(ChatTurn(id: sqlite3_column_int64(row, 0), user: Self.string(row, 1),
                                  reply: Self.string(row, 2),
                                  date: Date(timeIntervalSince1970: sqlite3_column_double(row, 3))))
        }
        return items.reversed()
    }

    func recent(limit: Int) throws -> [ChatTurn] { try turns(limit: limit, contextOnly: true) }
    func history(limit: Int) throws -> [ChatTurn] { try turns(limit: limit, contextOnly: false) }

    func notes() throws -> [ChatNote] {
        var items = [ChatNote]()
        try run("SELECT id,text,created FROM notes ORDER BY created DESC,id DESC") { row in
            items.append(ChatNote(id: sqlite3_column_int64(row, 0), text: Self.string(row, 1),
                                  date: Date(timeIntervalSince1970: sqlite3_column_double(row, 2))))
        }
        return items
    }

    func edit(id: Int64, text: String) throws {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw Failure.emptyNote }
        try transaction {
            try run("UPDATE notes SET text=?,created=? WHERE id=?",
                    [.text(clean), .time(Date().timeIntervalSince1970), .number(id)])
            guard sqlite3_changes(db) == 1 else { throw Failure.missingNote }
            try run("DELETE FROM turns WHERE note_id=?", [.number(id)])
            // A later reply might quote the old note. Keep unrelated turns local only.
            try run("UPDATE turns SET in_context=0 WHERE in_context=1")
        }
    }

    func forget(id: Int64) throws {
        try transaction {
            try run("DELETE FROM notes WHERE id=?", [.number(id)])
            if sqlite3_changes(db) > 0 { try run("UPDATE turns SET in_context=0 WHERE in_context=1") }
        }
    }

    func clearHistory() throws { try run("DELETE FROM turns") }
    func clear() throws {
        try transaction {
            try clearHistory()
            try run("DELETE FROM notes")
        }
    }
}

extension ChatStore {
    private static let noise: Set<String> = [
        "小栗","我","你","他","她","的","了","吗","啊","呢","呀","吧","在","是","有","叫","说","还","过","那","这",
        "和","会","想","能","去","要","都","用户","我们","知道","记得","记住","记忆","以前","之前","什么","怎么",
        "哪些","关于","今天","明天","昨天","最近","时候","事情","可能","一下","一个","可以","喜欢","最爱","爱好",
        "说过","我的","你的","我说","你说","我想","我是","你是","我有","我还","还记","你还","的吗","你记",
        "i","me","my","we","a","an","the","you","are","am","is","it","to","of","in","do","what","remember","like"
    ]

    // Word matches handle English and short Chinese words. Bigrams match names
    // and places even when the system word segmenter splits them differently.
    private static func terms(_ s: String) -> Set<String> {
        let text = s.lowercased()
        var tokens = Set<String>()
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { word, _, _, _ in
            if let word { tokens.insert(word) }
        }
        var prior = ""
        for c in text.unicodeScalars {
            if c.properties.isIdeographic && !noise.contains(String(c)) {
                if !prior.isEmpty { tokens.insert(prior + String(c)) }
                prior = String(c)
            } else { prior = "" }
        }
        if ["昵称","名字","称呼","我叫","叫我","用户叫","我的名","怎么叫","我是谁","nickname","my name","call me"].contains(where: text.contains) {
            tokens.insert("#name")
        }
        if ["喜欢","最爱","爱好","偏爱","love","like"].contains(where: text.contains) { tokens.insert("#likes") }
        return tokens.subtracting(noise)
    }

    func relevant(to query: String, limit: Int) throws -> [ChatNote] {
        guard limit > 0 else { return [] }
        let compact = query.lowercased().filter { $0.isLetter || $0.isNumber }
        if ["你还记得我吗","你记得我什么","你还记得什么","你记得什么","你都记得些什么","你记住了什么",
            "你还记得关于我的哪些事","你记得我说过什么","你还记得我说过什么","你记住了哪些事","还记得我吗",
            "whatdoyourememberaboutme"].contains(compact) {
            return Array(try notes().prefix(limit))
        }
        var keys = Self.terms(query)
        if keys.count > 1 && !compact.contains("喜欢什么") { keys.remove("#likes") }
        guard !keys.isEmpty else { return [] }
        let hits: [(ChatNote, Int)] = try notes().compactMap { note in
            let common = keys.intersection(Self.terms(note.text))
            let score = common.reduce(0) { $0 + min(4, $1.count) }
            return score > 0 ? (note, score) : nil
        }
        return hits.sorted { $0.1 > $1.1 }.prefix(limit).map { $0.0 }
    }
}
