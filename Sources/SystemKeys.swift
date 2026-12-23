import AppKit
import AudioToolbox
import CoreAudio

/// Small typed wrappers around Core Audio's property calls.
enum Audio {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func value<T: Numeric & BitwiseCopyable>(_ selector: AudioObjectPropertySelector, of object: AudioObjectID,
                                  scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T? {
        var address = address(selector, scope), size = UInt32(MemoryLayout<T>.size), value: T = 0
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    static func set<T: Numeric & BitwiseCopyable>(_ selector: AudioObjectPropertySelector, of object: AudioObjectID,
                                scope: AudioObjectPropertyScope, to value: T) -> Bool {
        var address = address(selector, scope), settable: DarwinBoolean = false, value = value
        guard AudioObjectIsPropertySettable(object, &address, &settable) == noErr, settable.boolValue else { return false }
        return AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }

    static func string(_ selector: AudioObjectPropertySelector, of object: AudioObjectID) -> String? {
        var address = address(selector), size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size), value: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    static func devices() -> [AudioObjectID] {
        var address = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var devices = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices) == noErr else { return [] }
        return Array(devices.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    static func hasOutput(_ device: AudioObjectID) -> Bool {
        var address = address(kAudioDevicePropertyStreams, kAudioDevicePropertyScopeOutput), size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr && size > 0
    }
}

/// Reads and changes this Mac's volume and brightness. Each change returns false if it can't be made.
@MainActor
struct SystemControls {
    var volume: () -> Double? = {
        output.flatMap { Audio.value(volumeSelector, of: $0, scope: kAudioDevicePropertyScopeOutput) as Float? }.map(Double.init)
    }
    var setVolume: (Double) -> Bool = { value in
        output.map { Audio.set(volumeSelector, of: $0, scope: kAudioDevicePropertyScopeOutput, to: Float(value)) } ?? false
    }
    var muted: () -> Bool = {
        output.flatMap { Audio.value(kAudioDevicePropertyMute, of: $0, scope: kAudioDevicePropertyScopeOutput) as UInt32? } == 1
    }
    var setMuted: (Bool) -> Bool = { muted in
        output.map { Audio.set(kAudioDevicePropertyMute, of: $0, scope: kAudioDevicePropertyScopeOutput, to: UInt32(muted ? 1 : 0)) } ?? false
    }
    var brightness: () -> Double? = { display.flatMap { Display.brightness(of: $0) } }
    var setBrightness: (Double) -> Bool = { value in display.map { Display.setBrightness(value, of: $0) } ?? false }

    private static let volumeSelector = kAudioHardwareServiceDeviceProperty_VirtualMainVolume

    private static var output: AudioObjectID? {
        Audio.value(kAudioHardwarePropertyDefaultOutputDevice, of: Audio.system).flatMap { $0 == 0 ? nil : $0 }
    }

    /// The display under the pointer if it can be adjusted, or the built-in one.
    private static var display: CGDirectDisplayID? {
        let screens = NSScreen.screens
        let ids = screens.map { ($0, $0.deviceDescription[.init("NSScreenNumber")] as? CGDirectDisplayID) }
        if let id = ids.first(where: { $0.0.frame.contains(NSEvent.mouseLocation) })?.1, Display.canChange(id) { return id }
        return ids.compactMap(\.1).first { CGDisplayIsBuiltin($0) != 0 && Display.canChange($0) }
    }
}

/// macOS has no public way to set a display's brightness, so this uses the framework its own controls use.
/// If a macOS update removes it, the keys go back to working the usual way.
private enum Display {
    private typealias Can = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32

    nonisolated(unsafe) private static let library = dlopen(
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let can = function("DisplayServicesCanChangeBrightness", as: Can.self)
    private static let get = function("DisplayServicesGetBrightness", as: Get.self)
    private static let set = function("DisplayServicesSetBrightness", as: Set.self)

    private static func function<T>(_ name: String, as type: T.Type) -> T? {
        library.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: type) }
    }

    static func canChange(_ display: CGDirectDisplayID) -> Bool { set != nil && get != nil && can?(display) == true }

    static func brightness(of display: CGDirectDisplayID) -> Double? {
        var value: Float = 0
        return get?(display, &value) == 0 ? Double(value) : nil
    }

    static func setBrightness(_ value: Double, of display: CGDirectDisplayID) -> Bool { set?(display, Float(value)) == 0 }
}

/// Notices volume changes that don't come from the keyboard, such as a swipe on AirPods or a headphone's own buttons.
@MainActor
final class VolumeWatch {
    var changed: (SystemLevel) -> Void = { _ in }

    private let read: () -> SystemLevel?
    private var last: SystemLevel?
    private var quietUntil: TimeInterval = 0
    private var device: AudioObjectID?
    private var listener: AudioObjectPropertyListenerBlock?
    private static let selectors = [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute]

    init(read: @escaping () -> SystemLevel?) { self.read = read }

    /// Runs for the life of the app.
    func start() {
        var address = Audio.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(Audio.system, &address, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.follow() }
        }
        follow()
    }

    /// Moves to the current output. Each one has its own volume, so switching isn't a change.
    private func follow() {
        if let device, let listener {
            for selector in Self.selectors {
                var address = Audio.address(selector, kAudioDevicePropertyScopeOutput)
                AudioObjectRemovePropertyListenerBlock(device, &address, .main, listener)
            }
        }
        stayQuiet(for: 2)
        device = Audio.value(kAudioHardwarePropertyDefaultOutputDevice, of: Audio.system)
        guard let device, device != 0 else { return }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.check() }
        }
        self.listener = listener
        for selector in Self.selectors {
            var address = Audio.address(selector, kAudioDevicePropertyScopeOutput)
            AudioObjectAddPropertyListenerBlock(device, &address, .main, listener)
        }
    }

    /// Takes the level as it is now without showing it, and any settling just after.
    func stayQuiet(for seconds: TimeInterval) {
        last = read()
        quietUntil = max(quietUntil, ProcessInfo.processInfo.systemUptime + seconds)
    }

    func check() {
        guard let now = read() else { return }
        let before = last
        last = now
        guard let before, before.muted != now.muted || abs(before.value - now.value) > 0.002,
              ProcessInfo.processInfo.systemUptime >= quietUntil else { return }
        changed(now)
    }
}

