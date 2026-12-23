import AppKit
import CoreGraphics

enum Keys {
    /// Modifier keys that can be a shortcut alone, with the event flag bit that says "this exact key is down".
    static let modifierBits: [Int: UInt64] = [
        59: 0x1, 56: 0x2, 60: 0x4, 55: 0x8, 54: 0x10, 58: 0x20, 61: 0x40, 62: 0x2000,
        63: CGEventFlags.maskSecondaryFn.rawValue,
    ]
    static let comboMask: UInt64 = CGEventFlags([.maskCommand, .maskControl, .maskAlternate, .maskShift]).rawValue

    private static let names: [Int: String] = [
        59: "Left Control", 62: "Right Control", 56: "Left Shift", 60: "Right Shift", 55: "Left Command", 54: "Right Command",
        58: "Left Option", 61: "Right Option", 63: "Fn", 49: "Space", 36: "Return", 48: "Tab", 51: "Delete", 53: "Esc",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19",
        123: "←", 124: "→", 125: "↓", 126: "↑", 0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H", 34: "I",
        38: "J", 40: "K", 37: "L", 46: "M", 45: "N", 31: "O", 35: "P", 12: "Q", 15: "R", 1: "S", 17: "T", 32: "U", 9: "V",
        13: "W", 7: "X", 16: "Y", 6: "Z", 29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8",
        25: "9", 50: "`", 27: "-", 24: "=", 33: "[", 30: "]", 42: "\\", 41: ";", 39: "'", 43: ",", 47: ".", 44: "/",
    ]
    static let functionKeys: Set<Int> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80]

    static func title(_ s: Shortcut) -> String {
        let f = CGEventFlags(rawValue: s.modifiers)
        var t = ""
        if f.contains(.maskControl) { t += "⌃" }
        if f.contains(.maskAlternate) { t += "⌥" }
        if f.contains(.maskShift) { t += "⇧" }
        if f.contains(.maskCommand) { t += "⌘" }
        return t + (names[s.keyCode] ?? "Key \(s.keyCode)")
    }
}

/// Decides what a key event means. No system calls, so it can be tested directly.
struct HotkeyMachine {
    enum Kind { case down, up, flags }
    enum Output: Equatable { case start(UUID), stop, cancel, handsFree }
    struct Active { var shortcut: Shortcut; var since: TimeInterval; var held: Bool; var handsFree: Bool }

    static let tapLimit = 0.3, doubleTapWindow = 0.4
    var shortcuts: [Shortcut] = []
    var paused = false
    private(set) var active: Active?
    private var lastTap: (id: UUID, at: TimeInterval)?
    private var swallowedKeys = Set<Int>()

    mutating func reset() { active = nil }

    mutating func handle(_ kind: Kind, key: Int, flags: UInt64, isRepeat: Bool = false, now: TimeInterval)
        -> (swallow: Bool, output: [Output]) {
        if paused { return (false, []) }
        switch kind {
        case .flags:
            guard let bit = Keys.modifierBits[key] else { return (false, []) }
            let down = flags & bit != 0
            if let a = active, a.shortcut.keyCode == key {
                return (false, down ? press(a.shortcut, now) : release(now))
            }
            if active == nil, down, let s = shortcuts.first(where: { $0.enabled && $0.keyCode == key }) {
                // Part of a larger combination such as Command+Option: leave it alone.
                let others = Keys.modifierBits.filter { $0.key != key && $0.key != 63 }.values.contains { flags & $0 != 0 }
                return (false, others ? [] : press(s, now))
            }
            return (false, [])
        case .down:
            if isRepeat { return (swallowedKeys.contains(key), []) }
            if let a = active {
                if key == 53 { active = nil; swallowedKeys.insert(key); return (true, [.cancel]) }
                // Holding Option and typing a letter means an accent, not dictation.
                if Keys.modifierBits[a.shortcut.keyCode] != nil, a.held, !a.handsFree {
                    active = nil
                    return (false, [.cancel])
                }
            }
            guard Keys.modifierBits[key] == nil,
                  let s = shortcuts.first(where: { $0.enabled && $0.keyCode == key && $0.modifiers == flags & Keys.comboMask })
            else { return (false, []) }
            swallowedKeys.insert(key)
            if let a = active, a.shortcut.id != s.id { return (true, []) }
            return (true, press(s, now))
        case .up:
            let mine = swallowedKeys.remove(key) != nil
            if let a = active, a.shortcut.keyCode == key { return (mine, release(now)) }
            return (mine, [])
        }
    }

