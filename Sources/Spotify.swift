import AppKit
import Combine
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

    /// The same details at another sample's position, to see whether anything else changed.
    func samplingLike(_ other: Track) -> Track {
        Track(id: id, title: title, artist: artist, artworkURL: artworkURL,
              duration: duration, position: other.position, playing: playing, sampledAt: other.sampledAt)
    }

    static let preview = Track(
        id: "preview", title: "Midnight City", artist: "M83", artworkURL: nil,
        duration: 243, position: 68, playing: true, sampledAt: .now
    )
}

/// The code Spotify's scripting dictionary gives each command.
enum PlaybackCommand: String {
    case previous = "Prev"
    case toggle = "PlPs"
    case next = "Next"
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
    private var observers: Set<AnyCancellable> = []
    private var refreshing = false
    private var refreshAgain = false
    private var artworkTask: Task<Void, Never>?
    private var playbackTask: Task<Void, Never>?
    private var seekDeadline: TimeInterval?

    /// The player is on screen, so a seek made in Spotify should show soon.
    var isWatched = false {
        didSet {
            guard isWatched != oldValue, !observers.isEmpty else { return }
            if isWatched { refresh() }
            schedulePolling()
        }
    }

    func stop() {
        polling?.invalidate()
        polling = nil
        observers.removeAll()
        playbackTask?.cancel()
        refreshAgain = false
        update(nil)
    }

    func start(preview: Bool) {
        self.preview = preview
        if preview {
            update(.preview)
            return
        }
        // Spotify announces playing, pausing, and new tracks, so polling only has to catch what it doesn't.
        DistributedNotificationCenter.default().publisher(for: .init("com.spotify.client.PlaybackStateChanged"))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &observers)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.didLaunchApplicationNotification)
            .merge(with: workspace.publisher(for: NSWorkspace.didTerminateApplicationNotification))
            .filter { ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == Self.bundleID }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &observers)
        refresh()
        schedulePolling()
    }

    private func schedulePolling() {
        guard !preview, !observers.isEmpty else { return }
        let interval: TimeInterval = isWatched && track?.playing == true ? 2 : 5
        guard polling?.timeInterval != interval else { return }
        polling?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = interval / 10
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
        guard !preview, let pid, !permissionDenied else { return }
        if command != .toggle { seekDeadline = nil }
        Task {
            if case .denied = await SpotifyLink.send(command, pid: pid) { permissionDenied = true }
            refreshAfterCommand()
        }
    }

    func seek(to seconds: TimeInterval, trackID: String) {
        guard seconds.isFinite, let track, track.id == trackID, track.duration > 0 else { return }
        let position = min(max(seconds, 0), track.duration)
        guard preview || (pid != nil && !permissionDenied) else { return }

        // Hand off the drag position immediately. Spotify may briefly report the
        // previous position even after accepting the seek command.
        if !preview { seekDeadline = ProcessInfo.processInfo.systemUptime + 1 }
        update(track.atPosition(position))
        guard !preview, let pid else { return }
        Task {
            // Spotify can advance between our most recent look and the mouse release.
            if await !SpotifyLink.seek(to: position, trackID: trackID, pid: pid) { seekDeadline = nil }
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

    private var pid: pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first?.processIdentifier
    }

    private func refresh() {
        guard !observers.isEmpty, !preview else { return }
        guard let pid else {
            update(nil)
            return
        }
        guard !permissionDenied else { return }
        // A change during a slow reply gets its own look afterward.
        guard !refreshing else {
            refreshAgain = true
            return
        }
        refreshing = true
        Task {
            let reply = await SpotifyLink.current(pid: pid, known: track)
            refreshing = false
            guard !observers.isEmpty else { return }
            // Spotify may have quit while this was on its way.
            if self.pid == nil { update(nil) } else { receive(reply) }
            if refreshAgain {
                refreshAgain = false
                refresh()
            }
        }
    }

    private func receive(_ reply: SpotifyLink.Reply) {
        switch reply {
        case .denied:
            permissionDenied = true
            update(nil)
        case .failed:
            break
        case .nothingPlaying:
            update(nil)
        case .track(let snapshot):
            if let seekDeadline, ProcessInfo.processInfo.systemUptime < seekDeadline,
               let track, track.id == snapshot.id, abs(snapshot.position - track.elapsed) > 0.5 {
                update(snapshot.atPosition(track.elapsed))
                return
            }
            seekDeadline = nil
            // Still where it was expected to be, so there's nothing to redraw.
            if let track, track.sampledAt <= snapshot.sampledAt, abs(track.elapsed - snapshot.elapsed) < 0.3,
               track == snapshot.samplingLike(track) { return }
            update(snapshot)
        }
    }

    private var pausedTrack: Track?
    private var pausedAt: Date?
    private var pauseTimer: Timer?
    static let neverHides = -1
    /// How long a paused track stays, or `neverHides`.
    var pauseMinutes = neverHides {
        didSet {
            guard pauseMinutes != oldValue else { return }
            pauseTimer?.invalidate()
            pauseTimer = nil
            if let pausedTrack { update(pausedTrack) }
        }
    }

    private func update(_ snapshot: Track?) {
        pausedTrack = snapshot?.playing == false ? snapshot : nil
        var newTrack = snapshot
        if snapshot?.playing == false {
            let start = pausedAt ?? Date()
            pausedAt = start
            let deadline = start.addingTimeInterval(Double(pauseMinutes) * 60)
            if pauseMinutes == Self.neverHides {
                // Stays until Spotify quits.
            } else if deadline <= Date() {
                newTrack = nil
            } else if pauseTimer == nil {
                let timer = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, self.pausedAt == start else { return }
                        self.update(self.track)
                    }
                }
                pauseTimer = timer
                RunLoop.main.add(timer, forMode: .common)
            }
        } else {
            pausedAt = nil
            pauseTimer?.invalidate()
            pauseTimer = nil
        }
        if newTrack?.id != track?.id { seekDeadline = nil }
        guard track != newTrack else { return }
        let previousArtwork = track?.artworkURL
        track = newTrack
        schedulePolling()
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
