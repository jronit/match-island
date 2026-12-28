import WebKit
import AppKit
import SwiftUI
import Security

@main enum SettingsTests {
    // A fresh, in-memory test identity. Nothing is saved to Keychain.
    static func testIdentity() throws -> (String, Data) {
        func encoded(_ bytes: Data) -> String {
            bytes.base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        let options = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits as String: 2048] as [String: Any]
        guard let key = SecKeyCreateRandomKey(options as CFDictionary, nil), let pub = SecKeyCopyPublicKey(key),
              let publicData = SecKeyCopyExternalRepresentation(pub, nil) as Data? else { throw LoginError.invalid }
        // PKCS #1 public key for a 2048-bit modulus and exponent 65537.
        guard publicData.count == 270, publicData.suffix(5) == Data([2, 3, 1, 0, 1]) else { throw LoginError.invalid }
        let jwk = ["kty": "RSA", "kid": "fixture", "n": encoded(publicData.subdata(in: 9..<265)), "e": "AQAB"]
        let header = encoded(try JSONSerialization.data(withJSONObject: ["kid": "fixture", "alg": "RS256"]))
        let claims: [String: Any] = ["sub": "fixture", "iss": ChatPlan.issuer, "nonce": "expected", "aud": "client",
                                     "exp": Date().timeIntervalSince1970 + 60]
        let content = header + "." + encoded(try JSONSerialization.data(withJSONObject: claims))
        guard let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256,
                                                    Data(content.utf8) as CFData, nil) else { throw LoginError.invalid }
        return (content + "." + encoded(signature as Data), try JSONSerialization.data(withJSONObject: ["keys": [jwk]]))
    }

    @MainActor static func main() {
        let domain = "matchisland.harness.SettingsTests"
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        let presentation = delegate.presentation
        presentation.featureChanged = { [weak delegate] in delegate?.featureChanged($0, $1) }
        var failures = 0
        @MainActor func check(_ condition: Bool, _ message: String) {
            print(condition ? "pass" : "FAIL", message)
            if !condition { failures += 1 }
        }
        Task { @MainActor in
            check(IslandSettings.Section.allCases.last == .general, "General is last")
            let ask = presentation.ask
            check(!presentation.showsAll && presentation.askSpace == 0, "Quick Ask starts tucked away")
            presentation.showsAll = true
            let initialHeight = delegate.panelLayout(for: .dashboard)!.contentHeight
            ask.enabled = false
            check(delegate.panelLayout(for: .dashboard)!.contentHeight == initialHeight - 50, "Disabling Quick Ask releases its space")
            ask.enabled = true
            ask.provider = .ollama
            ask.model = "local-model"
            ask.question = "private draft"
            ask.provider = .openAI
            check(ask.question.isEmpty && ask.model == AskProvider.openAI.suggestedModel, "Switching providers clears the question")
            ask.provider = .ollama
            check(ask.model == "local-model", "Model is remembered by provider")
            let payload = QuickAsk.payload("hello", model: "test")
            let messages = payload["messages"] as? [[String: String]]
            check(messages?.count == 2 && messages?.last?["content"] == "hello", "One short request without history")
            let response = ["choices": [["message": ["content": "  Yes. "]]]]
            check((try? QuickAsk.extract(response)) == "Yes.", "Decodes provider reply")
            check((try? QuickAsk.extract([:])) == nil, "Rejects empty replies")
            for prompt in ["Today’s date?", "Next Barcelona game?", "Explain photosynthesis", "USD to GBP"] {
                let body = ChatPlan.payload(prompt, model: "chosen-model", instruction: QuickAsk.instruction)
                check(body["model"] as? String == "chosen-model" && body["input"] as? [[String:String]] == [["role":"user", "content":prompt]], "Selected model receives the original question")
                check(body["tool_choice"] as? String == "auto" && body["tools"] as? [[String:String]] == [["type":"web_search"]], "Native search is optional on every request")
            }
            do {
                var stream = ChatPlan.ReplyStream()
                _ = try stream.consume(["type":"response.output_item.done", "item":["type":"web_search_call", "status":"completed"]])
                for chunk in ["Live ", "answer"] {
                    _ = try stream.consume(["type":"response.output_text.delta", "output_index":1, "delta":chunk])
                }
                _ = try stream.consume(["type":"response.output_text.annotation.added", "annotation":["url":"https://example.org/rate"]])
                let recovered = try stream.consume(["type":"response.completed", "response":["output":[]]])
                check(recovered?.text == "Live answer" && recovered?.sources.count == 1, "Streamed search answer survives empty completion")
                _ = try stream.consume(["type":"response.output_text.done", "output_index":1, "text":"Live answer"])
                let done = try stream.finish()
                check(done.text == "Live answer", "Final text replaces deltas without duplication")
                do {
                    _ = try stream.consume(["type":"response.incomplete", "response":["incomplete_details":["reason":"max_output_tokens"]]])
                    check(false, "Reject incomplete replies")
                } catch { check(error.localizedDescription.contains("max_output_tokens"), "Preserve incomplete reason") }
            } catch { check(false, "Stream decoding failed: \(error)") }
            let longAnswer = String(repeating: "a", count: 701)
            let plain = try? ChatPlan.reply(["output": [["type":"message", "content":[["text":longAnswer]]]]])
            check(plain?.text == longAnswer && plain?.sources.isEmpty == true, "Uncited answers are relayed in full")
            let block: [String:Any] = ["text":"Answer", "annotations":[["url":"https://example.org/source"]]]
            let output: [[String:Any]] = [["type":"web_search_call"], ["type":"message","content":[block]]]
            let cited = try? ChatPlan.reply(["output":output])
            check(cited?.text == "Answer" && cited?.sources.first?.host == "example.org", "Return native citations")
            let url = URL(string: "https://www.example.org/article?id=2")!
            let formatted = QuickReply(text: "See [long title](\(url)) or https://news.test/story.", sources: [url]).rendered().content
            check(String(formatted.characters) == "See example.org or news.test.", "Compact inline links without duplicate sources")
            check(formatted.runs.compactMap { $0.link } == [url, URL(string: "https://news.test/story")!], "Links preserve destinations")
            let bold = QuickReply(text: "**Result:** £10\nCosts $10 and $20.").rendered()
            check(String(bold.content.characters) == "Result: £10\nCosts $10 and $20." && bold.formulas.isEmpty, "Markdown preserves currency and newlines")
            check(bold.content.runs.first?.inlinePresentationIntent?.contains(.stronglyEmphasized) == true, "Strong emphasis renders without asterisks")
            let math = QuickReply(text: #"**Answer:** \(\frac{1}{2}\) \[x^2\] $a_i$ $$\sqrt{2}$$ [source](https://example.org/x) <img src=x>"#).rendered()
            check(math.formulas.count == 4 && math.formulas.values.filter(\.display).count == 2, "Inline and display math delimiters")
            let literal = QuickReply(text: "Code: `$x$ **a**`").rendered()
            check(literal.formulas.isEmpty && String(literal.content.characters).contains("**a**"), "Code spans stay literal")
            do {
                let script = try String(contentsOfFile: "dist/Build.noindex/Match Island.app/Contents/Resources/katex.min.js", encoding: .utf8)
                let browser = WKWebView(frame: NSRect(x: 0,y: 0,width: 396,height: 76), configuration: MathAnswerView.configuration(script: script))
                let navigation = MathAnswerView.Coordinator()
                browser.navigationDelegate = navigation
                browser.loadHTMLString(math.html(), baseURL: nil)
                for _ in 0..<100 {
                    try await Task.sleep(for: .milliseconds(50))
                    if !browser.isLoading { break }
                }
                let valid = try await browser.evaluateJavaScript("""
                    document.querySelectorAll('math').length === 4 && !!document.querySelector('mfrac')
                    && !!document.querySelector('msup') && document.querySelector('strong')?.textContent === 'Answer:'
                    && document.querySelector('a')?.textContent === 'example.org' && !document.querySelector('img')
                    """)
                check(valid as? Bool == true, "Offline WebKit renders math, bold and compact links without model HTML")
            } catch { check(false, "Math rendering test: \(error)") }
            // Exercise both event paths without changing the user's clipboard.
            final class Editor: NSTextView {
                var actions: [String] = []
                override func copy(_ sender: Any?) { actions.append("copy") }
                override func cut(_ sender: Any?) { actions.append("cut") }
                override func pasteAsPlainText(_ sender: Any?) { actions.append("paste") }
            }
            let panel = IslandPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 50), styleMask: .borderless, backing: .buffered, defer: false)
            let editor = Editor(frame: panel.frame)
            panel.contentView = editor
            panel.isTyping = true
            panel.makeFirstResponder(editor)
            for (key, code) in [("c", 8), ("x", 7), ("v", 9)] {
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: UInt16(code))!
                if key == "v" { panel.sendEvent(event) } else { _ = panel.performKeyEquivalent(with: event) }
            }
            check(editor.actions == ["copy", "cut", "paste"], "Panel forwards clipboard shortcuts once to the focused editor")
            let installation = AskInstallation(id: UUID())
            let clone = AskInstallation(id: UUID())
            check(installation.account != clone.account && installation.preference("client") != clone.preference("client"),
                  "A clone uses separate ChatGPT credentials and registration")
            check(installation.account == AskInstallation(id: installation.id).account, "Rebuilding keeps the local namespace")
            let login = BrowserLogin()
            let callback = "http://127.0.0.1:50000/auth/callback"
            for provider in [AskProvider.chatGPT, .router] {
                let url = login.authorization(provider: provider, callback: callback, host: "urn:uuid:test", client: nil)
                check(!url.absoluteString.contains(login.proof.verifier) && url.absoluteString.contains("S256"), "Sign-in keeps the verifier local for \(provider)")
                check(url.absoluteString.contains(login.state), "Sign-in binds state for \(provider)")
            }
            let returning = login.authorization(provider: .chatGPT, callback: callback, host: "test", client: "registered")
            check(returning.absoluteString.contains("client_id=registered") && !returning.absoluteString.contains("agent_name_hint"), "Reuses the issued registration")
            check((try? login.parse("/auth/callback?state=wrong&code=fake", callback: callback)) == nil, "Ignores foreign callbacks")
            check((try? login.parse("/auth/callback?state=\(login.state)&error=access_denied&code=fake", callback: callback)) == nil, "Denial takes precedence")
            check((try? ChatPlan.verify("bad.token.value", keys: Data(), audience: "test", nonce: "test")) == nil, "Rejects invalid identity")
            do {
                let (token, keys) = try testIdentity()
                let identity = try ChatPlan.verify(token, keys: keys, audience: "client", nonce: "expected")
                check(identity.sub == "fixture", "Validates the signed identity")
                check((try? ChatPlan.verify(token, keys: keys, audience: "other", nonce: "expected")) == nil, "Rejects another client")
                check((try? ChatPlan.verify(token, keys: keys, audience: "client", nonce: "other")) == nil, "Rejects another sign-in attempt")
            } catch { check(false, "Test identity failed: \(error)") }
            do {
                let reply = try await login.receive(provider: .chatGPT, host: "test", client: nil) { url in
                    guard let redirect = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "redirect_uri" })?.value,
                          redirect.hasPrefix("http://127.0.0.1:") else { return false }
                    URLSession.shared.dataTask(with: URL(string: redirect + "?state=" + login.state + "&code=test&client_id=issued")!).resume()
                    return true
                }
                check(reply.code == "test" && reply.client == "issued", "Loopback callback receives the browser response")
            } catch { check(false, "Loopback callback failed: \(error)") }
            ask.provider = .router
            delegate.spotify.start(preview: true)
            presentation.binding(for: .music).wrappedValue = false
            check(delegate.spotify.track == nil, "Music releases the notch")
            check(!IslandPresentation().enabled(.music), "Music stays off after relaunch")
            presentation.binding(for: .music).wrappedValue = true
            check(delegate.spotify.track != nil, "Music starts again")
            delegate.sports.replayGoal()
            let saved = delegate.sports.preferences
            presentation.binding(for: .games).wrappedValue = false
            check(delegate.sports.barGames.isEmpty && delegate.sports.expandedGames.isEmpty, "Games clears both layouts")
            check(saved == delegate.sports.preferences, "Turning off Games keeps follows")
            delegate.timers.start(.timer, minutes: 10)
            presentation.binding(for: .timers).wrappedValue = false
            check(!delegate.timers.soundEnabled && !delegate.compactItems.trailing.contains(where: \.isTimer), "Timers are silent and hidden")
            presentation.binding(for: .timers).wrappedValue = true
            check(delegate.timers.session != nil && delegate.timers.soundEnabled, "Countdown survives a toggle")
            delegate.timers.dismiss()
            presentation.utility = .shelf
            presentation.binding(for: .shelf).wrappedValue = false
            check(presentation.utility == nil, "Shelf closes immediately")
            presentation.binding(for: .mirror).wrappedValue = false
            delegate.setUtility(.mirror)
            check(presentation.utility == nil, "Disabled mirror cannot open")
            if let output = ProcessInfo.processInfo.environment["SETTINGS_PREVIEWS"] {
                presentation.binding(for: .games).wrappedValue = true
                for section in IslandSettings.Section.allCases {
                    delegate.openSettingsWindow(section: section)
                    try? await Task.sleep(for: .milliseconds(550))
                    guard let view = delegate.settingsWindow?.contentView,
                          let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to:
                        URL(fileURLWithPath: output).appendingPathComponent("\(section).png"))
                }
            }
            defaults.removePersistentDomain(forName: domain)
            print("failures:", failures)
            exit(Int32(failures))
        }
        app.run()
    }
}
