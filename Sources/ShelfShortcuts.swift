import Carbon.HIToolbox

/// Command-V and Command-C for the Shelf. The island never takes keyboard focus, so these
/// are claimed only while the pointer is on the open Shelf and released as soon as it leaves.
@MainActor
final class ShelfShortcuts {
    enum Shortcut: UInt32, CaseIterable {
        case paste = 1, copy
        var keyCode: Int { self == .paste ? kVK_ANSI_V : kVK_ANSI_C }
    }

    private var claimed: [Shortcut: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    private let perform: (Shortcut) -> Void

    init(perform: @escaping (Shortcut) -> Void) { self.perform = perform }

    var active: Set<Shortcut> {
        get { Set(claimed.keys) }
        set {
            for shortcut in Shortcut.allCases where newValue.contains(shortcut) != (claimed[shortcut] != nil) {
                if let key = claimed.removeValue(forKey: shortcut) {
                    UnregisterEventHotKey(key)
                } else {
                    claim(shortcut)
                }
            }
        }
    }

    private func claim(_ shortcut: Shortcut) {
        installHandler()
        var key: EventHotKeyRef?
        let id = EventHotKeyID(signature: 0x4D49_534C, id: shortcut.rawValue) // "MISL"
        if RegisterEventHotKey(UInt32(shortcut.keyCode), UInt32(cmdKey), id, GetApplicationEventTarget(), 0, &key) == noErr {
            claimed[shortcut] = key
        }
    }

    private func installHandler() {
        guard handler == nil else { return }
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var id = EventHotKeyID()
            guard let context, GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                                 nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  let shortcut = Shortcut(rawValue: id.id) else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated {
                Unmanaged<ShelfShortcuts>.fromOpaque(context).takeUnretainedValue().perform(shortcut)
            }
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
}
