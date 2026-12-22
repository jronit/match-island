import AppKit
import SwiftUI

struct Track: Equatable {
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

    static let preview = Track(
        title: "Midnight City", artist: "M83", artworkURL: nil,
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
    @Published private(set) var permissionDenied = false
    private(set) var preview = false

    private static let bundleID = "com.spotify.client"
    private var polling: Timer?
    private var artworkTask: Task<Void, Never>?
    private var playbackTask: Task<Void, Never>?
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
        let script = NSAppleScript(source: """
            with timeout of 2 seconds
                tell application id "\(Self.bundleID)" to \(command.rawValue)
            end timeout
            """)
        _ = execute(script)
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
                        return {playback, name of song, artist of song, artworkLink, duration of song, player position}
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
              let position = result.atIndex(6)?.doubleValue else {
            update(nil)
            return
        }

        // Spotify releases have returned duration in milliseconds despite the scripting definition.
        let duration = rawDuration > 10_000 ? rawDuration / 1_000 : rawDuration
        let artworkURL = result.atIndex(4)?.stringValue.flatMap(URL.init(string:))
        update(Track(
            title: title, artist: result.atIndex(3)?.stringValue ?? "",
            artworkURL: artworkURL, duration: duration, position: position,
            playing: state == "playing", sampledAt: .now
        ))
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
        guard track != newTrack else { return }
        let previousArtwork = track?.artworkURL
        track = newTrack
        guard previousArtwork != newTrack?.artworkURL else { return }
        artworkTask?.cancel()
        artwork = nil
        guard let url = newTrack?.artworkURL, url.scheme == "https" else { return }
        artworkTask = Task {
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  !Task.isCancelled, track?.artworkURL == url,
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            artwork = NSImage(data: data)
        }
    }
}
