import AppKit

/// Talks to Spotify away from the main thread, so a slow reply never holds up the island.
/// AppleScript only runs on the main thread, so this sends the same Apple events directly.
enum SpotifyLink {
    enum Reply: Sendable {
        case track(Track)
        case nothingPlaying
        /// macOS hasn't let the app control Spotify.
        case denied
        case failed
    }

    private enum Failure: Error { case denied, failed }

    /// One at a time and in order, so a command can't overtake the one before it.
    private static let queue = DispatchQueue(label: "com.matchisland.spotify", qos: .userInitiated)
    private static let timeout: TimeInterval = 2

    /// The title, artist, and cover are only asked for when the track isn't the known one.
    static func current(pid: pid_t, known: Track?) async -> Reply {
        await run { try read(pid, known) }
    }

    static func send(_ command: PlaybackCommand, pid: pid_t) async -> Reply {
        await run {
            _ = try deliver(event("spfy", command.rawValue, to: pid))
            return .nothingPlaying
        }
    }

    /// False if the track changed before the seek arrived.
    static func seek(to position: TimeInterval, trackID: String, pid: pid_t) async -> Bool {
        let reply = await run {
            guard try get("ID  ", of: property("pTrk"), from: pid)?.stringValue == trackID else { return .failed }
            let event = event("core", "setd", to: pid)
            event.setParam(property("pPos"), forKeyword: code("----"))
            event.setParam(NSAppleEventDescriptor(double: position), forKeyword: code("data"))
            _ = try deliver(event)
            return .nothingPlaying
        }
        if case .nothingPlaying = reply { return true }
        return false
    }

    private static func run(_ work: @escaping @Sendable () throws -> Reply) async -> Reply {
        await withCheckedContinuation { continuation in
            queue.async {
                do {
                    continuation.resume(returning: try work())
                } catch Failure.denied {
                    continuation.resume(returning: .denied)
                } catch {
                    continuation.resume(returning: .failed)
                }
            }
        }
    }

    private static func read(_ pid: pid_t, _ known: Track?) throws -> Reply {
        let state = try get("pPlS", from: pid)?.enumCodeValue
        guard let state, state != code("kPSS") else { return .nothingPlaying }
        let song = property("pTrk")
        guard let id = try get("ID  ", of: song, from: pid)?.stringValue,
              let position = try get("pPos", from: pid)?.doubleValue else { return .nothingPlaying }
        let playing = state == code("kPSP")
        if let known, known.id == id, known.artworkURL != nil {
            return .track(Track(id: id, title: known.title, artist: known.artist, artworkURL: known.artworkURL,
                                duration: known.duration, position: position, playing: playing, sampledAt: .now))
        }
        let sampledAt = Date()
        guard let title = try get("pnam", of: song, from: pid)?.stringValue, !title.isEmpty,
              let length = try get("pDur", of: song, from: pid)?.doubleValue else { return .nothingPlaying }
        let artist = try get("pArt", of: song, from: pid)?.stringValue ?? ""
        // Local files have no cover.
        let artwork = (try? get("aUrl", of: song, from: pid))?.stringValue
        // It moved on partway through, so these details could belong to two tracks.
        guard try get("ID  ", of: song, from: pid)?.stringValue == id else { return .failed }
        return .track(Track(
            id: id, title: title, artist: artist, artworkURL: artwork.flatMap(URL.init(string:)),
            // Spotify releases have returned duration in milliseconds despite the scripting definition.
            duration: length > 10_000 ? length / 1_000 : length, position: position, playing: playing, sampledAt: sampledAt
        ))
    }

    private static func get(_ name: String, of container: NSAppleEventDescriptor = .null(), from pid: pid_t) throws -> NSAppleEventDescriptor? {
        let event = event("core", "getd", to: pid)
        event.setParam(property(name, of: container), forKeyword: code("----"))
        return try deliver(event).paramDescriptor(forKeyword: code("----"))
    }

    private static func deliver(_ event: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
        let reply: NSAppleEventDescriptor
        do {
            reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: timeout)
        } catch {
            throw (error as NSError).code == errAEEventNotPermitted ? Failure.denied : Failure.failed
        }
        if let error = reply.paramDescriptor(forKeyword: code("errn"))?.int32Value, error != 0 {
            throw Int(error) == errAEEventNotPermitted ? Failure.denied : Failure.failed
        }
        return reply
    }

    private static func event(_ eventClass: String, _ id: String, to pid: pid_t) -> NSAppleEventDescriptor {
        NSAppleEventDescriptor(eventClass: code(eventClass), eventID: code(id),
                               targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
                               returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    }

    private static func property(_ name: String, of container: NSAppleEventDescriptor = .null()) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code("prop")), forKeyword: code("want"))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: code("prop")), forKeyword: code("form"))
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code(name)), forKeyword: code("seld"))
        record.setDescriptor(container, forKeyword: code("from"))
        return record.coerce(toDescriptorType: code("obj ")) ?? record
    }

    private static func code(_ text: String) -> FourCharCode { text.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }
}
