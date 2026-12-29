import AppKit
import CryptoKit
import Network
import Security

enum LoginError: LocalizedError {
    case callback, timeout, denied, invalid, scope, expired, catalog, network

    var errorDescription: String? {
        switch self {
        case .callback: "Couldn’t start browser sign-in. Try again."
        case .timeout: "Sign-in timed out. Start again."
        case .denied: "Sign-in was canceled or denied."
        case .invalid: "Couldn’t verify the account. Please sign in again."
        case .scope: "ChatGPT plan access wasn’t granted. Check plan eligibility and approve model access."
        case .expired: "Please reconnect your account in Quick Ask settings."
        case .catalog: "Couldn’t load models for this ChatGPT account. Try reconnecting."
        case .network: "Couldn’t reach the sign-in service. Try again."
        }
    }
}

struct BrowserLogin {
    let state = UUID().uuidString
    let nonce = UUID().uuidString
    let proof = RouterLogin()

    static func form(_ values: [String: String]) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return values.map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: safe) ?? "")
        }.joined(separator: "&")
    }

    func authorization(provider: AskProvider, callback: String, host: String, client: String?) -> URL {
        var fields = ["state": state, "code_challenge": proof.challenge, "code_challenge_method": "S256"]
        if provider == .router {
            fields["callback_url"] = callback
            fields["key_label"] = "Match Island"
            return URL(string: "https://openrouter.ai/auth?" + Self.form(fields))!
        }
        fields["redirect_uri"] = callback
        fields["nonce"] = nonce
        fields["client_id"] = client ?? "dynamic_agent_client"
        if client == nil { fields["agent_name_hint"] = "Match Island" }
        fields["ext_agent_host_id"] = host
        fields["resource"] = ChatPlan.resource
        fields["response_type"] = "code"
        fields["scope"] = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
        return URL(string: "https://auth.openai.com/api/accounts/authorize?" + Self.form(fields))!
    }

    struct Reply {
        let code: String
        let client: String?
        let callback: String
    }

    func parse(_ target: String, callback: String) throws -> Reply? {
        guard target.hasPrefix("/auth/callback?"), let parts = URLComponents(string: target),
              parts.path == "/auth/callback", let items = parts.queryItems else { return nil }
        func field(_ key: String) -> String? {
            let values = items.filter { $0.name == key }
            return values.count == 1 ? values[0].value : nil
        }
        guard field("state") == state else { return nil }
        if items.contains(where: { $0.name == "error" }) { throw LoginError.denied }
        guard let code = field("code"), !code.isEmpty else { throw LoginError.invalid }
        return Reply(code: code, client: field("client_id"), callback: callback)
    }

    // Listen only on IPv4 loopback and tear down the ephemeral port on every exit.
    @MainActor func receive(provider: AskProvider, host: String, client: String?,
                            launch: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }) async throws -> Reply {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: params)
        let (events, sink) = AsyncThrowingStream<Reply, Error>.makeStream()
        let timeout = Task {
            try await Task.sleep(for: .seconds(300))
            sink.finish(throwing: LoginError.timeout)
        }
        defer { listener.cancel(); timeout.cancel(); sink.finish() }
        listener.stateUpdateHandler = { [weak listener] status in
            switch status {
            case .ready:
                guard let port = listener?.port else { sink.finish(throwing: LoginError.callback); return }
                let callback = "http://127.0.0.1:\(port.rawValue)/auth/callback"
                let url = authorization(provider: provider, callback: callback, host: host, client: client)
                DispatchQueue.main.async {
                    if !launch(url) { sink.finish(throwing: LoginError.callback) }
                }
            case .failed: sink.finish(throwing: LoginError.callback)
            default: break
            }
        }
        listener.newConnectionHandler = { [weak listener] connection in
            guard let port = listener?.port else { connection.cancel(); return }
            let callback = "http://127.0.0.1:\(port.rawValue)/auth/callback"
            connection.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { connection.cancel() }
            @Sendable func read(_ previous: Data) {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { bytes, _, done, error in
                    guard let bytes, error == nil, previous.count + bytes.count <= 16384 else {
                        connection.cancel(); return
                    }
                    let data = previous + bytes
                    let request = String(decoding: data, as: UTF8.self)
                    guard let end = request.range(of: "\r\n\r\n") else {
                        if !done { read(data) } else { connection.cancel() }
                        return
                    }
                    let lines = request[..<end.lowerBound].components(separatedBy: "\r\n")
                    let start = lines[0].split(separator: " ")
                    guard start.count == 3, start[0] == "GET",
                          lines.contains(where: { $0.lowercased() == "host: 127.0.0.1:\(port.rawValue)" }) else {
                        connection.cancel(); return
                    }
                    do {
                        guard let result = try parse(String(start[1]), callback: callback) else {
                            connection.cancel(); return
                        }
                        sink.yield(result)
                    } catch { sink.finish(throwing: error) }
                    let response = "HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nConnection: close\r\n\r\nReturn to Match Island to check sign-in. You can close this tab."
                    connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                }
            }
            read(Data())
        }
        listener.start(queue: .main)
        for try await reply in events { try Task.checkCancellation(); return reply }
        throw CancellationError()
    }
}