    private mutating func press(_ s: Shortcut, _ now: TimeInterval) -> [Output] {
        if let a = active {
            // A second press ends toggle and hands-free dictation.
            guard !a.held else { return [] }
            active = nil
            lastTap = nil
            return [.stop]
        }
        let second = s.mode == .hold && s.doubleTapHandsFree && lastTap?.id == s.id
            && now - (lastTap?.at ?? 0) <= Self.doubleTapWindow
        lastTap = nil
        active = Active(shortcut: s, since: now, held: true, handsFree: second || s.mode == .toggle)
        return second ? [.start(s.id), .handsFree] : [.start(s.id)]
    }

    private mutating func release(_ now: TimeInterval) -> [Output] {
        guard var a = active, a.held else { return [] }
        a.held = false
        if a.handsFree { active = a; return [] }
        active = nil
        if now - a.since < Self.tapLimit {
            lastTap = (a.shortcut.id, now)
            return [.cancel]
        }
        return [.stop]
    }

    /// For a key-up that macOS never delivered, such as after a password field takes over the keyboard.
    mutating func forceRelease(now: TimeInterval) -> [Output] { release(now) }
}

/// Global key listener. Runs on its own thread so a busy app never delays typing.
final class HotkeyListener: @unchecked Sendable {
    static let ownEventTag: Int64 = 0x4D55524D
    private let lock = NSLock()
    private var machine = HotkeyMachine()
    private var tap: CFMachPort?
    private var missedUps = 0
    private let onOutput: @MainActor (HotkeyMachine.Output) -> Void

    init(onOutput: @escaping @MainActor (HotkeyMachine.Output) -> Void) { self.onOutput = onOutput }

    var isRunning: Bool { lock.withLock { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false } }
    func update(_ shortcuts: [Shortcut]) { lock.withLock { machine.shortcuts = shortcuts } }
    func setPaused(_ paused: Bool) { lock.withLock { machine.paused = paused; if paused { machine.reset() } } }
    func reset() { lock.withLock { machine.reset() } }

    @discardableResult func start() -> Bool {
        if isRunning { return true }
        if let old = lock.withLock({ tap }) { CGEvent.tapEnable(tap: old, enable: true); return isRunning }
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, info in
                let me = Unmanaged<HotkeyListener>.fromOpaque(info!).takeUnretainedValue()
                return me.receive(type, event) ? nil : Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        lock.withLock { tap = port }
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            CFRunLoopRun()
        }
        thread.name = "Murmur keys"
        thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = lock.withLock({ tap }) { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        if event.getIntegerValueField(.eventSourceUserData) == Self.ownEventTag { return false }
        let kind: HotkeyMachine.Kind = type == .keyDown ? .down : type == .keyUp ? .up : .flags
        let result = lock.withLock {
            machine.handle(kind, key: Int(event.getIntegerValueField(.keyboardEventKeycode)), flags: event.flags.rawValue,
                           isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                           now: ProcessInfo.processInfo.systemUptime)
        }
        send(result.output)
        return result.swallow
    }

    /// Called twice a second while dictating. Two "up" readings in a row end a stuck hold.
    func checkForMissedRelease() {
        let output: [HotkeyMachine.Output] = lock.withLock {
            guard let a = machine.active, a.held, !a.handsFree else { missedUps = 0; return [] }
            let key = a.shortcut.keyCode
            let down = Keys.modifierBits[key].map { CGEventSource.flagsState(.combinedSessionState).rawValue & $0 != 0 }
                // Murmur hides its own combinations from the session, so ask the keyboard itself.
                ?? CGEventSource.keyState(.hidSystemState, key: CGKeyCode(key))
            // Some systems leave out the left/right bits, so a generic modifier also counts as down.
            let generic = Keys.modifierBits[key] != nil
                && CGEventSource.flagsState(.combinedSessionState).rawValue & (Keys.comboMask | CGEventFlags.maskSecondaryFn.rawValue) != 0
            missedUps = down || generic ? 0 : missedUps + 1
            guard missedUps >= 2 else { return [] }
            missedUps = 0
            return machine.forceRelease(now: ProcessInfo.processInfo.systemUptime)
        }
        send(output)
    }

    private func send(_ output: [HotkeyMachine.Output]) {
        guard !output.isEmpty else { return }
        DispatchQueue.main.async { [onOutput] in MainActor.assumeIsolated { output.forEach(onOutput) } }
    }
}
