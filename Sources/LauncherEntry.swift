import AppKit
import Carbon
import ServiceManagement

/// Retain one instance in the AppDelegate. Keep all calls on AppKit's main thread.
final class LauncherHotKey {
    static let defaultKey = UInt32(kVK_F4)
    private static let signature: OSType = 0x4c504144 // LPAD
    private var handler: EventHandlerRef?
    private var handle: EventHotKeyRef?
    private var nextID: UInt32 = 1
    private var activeID: UInt32 = 0
    private var binding: (UInt32, UInt32)?
    private var keyDown = false
    private let action: () -> Void

    init(action: @escaping () -> Void) { self.action = action }
    deinit {
        if let handle { _ = UnregisterEventHotKey(handle) }
        if let handler { _ = RemoveEventHandler(handler) }
    }
    func register(keyCode: UInt32 = defaultKey, modifiers: UInt32 = 0) -> OSStatus {
        if let binding, binding.0 == keyCode && binding.1 == modifiers { return noErr }
        let target = GetApplicationEventTarget()
        if handler == nil {
            let types = [
                EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
            ]
            let installed = types.withUnsafeBufferPointer { types in
                InstallEventHandler(target, { _, event, context in
                    guard let event, let context else { return OSStatus(eventNotHandledErr) }
                    let receiver = Unmanaged<LauncherHotKey>.fromOpaque(context).takeUnretainedValue()
                    return receiver.handle(event: event)
                }, types.count, types.baseAddress, Unmanaged.passUnretained(self).toOpaque(), &handler)
            }
            if installed != noErr { return installed }
        }
        var replacement: EventHotKeyRef?
        let id = nextID
        nextID &+= 1
        let status = RegisterEventHotKey(keyCode, modifiers, EventHotKeyID(signature: Self.signature, id: id), target, 0, &replacement)
        guard status == noErr else { return status } // Leave any prior working binding intact on conflict.
        if let handle { _ = UnregisterEventHotKey(handle) }
        handle = replacement
        activeID = id
        binding = (keyCode, modifiers)
        keyDown = false
        return noErr
    }
    private func handle(event: EventRef) -> OSStatus {
        var id = EventHotKeyID()
        let read = GetEventParameter(event, OSType(kEventParamDirectObject), OSType(typeEventHotKeyID), nil,
                                     MemoryLayout<EventHotKeyID>.size, nil, &id)
        guard read == noErr, id.signature == Self.signature, id.id == activeID else {
            return OSStatus(eventNotHandledErr)
        }
        switch GetEventKind(event) {
        case UInt32(kEventHotKeyPressed):
            if !keyDown { keyDown = true; action() }
        case UInt32(kEventHotKeyReleased): keyDown = false
        default: return OSStatus(eventNotHandledErr)
        }
        return noErr
    }
}

enum LauncherEntry {
    /// Invoke inside launch handling while AppKit is processing the opening Apple event.
    /// `--background` is a separate, deterministic smoke-test/manual-start path.
    static func startInBackground(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        event: NSAppleEventDescriptor? = NSAppleEventManager.shared().currentAppleEvent
    ) -> Bool {
        if arguments.dropFirst().contains("--background") { return true }
        return event?.eventClass == AEEventClass(kCoreEventClass)
            && event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem)) != nil
    }
    static var loginStatus: SMAppService.Status { SMAppService.mainApp.status }
    /// Call only on an explicit user setting change; registration can require System Settings approval.
    static func setLaunchAtLogin(_ requested: Bool) throws {
        if requested {
            if loginStatus == .notRegistered { try SMAppService.mainApp.register() }
        } else if loginStatus == .enabled || loginStatus == .requiresApproval {
            try SMAppService.mainApp.unregister()
        }
    }
}
