import AppKit
import Carbon.HIToolbox

struct ClipboardSnapshot {
    private let items: [[NSPasteboard.PasteboardType: Data]]

    init(_ board: NSPasteboard) {
        items = (board.pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { t in item.data(forType: t).map { (t, $0) } })
        }
    }

    /// Leaves the clipboard alone if anything else has written to it since.
    @discardableResult func restore(to board: NSPasteboard, ifUnchangedSince count: Int) -> Bool {
        guard board.changeCount == count else { return false }
        board.clearContents()
        let restored = items.filter { !$0.isEmpty }.map { types in
            let item = NSPasteboardItem()
            types.forEach { item.setData($1, forType: $0) }
            return item
        }
        if !restored.isEmpty { board.writeObjects(restored) }
        return true
    }
}

@MainActor enum Inserter {
    /// Puts the clipboard back after a paste. Later inserts wait for it, so they never save dictated text as "yours".
    private static var restoring: Task<Void, Never>?

    /// Returns the change count of our write. The markers ask clipboard managers not to keep it.
    static func write(_ text: String, to board: NSPasteboard) -> Int {
        board.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setString("", forType: .init("org.nspasteboard.TransientType"))
        item.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        board.writeObjects([item])
        return board.changeCount
    }

    static func insert(_ text: String, method: InsertMethod, pressReturn: Bool = false, restoring snapshot: ClipboardSnapshot? = nil) async {
        await Self.restoring?.value
        let board = NSPasteboard.general
        if !text.isEmpty {
            if method == .type, snapshot == nil {
                await type(text)
            } else {
                let saved = snapshot ?? ClipboardSnapshot(board)
                let count = write(text, to: board)
                key(CGKeyCode(kVK_ANSI_V), .maskCommand)
                // The other app reads the clipboard on its own time, so wait before putting it back.
                Self.restoring = Task {
                    try? await Task.sleep(for: .milliseconds(450))
                    saved.restore(to: board, ifUnchangedSince: count)
                }
            }
        }
        if pressReturn { key(CGKeyCode(kVK_Return), []) }
    }

    /// Copies the selection with Command-C. The clipboard is restored if there was none.
    static func copySelection() async -> (text: String, snapshot: ClipboardSnapshot)? {
        await restoring?.value
        let board = NSPasteboard.general
        let snapshot = ClipboardSnapshot(board), before = board.changeCount
        key(CGKeyCode(kVK_ANSI_C), .maskCommand)
        for _ in 0..<25 {
            try? await Task.sleep(for: .milliseconds(20))
            guard board.changeCount != before else { continue }
            let count = board.changeCount
            let text = board.string(forType: .string) ?? ""
            snapshot.restore(to: board, ifUnchangedSince: count)
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : (text, snapshot)
        }
        return nil
    }

    private static func key(_ code: CGKeyCode, _ flags: CGEventFlags) {
        // A private source keeps a still-held shortcut key from changing Command-V into something else.
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { continue }
            e.flags = flags
            e.setIntegerValueField(.eventSourceUserData, value: HotkeyListener.ownEventTag)
            e.post(tap: .cgSessionEventTap)
        }
    }

    private static func type(_ text: String) async {
        let source = CGEventSource(stateID: .privateState)
        var chunk: [UInt16] = []
        func flush() {
            guard !chunk.isEmpty else { return }
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                e.flags = []
                e.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                e.setIntegerValueField(.eventSourceUserData, value: HotkeyListener.ownEventTag)
                e.post(tap: .cgSessionEventTap)
            }
            chunk = []
        }
        for ch in text {
            let units = Array(String(ch).utf16)
            if chunk.count + units.count > 16 { flush(); try? await Task.sleep(for: .milliseconds(6)) }
            chunk += units
        }
        flush()
    }
}
