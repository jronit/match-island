import AppKit
import CoreAudio
import IOKit.ps

/// The volume or brightness just after a key changed it.
struct SystemLevel: Equatable {
    enum Kind { case volume, brightness }

    var kind: Kind
    var value: Double
    var muted = false

    var isSilent: Bool { kind == .volume && (muted || value < 0.001) }

    var icon: String {
        switch kind {
        case .brightness: value < 0.5 ? "sun.min.fill" : "sun.max.fill"
        case .volume where isSilent: "speaker.slash.fill"
        case .volume: value < 0.34 ? "speaker.wave.1.fill" : (value < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill")
        }
    }

    var label: String {
        if isSilent { return "Muted" }
        return "\(kind == .volume ? "Volume" : "Brightness") \(Int((value * 100).rounded())) percent"
    }
}

/// Headphones that just connected, or a Mac battery that's running low.
enum DeviceStatus: Equatable {
    case headphones(name: String, icon: String, battery: Int?)
    case lowBattery(Int)

    var icon: String {
        switch self {
        case .headphones(_, let icon, _): icon
        case .lowBattery(let level): level > 10 ? "battery.25percent" : "battery.0percent"
        }
    }

    var text: String {
        switch self {
        case .headphones(_, _, let battery): battery.map { "\($0)%" } ?? "Connected"
        case .lowBattery(let level): "\(level)%"
        }
    }

    var isLow: Bool {
        switch self {
        case .headphones(_, _, let battery): battery.map { $0 <= 10 } ?? false
        case .lowBattery: true
        }
    }

    var label: String {
        switch self {
        case .headphones(let name, _, let battery): "\(name) connected" + (battery.map { ", \($0) percent" } ?? "")
        case .lowBattery(let level): "Mac battery low, \(level) percent"
        }
    }
}

/// Brief looks beside the camera. They borrow the right side of the bar and never expand the island.
@MainActor
final class SystemGlances: ObservableObject {
    static let key = "glances.devices"

    @Published private(set) var showing: CompactItem?
    /// Both stay set after closing, so they can fade out with their contents.
    @Published private(set) var level = SystemLevel(kind: .volume, value: 0)
    @Published private(set) var device = DeviceStatus.lowBattery(0)
    @Published private(set) var showsDevices: Bool

    /// Headphones and battery wait for the small bar. Levels can show anywhere.
    var barIsFree = true {
        didSet { if barIsFree != oldValue { advance() } }
    }

    private var waiting: [(status: DeviceStatus, arrived: Date)] = []
    private var closing: Task<Void, Never>?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showsDevices = defaults.object(forKey: Self.key) as? Bool ?? true
    }

    func setShowsDevices(_ enabled: Bool) {
        showsDevices = enabled
        defaults.set(enabled, forKey: Self.key)
        if !enabled { waiting = [] }
    }

    func show(_ new: SystemLevel) {
        // A key press takes over from a device, which comes back afterward.
        if let showing, !showing.isLevel { waiting.insert((device, .now), at: 0) }
        level = new
        showing = .level
        close(after: 1.4)
    }

    func show(_ status: DeviceStatus) {
        guard showsDevices else { return }
        waiting.append((status, .now))
        advance()
    }

    func reset() {
        waiting = []
        closing?.cancel()
        if showing != nil { showing = nil }
    }

    private func advance() {
        waiting.removeAll { $0.arrived.timeIntervalSinceNow < -30 }
        guard showing == nil, barIsFree, !waiting.isEmpty else { return }
        device = waiting.removeFirst().status
        showing = .device(wide: device.text.count > 4)
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [
            .announcement: device.label, .priority: NSAccessibilityPriorityLevel.medium.rawValue
        ])
        close(after: 3.5)
    }

    private func close(after seconds: TimeInterval) {
        closing?.cancel()
        closing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.showing = nil
            self.advance()
        }
    }
}

/// Says when the Mac's battery passes 20% and 10%, once each until it charges.
struct BatteryWatch {
    private var last: Int?
    private var wasCharging = false

    mutating func update(level: Int, onBattery: Bool) -> Int? {
        defer { last = level; wasCharging = !onBattery }
        // Opening the app with a low battery isn't news.
        guard onBattery, let last else { return nil }
        let before = wasCharging ? 101 : last
        return [10, 20].contains { level <= $0 && before > $0 } ? level : nil
    }
}

/// What macOS reports about a Bluetooth device.
struct BluetoothDevice: Equatable {
    var name: String
    var address: String
    var product: Int?
    var type: String?
    var battery: Int?

    var isSpeaker: Bool { type == "Speaker" }

