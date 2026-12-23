import Foundation

/// A document or page linked from an event.
struct MeetingLink: Equatable {
    var title: String
    var url: URL
}

/// What's worth reading in an event's notes, without the dial-in numbers and join instructions.
struct MeetingNotes: Equatable {
    var text: String?
    var links: [MeetingLink] = []

    init(_ notes: String?, eventURL: URL? = nil) {
        var links: [MeetingLink] = []
        func add(_ url: URL, _ title: String? = nil) {
            let url = UpcomingMeeting.unwrapped(url)
            guard Self.isDocument(url), !links.contains(where: { $0.url == url }) else { return }
            let title = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            links.append(MeetingLink(title: title.isEmpty || title.contains("://") ? Self.name(for: url) : title, url: url))
        }
        if let eventURL { add(eventURL) }

        var source = Self.withoutInvitation((notes ?? "").replacingOccurrences(of: "\r\n", with: "\n"))
        if source.range(of: "<(br|p|a|div|ul|li|span|b|html)[ >/]", options: [.regularExpression, .caseInsensitive]) != nil {
            source = Self.plainText(source, link: { add($0, $1) })
            source = Self.withoutInvitation(source)
        }

        var lines: [String] = []
        for line in source.components(separatedBy: "\n") {
            let line = line.trimmingCharacters(in: .whitespaces)
            if Self.isBoilerplate(line) { continue }
            let found = Self.urls(in: line)
            guard let first = found.first else { lines.append(line); continue }
            // “Spec: https://…” becomes a button named Spec, and the line isn't repeated.
            let bare = line.trimmingCharacters(in: CharacterSet(charactersIn: "<>()[]•-* \t"))
            if found.count == 1, bare.hasSuffix(first.text) {
                let label = bare.dropLast(first.text.count).trimmingCharacters(in: CharacterSet(charactersIn: ":–—-<( \t"))
                if label.count <= 40 {
                    if MeetingService(UpcomingMeeting.unwrapped(first.url)) == nil {
                        add(first.url, label)
                        if !Self.isDocument(UpcomingMeeting.unwrapped(first.url)) { lines.append(line) }
                    }
                    continue
                }
            }
            for url in found { add(url.url) }
            lines.append(line)
        }
        links = Array(links.prefix(4))
        // A link alone on its line is already a button.
        let text = lines.filter { line in !links.contains { $0.title == line } }.joined(separator: "\n")
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.text = text.isEmpty ? nil : text
        self.links = links
    }

