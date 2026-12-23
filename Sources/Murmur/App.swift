import AppKit
import Combine
import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = SettingsStore()
    private let history = HistoryStore()
    private lazy var controller = Controller(store: store, history: history)
    private var indicator: IndicatorPanel!
    private var item: NSStatusItem!
    private var window: NSWindow?
    private var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.mainMenu = Self.mainMenu()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        controller.launch()
        indicator = IndicatorPanel(controller: controller)
        store.$settings.map(\.look.menuIcon).removeDuplicates().combineLatest(controller.$phase).receive(on: RunLoop.main)
            .sink { [weak self] icon, phase in
                let on = phase == .listening || phase == .starting
                self?.item.button?.image = NSImage(systemSymbolName: on ? "record.circle.fill" : icon, accessibilityDescription: on ? "Murmur, listening" : "Murmur")
                    ?? NSImage(systemSymbolName: "waveform", accessibilityDescription: "Murmur")
            }.store(in: &bag)
        if !controller.micAllowed || !controller.accessibilityAllowed { openSettings() }
    }

    func applicationWillTerminate(_ note: Notification) { store.flush() }
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool { openSettings(); return true }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, to m: NSMenu, key: String = "", enabled: Bool = true, _ run: @escaping @MainActor () -> Void) {
            let i = BlockItem(title, key: key, run)
            i.isEnabled = enabled
            m.addItem(i)
        }
        func submenu(_ title: String, _ build: (NSMenu) -> Void) {
            let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""), m = NSMenu()
            m.autoenablesItems = false
            build(m)
            i.submenu = m
            i.isEnabled = !m.items.isEmpty
            menu.addItem(i)
        }
        menu.autoenablesItems = false
        add(controller.isRecording ? "Finish dictation" : "Start dictation", to: menu) { [controller] in controller.toggleFromMenu() }
        if controller.isRecording { add("Cancel dictation", to: menu) { [controller] in controller.listener.reset(); controller.cancel() } }
        if let main = store.settings.shortcuts.first(where: \.enabled), controller.keysActive {
            add("Shortcut: \(Keys.title(main))", to: menu, enabled: false) {}
        } else if !controller.keysActive { add("Shortcuts need Accessibility access…", to: menu) { [weak self] in self?.openSettings() } }
        menu.addItem(.separator())
        submenu("Default style") { m in
            for style in store.settings.styles {
                add(style.name, to: m) { [store] in store.settings.defaultStyleID = style.id }
                m.items.last?.state = style.id == store.settings.defaultStyleID ? .on : .off
            }
        }
        add("Show my words as I speak", to: menu) { [store] in
            store.settings.look.liveText.toggle()
            if store.settings.look.liveText { store.settings.look.visible = true }
        }
        menu.items.last?.state = store.settings.look.liveText && store.settings.look.visible ? .on : .off
        submenu("Edit selected text") { m in
            for t in store.settings.transforms { add(t.name, to: m) { [controller] in controller.run(t) } }
        }
        if let last = history.entries.first {
            add("Insert last dictation as spoken", to: menu) { [controller] in controller.insertOriginal(last) }
            add("Copy last dictation", to: menu) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(last.text, forType: .string)
            }
        }
        menu.addItem(.separator())
        add("Settings…", to: menu, key: ",") { [weak self] in self?.openSettings() }
        add("Quit Murmur", to: menu, key: "q") { NSApp.terminate(nil) }
    }

    func openSettings() {
        if window == nil {
            let view = SettingsView(controller: controller, store: store, history: history, preview: { [weak self] in self?.indicator.preview() })
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "Murmur"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 840, height: 620))
            w.center()
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// Without an Edit menu, Copy and Paste don't work in the settings fields.
    private static func mainMenu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let top = NSMenuItem(), m = NSMenu(title: title)
            items.forEach { m.addItem(withTitle: $0.0, action: $0.1, keyEquivalent: $0.2) }
            top.submenu = m
            main.addItem(top)
        }
        add("Murmur", [("Quit Murmur", #selector(NSApplication.terminate(_:)), "q")])
        add("Edit", [("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"), ("Cut", #selector(NSText.cut(_:)), "x"),
                     ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"),
                     ("Select All", #selector(NSText.selectAll(_:)), "a")])
        add("Window", [("Close", #selector(NSWindow.performClose(_:)), "w"), ("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")])
        return main
    }
}

private final class BlockItem: NSMenuItem {
    private let run: @MainActor () -> Void
    init(_ title: String, key: String, _ run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    // Waits a moment so the menu has closed and your app has the keyboard back.
    @objc private func fire() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [run] in MainActor.assumeIsolated(run) } }
}
