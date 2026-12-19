import AppKit
import Carbon

/// Describes a supported global app shortcut; never writes system key preferences.
struct LauncherShortcut: Equatable {
    let keyCode: UInt32
    let modifiers: UInt32
    let keyLabel: String

    private static let letters = Set([0,1,2,3,4,5,6,7,8,9,11,12,13,14,15,16,17,31,32,34,35,37,38,40,45,46])
    private static let punctuation = Set([18,19,20,21,22,23,24,25,26,27,28,29,30,33,39,41,42,43,44,47,49,50])
    private static let numericPad = Set([65,67,69,75,76,78,81,82,83,84,85,86,87,88,89,91,92])
    private static let functionNames: [UInt32: String] = [
        122:"F1",120:"F2",99:"F3",118:"F4",96:"F5",97:"F6",98:"F7",100:"F8",
        101:"F9",109:"F10",103:"F11",111:"F12",105:"F13",107:"F14",113:"F15",106:"F16",
        64:"F17",79:"F18",80:"F19",90:"F20"]
    private static let arrows: [UInt32: String] = [123:"←",124:"→",125:"↓",126:"↑"]
    private static let mask = UInt32(cmdKey | optionKey | controlKey | shiftKey)
    static let standard = LauncherShortcut(keyCode: UInt32(kVK_F4), modifiers: 0, keyLabel: "F4")
    static let alternate = LauncherShortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey), keyLabel: "空格")

    var description: String {
        let glyphs = [(controlKey,"Control"),(optionKey,"Option"),(shiftKey,"Shift"),(cmdKey,"Command")]
        return (glyphs.filter { modifiers & UInt32($0.0) != 0 }.map { $0.1 } + [keyLabel]).joined(separator: " + ")
    }
    static func make(keyCode: UInt32, modifiers: UInt32, visibleKey: String?) -> LauncherShortcut? {
        guard modifiers & ~mask == 0 else { return nil }
        let hasMainModifier = modifiers & UInt32(cmdKey | optionKey | controlKey) != 0
        let funcName = functionNames[keyCode]
        if funcName == nil {
            // Keep text entry, Shift-only, Delete, Enter, Escape and Tab available.
            let k = Int(keyCode)
            guard hasMainModifier && (letters.contains(k) || punctuation.contains(k) || numericPad.contains(k) || arrows[keyCode] != nil) else { return nil }
        }
        // Do not steal familiar Ctrl/Command interactions or macOS Lock Screen.
        let commonCommandKeys: Set<UInt32> = [0,6,7,8,9,4,12,13,17,1,35,37,46,49]
        if modifiers == UInt32(cmdKey), commonCommandKeys.contains(keyCode) { return nil }
        if modifiers == UInt32(cmdKey | controlKey), keyCode == UInt32(kVK_ANSI_Q) { return nil }
        let clean = visibleKey?.filter { !$0.isWhitespace && !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }
        let named = funcName ?? arrows[keyCode] ?? (keyCode == UInt32(kVK_Space) ? "空格" : nil)
        let label = named ?? (clean?.isEmpty == false ? String(clean!.uppercased().prefix(4)) : "键位 \(keyCode)")
        return LauncherShortcut(keyCode: keyCode, modifiers: modifiers, keyLabel: label)
    }
    static func from(_ event: NSEvent) -> LauncherShortcut? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let flagMap: [(NSEvent.ModifierFlags, Int)] = [(.command, cmdKey), (.option, optionKey), (.control, controlKey), (.shift, shiftKey)]
        let bits = flagMap.reduce(UInt32(0)) { $0 | (flags.contains($1.0) ? UInt32($1.1) : 0) }
        return make(keyCode: UInt32(event.keyCode), modifiers: bits, visibleKey: event.charactersIgnoringModifiers)
    }
    static func read(_ defaults: UserDefaults) -> LauncherShortcut {
        guard let key = defaults.object(forKey: "hotKeyCode") as? Int,
              let bits = defaults.object(forKey: "hotKeyModifiers") as? Int,
              let code = UInt32(exactly: key), let mods = UInt32(exactly: bits) else { return .standard }
        return make(keyCode: code, modifiers: mods, visibleKey: defaults.string(forKey: "hotKeyLabel")) ?? .standard
    }
    func save(to defaults: UserDefaults) {
        defaults.set(Int(keyCode), forKey: "hotKeyCode")
        defaults.set(Int(modifiers), forKey: "hotKeyModifiers")
        defaults.set(keyLabel, forKey: "hotKeyLabel")
    }
}

/// Capture only while the user has clicked “录制快捷键”; modeless/global event taps are not used.
final class ShortcutCapture: NSView {
    private lazy var change = NSButton(title: "录制快捷键…", target: self, action: #selector(begin))
    private lazy var reset = NSButton(title: "恢复 F4", target: self, action: #selector(useDefault))
    private lazy var alternate = NSButton(title: "备用组合", target: self, action: #selector(useAlternate))
    private let hint = NSTextField(labelWithString: "")
    private var recording = false
    private(set) var selection: LauncherShortcut

    init(current: LauncherShortcut, allowCapture: Bool) {
        selection = current; super.init(frame: NSRect(x: 0,y: 0,width: 394,height: 55))
        let row = NSStackView(views: [change, reset, alternate]); row.spacing = 6; row.orientation = .horizontal
        let box = NSStackView(views: [hint, row]); box.spacing = 4; box.alignment = .leading; box.orientation = .vertical
        box.frame = bounds; box.autoresizingMask = [.width, .height]; addSubview(box)
        hint.maximumNumberOfLines = 1; hint.lineBreakMode = .byTruncatingTail
        [change, reset, alternate].forEach { $0.isEnabled = allowCapture }
        updateHint()
    }
    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
    override func resignFirstResponder() -> Bool { recording = false; updateHint(); return super.resignFirstResponder() }
    @objc private func begin() {
        recording = window?.makeFirstResponder(self) == true
        updateHint()
    }
    @objc private func useDefault() { recording = false; selection = .standard; updateHint() }
    @objc private func useAlternate() { recording = false; selection = .alternate; updateHint() }
    private func updateHint() {
        hint.stringValue = recording ? "现在按新的组合；按 Esc 取消录制。" : "当前选择：" + selection.description
    }
    private func receive(_ event: NSEvent) -> Bool {
        guard recording && window?.firstResponder === self else { return false }
        if event.keyCode == UInt16(kVK_Escape) {
            recording = false; updateHint(); window?.makeFirstResponder(change); return true
        }
        if let shortcut = LauncherShortcut.from(event) {
            selection = shortcut; recording = false; updateHint()
            window?.makeFirstResponder(change)
        } else { hint.stringValue = "保留这个按键；试 F4 或带 Control、Option 的组合。" }
        return true
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        receive(event) || super.performKeyEquivalent(with: event)
    }
    override func keyDown(with event: NSEvent) {
        if !receive(event) { super.keyDown(with: event) }
    }
}