struct ChatPlan: Codable {
    static let resource = "https://api.openai.com/v1"
    static let issuer = "https://auth.openai.com"
    static let permission = "chatgpt.tokens.use.direct"
    let client: String
    let subject: String
    let email: String?
    let access: String
    let refresh: String
    let expires: Date
    let scopes: String
    struct Model: Codable, Hashable {
        let slug: String
        let display_name: String
        let visibility: String
    }
    var models: [Model]

    static func saved() throws -> ChatPlan {
        let key = try AskProvider.chatGPT.credential()
        return try JSONDecoder().decode(Self.self, from: Data(key.utf8))
    }

    func save() throws {
        try AskProvider.chatGPT.store(String(decoding: JSONEncoder().encode(self), as: UTF8.self))
    }

    private static func request(_ url: String, form: [String: String]? = nil, bearer: String? = nil) async throws -> Data {
        var request = URLRequest(url: URL(string: url)!, timeoutInterval: 25)
        if let form {
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(BrowserLogin.form(form).utf8)
        }
        if let bearer { request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
        let (data, response) = try await AskSession.session.data(for: request)
        guard let code = (response as? HTTPURLResponse)?.statusCode else { throw LoginError.network }
        guard code == 200 else { throw code == 400 || code == 401 ? LoginError.expired : LoginError.network }
        return data
    }

    private struct Tokens: Decodable {
        let access_token: String
        let refresh_token: String?
        let id_token: String?
        let expires_in: Double
        let scope: String?
    }

    private static func tokens(_ fields: [String: String]) async throws -> Tokens {
        var body = fields
        body["resource"] = resource
        let data = try await request(issuer + "/api/accounts/oauth/token", form: body)
        let tokens = try JSONDecoder().decode(Tokens.self, from: data)
        guard !tokens.access_token.isEmpty, tokens.expires_in > 0 else { throw LoginError.invalid }
        return tokens
    }

    static func connect(_ reply: BrowserLogin.Reply, nonce: String, verifier: String,
                        client: String?, subject: String?) async throws -> Self {
        guard let issued = reply.client ?? client, !issued.isEmpty, issued != "dynamic_agent_client",
              client == nil || client == issued else { throw LoginError.invalid }
        let result = try await tokens(["grant_type": "authorization_code", "client_id": issued,
            "redirect_uri": reply.callback, "code": reply.code, "code_verifier": verifier])
        guard let jwt = result.id_token, let refresh = result.refresh_token, !refresh.isEmpty,
              let scope = result.scope, scope.split(separator: " ").contains(Substring(permission)) else { throw LoginError.scope }
        let jwks = try await request(issuer + "/.well-known/jwks.json")
        let identity = try verify(jwt, keys: jwks, audience: issued, nonce: nonce)
        guard subject == nil || subject == identity.sub else { throw LoginError.invalid }
        var plan = Self(client: issued, subject: identity.sub, email: identity.email, access: result.access_token,
                        refresh: refresh, expires: Date().addingTimeInterval(result.expires_in), scopes: scope, models: [])
        struct Catalog: Decodable { let models: [Model] }
        let data = try await request(resource + "/models", bearer: plan.access)
        plan.models = try JSONDecoder().decode(Catalog.self, from: data).models.filter { $0.visibility == "list" }
        guard !plan.models.isEmpty else { throw LoginError.catalog }
        return plan
    }

    func revoke() async throws {
        let discovery = try await Self.request(Self.issuer + "/.well-known/openid-configuration")
        guard let metadata = try JSONSerialization.jsonObject(with: discovery) as? [String: Any],
              let endpoint = metadata["revocation_endpoint"] as? String,
              endpoint.hasPrefix(Self.issuer + "/") else { throw LoginError.invalid }
        _ = try await Self.request(endpoint, form: ["token": refresh, "token_type_hint": "refresh_token", "client_id": client])
    }

    @MainActor static func answer(_ input: String, model: String, instruction: String) async throws -> QuickReply {
        var plan = try saved()
        if plan.expires.timeIntervalSinceNow < 90 {
            let result = try await tokens(["grant_type": "refresh_token", "client_id": plan.client, "refresh_token": plan.refresh])
            let scope = result.scope ?? plan.scopes
            guard scope.split(separator: " ").contains(Substring(permission)) else { throw LoginError.scope }
            try Task.checkCancellation()
            guard try saved().refresh == plan.refresh else { throw LoginError.expired }
            plan = Self(client: plan.client, subject: plan.subject, email: plan.email, access: result.access_token,
                        refresh: result.refresh_token ?? plan.refresh, expires: Date().addingTimeInterval(result.expires_in),
                        scopes: scope, models: plan.models)
            try plan.save()
        }
        return try await responses(input, model: model, instruction: instruction, token: plan.access)
    }

    static func payload(_ input: String, model: String, instruction: String) -> [String: Any] {
        ["model": model, "instructions": instruction, "store": false, "stream": true,
         "input": [["role": "user", "content": input]],
         "tools": [["type": "web_search"]], "tool_choice": "auto"]
    }

    static func reply(_ response: [String: Any]) throws -> QuickReply {
        let output = response["output"] as? [[String: Any]] ?? []
        let blocks = output.filter { $0["type"] as? String == "message" }
            .flatMap { $0["content"] as? [[String: Any]] ?? [] }
        let text = blocks.compactMap { ($0["text"] ?? $0["refusal"]) as? String }.joined(separator: "\n")
        guard !text.isEmpty else { throw AskError.noAnswer }
        return QuickReply(text: text, sources: QuickReply.links(blocks.flatMap { $0["annotations"] as? [[String: Any]] ?? [] }))
    }

    // Some streams deliver the message before a metadata-only completion.
    struct ReplyStream {
        private var parts: [Int: [Int: String]] = [:]
        private var annotations: [[String: Any]] = []
        private var searchStatus: String?

        private mutating func record(_ block: [String: Any], output: Int, index: Int) {
            if let text = (block["text"] ?? block["refusal"]) as? String, !text.isEmpty {
                parts[output, default: [:]][index] = text
            }
            annotations += block["annotations"] as? [[String: Any]] ?? []
        }

        mutating func consume(_ event: [String: Any]) throws -> QuickReply? {
            let type = event["type"] as? String ?? ""
            let output = event["output_index"] as? Int ?? 0
            let index = event["content_index"] as? Int ?? 0
            let result = event["response"] as? [String: Any] ?? event
            switch type {
            case "response.output_text.delta", "response.refusal.delta":
                parts[output, default: [:]][index, default: ""] += event["delta"] as? String ?? ""
            case "response.output_text.done", "response.refusal.done":
                record(event, output: output, index: index)
            case "response.output_text.annotation.added":
                if let citation = event["annotation"] as? [String: Any] { annotations.append(citation) }
            case "response.content_part.done":
                if let block = event["part"] as? [String: Any] { record(block, output: output, index: index) }
            case "response.output_item.done":
                if let item = event["item"] as? [String: Any] {
                    if item["type"] as? String == "web_search_call" { searchStatus = item["status"] as? String }
                    if item["type"] as? String == "message" {
                        for (i, block) in (item["content"] as? [[String: Any]] ?? []).enumerated() {
                            record(block, output: output, index: i)
                        }
                    }
                }
            case "response.completed":
                if var reply = try? ChatPlan.reply(result) {
                    for link in QuickReply.links(annotations) where !reply.sources.contains(link) { reply.sources.append(link) }
                    return reply
                }
                let items = result["output"] as? [[String: Any]] ?? []
                if let search = items.last(where: { $0["type"] as? String == "web_search_call" }) {
                    searchStatus = search["status"] as? String
                }
                return try finish()
            case "response.incomplete":
                let details = result["incomplete_details"] as? [String: Any]
                let reason = details?["reason"] as? String ?? "unknown reason"
                throw AskError.provider("The model stopped before finishing (\(reason)).")
            case "error", "response.failed":
                let error = result["error"] as? [String: Any] ?? result
                throw AskError.provider(error["message"] as? String ?? "The model request failed.")
            default: break
            }
            return nil
        }

        func finish() throws -> QuickReply {
            let text = parts.keys.sorted().flatMap { key -> [String] in
                let blocks = parts[key] ?? [:]
                return blocks.keys.sorted().compactMap { blocks[$0] }
            }.joined(separator: "\n")
            guard !text.isEmpty else {
                if let searchStatus {
                    throw AskError.provider("Web search status was \(searchStatus). The model sent no answer.")
                }
                throw AskError.provider("The response ended without a message. Please retry.")
            }
            return QuickReply(text: text, sources: QuickReply.links(annotations))
        }
    }

    static func responses(_ input: String, model: String, instruction: String, token: String) async throws -> QuickReply {
        var request = URLRequest(url: URL(string: resource + "/responses")!, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload(input, model: model, instruction: instruction))
        let (bytes, response) = try await AskSession.session.bytes(for: request)
        defer { bytes.task.cancel() }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw LoginError.expired }
        guard status == 200 else {
            var data = Data()
            for try await byte in bytes.prefix(16384) { data.append(byte) }
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let error = json["error"] as? [String: Any], let message = error["message"] as? String {
                throw AskError.provider(message)
            }
            throw AskError.status(status)
        }
        var stream = ReplyStream()
        for try await line in bytes.lines where line.hasPrefix("data:") {
            try Task.checkCancellation()
            let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if data == "[DONE]" { return try stream.finish() }
            guard let event = try JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any] else { continue }
            if let reply = try stream.consume(event) { return reply }
        }
        throw AskError.provider("The connection closed before the answer finished. Please retry.")
    }
}

