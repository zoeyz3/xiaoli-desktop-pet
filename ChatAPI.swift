import Foundation

struct WireMessage: Codable, Sendable {
    let role: String
    let content: String
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct ChatAPI: Sendable {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
    private struct Payload: Encodable {
        let model: String
        let messages: [WireMessage]
        let thinking: [String: String]?
        let store: Bool?
    }
    private struct ResultBody: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String }
            let message: Message
        }
        let choices: [Choice]
    }

    private let transport: URLProtocol.Type?
    init(transport: URLProtocol.Type? = nil) { self.transport = transport }

    static func validatedEndpoint(_ raw: String) throws -> URL {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let error = Failure("请填写完整的 HTTPS 聊天接口地址，地址里不能带账号、密钥或查询参数。")
        guard text.lowercased().hasPrefix("https://"),
              text.utf8.allSatisfy({ (33...126).contains($0) }),
              !text.contains("\\"), !text.contains("%"),
              let parts = URLComponents(string: text),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              let host = parts.host, !host.isEmpty,
              parts.path.count > 1, let url = parts.url else { throw error }
        let authority = text.dropFirst(8).prefix { $0 != "/" }
        if !authority.hasSuffix("]"), let colon = authority.lastIndex(of: ":") {
            let port = authority[authority.index(after: colon)...]
            guard port.allSatisfy(\.isNumber), let number = Int(port),
                  (1...65535).contains(number), parts.port == number else { throw error }
        }
        return url
    }

    func complete(endpoint: URL, model: String, key: String, messages: [WireMessage]) async throws -> String {
        try Task.checkCancellation()
        let url = try Self.validatedEndpoint(endpoint.absoluteString)
        let host = url.host?.lowercased()
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { throw Failure("请先填写模型名称。") }
        guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw Failure("请检查 API 密钥，里面不能含空格或换行。")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 40)
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload = Payload(model: model, messages: messages,
                              thinking: host == "api.deepseek.com" ? ["type": "disabled"] : nil,
                              store: host == "api.openai.com" ? false : nil)
        request.httpBody = try JSONEncoder().encode(payload)
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForResource = 60
        if let transport { config.protocolClasses = [transport] }
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            let (bytes, response) = try await session.bytes(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            switch status {
            case 200...299: break
            case 300...399: throw Failure("接口要求跳转，已停止发送。请填写最终的 HTTPS 接口地址。")
            case 401, 403: throw Failure("身份验证失败，请检查密钥和模型权限。")
            case 402: throw Failure("API 余额不足，请检查服务商账户。")
            case 404: throw Failure("找不到聊天接口或模型，请检查接口地址和模型名。")
            case 429: throw Failure("请求太频繁或额度已用完，请稍后再试或查看服务商额度。")
            case 500...599: throw Failure("聊天服务暂时不可用，请稍后再试。")
            default: throw Failure("聊天请求未通过，请检查接口地址、模型名称和输入长度。")
            }
            var data = Data()
            for try await byte in bytes {
                guard data.count < 1_048_576 else { throw Failure("回复太长了，请再试一次。") }
                data.append(byte)
            }
            try Task.checkCancellation()
            let result = try? JSONDecoder().decode(ResultBody.self, from: data)
            guard let content = result?.choices.first?.message.content.trimmingCharacters(in: .whitespacesAndNewlines),
                  !content.isEmpty else { throw Failure("没收到有效文字，请确认接口支持 Chat Completions。") }
            return content
        } catch let error as Failure {
            throw error
        } catch {
            // Never pass a provider response or a URLSession diagnostic to the UI.
            let code = (error as? URLError)?.code
            if Task.isCancelled || code == .cancelled || error is CancellationError { throw CancellationError() }
            if code == .timedOut { throw Failure("等回复超时了，稍后再试试。") }
            throw Failure("暂时连不上聊天服务，请检查网络和接口地址。")
        }
    }
}
