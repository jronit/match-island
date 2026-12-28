import SwiftUI
import CryptoKit
import Security

// Each checkout gets a separate Keychain account and OAuth registration.
// Tests and unsigned tools without bundle metadata get an ephemeral namespace.
struct AskInstallation {
    static let current = AskInstallation(id: (Bundle.main.object(forInfoDictionaryKey: "MatchIslandInstallation") as? String)
        .flatMap(UUID.init(uuidString:)) ?? UUID())
    let id: UUID
    var account: String { "ChatGPT." + id.uuidString }
    func preference(_ name: String) -> String { "ask." + id.uuidString + "." + name }
}

enum AskProvider: String, CaseIterable {
    case chatGPT = "ChatGPT", router = "OpenRouter", openAI = "OpenAI", claude = "Claude", gemini = "Gemini", ollama = "Ollama"

    var endpoint: String {
        switch self {
        case .router: "https://openrouter.ai/api/v1"
        case .chatGPT, .openAI: "https://api.openai.com/v1"
        case .claude: "https://api.anthropic.com/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta/openai"
        case .ollama: "http://127.0.0.1:11434/v1"
        }
    }

    var suggestedModel: String {
        switch self {
        case .chatGPT: ""
        case .router: "openai/gpt-4.1-mini"
        case .openAI: "gpt-4.1-mini"
        case .claude: "claude-haiku-4-5"
        case .gemini: "gemini-2.5-flash"
        case .ollama: "llama3.2"
        }
    }

    private var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.matchisland.quickask",
         kSecAttrSynchronizable as String: false,
         kSecAttrAccount as String: self == .chatGPT ? AskInstallation.current.account : rawValue]
    }

    func credential() throws -> String {
        var query = item
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { throw AskError.missing }
        guard status == errSecSuccess, let bytes = value as? Data,
              let token = String(data: bytes, encoding: .utf8) else { throw AskError.storage }
        return token
    }

    func store(_ token: String?) throws {
        guard let token else {
            let result = SecItemDelete(item as CFDictionary)
            guard result == errSecSuccess || result == errSecItemNotFound else { throw AskError.storage }
            return
        }
        let data = [kSecValueData as String: Data(token.utf8)]
        let result = SecItemUpdate(item as CFDictionary, data as CFDictionary)
        if result == errSecItemNotFound {
            let new = item.merging(data) { _, value in value }
            guard SecItemAdd(new as CFDictionary, nil) == errSecSuccess else { throw AskError.storage }
        } else if result != errSecSuccess { throw AskError.storage }
    }
}

enum AskError: LocalizedError {
    case storage, missing, noAnswer, status(Int), provider(String)
    var errorDescription: String? {
        switch self {
        case .provider(let message): message
        case .storage: "Couldn’t access the macOS Keychain."
        case .missing: "Connect your provider in Settings → Quick Ask."
        case .noAnswer: "No answer returned. Try a shorter question or a different model."
        case .status(401), .status(403): "Access denied. Check your key and model permissions."
        case .status(402): "Check your provider’s available credits."
        case .status(429): "Rate limit or quota reached. Try again later."
        case .status(400), .status(404): "Check the model ID and provider in Quick Ask settings."
        case .status(let code): "The provider returned an error (\(code))."
        }
    }
}

final class AskSession: NSObject, URLSessionTaskDelegate {
    static let session = URLSession(configuration: .ephemeral, delegate: AskSession(), delegateQueue: nil)

    // Never forward credentials or questions to a redirect destination.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func post(_ url: String, body: [String: Any], token: String? = nil) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: url)!, timeoutInterval: 25)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw AskError.status(code) }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AskError.noAnswer }
        return json
    }
}

struct RouterLogin {
    let verifier = UUID().uuidString + UUID().uuidString
    var challenge: String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    func exchange(_ code: String) async throws -> String {
        let result = try await AskSession.post("https://openrouter.ai/api/v1/auth/keys",
            body: ["code": code, "code_verifier": verifier, "code_challenge_method": "S256"])
        guard let key = result["key"] as? String, !key.isEmpty else { throw AskError.missing }
        return key
    }
}

struct QuickReply {
    let text: String
    var sources: [URL] = []

