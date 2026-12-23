import AVFoundation
import AppKit
import Combine
import ServiceManagement

func log(_ message: String) {
    // Never pass dictated text to this.
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Murmur.log")
    let line = Data("\(Date().ISO8601Format()) \(message)\n".utf8)
    if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 1_000_000 { try? FileManager.default.removeItem(at: url) }
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line); try? h.close() } else { try? line.write(to: url) }
}

@MainActor final class Controller: ObservableObject {
    enum Phase: Equatable { case idle, starting, listening, working, message(String) }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var handsFree = false
    @Published private(set) var speechStatus = SpeechEngine.Status.idle
    @Published private(set) var micAllowed = false
    @Published private(set) var accessibilityAllowed = false
    @Published private(set) var keysActive = false
    @Published private(set) var noiseFilterFailed = false
    let level = LevelMeter()

    let store: SettingsStore
    let history: HistoryStore
    private let recorder = Recorder()
    private let speech = SpeechEngine()
    private(set) var listener: HotkeyListener!
    private var audioChain: Task<Void, Never>?
    private var startError: Error?
    private var current: Shortcut?
    private var startedAt = Date()
    private var watch: Timer?
    private var liveTask: Task<Void, Never>?
    private var messageID = 0
    private var bag = Set<AnyCancellable>()

    var settings: Settings { store.settings }
    /// False while editing selected text, which has no live words to show.
    var dictating: Bool { current?.action != .editSelection && !editing }
    private var editing = false
    var isRecording: Bool { phase == .starting || phase == .listening }

    init(store: SettingsStore, history: HistoryStore) {
        self.store = store
        self.history = history
        listener = HotkeyListener { [weak self] in self?.receive($0) }
        recorder.onLevel = { [weak self] in self?.level.push($0) }
        recorder.onFilterFailed = { [weak self] in self?.noiseFilterFailed = $0 }
        recorder.onListening = { [weak self] in
            guard let self, self.phase == .starting else { return }
            self.phase = .listening
            log(String(format: "listening after %.0fms noise filter=\(self.settings.reduceNoise && !self.noiseFilterFailed)", Date().timeIntervalSince(self.startedAt) * 1000))
            Sounds.play(self.settings.look.startSound, volume: self.settings.look.volume)
        }
    }

