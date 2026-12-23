import SwiftUI
import UniformTypeIdentifiers

enum Pane: String, CaseIterable, Identifiable {
    case general = "General", shortcuts = "Shortcuts", styles = "Writing styles", words = "Words", commands = "Commands and edits"
    case look = "Look and sound", history = "History"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .general: "gearshape"
        case .shortcuts: "keyboard"
        case .styles: "textformat"
        case .words: "character.book.closed"
        case .commands: "text.bubble"
        case .look: "paintpalette"
        case .history: "clock"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var controller: Controller
    @ObservedObject var store: SettingsStore
    @ObservedObject var history: HistoryStore
    var preview: () -> Void = {}
    @State var pane = Pane.general

    var body: some View {
        HStack(spacing: 0) {
            List(Pane.allCases, selection: Binding(get: { pane }, set: { if let p = $0 { pane = p } })) { p in
                Label(p.rawValue, systemImage: p.icon).tag(p)
            }
            .listStyle(.sidebar).frame(width: 205)
            Divider()
            Form { content }.formStyle(.grouped).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 780, minHeight: 540)
    }

    @ViewBuilder private var content: some View {
        if let error = store.saveError { Section { Text("Settings couldn't be saved: \(error)").foregroundStyle(.red) } }
        switch pane {
        case .general: GeneralPane(controller: controller, s: $store.settings)
        case .shortcuts: ShortcutsPane(controller: controller, s: $store.settings)
        case .styles: StylesPane(s: $store.settings)
        case .words: WordsPane(s: $store.settings)
        case .commands: CommandsPane(s: $store.settings)
        case .look: LookPane(controller: controller, s: $store.settings, preview: preview)
        case .history: HistoryPane(history: history, s: $store.settings)
        }
    }
}

private struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

private struct DeleteButton: View {
    var label = "Delete"
    let action: () -> Void
    var body: some View {
        Button(role: .destructive, action: action) { Image(systemName: "trash") }
            .buttonStyle(.borderless).accessibilityLabel(label).help(label)
    }
}

// MARK: - General

private struct GeneralPane: View {
    @ObservedObject var controller: Controller
    @Binding var s: Settings

    var body: some View {
        Section("Permissions") {
            permission("Microphone", "To hear you while you dictate.", controller.micAllowed, controller.requestMicrophone)
            permission("Accessibility", "To notice your shortcut and paste the text.", controller.accessibilityAllowed, controller.requestAccessibility)
        }
        Section("Speech") {
            LabeledContent("Status") { status }
        }
        Section("Microphone") {
            Picker("Microphone is on", selection: $s.micMode) { ForEach(MicMode.allCases) { Text($0.title).tag($0) } }
            Note(s.micMode == .whileDictating
                 ? "Wait for the start sound before you speak. The microphone needs a moment to turn on."
                 : "Starts instantly and keeps the last half second in memory. The orange microphone dot stays on.")
            Toggle("Reduce background noise", isOn: $s.reduceNoise)
            if s.reduceNoise {
                if controller.noiseFilterFailed {
                    Label("The noise filter didn't work with this microphone, so Murmur is using it without the filter.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                Note(s.micMode == .alwaysReady
                     ? "Other sound on this Mac may stay quieter the whole time, because the microphone is always on."
                     : "Other sound on this Mac may get quieter while you dictate. Turn this off if words come out wrong.")
            }
            Stepper("Stop after \(Int(s.maxMinutes)) min", value: $s.maxMinutes, in: 1...30)
        }
        Section("Inserting text") {
            Picker("Method", selection: $s.insertMethod) { ForEach(InsertMethod.allCases) { Text($0.title).tag($0) } }
            Toggle("Add a space after each dictation", isOn: $s.addTrailingSpace)
            Toggle("Open Murmur at login", isOn: Binding(get: { controller.opensAtLogin }, set: controller.setOpensAtLogin))
        }
    }

    private func permission(_ name: String, _ why: String, _ ok: Bool, _ ask: @escaping () -> Void) -> some View {
        LabeledContent {
            if ok { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green) } else { Button("Allow…", action: ask) }
        } label: { Text(name); Text(why) }
    }

