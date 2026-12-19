import AppKit

enum LauncherSearchEdit: Equatable {
    case selectAll, copy, cut, paste, undo, redo

    static func command(_ key: String?, flags: NSEvent.ModifierFlags, hasMarkedText: Bool) -> Self? {
        guard !hasMarkedText, let key = key?.lowercased() else { return nil }
        let modifiers = flags.intersection([.command, .shift, .option, .control])
        if modifiers == [.command, .shift], key == "z" { return .redo }
        guard modifiers == .command else { return nil }
        switch key {
        case "a": return .selectAll
        case "c": return .copy
        case "x": return .cut
        case "v": return .paste
        case "z": return .undo
        default: return nil
        }
    }
    func apply(to editor: NSText) {
        // AppKit performs the actual clipboard operation; no polling or reading outside an explicit edit.
        switch self {
        case .selectAll: editor.selectAll(nil)
        case .copy: editor.copy(nil)
        case .cut: editor.cut(nil)
        case .paste: editor.paste(nil)
        case .undo: if editor.undoManager?.canUndo == true { editor.undoManager?.undo() }
        case .redo: if editor.undoManager?.canRedo == true { editor.undoManager?.redo() }
        }
    }
}
