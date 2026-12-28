import SwiftUI
import WebKit

extension QuickReply {
    // Protect LaTeX from Markdown escaping and emphasis, including underscores in subscripts.
    private static let math = try! NSRegularExpression(pattern:
        #"(?s)`[^`]*`|\\\((.+?)\\\)|\\\[(.+?)\\\]|(?<!\\)\$\$(.+?)\$\$|(?<![\\$])\$(?![\s$])([^\n$]+?)(?<!\s)\$(?![\d$])"#)

    struct Formula: Hashable {
        let source: String
        let display: Bool
    }

    struct Answer {
        var content: AttributedString
        var formulas: [String: Formula]
    }

    func rendered() -> Answer {
        var markdown = text
        var formulas: [String: Formula] = [:]
        for match in Self.math.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let group = (1...4).first(where: { match.range(at: $0).location != NSNotFound }),
                  let whole = Range(match.range, in: text), let body = Range(match.range(at: group), in: text) else { continue }
            let token = UUID().uuidString
            formulas[token] = Formula(source: String(text[body]), display: group == 2 || group == 3)
            markdown.replaceSubrange(whole, with: token)
        }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let parsed = (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
        var result = AttributedString()
        var used = Set<URL>()
        func reference(_ url: URL) -> AttributedString {
            guard ["https", "http"].contains(url.scheme?.lowercased()), var host = url.host else { return AttributedString() }
            if host.hasPrefix("www.") { host.removeFirst(4) }
            var label = AttributedString(host)
            label.link = url
            label.foregroundColor = .cyan
            used.insert(url)
            return label
        }
        for run in parsed.runs {
            let value = String(parsed[run.range].characters)
            var part = AttributedString()
            if let url = run.link, url.host != nil, ["https", "http"].contains(url.scheme?.lowercased()) {
                part = reference(url)
            } else if run.inlinePresentationIntent?.contains(.code) == true {
                part = AttributedString(value)
            } else {
                var start = value.startIndex
                for match in Self.references.matches(in: value, range: NSRange(value.startIndex..., in: value)) {
                    guard let range = Range(match.range, in: value),
                          let url = URL(string: String(value[range])), url.host != nil else { continue }
                    part += AttributedString(String(value[start..<range.lowerBound]))
                    part += reference(url)
                    start = range.upperBound
                }
                part += AttributedString(String(value[start...]))
            }
            part.inlinePresentationIntent = run.inlinePresentationIntent
            result += part
        }
        for url in sources where !used.contains(url) {
            result += AttributedString("  ")
            result += reference(url)
        }
        return Answer(content: result, formulas: formulas)
    }

    private static let references = try! NSRegularExpression(
        pattern: #"(?i)\bhttps?://(?:[^\s<>()\]]|\([^\s()]*\))+?(?=[\s<>)\]?!.,:;]*($|\s))"#)
}

extension QuickReply.Answer {
    // Only our own tags enter the document. Model text and destinations are escaped.
    func html() -> String {
        func escape(_ value: String) -> String {
            value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        var output = """
        <!doctype html><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
        <style>
        body { margin:0; color:white; background:black; font:13px/1.4 -apple-system; white-space:pre-wrap; overflow-wrap:anywhere }
        a { color:#64d2ff } .math { font-size:15px; white-space:normal }
        .display { display:block; overflow-x:auto; padding:4px 0 }
        math { margin:0; } annotation { display:none }
        </style><body>
        """
        for run in content.runs {
            var value = escape(String(content[run.range].characters))
            for (token, formula) in formulas where value.contains(token) {
                let style = formula.display ? "math display" : "math"
                value = value.replacingOccurrences(of: token, with: "<span class=\"\(style)\">\(escape(formula.source))</span>")
            }
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.stronglyEmphasized) { value = "<strong>\(value)</strong>" }
            if intent.contains(.emphasized) { value = "<em>\(value)</em>" }
            if intent.contains(.code) { value = "<code>\(value)</code>" }
            if let url = run.link { value = "<a href=\"\(escape(url.absoluteString))\">\(value)</a>" }
            output += value
        }
        return output + "</body>"
    }
}

// Only answers with equations need WebKit. KaTeX produces native MathML locally.
struct MathAnswerView: NSViewRepresentable {
    let answer: QuickReply.Answer
    static func configuration(script: String) -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let render = """
        document.querySelectorAll('.math').forEach(node => {
          const source = node.textContent;
          try {
            katex.render(source, node, {output:'mathml', displayMode:node.classList.contains('display'),
              trust:false, maxExpand:500, maxSize:10, throwOnError:true});
          } catch { node.textContent = source; }
        });
        """
        config.userContentController.addUserScript(WKUserScript(source: script + "\n;" + render,
            injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        return config
    }

    static let script = Bundle.main.url(forResource: "katex.min", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

    final class Coordinator: NSObject, WKNavigationDelegate {
        var html = ""
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = action.request.url, action.navigationType == .linkActivated,
               ["https", "http"].contains(url.scheme?.lowercased()) {
                NSWorkspace.shared.open(url)
            }
            decisionHandler(action.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero, configuration: Self.configuration(script: Self.script))
        view.navigationDelegate = context.coordinator
        view.underPageBackgroundColor = .black
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {
        let html = answer.html()
        guard context.coordinator.html != html else { return }
        context.coordinator.html = html
        view.loadHTMLString(html, baseURL: nil)
    }
}
