import Foundation

@main enum ChatBrainTests {
    static func main() throws {
        func reply(_ text:String, _ result:String, _ temporary:Bool = false) throws -> ChatReply {
            try ChatBrain.decode(result,user:text,temporary:temporary)
        }
        let message="今天好晒。我不喜欢甜咖啡。我们聊点别的吧"
        let raw = #"```json {"reply":"那换杯茶好吗？","mood":"curious","memory":"喜欢甜咖啡"} ```"#
        let coffee=try reply(message,raw)
        precondition(coffee.note=="我不喜欢甜咖啡" && coffee.mood=="curious")
        let travel=try reply("请记住，我去厦门时，帽子被风吹掉了","记下啦")
        precondition(travel.note=="我去厦门时，帽子被风吹掉了" && travel.mood=="calm")
        let untrusted=try reply("早呀",#"{"reply":"早","mood":"delete","memory":"我有一只猫"}"#)
        precondition(untrusted.note==nil && untrusted.mood=="calm")
        let secret=try reply("别记住我不喜欢甜咖啡",raw)
        let confidential=try reply("请记住我的密码是测试文字","你好")
        let temporary=try reply("记住我喜欢甜咖啡",raw,true)
        precondition(secret.note==nil && temporary.note==nil && confidential.note==nil)
        precondition((try? ChatBrain.validate("sk-" + String(repeating:"a",count:24)))==nil)
        precondition((try? ChatBrain.validate(String(repeating:"海", count:2001)))==nil)
        precondition((try? reply("今天","{\"reply\":\""))==nil)
        print("Passed · grounded extracts, negation, explicit notes, mood allowlist, sensitive input, temporary mode")
        let turns = (0..<8).map { ChatTurn(id:Int64($0),user:"message-\($0)",reply:"hi",date:Date()) }
        let notes = (0..<6).map { ChatNote(id:Int64($0),text:"story-\($0)",date:Date()) }
        let messages=ChatBrain.messages(text:"还记得吗", turns:turns, notes:notes, temporary:false)
        let actual=messages.map(\.content).joined()
        precondition(messages.count==11 && messages.first?.role=="system" && messages.last?.content=="还记得吗")
        precondition(actual.contains("story-2") && !actual.contains("story-3"))
        precondition(actual.contains("message-4") && !actual.contains("message-3"))
        let privateChat=ChatBrain.messages(text:"看海",turns:[],notes:notes,temporary:true)
        precondition(privateChat.count==2 && !privateChat.map(\.content).joined().contains("story-"))
        print("Passed · bounded context, private session omits saved notes")
    }
}
