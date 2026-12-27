import Foundation

private final class StubTransport: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        precondition(request.httpMethod == "POST")
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer mock-token")
        precondition(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            let n = stream.read(&buffer, maxLength: buffer.count)
            precondition(n > 0)
            body.append(contentsOf: buffer.prefix(n))
        }
        let payload = try! JSONSerialization.jsonObject(with: body) as! [String: Any]
        precondition(payload["model"] as? String == "mock-model")
        precondition((payload["messages"] as? [[String: String]]) == [["role":"user","content":"你好"]])
        let url = request.url!
        switch url.host {
        case "api.deepseek.com":
            precondition(payload["thinking"] as? [String: String] == ["type":"disabled"] && payload.count == 3)
        case "api.openai.com":
            precondition(payload["store"] as? Bool == false && payload.count == 3)
        default: precondition(payload.count == 2)
        }
        if url.path == "/timeout" {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        if url.path == "/wait" { return }
        let status = Int(url.lastPathComponent) ?? 200
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        let json = status == 200 && url.path != "/empty"
            ? #"{"choices":[{"message":{"content":"  我在呀  "}}]}"#
            : #"{"error":"mock-token private-content"}"#
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main enum ChatAPITests {
    static func main() async throws {
        for invalid in ["http://example.invalid/chat", "https://example.invalid", "https://user:pass@example.invalid/chat",
                        "https://example.invalid/chat?key=q", "https://example.invalid/chat#x", "https://example.invalid:/chat",
                        "https://example.invalid:0/chat", "https://example.invalid:65536/chat", "https://example.invalid/bad path",
                        "https://example.invalid%40other/chat", "https:///nohost", "https://example.invalid\\@other/chat"] {
            precondition((try? ChatAPI.validatedEndpoint(invalid)) == nil)
        }
        let api = ChatAPI(transport: StubTransport.self)
        @Sendable func call(_ address: String, key: String = "mock-token") async throws -> String {
            try await api.complete(endpoint: ChatAPI.validatedEndpoint(address), model: "mock-model", key: key,
                                   messages: [WireMessage(role: "user", content: "你好")])
        }
        for host in ["api.deepseek.com", "api.openai.com", "api.deepseek.com.example.invalid:8443"] {
            let answer = try await call("https://" + host + "/v1/chat/completions")
            precondition(answer == "我在呀")
        }
        for path in ["empty","302","400","401","402","403","404","429","500","timeout","bad-key"] {
            do {
                _ = try await call("https://example.invalid/" + path, key: path == "bad-key" ? "mock-token\nfoo" : "mock-token")
                fatalError("Unexpected success")
            } catch {
                precondition(!error.localizedDescription.contains("mock-token") && !error.localizedDescription.contains("private-content"))
                if path == "timeout" { precondition(error.localizedDescription.contains("超时")) }
            }
        }
        let task = Task { try await call("https://example.invalid/wait") }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        do {
            _ = try await task.value
            fatalError("Cancellation ignored")
        } catch is CancellationError {}
        print("Passed · HTTPS validation, provider payloads, response parsing, safe errors, timeout, cancellation")
    }
}