    private static func urls(in text: String) -> [(url: URL, text: String)] {
        guard text.contains("://"),
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let url = match.url, let range = Range(match.range, in: text) else { return nil }
            return (url, String(text[range]))
        }
    }

    private static func isDocument(_ url: URL) -> Bool {
        guard ["https", "http"].contains(url.scheme?.lowercased()), let host = url.host?.lowercased(),
              MeetingService(url) == nil else { return false }
        return !["tel.meet", "support.google.com", "aka.ms", "go.microsoft.com", "dialin.teams.microsoft.com",
                 "calendar.google.com", "support.zoom.us", "support.zoom.com"].contains(host)
    }

    /// Named for the kind of page, since the address itself says little.
    private static func name(for url: URL) -> String {
        let host = url.host?.lowercased().replacingOccurrences(of: "www.", with: "") ?? ""
        let path = url.path
        if host == "docs.google.com" {
            if path.hasPrefix("/spreadsheets") { return "Google Sheet" }
            if path.hasPrefix("/presentation") { return "Google Slides" }
            return path.hasPrefix("/forms") ? "Google Form" : "Google Doc"
        }
        let known = [("drive.google.com", "Google Drive"), ("figma.com", "Figma"), ("notion.so", "Notion"), ("notion.site", "Notion"),
                     ("github.com", "GitHub"), ("linear.app", "Linear"), ("miro.com", "Miro"), ("loom.com", "Loom"),
                     ("dropbox.com", "Dropbox"), ("atlassian.net", "Atlassian"), ("sharepoint.com", "SharePoint"),
                     ("airtable.com", "Airtable"), ("slack.com", "Slack")]
        return known.first { host == $0.0 || host.hasSuffix("." + $0.0) }?.1 ?? host
    }

    /// Google and Teams mark off their own part with a line of symbols.
    private static func withoutInvitation(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        func isRule(_ line: String, _ symbols: String) -> Bool {
            let line = line.trimmingCharacters(in: .whitespaces)
            return line.count >= 10 && line.allSatisfy(symbols.contains)
        }
        if let first = lines.firstIndex(where: { isRule($0, "-:~") && $0.contains("~") }),
           let last = lines.lastIndex(where: { isRule($0, "-:~") && $0.contains("~") }) {
            lines.removeSubrange(first...last)
        }
        while let first = lines.firstIndex(where: { isRule($0, "_") }) {
            let last = lines[(first + 1)...].firstIndex { isRule($0, "_") } ?? lines.count - 1
            let isTeams = lines[first...last].contains { $0.localizedCaseInsensitiveContains("teams") }
            lines.removeSubrange(isTeams ? first...last : first...first)
        }
        return lines.joined(separator: "\n")
    }

    private static let boilerplate = try! NSRegularExpression(pattern: [
        "is inviting you to a scheduled zoom meeting", "^join zoom meeting", "^join with google meet", "^join (by|from|on|using) ",
        "^(webinar |meeting )?id: *[\\d ]+$", "^meeting id:", "^(meeting )?(passcode|password):", "^one tap mobile",
        "^dial[- ](in|by)", "^find (your|a) local number", "^phone conference id", "^or call in", "^more phone numbers",
        "^(• *|\\* *|- *)?\\+?\\d[\\d ,;#*().-]{8,}", "^microsoft teams (meeting|need help)", "^click here to join", "^download teams",
        "^learn more( about meet.*| \\|.*)?$", "^meeting options", "^for organizers:", "^need help\\?( *\\|.*)?$", "^\\d+@.*(zoom|webex)",
        "^join:? *https", "^[─-]{8,}$", "^please do not edit this section"
    ].joined(separator: "|"), options: .caseInsensitive)

    private static func isBoilerplate(_ line: String) -> Bool {
        boilerplate.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
    }

    /// Google Calendar keeps notes as simple HTML.
    private static func plainText(_ html: String, link: (URL, String) -> Void) -> String {
        func decoded(_ text: String) -> String {
            [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&rsquo;", "’"), ("&amp;", "&")]
                .reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
        }
        func stripped(_ text: String) -> String {
            text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        }
        var text = html
        let anchor = try! NSRegularExpression(pattern: "<a\\s[^>]*?href=[\"']([^\"']+)[\"'][^>]*>(.*?)</a>",
                                              options: [.caseInsensitive, .dotMatchesLineSeparators])
        for match in anchor.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let whole = Range(match.range, in: text), let target = Range(match.range(at: 1), in: text),
                  let label = Range(match.range(at: 2), in: text) else { continue }
            text.replaceSubrange(whole, with: stripped(String(text[label])))
            _ = target
        }
        for match in anchor.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let target = Range(match.range(at: 1), in: html), let label = Range(match.range(at: 2), in: html),
                  let url = URL(string: decoded(String(html[target]))) else { continue }
            link(url, decoded(stripped(String(html[label]))))
        }
        text = text.replacingOccurrences(of: "<li[^>]*>", with: "\n• ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<(br|/p|/div|/ul|/ol|/h\\d)[^>]*>", with: "\n", options: [.regularExpression, .caseInsensitive])
        return decoded(stripped(text)).replacingOccurrences(of: "\u{00A0}", with: " ")
    }
}

/// Someone invited, other than you.
struct MeetingGuest: Equatable {
    enum Reply { case accepted, maybe, declined, none }

    var name: String
    var reply: Reply
    var isOrganizer = false
}

extension [MeetingGuest] {
    /// The organizer first, then whoever is coming.
    var summary: String {
        func rank(_ guest: MeetingGuest) -> Int {
            if guest.isOrganizer { return 0 }
            return switch guest.reply { case .accepted: 1; case .maybe: 2; case .none: 3; case .declined: 4 }
        }
        let ranked = enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
        let shown = ranked.prefix(count == 4 ? 4 : 3).map { $0.isOrganizer ? "\($0.name) (organizer)" : $0.name }
        let more = count - shown.count
        return shown.joined(separator: ", ") + (more > 0 ? " and \(more) more" : "")
    }

    var replies: String {
        func count(_ reply: MeetingGuest.Reply) -> Int { filter { $0.reply == reply }.count }
        if count(.none) == self.count { return "No replies yet" }
        if count(.accepted) == self.count { return self.count == 1 ? "Accepted" : "Everyone accepted" }
        return [(count(.accepted), "accepted"), (count(.maybe), "maybe"), (count(.declined), "declined"),
                (count(.none), "no reply")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
    }
}