    // Keep destinations intact, but show each reference only once.
    func formatted() -> AttributedString {
        var result = AttributedString()
        var used = Set<URL>()
        func reference(_ url: URL) -> AttributedString {
            var host = url.host ?? "Source"
            if host.hasPrefix("www.") { host.removeFirst(4) }
            var label = AttributedString(host)
            label.link = url
            label.foregroundColor = .cyan
            used.insert(url)
            return label
        }
        var start = text.startIndex
        for match in Self.references.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            let group = match.range(at: 1).location == NSNotFound ? 2 : 1
            guard let whole = Range(match.range, in: text),
                  let target = Range(match.range(at: group), in: text),
                  let url = URL(string: String(text[target])), url.host != nil else { continue }
            result += AttributedString(String(text[start..<whole.lowerBound]))
            result += reference(url)
            start = whole.upperBound
        }
        result += AttributedString(String(text[start...]))
        for url in sources where !used.contains(url) {
            result += AttributedString("  ")
            result += reference(url)
        }
        return result
    }

    private static let references = try! NSRegularExpression(
        pattern: #"(?i)\[[^\]\n]*\]\((https?://(?:[^\s()]|\([^\s()]*\))+)\)|\b(https?://(?:[^\s<>()\]]|\([^\s()]*\))+?)(?=[\s<>)\]?!.,:;]*($|\s))"#)

    static func links(_ annotations: [[String: Any]]) -> [URL] {
        var seen = Set<URL>()
        return annotations.compactMap { item in
            let citation = item["url_citation"] as? [String: Any] ?? item
            guard let raw = citation["url"] as? String, let url = URL(string: raw),
                  url.scheme == "https", url.host != nil, seen.insert(url).inserted else { return nil }
            return url
        }
    }
}

