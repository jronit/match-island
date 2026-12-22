import AVFoundation
import SwiftUI

@MainActor
final class IslandMirror: ObservableObject {
    enum State { case idle, starting, live, denied, unavailable }

    @Published private(set) var state: State = .idle
    private var request: Task<Void, Never>?
    private let capture = MirrorCapture()
    private var runtimeError: NSObjectProtocol?
    let previewLayer: AVCaptureVideoPreviewLayer

    init() {
        previewLayer = AVCaptureVideoPreviewLayer(session: capture.session)
        previewLayer.videoGravity = .resizeAspectFill
        runtimeError = NotificationCenter.default.addObserver(
            forName: .AVCaptureSessionRuntimeError, object: capture.session, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state == .live else { return }
                self.capture.stop()
                self.state = .unavailable
            }
        }
    }

    deinit {
        if let runtimeError { NotificationCenter.default.removeObserver(runtimeError) }
    }

    func open() {
        close()
        state = .starting
        request = Task { [weak self] in
            let allowed: Bool
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: allowed = true
            case .notDetermined: allowed = await AVCaptureDevice.requestAccess(for: .video)
            default: allowed = false
            }
            guard !Task.isCancelled, let self else { return }
            guard allowed else {
                self.state = .denied
                return
            }
            let started = await self.capture.start()
            if !Task.isCancelled { self.state = started ? .live : .unavailable }
        }
    }

    func close() {
        request?.cancel()
        request = nil
        if state != .idle {
            capture.stop()
            state = .idle
        }
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            NSWorkspace.shared.open(url)
        }
    }
}

private final class MirrorCapture: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.matchisland.mirror")

    func start() async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                if self.session.inputs.isEmpty {
                    let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
                        ?? AVCaptureDevice.default(for: .video)
                    guard let camera, let input = try? AVCaptureDeviceInput(device: camera),
                          self.session.canAddInput(input) else {
                        continuation.resume(returning: false)
                        return
                    }
                    self.session.beginConfiguration()
                    self.session.sessionPreset = .medium
                    self.session.addInput(input)
                    self.session.commitConfiguration()
                }
                if !self.session.isRunning { self.session.startRunning() }
                continuation.resume(returning: self.session.isRunning)
            }
        }
    }

    func stop() {
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
            // The next session should rediscover the camera if a device was disconnected.
            if let input = self.session.inputs.first { self.session.removeInput(input) }
        }
    }
}

struct MirrorPane: View {
    @ObservedObject var mirror: IslandMirror
    let close: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Label("Mirror", systemImage: "camera")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 27, height: 25)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IslandIconButtonStyle())
                .accessibilityLabel("Close Mirror")
                .help("Close Mirror")
            }
            .padding(.horizontal, 4)
            ZStack {
                Color.black
                CameraPreview(videoLayer: mirror.previewLayer, isLive: mirror.state == .live)
                    .opacity(mirror.state == .live ? 1 : 0)
                    .accessibilityHidden(mirror.state != .live)
                    .accessibilityLabel("Live mirrored camera preview")
                switch mirror.state {
                case .idle, .starting:
                    ProgressView("Starting camera…").controlSize(.small)
                case .live:
                    EmptyView()
                case .denied:
                    VStack(spacing: 10) {
                        Text("Allow camera access to use Mirror")
                        Button("Open Camera Settings", action: mirror.openPrivacySettings)
                            .buttonStyle(UtilityButtonStyle())
                    }
                case .unavailable:
                    VStack(spacing: 10) {
                        Text("Camera unavailable")
                        Button("Try Again", action: mirror.open)
                            .buttonStyle(UtilityButtonStyle())
                    }
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(IslandStyle.muted)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .frame(height: IslandPresentation.mirrorHeight)
    }
}

private struct CameraPreview: NSViewRepresentable {
    let videoLayer: AVCaptureVideoPreviewLayer
    let isLive: Bool

    func makeNSView(context: Context) -> PreviewView {
        PreviewView(videoLayer: videoLayer)
    }

    func updateNSView(_ view: PreviewView, context: Context) {
        guard isLive else { return }
        if let connection = videoLayer.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
            videoLayer.setAffineTransform(.identity)
        } else {
            videoLayer.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
        }
    }

    static func dismantleNSView(_ view: PreviewView, coordinator: ()) {
        if view.videoLayer.superlayer === view.layer { view.videoLayer.removeFromSuperlayer() }
    }

    final class PreviewView: NSView {
        let videoLayer: AVCaptureVideoPreviewLayer

        init(videoLayer: AVCaptureVideoPreviewLayer) {
            self.videoLayer = videoLayer
            super.init(frame: .zero)
            wantsLayer = true
            layer?.masksToBounds = true
            layer?.addSublayer(videoLayer)
        }

        required init?(coder: NSCoder) { return nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            videoLayer.bounds = CGRect(origin: .zero, size: bounds.size)
            videoLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
            CATransaction.commit()
        }
    }
}
