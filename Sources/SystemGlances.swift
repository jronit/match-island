import AppKit
import CoreAudio
import IOKit.ps

/// The volume or brightness just after it changed.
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
        case .headphones(_, _, let battery): battery.map { $0 <= BatteryGauge.lowLevel } ?? false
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
        if !enabled {
            waiting = []
            if let showing, !showing.isLevel { reset() }
        }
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
    var left: Int?
    var right: Int?
    var caseBattery: Int?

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

    private var isPro: Bool { icon == "airpodspro" }
    private var isThirdGeneration: Bool { icon == "airpods.gen3" }

    var budIcons: (left: String, right: String) {
        if isPro { return ("airpodpro.left", "airpodpro.right") }
        if isThirdGeneration { return ("airpod.gen3.left", "airpod.gen3.right") }
        return icon == "airpods" ? ("airpod.left", "airpod.right") : (icon, icon)
    }

    var caseIcon: String {
        if isPro { return "airpodspro.chargingcase.wireless.fill" }
        return isThirdGeneration ? "airpods.gen3.chargingcase.wireless.fill" : "airpods.chargingcase.fill"
    }

    var accessoryIcon: String? {
        switch type {
        case "Mouse": "computermouse.fill"
        case "Keyboard": "keyboard.fill"
        case "Trackpad": "rectangle.fill"
        default: nil
        }
    }

    /// Reads the output of `system_profiler SPBluetoothDataType -json`.
    static func connected(in data: Data) -> [BluetoothDevice] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        return controllers.flatMap { $0["device_connected"] as? [[String: [String: Any]]] ?? [] }.flatMap { $0 }.map { name, info in
            func percent(_ key: String) -> Int? {
                (info[key] as? String).flatMap { Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "% "))) }
            }
            // Zero means macOS doesn't know, such as for a bud in its closed case.
            func part(_ key: String) -> Int? { percent(key).flatMap { $0 > 0 ? $0 : nil } }
            let left = part("device_batteryLevelLeft"), right = part("device_batteryLevelRight")
            let vendor = info["device_vendorID"] as? String
            let product = (info["device_productID"] as? String).flatMap { Int($0.dropFirst(2), radix: 16) }
            return BluetoothDevice(
                name: name, address: info["device_address"] as? String ?? "",
                product: vendor == "0x004C" ? product : nil, type: info["device_minorType"] as? String,
                // The lower bud is the one that runs out first.
                battery: [left, right].compactMap { $0 }.min() ?? percent("device_batteryLevelMain") ?? percent("device_batteryLevel"),
                left: left, right: right, caseBattery: part("device_batteryLevelCase")
            )
        }
    }

    /// An audio device's ID starts with the Bluetooth address, written with dashes.
    static func match(uid: String, name: String, in devices: [BluetoothDevice]) -> BluetoothDevice? {
        let address = uid.prefix(17).replacingOccurrences(of: "-", with: ":").uppercased()
        return devices.first { $0.address.uppercased() == address } ?? devices.first { $0.name == name }
    }
}

/// One ring in the open island: a pair of earbuds, their case, or this Mac.
struct BatteryGauge: Identifiable, Equatable {
    static let lowLevel = 20

    let id: String
    let name: String
    let icon: String
    var level: Int?
    var detail: String?

    var isLow: Bool { level.map { $0 <= Self.lowLevel } ?? false }
    var label: String { [name, level.map { "\($0)%" } ?? "connected", detail].compactMap { $0 }.joined(separator: ", ") }
}

/// A device worth keeping an eye on, for the open island.
struct BatteryItem: Identifiable, Equatable {
    static let mac = "mac"

    let id: String
    let name: String
    var gauges: [BatteryGauge]

    /// Earbuds share a ring until one is clearly lower, or only one is out.
    init(id: String, name: String, headphones device: BluetoothDevice) {
        self.id = id
        self.name = name
        func gauge(_ part: String, _ icon: String, _ level: Int?) -> BatteryGauge {
            BatteryGauge(id: "\(id):\(part)", name: part.isEmpty ? name : "\(name) \(part)", icon: icon, level: level)
        }
        let buds = device.budIcons
        if let left = device.left, let right = device.right, abs(left - right) >= 10 {
            gauges = [gauge("left", buds.left, left), gauge("right", buds.right, right)]
        } else if let left = device.left, device.right == nil {
            gauges = [gauge("left", buds.left, left)]
        } else if let right = device.right, device.left == nil {
            gauges = [gauge("right", buds.right, right)]
        } else {
            gauges = [gauge("", device.icon, device.battery)]
        }
        if let level = device.caseBattery { gauges.append(gauge("case", device.caseIcon, level)) }
    }

    /// A mouse, keyboard, or trackpad, only once it's low.
    init?(accessory device: BluetoothDevice) {
        guard let icon = device.accessoryIcon, let level = device.battery, level <= BatteryGauge.lowLevel else { return nil }
        id = "accessory:\(device.address)"
        name = device.name
        gauges = [BatteryGauge(id: id, name: name, icon: icon, level: level)]
    }

