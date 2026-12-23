import AppKit
import SwiftUI

struct Track: Equatable {
    let id: String
    let title: String
    let artist: String
    let artworkURL: URL?
    let duration: TimeInterval
    let position: TimeInterval
    let playing: Bool
    let sampledAt: Date

    var elapsed: TimeInterval {
        let current = position + (playing ? max(0, Date().timeIntervalSince(sampledAt)) : 0)
        return min(max(current, 0), duration)
    }

    func atPosition(_ position: TimeInterval) -> Track {
        Track(id: id, title: title, artist: artist, artworkURL: artworkURL,
              duration: duration, position: position, playing: playing, sampledAt: .now)
    }

    static let preview = Track(
        id: "preview", title: "Midnight City", artist: "M83", artworkURL: nil,
        duration: 243, position: 68, playing: true, sampledAt: .now
    )
}

enum PlaybackCommand: String {
    case previous = "previous track"
    case toggle = "playpause"
    case next = "next track"
}

@MainActor
final class Spotify: ObservableObject {
    @Published private(set) var track: Track?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var light: AlbumLight?
    @Published private(set) var permissionDenied = false
    private(set) var preview = false

    private static let bundleID = "com.spotify.client"
    private var polling: Timer?
    private var artworkTask: Task<Void, Never>?
    private var playbackTask: Task<Void, Never>?
    private var seekDeadline: TimeInterval?
    private var snapshotScript: NSAppleScript?

    func start(preview: Bool) {
        self.preview = preview
        if preview {
            update(.preview)
            return
        }

        refresh()
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        polling = timer
    }

    func retryPermission() {
        permissionDenied = false
        refresh()
    }

    func open() {
        guard !preview, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    func send(_ command: PlaybackCommand) {
        guard !preview, isRunning, !permissionDenied else { return }
        if command != .toggle { seekDeadline = nil }
        let script = NSAppleScript(source: """
            with timeout of 2 seconds
                tell application id "\(Self.bundleID)" to \(command.rawValue)
            end timeout
            """)
        _ = execute(script)
        refreshAfterCommand()
    }

    func seek(to seconds: TimeInterval, trackID: String) {
        guard seconds.isFinite, let track, track.id == trackID, track.duration > 0 else { return }
        let position = min(max(seconds, 0), track.duration)
        guard preview || (isRunning && !permissionDenied) else { return }

        // Hand off the drag position immediately. Spotify may briefly report the
        // previous position even after accepting the seek command.
        if !preview { seekDeadline = ProcessInfo.processInfo.systemUptime + 1 }
        update(track.atPosition(position))
        if !preview {
            // Spotify can advance between our most recent poll and the mouse release.
            let escapedID = trackID.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            let script = NSAppleScript(source: """
                with timeout of 2 seconds
                    tell application id "\(Self.bundleID)"
                        if player state is stopped then return false
                        considering case
                            if id of current track is not "\(escapedID)" then return false
                        end considering
                        set player position to \(position)
                        return true
                    end tell
                end timeout
                """)
            let changed = execute(script)?.booleanValue == true
            if !changed {
                seekDeadline = nil
                if self.track?.id == track.id { update(track) }
            }
            refreshAfterCommand()
        }
    }

    private func refreshAfterCommand() {
        playbackTask?.cancel()
        playbackTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { refresh() }
        }
    }

    private var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty
    }

    private func refresh() {
        guard !preview else { return }
        guard isRunning else {
            update(nil)
            return
        }
        guard !permissionDenied else { return }
        if snapshotScript == nil {
            snapshotScript = NSAppleScript(source: """
                with timeout of 2 seconds
                    tell application id "\(Self.bundleID)"
                        set playback to player state as text
                        if playback is "stopped" then return {playback}
                        set song to current track
                        set artworkLink to ""
                        try
                            set artworkLink to artwork url of song
                        end try
                        return {playback, name of song, artist of song, artworkLink, duration of song, player position, id of song}
                    end tell
                end timeout
                """)
        }

        guard let result = execute(snapshotScript) else {
            if permissionDenied { update(nil) }
            return
        }
        guard let state = result.atIndex(1)?.stringValue,
              let title = result.atIndex(2)?.stringValue, !title.isEmpty,
              let rawDuration = result.atIndex(5)?.doubleValue,
              let position = result.atIndex(6)?.doubleValue,
              let id = result.atIndex(7)?.stringValue else {
            update(nil)
            return
        }

        // Spotify releases have returned duration in milliseconds despite the scripting definition.
        let duration = rawDuration > 10_000 ? rawDuration / 1_000 : rawDuration
        let artworkURL = result.atIndex(4)?.stringValue.flatMap(URL.init(string:))
        let snapshot = Track(
            id: id,
            title: title, artist: result.atIndex(3)?.stringValue ?? "",
            artworkURL: artworkURL, duration: duration, position: position,
            playing: state == "playing", sampledAt: .now
        )
        if let seekDeadline, ProcessInfo.processInfo.systemUptime < seekDeadline,
           let track, track.id == snapshot.id, abs(snapshot.position - track.elapsed) > 0.5 {
            update(snapshot.atPosition(track.elapsed))
        } else {
            seekDeadline = nil
            update(snapshot)
        }
    }

    private func execute(_ script: NSAppleScript?) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        let result = script?.executeAndReturnError(&error)
        if let error {
            if (error[NSAppleScript.errorNumber] as? Int) == -1743 {
                permissionDenied = true
            }
            return nil
        }
        return result
    }

    private func update(_ newTrack: Track?) {
        if newTrack?.id != track?.id { seekDeadline = nil }
        guard track != newTrack else { return }
        let previousArtwork = track?.artworkURL
        track = newTrack
        guard previousArtwork != newTrack?.artworkURL else { return }
        artworkTask?.cancel()
        guard let url = newTrack?.artworkURL, url.scheme == "https" else {
            (artwork, light) = (nil, nil)
            return
        }
        // The last cover stays until the next one is ready, so they fade into each other.
        artworkTask = Task {
            let loaded = await Self.load(url)
            guard !Task.isCancelled, track?.artworkURL == url else { return }
            // Without a new cover, showing the last one would be wrong.
            artwork = loaded.map { NSImage(cgImage: $0.cover, size: NSSize(width: $0.cover.width, height: $0.cover.height)) }
            light = loaded?.light
        }
    }

    nonisolated private static func load(_ url: URL) async -> (cover: CGImage, light: AlbumLight?)? {
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let cover = NSBitmapImageRep(data: data)?.cgImage else { return nil }
        return (cover, AlbumLight(cover: cover))
    }
}