    var icon: String {
        let name = name.lowercased()
        switch product {
        case 0x200E, 0x2014, 0x2024, 0x2027: return "airpodspro"
        case 0x200A, 0x201F: return "airpodsmax"
        case 0x2013, 0x2019, 0x201B: return "airpods.gen3"
        case 0x2002, 0x200F: return "airpods"
        case 0x2017: return "beats.headphones"
        default: break
        }
        if name.contains("airpods") {
            return name.contains("max") ? "airpodsmax" : (name.contains("pro") ? "airpodspro" : "airpods")
        }
        return name.contains("beats") ? "beats.headphones" : "headphones"
    }

    /// Reads the output of `system_profiler SPBluetoothDataType -json`.
    static func connected(in data: Data) -> [BluetoothDevice] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        return controllers.flatMap { $0["device_connected"] as? [[String: [String: Any]]] ?? [] }.flatMap { $0 }.map { name, info in
            func percent(_ key: String) -> Int? {
                (info[key] as? String).flatMap { Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "% "))) }
            }
            // The lower bud is the one that runs out first.
            let buds = [percent("device_batteryLevelLeft"), percent("device_batteryLevelRight")].compactMap { $0 }.filter { $0 > 0 }
            let vendor = info["device_vendorID"] as? String
            let product = (info["device_productID"] as? String).flatMap { Int($0.dropFirst(2), radix: 16) }
            return BluetoothDevice(
                name: name, address: info["device_address"] as? String ?? "",
                product: vendor == "0x004C" ? product : nil, type: info["device_minorType"] as? String,
                battery: buds.min() ?? percent("device_batteryLevelMain") ?? percent("device_batteryLevel")
            )
        }
    }

    /// An audio device's ID starts with the Bluetooth address, written with dashes.
    static func match(uid: String, name: String, in devices: [BluetoothDevice]) -> BluetoothDevice? {
        let address = uid.prefix(17).replacingOccurrences(of: "-", with: ":").uppercased()
        return devices.first { $0.address.uppercased() == address } ?? devices.first { $0.name == name }
    }
}

/// Watches for Bluetooth headphones and a low battery. Neither needs a macOS permission.
@MainActor
final class DeviceMonitor {
    private let report: (DeviceStatus) -> Void
    private var known: Set<String> = []
    private var reported: [String: Date] = [:]
    private var battery = BatteryWatch()

    init(report: @escaping (DeviceStatus) -> Void) { self.report = report }

    /// Runs for the life of the app.
    func start() {
        known = Set(outputs().map(\.uid))
        var address = Audio.address(kAudioHardwarePropertyDevices)
        AudioObjectAddPropertyListenerBlock(Audio.system, &address, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.devicesChanged() }
        }

        checkBattery()
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<DeviceMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.checkBattery() }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }

    private func outputs() -> [(uid: String, name: String)] {
        Audio.devices().compactMap { device in
            let transport: UInt32? = Audio.value(kAudioDevicePropertyTransportType, of: device)
            guard transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE,
                  Audio.hasOutput(device), let uid = Audio.string(kAudioDevicePropertyDeviceUID, of: device) else { return nil }
            return (uid, Audio.string(kAudioObjectPropertyName, of: device) ?? "Headphones")
        }
    }

    private func devicesChanged() {
        let current = outputs()
        let new = current.filter { !known.contains($0.uid) }
        known = Set(current.map(\.uid))
        for device in new {
            // Headphones can drop and return for a moment while they settle.
            if let last = reported[device.uid], last.timeIntervalSinceNow > -60 { continue }
            reported[device.uid] = .now
            Task { await look(up: device.uid, name: device.name) }
        }
    }

    /// The battery level arrives a moment after the headphones do.
    private func look(up uid: String, name: String) async {
        var found: BluetoothDevice?
        for wait in [0.4, 1.0, 1.5] {
            try? await Task.sleep(for: .seconds(wait))
            found = BluetoothDevice.match(uid: uid, name: name, in: await Self.bluetoothDevices()) ?? found
            if found?.battery != nil || found?.isSpeaker == true { break }
        }
        guard known.contains(uid), found?.isSpeaker != true else { return }
        let device = found ?? BluetoothDevice(name: name, address: "")
        report(.headphones(name: name, icon: device.icon, battery: device.battery))
    }

    private nonisolated static func bluetoothDevices() async -> [BluetoothDevice] {
        await Task.detached(priority: .utility) {
            let process = Process(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            process.arguments = ["SPBluetoothDataType", "-json"]
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return [] }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return BluetoothDevice.connected(in: data)
        }.value
    }

    private func checkBattery() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for source in sources {
            guard let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let level = details[kIOPSCurrentCapacityKey] as? Int else { continue }
            let onBattery = details[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue
            if let low = battery.update(level: level, onBattery: onBattery) { report(.lowBattery(low)) }
        }
    }
}