    /// This Mac's, once it's low and until it charges.
    init?(macLevel: Int, onBattery: Bool, minutesLeft: Int?) {
        guard onBattery, macLevel <= BatteryGauge.lowLevel else { return nil }
        id = Self.mac
        name = "Mac"
        gauges = [BatteryGauge(id: id, name: name, icon: "laptopcomputer", level: macLevel,
                               detail: minutesLeft.flatMap { $0 > 0 ? "\(UpcomingMeeting.duration($0)) left" : nil })]
    }

    /// Everything on one line. If there's too much, the lowest stay, in their usual places.
    static func gauges(for items: [BatteryItem], limit: Int = 4) -> [BatteryGauge] {
        let all = (items.filter { $0.id != mac } + items.filter { $0.id == mac }).flatMap(\.gauges)
        guard all.count > limit else { return all }
        let kept = Set(all.sorted { ($0.level ?? 101) < ($1.level ?? 101) }.prefix(limit).map(\.id))
        return all.filter { kept.contains($0.id) }
    }
}

/// Watches for Bluetooth headphones and a low battery. Neither needs a macOS permission.
@MainActor
final class DeviceMonitor: ObservableObject {
    /// Connected headphones, and anything else that's low.
    @Published private(set) var items: [BatteryItem] = []
    @Published private var hidden: Set<String> = []

    private let report: (DeviceStatus) -> Void
    private var known: Set<String> = []
    private var reported: [String: Date] = [:]
    private var battery = BatteryWatch()
    private var readAt = Date.distantPast

    init(report: @escaping (DeviceStatus) -> Void) { self.report = report }

    var visible: [BatteryItem] { items.filter { !hidden.contains($0.id) } }
    var hiddenItems: [BatteryItem] { items.filter { hidden.contains($0.id) } }

    /// Each stays hidden until it reconnects or charges.
    func hideVisible() { hidden.formUnion(items.map(\.id)) }
    func showHiddenItems() { hidden = [] }

    private func set(_ item: BatteryItem?, for id: String) {
        var new = items
        if let item {
            if let index = new.firstIndex(where: { $0.id == id }) { new[index] = item } else { new.append(item) }
        } else {
            new.removeAll { $0.id == id }
            if hidden.contains(id) { hidden.remove(id) }
        }
        if items != new { items = new }
    }

    /// Runs for the life of the app.
    func start() {
        let connected = outputs()
        known = Set(connected.map(\.uid))
        for device in connected { Task { await look(up: device.uid, name: device.name, announce: false) } }
        var address = Audio.address(kAudioHardwarePropertyDevices)
        AudioObjectAddPropertyListenerBlock(Audio.system, &address, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.devicesChanged() }
        }
        // macOS doesn't say when a headphone battery changes.
        let timer = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(after: 60) }
        }
        timer.tolerance = 30
        RunLoop.main.add(timer, forMode: .common)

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

    func refresh(after interval: TimeInterval) {
        guard readAt.timeIntervalSinceNow <= -interval else { return }
        readAt = .now
        Task {
            let devices = await Self.bluetoothDevices()
            // A failed read shouldn't look like everything disconnected.
            guard !devices.isEmpty else { return }
            let accessories = devices.compactMap(BatteryItem.init(accessory:))
            for item in items where item.id.hasPrefix("accessory:") && !accessories.contains(where: { $0.id == item.id }) { set(nil, for: item.id) }
            for item in accessories { set(item, for: item.id) }
            for item in items where known.contains(item.id) {
                // A missed reading keeps the last one.
                guard let device = BluetoothDevice.match(uid: item.id, name: item.name, in: devices), device.battery != nil else { continue }
                set(BatteryItem(id: item.id, name: item.name, headphones: device), for: item.id)
            }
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
        for uid in known.subtracting(current.map(\.uid)) { set(nil, for: uid) }
        known = Set(current.map(\.uid))
        for device in new {
            // Headphones can drop and return for a moment while they settle.
            let settling = reported[device.uid].map { $0.timeIntervalSinceNow > -60 } ?? false
            if !settling { reported[device.uid] = .now }
            Task { await look(up: device.uid, name: device.name, announce: !settling) }
        }
    }

    /// The battery level arrives a moment after the headphones do.
    private func look(up uid: String, name: String, announce: Bool) async {
        var found: BluetoothDevice?
        for wait in [0.4, 1.0, 1.5] {
            try? await Task.sleep(for: .seconds(wait))
            found = BluetoothDevice.match(uid: uid, name: name, in: await Self.bluetoothDevices()) ?? found
            if found?.battery != nil || found?.isSpeaker == true { break }
        }
        guard known.contains(uid), found?.isSpeaker != true else { return }
        let device = found ?? BluetoothDevice(name: name, address: "")
        set(BatteryItem(id: uid, name: name, headphones: device), for: uid)
        guard announce else { return }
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
            set(BatteryItem(macLevel: level, onBattery: onBattery, minutesLeft: details[kIOPSTimeToEmptyKey] as? Int), for: BatteryItem.mac)
            if let low = battery.update(level: level, onBattery: onBattery) { report(.lowBattery(low)) }
        }
    }
}