extension ChatPlan {
    struct Identity { let sub: String; let email: String? }

    static func verify(_ jwt: String, keys: Data, audience: String, nonce: String) throws -> Identity {
        func decode(_ value: String) throws -> Data {
            let raw = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            guard let data = Data(base64Encoded: raw + String(repeating: "=", count: (4 - raw.count % 4) % 4)),
                  !data.isEmpty else { throw LoginError.invalid }
            return data
        }
        // SecKey imports RSA public keys in PKCS #1 DER format.
        func der(_ tag: UInt8, _ data: Data) -> Data {
            var bytes = data
            if tag == 2, let first = bytes.first, first >= 128 { bytes.insert(0, at: 0) }
            var length = bytes.count
            var encoded = [UInt8(length & 255)]
            if length >= 128 {
                length >>= 8
                while length > 0 { encoded.insert(UInt8(length & 255), at: 0); length >>= 8 }
                encoded.insert(128 + UInt8(encoded.count), at: 0)
            }
            return Data([tag] + encoded) + bytes
        }
        let parts = jwt.components(separatedBy: ".")
        guard parts.count == 3,
              let header = try JSONSerialization.jsonObject(with: decode(parts[0])) as? [String: Any],
              header["alg"] as? String == "RS256", let kid = header["kid"] as? String,
              let set = try JSONSerialization.jsonObject(with: keys) as? [String: Any],
              let entries = set["keys"] as? [[String: Any]],
              let entry = entries.first(where: { $0["kid"] as? String == kid && $0["kty"] as? String == "RSA" }),
              let n = entry["n"] as? String, let e = entry["e"] as? String else { throw LoginError.invalid }
        let bytes = try der(48, der(2, decode(n)) + der(2, decode(e)))
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary
        guard let key = SecKeyCreateWithData(bytes as CFData, attributes, nil),
              SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256,
                Data((parts[0] + "." + parts[1]).utf8) as CFData, try decode(parts[2]) as CFData, nil),
              let claims = try JSONSerialization.jsonObject(with: decode(parts[1])) as? [String: Any],
              claims["iss"] as? String == issuer, claims["nonce"] as? String == nonce,
              let expiration = claims["exp"] as? Double, expiration > Date().timeIntervalSince1970,
              let sub = claims["sub"] as? String, !sub.isEmpty else { throw LoginError.invalid }
        let audiences = claims["aud"] as? [String] ?? [claims["aud"] as? String ?? ""]
        guard audiences.contains(audience), audiences.count == 1 || claims["azp"] as? String == audience else {
            throw LoginError.invalid
        }
        return Identity(sub: sub, email: claims["email"] as? String)
    }
}