    func launch() {
        store.$settings.map(\.shortcuts).removeDuplicates().sink { [weak self] in self?.listener.update($0) }.store(in: &bag)
        loadSpeech()
        store.$settings.map(\.reduceNoise).removeDuplicates().sink { [weak self] in self?.recorder.setReduceNoise($0) }.store(in: &bag)
        store.$settings.map(\.micMode).removeDuplicates().sink { [weak self] mode in
            guard let self, self.micAllowed else { return }
            self.recorder.setAlwaysReady(mode == .alwaysReady)
        }.store(in: &bag)
        refreshPermissions()
        history.prune(days: settings.historyDays)
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermissions() }
        }
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if let self { self.history.prune(days: self.settings.historyDays) } }
        }
        log("launch mic=\(micAllowed) accessibility=\(accessibilityAllowed) keys=\(keysActive)")
    }

    func loadSpeech() {
        Task {
            try? await speech.load { status in Task { @MainActor [weak self] in self?.speechStatus = status } }
        }
    }

    // MARK: Permissions

    func refreshPermissions() {
        let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        if mic != micAllowed {
            micAllowed = mic
            if mic { recorder.setAlwaysReady(settings.micMode == .alwaysReady) }
        }
        let ax = AXIsProcessTrusted()
        if ax != accessibilityAllowed { accessibilityAllowed = ax }
        let active = ax && listener.start()
        if active != keysActive { keysActive = active; log("keys active=\(active)") }
    }

    func requestMicrophone() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in Task { @MainActor [weak self] in self?.refreshPermissions() } }
        } else { openPrivacy("Privacy_Microphone") }
    }

    func requestAccessibility() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        openPrivacy("Privacy_Accessibility")
    }

    private func openPrivacy(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }

    // MARK: Dictation

    private func receive(_ output: HotkeyMachine.Output) {
        switch output {
        case .start(let id):
            if isRecording { listener.reset(); finish(); return } // it was started from the menu
            begin(settings.shortcuts.first { $0.id == id })
        case .handsFree: handsFree = true
        case .stop: finish()
        case .cancel: cancel()
        }
    }

    func toggleFromMenu() { isRecording ? finish() : begin(nil) }

    private func begin(_ shortcut: Shortcut?) {
        if case .message = phase { phase = .idle }
        guard phase == .idle else { listener.reset(); NSSound.beep(); return } // still writing the last one
        guard micAllowed else {
            listener.reset()
            show("Allow the microphone first")
            requestMicrophone()
            return
        }
        current = shortcut
        editing = false
        handsFree = shortcut == nil || shortcut?.mode == .toggle
        startedAt = Date()
        startError = nil
        level.clear()
        phase = .starting
        // Audio steps run strictly in order, so a cancelled tap can't stop the recording after it.
        let previous = audioChain
        audioChain = Task {
            await previous?.value
            do { try await recorder.start() } catch {
                startError = error
                log("microphone failed: \(error.localizedDescription)")
                if isRecording { listener.reset(); endWatch(); show(error.localizedDescription) }
            }
        }
        if shortcut?.action != .editSelection, settings.look.visible, settings.look.liveText { showLiveText() }
        watch = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isRecording else { return }
                self.listener.checkForMissedRelease()
                if Date().timeIntervalSince(self.startedAt) > self.settings.maxMinutes * 60 { self.listener.reset(); self.finish() }
            }
        }
    }

    private func endWatch() { watch?.invalidate(); watch = nil; liveTask?.cancel() }

    /// Re-reads the last few seconds about twice a second. This only feeds the indicator, never the inserted text.
    private func showLiveText() {
        liveTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(350))
                // More visible text needs more audio behind it.
                let audio = recorder.recent(seconds: max(15, settings.look.liveCharacters / 8))
                guard !Task.isCancelled, audio.count >= 8000 else { continue }
                let text = (try? await speech.transcribe(audio)) ?? ""
                if !Task.isCancelled, !text.isEmpty { level.show(text) }
            }
        }
    }

    func cancel() {
        guard isRecording else { return }
        endWatch()
        phase = .idle
        let previous = audioChain
        audioChain = Task { await previous?.value; _ = await recorder.stop(tail: 0) }
    }

    private func finish() {
        guard isRecording else { return }
        endWatch()
        phase = .working
        let shortcut = current, previous = audioChain
        let capture = Task { () -> [Float] in await previous?.value; return await recorder.stop() }
        audioChain = Task { _ = await capture.value }
        Task {
            let samples = await capture.value
            await liveTask?.value // one use of the speech model at a time
            if let startError { show(startError.localizedDescription); return }
            Sounds.play(settings.look.stopSound, volume: settings.look.volume)
            do {
                let t0 = Date()
                let raw = try await speech.transcribe(samples)
                let heard = Date().timeIntervalSince(t0)
                guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { show("Didn't catch that"); return }
                if shortcut?.action == .editSelection { await editSelection(name: "Voice edit", instructions: raw) }
                else { await deliver(raw, shortcut: shortcut) }
                log(String(format: "done audio=%.1fs speech=%.0fms total=%.0fms", Double(samples.count) / 16000, heard * 1000,
                           Date().timeIntervalSince(t0) * 1000))
            } catch {
                log("speech failed: \(error.localizedDescription)")
                show("Speech model isn't ready: \(error.localizedDescription)")
            }
        }
    }

    private func deliver(_ raw: String, shortcut: Shortcut?) async {
        let app = NSWorkspace.shared.frontmostApplication
        let style = settings.style(for: shortcut, bundleID: app?.bundleIdentifier)
        let result = await Self.compose(raw, settings: settings, style: style)
        guard !result.text.isEmpty || result.pressReturn else { show("Nothing to insert"); return }
        if settings.keepHistory {
            history.add(HistoryEntry(app: app?.localizedName ?? "", raw: raw, text: result.text, style: style.name), days: settings.historyDays)
        }
        await insert(result.text, pressReturn: result.pressReturn)
        if let note = result.note, phase == .idle { show(note) }
    }

    /// Text to insert, and a note if the AI step fell back to the plain rules.
    static func compose(_ raw: String, settings: Settings, style: Style) async -> (text: String, pressReturn: Bool, note: String?) {
        let prepared = TextPipeline.prepare(raw, settings: settings, style: style)
        if prepared.skipAI, !style.useAI || !prepared.text.isEmpty,
           settings.snippets.contains(where: { TextPipeline.unescape($0.to) == prepared.text }) {
            return (TextPipeline.guardLines(prepared.text, style: style), false, nil)
        }
        var text = prepared.text, note: String?
        if style.useAI, !prepared.skipAI, TextPipeline.tokens(text).count >= 3 {
            do { text = try await Rewriter.polishLines(text, style: style, vocabulary: settings.vocabulary, timeout: settings.aiTimeout) }
            catch { note = "Inserted without AI"; log("ai fallback: \((error as? Rewriter.Failure).map { "\($0)" } ?? "model error")") }
        }
        return (TextPipeline.finish(text, settings: settings, style: style), prepared.pressReturn, note)
    }

    private func insert(_ text: String, pressReturn: Bool = false, restoring: ClipboardSnapshot? = nil) async {
        guard AXIsProcessTrusted() else {
            _ = NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            show("Copied. Allow Accessibility to paste automatically")
            return
        }
        let out = settings.addTrailingSpace && !text.isEmpty && !pressReturn && restoring == nil ? text + " " : text
        await Inserter.insert(out, method: settings.insertMethod, pressReturn: pressReturn, restoring: restoring)
        if phase == .working { phase = .idle }
    }

    // MARK: Editing and recovery

    func run(_ transform: Transform) {
        guard phase == .idle || !isRecording && phase != .working else { return }
        editing = true
        phase = .working
        Task { await editSelection(name: transform.name, instructions: transform.instructions) }
    }

    private func editSelection(name: String, instructions: String) async {
        guard AXIsProcessTrusted() else { show("Allow Accessibility first"); return }
        guard Rewriter.isAvailable else { show("Needs Apple Intelligence"); return }
        guard let selection = await Inserter.copySelection() else { show("Select some text first"); return }
        let app = NSWorkspace.shared.frontmostApplication
        do {
            let result = try await Rewriter.edit(selection.text, instructions: instructions, timeout: max(20, settings.aiTimeout))
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app?.processIdentifier else {
                show("You switched apps, so nothing was changed")
                return
            }
            if settings.keepHistory {
                history.add(HistoryEntry(app: app?.localizedName ?? "", raw: selection.text, text: result, style: name), days: settings.historyDays)
            }
            let style = settings.style(for: nil, bundleID: app?.bundleIdentifier)
            await insert(style.singleLine ? TextPipeline.guardLines(result, style: style) : result, restoring: selection.snapshot)
        } catch { show((error as? Rewriter.Failure)?.localizedDescription ?? "The on-device AI couldn't edit that") }
    }

    /// Puts the untouched recognized words in the frontmost app.
    func insertOriginal(_ entry: HistoryEntry) {
        guard !isRecording, phase != .working else { return }
        editing = true
        phase = .working
        let style = settings.style(for: nil, bundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        Task { await insert(TextPipeline.guardLines(entry.raw, style: style)) }
    }

    func show(_ text: String) {
        messageID += 1
        let id = messageID
        phase = .message(text)
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            if messageID == id, case .message = phase { phase = .idle }
        }
    }

    // MARK: Login item

    var opensAtLogin: Bool { SMAppService.mainApp.status == .enabled }
    func setOpensAtLogin(_ on: Bool) {
        do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
        catch { show("Couldn't change the login setting") }
        objectWillChange.send()
    }
}