@MainActor final class QuickAsk: ObservableObject {
    private let defaults: UserDefaults
    @Published var enabled: Bool {
        didSet { defaults.set(enabled, forKey: "ask.enabled"); clear() }
    }
    @Published var provider: AskProvider {
        didSet {
            defaults.set(provider.rawValue, forKey: "ask.provider")
            model = defaults.string(forKey: "ask.model." + provider.rawValue) ?? provider.suggestedModel
        }
    }
    @Published var model: String {
        didSet { defaults.set(model, forKey: "ask.model." + provider.rawValue); clear() }
    }
    @Published private(set) var sources: [URL] = []
    @Published var question = ""
    @Published private(set) var answer = ""
    @Published private(set) var busy = false
    @Published private(set) var failed = false
    private var task: Task<Void, Never>?
    var openSettings: () -> Void = {}

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.object(forKey: "ask.enabled") as? Bool ?? true
        let selected = AskProvider(rawValue: defaults.string(forKey: "ask.provider") ?? "") ?? .chatGPT
        provider = selected
        model = defaults.string(forKey: "ask.model." + selected.rawValue) ?? selected.suggestedModel
    }

    var height: CGFloat { enabled ? 34 + (answer.isEmpty ? 0 : 84) : 0 }

    func clear() {
        task?.cancel()
        task = nil
        busy = false
        question = ""
        sources = []
        answer = ""
        failed = false
    }

    static var instruction: String {
        "Answer directly in the user's language in one to three short sentences. If uncertain, say so. Current local time: \(Date.now.formatted()) (\(TimeZone.current.identifier))."
    }

    static func payload(_ question: String, model: String) -> [String: Any] {
        return ["model": model, "max_tokens": 192,
                "messages": [["role": "system", "content": instruction], ["role": "user", "content": question]]]
    }

    static func extract(_ response: [String: Any]) throws -> String {
        let choices = response["choices"] as? [[String: Any]]
        let message = choices?.first?["message"] as? [String: Any]
        guard let text = (message?["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { throw AskError.noAnswer }
        return text
    }

    private func generate(_ input: String, provider: AskProvider, model: String) async throws -> QuickReply {
        guard !model.isEmpty else { throw AskError.missing }
        let instruction = Self.instruction
        if provider == .chatGPT {
            return try await ChatPlan.answer(input, model: model, instruction: instruction)
        }
        let token = provider == .ollama ? nil : try provider.credential()
        if provider == .openAI, let token {
            return try await ChatPlan.responses(input, model: model, instruction: instruction, token: token)
        }
        let body = Self.payload(input, model: model)
        let response = try await AskSession.post(provider.endpoint + "/chat/completions", body: body, token: token)
        let choices = response["choices"] as? [[String: Any]]
        let message = choices?.first?["message"] as? [String: Any]
        let links = QuickReply.links(message?["annotations"] as? [[String: Any]] ?? [])
        return QuickReply(text: try Self.extract(response), sources: links)
    }

    func submit() {
        let input = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard enabled, !busy, !input.isEmpty else { return }
        busy = true
        answer = ""
        sources = []
        failed = false
        task = Task { [provider] in
            do {
                try Task.checkCancellation()
                let result = try await generate(input, provider: provider, model: name)
                try Task.checkCancellation()
                sources = result.sources
                answer = result.text
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
                answer = (error as? LoginError)?.errorDescription ?? (error as? AskError)?.errorDescription ?? "Couldn’t reach \(provider.rawValue). Check the connection and try again."
            }
            busy = false
        }
    }
}

struct QuickAskSettings: View {
    @ObservedObject var ask: QuickAsk
    @State private var secret = ""
    @State private var advanced = false
    @State private var connected = false
    @State private var models: [ChatPlan.Model] = []
    @State private var account = ""
    @State private var exchange: Task<Void, Never>?
    @State private var notice = ""

    var body: some View {
        Form {
            Section {
                Toggle("Show Quick Ask", isOn: $ask.enabled)
            } footer: {
                Text("ChatGPT and OpenAI API models decide when to use native web search. Availability and charges depend on your model and plan.")
            }
            if ask.enabled {
                Section {
                    Picker("Provider", selection: $ask.provider) {
                        ForEach(AskProvider.allCases, id: \.self) {
                            Text($0 == .openAI ? "OpenAI API" : $0.rawValue).tag($0)
                        }
                    }
                    .disabled(exchange != nil)
                    if ask.provider == .chatGPT {
                        if !models.isEmpty {
                            Picker("Model", selection: $ask.model) {
                                ForEach(models, id: \.slug) { Text($0.display_name).tag($0.slug) }
                            }
                        }
                    } else {
                        TextField("Model ID", text: $ask.model, prompt: Text(ask.provider.suggestedModel))
                            .autocorrectionDisabled()
                        if ask.model != ask.provider.suggestedModel {
                            Button("Use \(ask.provider.suggestedModel)") { ask.model = ask.provider.suggestedModel }
                        }
                    }
                } footer: {
                    Text(providerHint)
                }
                if ask.provider != .ollama {
                    Section {
                        if connected {
                            Label(account.isEmpty ? "Connected to \(ask.provider.rawValue)" : account, systemImage: "checkmark.circle.fill")
                        }
                        if exchange != nil {
                            HStack {
                                ProgressView().controlSize(.small)
                                Text("Connecting…")
                                Spacer()
                                Button("Cancel", action: reset)
                            }
                        } else {
                            if ask.provider == .chatGPT || ask.provider == .router {
                                Button(ask.provider == .chatGPT ? "Continue with ChatGPT" : "Sign in with OpenRouter",
                                       action: { signIn() })
                                    .buttonStyle(.borderedProminent)
                                if ask.provider == .chatGPT && !connected && UserDefaults.standard.string(forKey: AskInstallation.current.preference("client")) != nil {
                                    Button("Use another ChatGPT account") { signIn(newAccount: true) }
                                }
                            } else if ask.provider == .openAI {
                                Button("Switch to ChatGPT browser sign-in") { ask.provider = .chatGPT }
                            }
                            if ask.provider == .router {
                                DisclosureGroup("Advanced · API Key", isExpanded: $advanced) { keyField }
                            } else if ask.provider != .chatGPT {
                                keyField
                            }
                            if connected {
                                Button(ask.provider == .chatGPT ? "Sign Out" : "Remove Local Key", action: disconnect)
                            }
                        }
                        if !notice.isEmpty { Text(notice).foregroundStyle(.secondary) }
                    } footer: {
                        Text("Credentials are stored in macOS Keychain. Model requests include your local date, time, and time zone. No previous messages are sent.")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Quick Ask")
        .onAppear(perform: loadConnection)
        .onChange(of: ask.provider) { reset(); loadConnection() }
        .onChange(of: ask.enabled) { reset(); loadConnection() }
        .onDisappear(perform: reset)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
            if (notification.object as? NSWindow)?.contentView is NSHostingView<IslandSettings> { reset() }
        }
    }

    private var providerHint: String {
        switch ask.provider {
        case .chatGPT: "Authorize Match Island in your browser with an eligible ChatGPT plan. Usage counts toward your plan or credits."
        case .router: "Authorize in your browser. Choose an OpenRouter model ID. OpenRouter credits are separate from chat subscriptions."
        case .ollama: "Run Ollama locally on port 11434 and enter an installed model name."
        default: "Direct access requires an API key. For browser sign-in, select ChatGPT or OpenRouter above."
        }
    }

    private var keyField: some View {
        HStack {
            SecureField("API key", text: $secret).onSubmit(save)
            Button("Save Key", action: save).disabled(secret.isEmpty)
        }
    }

    private func reset() {
        exchange?.cancel()
        exchange = nil
        advanced = false
        secret = ""
        notice = ""
    }

    private func loadConnection() {
        models = []
        account = ""
        connected = false
        guard ask.enabled, ask.provider != .ollama else { return }
        if ask.provider == .chatGPT {
            guard let plan = try? ChatPlan.saved() else { return }
            models = plan.models
            account = plan.email ?? ""
            connected = true
            if !models.contains(where: { $0.slug == ask.model }) { ask.model = models.first?.slug ?? "" }
        } else {
            connected = (try? ask.provider.credential()) != nil
        }
    }

    private func signIn(newAccount: Bool = false) {
        reset()
        let provider = ask.provider
        let defaults = UserDefaults.standard
        let host = defaults.string(forKey: AskInstallation.current.preference("host")) ?? "urn:uuid:" + UUID().uuidString.lowercased()
        defaults.set(host, forKey: AskInstallation.current.preference("host"))
        let client = newAccount ? nil : defaults.string(forKey: AskInstallation.current.preference("client"))
        let subject = newAccount ? nil : defaults.string(forKey: AskInstallation.current.preference("subject"))
        notice = "Finish sign-in in your browser and return here."
        exchange = Task {
            do {
                let flow = BrowserLogin()
                let reply = try await flow.receive(provider: provider, host: host, client: client)
                if provider == .router {
                    let key = try await flow.proof.exchange(reply.code)
                    try Task.checkCancellation()
                    try provider.store(key)
                } else {
                    let plan = try await ChatPlan.connect(reply, nonce: flow.nonce, verifier: flow.proof.verifier,
                                                          client: client, subject: subject)
                    try Task.checkCancellation()
                    try plan.save()
                    defaults.set(plan.client, forKey: AskInstallation.current.preference("client"))
                    defaults.set(plan.subject, forKey: AskInstallation.current.preference("subject"))
                }
                ask.clear()
                loadConnection()
                notice = "Ready to ask a question."
            } catch {
                guard !Task.isCancelled else { return }
                notice = (error as? LoginError)?.errorDescription ?? (error as? AskError)?.errorDescription ?? "Couldn’t finish sign-in. Try again."
            }
            exchange = nil
        }
    }

    private func disconnect() {
        reset()
        ask.clear()
        let provider = ask.provider
        exchange = Task {
            do {
                if provider == .chatGPT {
                    let plan = try ChatPlan.saved()
                    do { try await plan.revoke() }
                    catch { notice = "Local sign-out only. Revoke access in ChatGPT settings." }
                }
                try provider.store(nil)
                if provider == .chatGPT && ask.provider == provider { ask.model = "" }
                if !Task.isCancelled { loadConnection() }
            } catch { notice = error.localizedDescription }
            if !Task.isCancelled { exchange = nil }
        }
    }

    private func save() {
        let value = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, ask.provider != .chatGPT else { return }
        do {
            try ask.provider.store(value)
            ask.clear()
            reset()
            loadConnection()
            notice = "Key saved."
        } catch { notice = error.localizedDescription }
    }
}

struct QuickAskBar: View {
    @ObservedObject var ask: QuickAsk
    let editing: Bool
    let setEditing: (Bool) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        if ask.enabled {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Button(action: ask.openSettings) { Image(systemName: "sparkles") }
                        .help("Quick Ask settings · \(ask.provider.rawValue)")
                        .accessibilityLabel("Quick Ask settings")
                    if editing && !ask.busy {
                        TextField("Ask \(ask.provider.rawValue)…", text: $ask.question)
                            .textFieldStyle(.plain)
                            .focused($focused)
                            .onAppear { focused = true }
                            .onSubmit { ask.submit() }
                            .onExitCommand { ask.clear(); setEditing(false) }
                            .onChange(of: ask.question) { _, value in
                                if value.count > 500 { ask.question = String(value.prefix(500)) }
                            }
                    } else {
                        Text(ask.question.isEmpty ? "Ask \(ask.provider.rawValue)…" : ask.question)
                            .foregroundStyle(ask.question.isEmpty ? IslandStyle.muted : IslandStyle.text)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture { if !ask.busy { setEditing(true) } }
                            .accessibilityAddTraits(.isButton)
                    }
                    if ask.busy {
                        ProgressView().controlSize(.small)
                    }
                    if editing || !ask.question.isEmpty {
                        Button { ask.clear(); setEditing(false) } label: { Image(systemName: "xmark") }
                            .accessibilityLabel(ask.busy ? "Cancel request" : "Clear question")
                    }
                    if !ask.busy {
                        Button { ask.submit() } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 18)) }
                            .disabled(ask.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityLabel("Ask")
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 11)
                .frame(height: 34)
                .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 11))
                if !ask.answer.isEmpty {
                    ScrollView {
                        Text(QuickReply(text: ask.answer, sources: ask.sources).formatted()).font(.system(size: 13)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if ask.failed {
                            Button("Quick Ask Settings…", action: ask.openSettings)
                        }
                    }
                    .frame(height: 76)
                }
            }
        }
    }
}