/// Handles the volume and brightness keys, so macOS has no reason to show its own pop-up.
/// Any key it can't handle goes on to macOS as usual.
@MainActor
final class SystemKeys: ObservableObject {
    enum Key: Int { case volumeUp = 0, volumeDown = 1, brightnessUp = 2, brightnessDown = 3, mute = 7 }

    static let key = "system.keys"

    @Published private(set) var enabled: Bool
    @Published private(set) var allowed = AXIsProcessTrusted()

    var controls = SystemControls()
    /// Off while the island is hidden, since there'd be nothing to see.
    var canShow: () -> Bool = { true }
    var changed: (SystemLevel) -> Void = { _ in }

    private let defaults: UserDefaults
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var timer: Timer?
    private var handling: Set<Key> = []
    private lazy var watch = VolumeWatch { [weak self] in
        guard let controls = self?.controls, let volume = controls.volume() else { return nil }
        return SystemLevel(kind: .volume, value: volume, muted: controls.muted())
    }
    private lazy var click = NSSound(
        contentsOfFile: "/System/Library/LoginPlugins/BezelServices.loginPlugin/Contents/Resources/volume.aiff", byReference: true)

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.object(forKey: Self.key) as? Bool ?? true
    }

    func start() {
        refresh()
        watch.changed = { [weak self] level in
            // Without the keys, macOS shows its own pop-up, and one is enough.
            guard let self, self.tap != nil, self.canShow(), !self.screenIsLocked else { return }
            self.changed(level)
        }
        watch.start()
        // macOS doesn't say when access is granted or taken away.
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func setEnabled(_ enabled: Bool) {
        self.enabled = enabled
        defaults.set(enabled, forKey: Self.key)
        refresh()
    }

    /// Shows the macOS prompt, which links to the right page in System Settings.
    func requestAccess() {
        setEnabled(true)
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    private func refresh() {
        let trusted = AXIsProcessTrusted()
        if allowed != trusted { allowed = trusted }
        if enabled && trusted { listen() } else { stop() }
    }

    private func listen() {
        guard tap == nil else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        // Only media and brightness keys arrive here, never typing.
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(1) << CGEventMask(NSEvent.EventType.systemDefined.rawValue),
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let keys = Unmanaged<SystemKeys>.fromOpaque(context).takeUnretainedValue()
                nonisolated(unsafe) let event = event
                let handled = MainActor.assumeIsolated { keys.receive(type, event) }
                return handled ? nil : Unmanaged.passUnretained(event)
            }, userInfo: context
        ) else { return }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    private func stop() {
        guard let tap else { return }
        CFMachPortInvalidate(tap)
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        self.tap = nil
        source = nil
        handling = []
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard type.rawValue == UInt32(NSEvent.EventType.systemDefined.rawValue),
              let event = NSEvent(cgEvent: event), event.subtype.rawValue == 8,
              let key = Key(rawValue: (event.data1 & 0xFFFF_0000) >> 16) else { return false }
        let state = (event.data1 & 0xFF00) >> 8
        return handle(key, down: state == 0xA, repeating: event.data1 & 1 == 1, modifiers: event.modifierFlags)
    }

    /// Returns whether the key was handled here.
    func handle(_ key: Key, down: Bool, repeating: Bool = false, modifiers: NSEvent.ModifierFlags = []) -> Bool {
        guard down else {
            guard handling.remove(key) != nil else { return false }
            if key == .volumeUp || key == .volumeDown { playClick(inverted: modifiers.contains(.shift)) }
            return true
        }
        let modifiers = modifiers.intersection([.shift, .option, .control, .command])
        // Option alone opens System Settings, and Control picks another display.
        guard modifiers.isEmpty || modifiers == .shift || modifiers == [.shift, .option],
              canShow(), !screenIsLocked else { return false }
        if key == .mute, repeating { return handling.contains(.mute) }
        guard let level = change(key, fine: modifiers == [.shift, .option]) else { return false }
        handling.insert(key)
        if level.kind == .volume { watch.stayQuiet(for: 0.4) }
        changed(level)
        return true
    }

    /// The same 16 steps as macOS, or 64 while holding Shift and Option.
    private func change(_ key: Key, fine: Bool) -> SystemLevel? {
        func step(_ value: Double, _ direction: Double) -> Double {
            let steps: Double = fine ? 64 : 16
            return min(1, max(0, ((value * steps).rounded() + direction) / steps))
        }
        switch key {
        case .brightnessUp, .brightnessDown:
            guard let now = controls.brightness() else { return nil }
            let new = step(now, key == .brightnessUp ? 1 : -1)
            return controls.setBrightness(new) ? SystemLevel(kind: .brightness, value: new) : nil
        case .volumeUp, .volumeDown:
            guard let now = controls.volume() else { return nil }
            let new = step(now, key == .volumeUp ? 1 : -1)
            guard controls.setVolume(new) else { return nil }
            if controls.muted() { _ = controls.setMuted(false) }
            return SystemLevel(kind: .volume, value: new)
        case .mute:
            guard let volume = controls.volume() else { return nil }
            let muted = !controls.muted()
            return controls.setMuted(muted) ? SystemLevel(kind: .volume, value: volume, muted: muted) : nil
        }
    }

    /// Follows “Play feedback when volume is changed” in Sound settings. Shift does the opposite.
    private func playClick(inverted: Bool) {
        let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)
        let wanted = (global?["com.apple.sound.beep.feedback"] as? NSNumber)?.boolValue ?? false
        guard wanted != inverted else { return }
        click?.stop()
        click?.play()
    }

    private var screenIsLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}