    @ViewBuilder private var status: some View {
        switch controller.speechStatus {
        case .idle, .loading: Text("Loading…")
        case .downloading(let f): ProgressView(value: f) { Text("Downloading \(Int(f * 100))%") }.frame(width: 180)
        case .ready: Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let m):
            VStack(alignment: .trailing) {
                Text(m).foregroundStyle(.red)
                Button("Try again") { controller.loadSpeech() }
            }
        }
    }
}

// MARK: - Shortcuts

private struct ShortcutsPane: View {
    @ObservedObject var controller: Controller
    @Binding var s: Settings

    var body: some View {
        Section { Note("Give each writing style its own key, or let Murmur choose the style from the app you're in. Esc cancels.") }
        ForEach($s.shortcuts) { $item in
            Section {
                HStack {
                    Toggle("On", isOn: $item.enabled).labelsHidden().accessibilityLabel("Shortcut on")
                    ShortcutField(shortcut: $item, listener: controller.listener)
                    Spacer()
                    DeleteButton(label: "Delete shortcut") { s.shortcuts.removeAll { $0.id == item.id } }
                }
                Picker("Does", selection: $item.action) { ForEach(ShortcutAction.allCases) { Text($0.title).tag($0) } }
                Picker("Works by", selection: $item.mode) { ForEach(TriggerMode.allCases) { Text($0.title).tag($0) } }
                if item.mode == .hold { Toggle("Double-tap to talk hands-free", isOn: $item.doubleTapHandsFree) }
                if item.action == .dictate {
                    Picker("Style", selection: $item.styleID) {
                        Text("Automatic, by app").tag(UUID?.none)
                        ForEach(s.styles) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                } else { Note("Select text, hold the key and say the change, such as “make this friendlier”.") }
                if s.shortcuts.contains(where: { $0.id != item.id && $0.enabled && item.enabled && $0.keyCode == item.keyCode && $0.modifiers == item.modifiers }) {
                    Label("Another shortcut uses the same key.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
        }
        Section { Button("Add shortcut") { s.shortcuts.append(Shortcut(enabled: false, keyCode: 96)) } }
    }
}

private struct ShortcutField: View {
    @Binding var shortcut: Shortcut
    let listener: HotkeyListener
    @State private var monitor: Any?
    @State private var problem: String?

    var body: some View {
        Button(monitor == nil ? Keys.title(shortcut) : "Press a key…") { monitor == nil ? begin() : end() }
            .font(.system(.body, design: .rounded).weight(.semibold))
            .help("Click, then press the key or combination you want")
            .onDisappear(perform: end)
        if let problem { Text(problem).font(.callout).foregroundStyle(.orange) }
    }

    private func begin() {
        problem = nil
        listener.setPaused(true)
        var lone: Int?
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            let key = Int(event.keyCode)
            let flags = UInt64(event.modifierFlags.rawValue) & Keys.comboMask
            if event.type == .flagsChanged {
                guard let bit = Keys.modifierBits[key] else { return nil }
                // A modifier pressed and released with nothing else becomes the shortcut by itself.
                if UInt64(event.modifierFlags.rawValue) & bit != 0 { lone = lone == nil ? key : -1 }
                else { if lone == key { set(key, 0) }; if flags == 0 { lone = nil } }
                return nil
            }
            if key == 53, flags == 0 { end(); return nil }
            if flags & ~CGEventFlags.maskShift.rawValue == 0, !Keys.functionKeys.contains(key) {
                problem = "Add ⌘, ⌥ or ⌃ so you can still type that key"
                end()
                return nil
            }
            set(key, flags)
            return nil
        }
    }

    private func set(_ key: Int, _ flags: UInt64) { shortcut.keyCode = key; shortcut.modifiers = flags; shortcut.enabled = true; end() }

    private func end() {
        guard let m = monitor else { return }
        NSEvent.removeMonitor(m)
        monitor = nil
        listener.setPaused(false)
    }
}

// MARK: - Styles

private struct StylesPane: View {
    @Binding var s: Settings
    @State private var selected: UUID?
    @State private var sample = "um so i think we should uh move the the meeting to friday"
    @State private var result = ""

    private var index: Int? { s.styles.firstIndex { $0.id == (selected ?? s.defaultStyleID) } ?? s.styles.indices.first }

    var body: some View {
        Section {
            HStack {
                Picker("Style", selection: Binding(get: { index.map { s.styles[$0].id } }, set: { selected = $0; result = "" })) {
                    ForEach(s.styles) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                Button("New") { let n = Style(); s.styles.append(n); selected = n.id }
                if let i = index, s.styles.count > 1 { DeleteButton(label: "Delete style") { remove(s.styles[i].id) } }
            }
            Picker("Use by default", selection: $s.defaultStyleID) { ForEach(s.styles) { Text($0.name).tag($0.id) } }
        }
        if let i = index {
            Section("Rules") {
                TextField("Name", text: $s.styles[i].name)
                Toggle("Remove filler words", isOn: $s.styles[i].removeFillers)
                Toggle("Remove repeated words", isOn: $s.styles[i].collapseRepeats)
                Picker("Capital letters", selection: $s.styles[i].capitalization) { ForEach(Capitalization.allCases) { Text($0.title).tag($0) } }
                Toggle("Leave off the final period", isOn: $s.styles[i].dropFinalPeriod)
                Toggle("Keep everything on one line", isOn: $s.styles[i].singleLine)
            }
            Section("On-device AI") {
                Toggle("Rewrite with Apple Intelligence", isOn: $s.styles[i].useAI)
                if s.styles[i].useAI {
                    if !Rewriter.isAvailable { Label("Apple Intelligence is off or not ready, so only the rules will run.", systemImage: "exclamationmark.triangle") }
                    TextField("Instructions", text: $s.styles[i].instructions, prompt: Text("Sound friendly and brief"), axis: .vertical).lineLimit(3...8)
                    Toggle("Reject rewrites that stray from my words", isOn: $s.styles[i].keepMyWording)
                    Note("Turn this off for styles that summarize or translate.")
                    Stepper("Wait up to \(Int(s.aiTimeout)) seconds", value: $s.aiTimeout, in: 2...20)
                }
            }
            Section("Try it") {
                TextField("Sample", text: $sample, axis: .vertical).lineLimit(2...4)
                Button("Run") {
                    result = "…"
                    let settings = s, style = s.styles[i], text = sample
                    Task { let r = await Controller.compose(text, settings: settings, style: style); result = r.text + (r.note.map { "\n(\($0))" } ?? "") }
                }
                if !result.isEmpty { Text(result).textSelection(.enabled) }
            }
        }
        Section("Styles by app") {
            ForEach($s.appRules) { $rule in
                HStack {
                    Picker(rule.name, selection: $rule.styleID) { ForEach(s.styles) { Text($0.name).tag($0.id) } }
                    DeleteButton(label: "Delete rule for \(rule.name)") { s.appRules.removeAll { $0.id == rule.id } }
                }
            }
            Button("Add app…", action: addApp)
        }
    }

    private func remove(_ id: UUID) {
        s.styles.removeAll { $0.id == id }
        selected = nil
        let fallback = s.styles[0].id
        if s.defaultStyleID == id { s.defaultStyleID = fallback }
        s.appRules.removeAll { $0.styleID == id }
        for i in s.shortcuts.indices where s.shortcuts[i].styleID == id { s.shortcuts[i].styleID = nil }
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier,
              !s.appRules.contains(where: { $0.bundleID == id }) else { return }
        s.appRules.append(AppRule(bundleID: id, name: url.deletingPathExtension().lastPathComponent, styleID: s.defaultStyleID))
    }
}

// MARK: - Words

private struct WordsPane: View {
    @Binding var s: Settings
    @State private var word = ""

    var body: some View {
        Section("Names and terms") {
            Note("Murmur keeps your spelling and capital letters for these.")
            ForEach(s.vocabulary, id: \.self) { w in
                HStack { Text(w); Spacer(); DeleteButton(label: "Delete \(w)") { s.vocabulary.removeAll { $0 == w } } }
            }
            HStack { TextField("Add a word", text: $word, prompt: Text("Name or term")).onSubmit(add); Button("Add", action: add).disabled(word.isEmpty) }
        }
        PairSection(title: "Replacements", note: "Swap words that are often heard wrong.", left: "When I say", right: "Write",
                    multiline: false, items: $s.replacements)
        PairSection(title: "Snippets", note: "Say a short phrase to insert longer text, such as your address. Use \\n for a new line.",
                    left: "When I say", right: "Insert", multiline: true, items: $s.snippets)
        Section("Filler words") {
            TextField("Removed words, separated by commas", text: Binding(
                get: { s.fillers.joined(separator: ", ") },
                set: { s.fillers = $0.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) } }))
        }
    }

    private func add() {
        let w = word.trimmingCharacters(in: .whitespaces)
        if !w.isEmpty, !s.vocabulary.contains(w) { s.vocabulary.append(w) }
        word = ""
    }
}

private struct PairSection: View {
    let title: String, note: String, left: String, right: String, multiline: Bool
    @Binding var items: [Replacement]

    var body: some View {
        Section(title) {
            Note(note)
            ForEach($items) { $r in
                HStack(alignment: .firstTextBaseline) {
                    TextField(left, text: $r.from, prompt: Text(left)).labelsHidden()
                    Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField(right, text: $r.to, prompt: Text(right), axis: multiline ? .vertical : .horizontal).labelsHidden()
                    DeleteButton { items.removeAll { $0.id == r.id } }
                }
            }
            Button("Add") { items.append(Replacement()) }
        }
    }
}

// MARK: - Commands

private struct CommandsPane: View {
    @Binding var s: Settings

    var body: some View {
        Section("Spoken commands") {
            Toggle("Listen for commands while I dictate", isOn: $s.commandsEnabled)
            ForEach($s.commands) { $c in
                HStack {
                    Toggle("On", isOn: $c.enabled).labelsHidden().accessibilityLabel("\(c.phrase) on")
                    TextField("Phrase", text: $c.phrase, prompt: Text("Phrase")).labelsHidden()
                    Picker("Action", selection: $c.action) { ForEach(CommandAction.allCases) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
                    if c.action == .insert { TextField("Text", text: $c.text, prompt: Text("Text")).labelsHidden().frame(width: 80) }
                    DeleteButton { s.commands.removeAll { $0.id == c.id } }
                }
            }.disabled(!s.commandsEnabled)
            Button("Add command") { s.commands.append(VoiceCommand()) }
            if s.commands.contains(where: { $0.enabled && $0.action == .pressReturn }) {
                Label("Pressing Return can send a message or run a terminal command.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
        Section("Edits for selected text") {
            Note("Select text in any app, then choose one of these from Murmur's menu bar icon.")
            ForEach($s.transforms) { $t in
                VStack(alignment: .leading) {
                    HStack {
                        TextField("Name", text: $t.name, prompt: Text("Name")).labelsHidden().fontWeight(.medium)
                        DeleteButton { s.transforms.removeAll { $0.id == t.id } }
                    }
                    TextField("Instructions", text: $t.instructions, prompt: Text("What should the AI do?"), axis: .vertical).labelsHidden()
                }
            }
            Button("Add edit") { s.transforms.append(Transform()) }
        }
    }
}

// MARK: - Look

private struct LookPane: View {
    @ObservedObject var controller: Controller
    @Binding var s: Settings
    let preview: () -> Void
    @StateObject private var meter = LevelMeter()

    private static let themes: [(name: String, accent: String, background: String)] = [
        ("Ember", "#FF7A59", "#17181C"), ("Lagoon", "#2EC4B6", "#0B2B33"), ("Paper", "#C2410C", "#FBF7EF"),
        ("Orchid", "#E879F9", "#2A1238"), ("Mono", "#FFFFFF", "#000000"),
    ]
    private static let icons = ["waveform", "mic", "quote.bubble", "ear", "pencil.line", "sparkle"]

    var body: some View {
        Section {
            HStack { Spacer(); IndicatorView(look: s.look, phase: .listening, meter: meter); Spacer() }.frame(minHeight: 90)
            HStack {
                ForEach(Self.themes, id: \.name) { t in
                    Button { s.look.accent = t.accent; s.look.background = t.background } label: {
                        HStack(spacing: 5) {
                            Circle().fill(Color(hex: t.accent)).padding(3).background(Color(hex: t.background), in: Circle()).frame(width: 16, height: 16)
                            Text(t.name)
                        }
                    }
                }
                Spacer()
                Button("Show on screen", action: preview)
            }
        }
        .onAppear { meter.show(LevelMeter.sample); meter.fill((0..<LevelMeter.count).map { 0.25 + 0.65 * abs(sin(Float($0) * 0.9)) }) }
        Section("Indicator") {
            Toggle("Show while dictating", isOn: $s.look.visible)
            Picker("Animation", selection: $s.look[dynamicMember: \.animation]) { ForEach(IndicatorAnimation.allCases) { Text($0.title).tag($0) } }
            Picker("Position", selection: $s.look.position) { ForEach(IndicatorPosition.allCases) { Text($0.title).tag($0) } }
            Toggle("Show my words as I speak", isOn: $s.look.liveText).disabled(!s.look.visible)
            if s.look.liveText {
                LabeledContent("Characters shown") {
                    Slider(value: $s.look.liveCharacters, in: 20...300) { Text("Characters shown") }.labelsHidden()
                    Text("\(Int(s.look.liveCharacters))").monospacedDigit().frame(width: 34, alignment: .trailing)
                }.disabled(!s.look.visible)
            }
            Toggle("Show status text", isOn: $s.look.showLabel).disabled(s.look.liveText)
            ColorPicker("Accent", selection: color(\.accent), supportsOpacity: false)
            ColorPicker("Background", selection: color(\.background), supportsOpacity: false)
            Slider(value: $s.look.opacity, in: 0.3...1) { Text("Opacity") }
            Slider(value: $s.look.scale, in: 0.7...2) { Text("Size") }
            Slider(value: $s.look.cornerRadius, in: 0...26) { Text("Roundness") }
            Slider(value: $s.look.margin, in: 0...240) { Text("Distance from edge") }
        }
        Section("Sounds") {
            sound("Start", $s.look.startSound)
            sound("Stop", $s.look.stopSound)
            Slider(value: $s.look.volume, in: 0...1) { Text("Volume") }
        }
        Section("Menu bar") {
            Picker("Icon", selection: $s.look.menuIcon) { ForEach(Self.icons, id: \.self) { Image(systemName: $0).tag($0) } }.pickerStyle(.segmented)
        }
        Section { Button("Reset look and sounds") { s.look = Look() } }
    }

    private func color(_ path: WritableKeyPath<Look, String>) -> Binding<Color> {
        Binding(get: { Color(hex: s.look[keyPath: path]) }, set: { s.look[keyPath: path] = $0.hex })
    }

    private func sound(_ title: String, _ value: Binding<String>) -> some View {
        HStack {
            Picker(title, selection: value) { Text("None").tag(""); ForEach(Sounds.names, id: \.self) { Text($0).tag($0) } }
            Button { Sounds.play(value.wrappedValue, volume: s.look.volume) } label: { Image(systemName: "speaker.wave.2") }
                .buttonStyle(.borderless).accessibilityLabel("Play \(title.lowercased()) sound")
        }
    }
}

// MARK: - History

private struct HistoryPane: View {
    @ObservedObject var history: HistoryStore
    @Binding var s: Settings
    @State private var confirming = false

    var body: some View {
        Section {
            Toggle("Keep a history of what I dictate", isOn: $s.keepHistory)
            Picker("Delete after", selection: $s.historyDays) {
                Text("1 day").tag(1); Text("7 days").tag(7); Text("30 days").tag(30); Text("Never").tag(0)
            }.onChange(of: s.historyDays) { _, days in history.prune(days: days) }
            Note("Only text is kept, in a file on this Mac. Murmur never saves your audio.")
            if !history.entries.isEmpty {
                Button("Delete all history…", role: .destructive) { confirming = true }
                    .confirmationDialog("Delete all history?", isPresented: $confirming) { Button("Delete", role: .destructive) { history.clear() } }
            }
        }
        Section("Recent") {
            if history.entries.isEmpty { Note("Your dictations will show up here.") }
            ForEach(history.entries.prefix(100)) { e in
                VStack(alignment: .leading, spacing: 4) {
                    Text(e.text).textSelection(.enabled)
                    HStack {
                        Text("\(e.app), \(e.style), \(e.date.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Copy") { copy(e.text) }
                        if e.raw != e.text { Button("Copy original") { copy(e.raw) }.help(e.raw) }
                        DeleteButton { history.delete(e.id) }
                    }.buttonStyle(.borderless)
                }
            }
        }
    }

    private func copy(_ t: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string) }
}
