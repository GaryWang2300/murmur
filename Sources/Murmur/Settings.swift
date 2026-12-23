import Foundation
import Combine

// MARK: - Models

enum TriggerMode: String, Codable, CaseIterable, Identifiable {
    case hold, toggle
    var id: String { rawValue }
    var title: String { self == .hold ? "Hold to talk" : "Press to start, press to stop" }
}

enum ShortcutAction: String, Codable, CaseIterable, Identifiable {
    case dictate, editSelection
    var id: String { rawValue }
    var title: String { self == .dictate ? "Dictate" : "Edit selected text by voice" }
}

struct Shortcut: Codable, Identifiable, Equatable {
    var id = UUID()
    var enabled = true
    var keyCode = 61
    /// Raw CGEventFlags for combinations. Zero for a single modifier key or a bare function key.
    var modifiers: UInt64 = 0
    var mode = TriggerMode.hold
    /// Hold mode only: tap twice to keep listening without holding.
    var doubleTapHandsFree = true
    var action = ShortcutAction.dictate
    /// nil picks the style from the app rules.
    var styleID: UUID?
}

enum Capitalization: String, Codable, CaseIterable, Identifiable {
    case asSpoken, sentence, lowercase
    var id: String { rawValue }
    var title: String {
        switch self {
        case .asSpoken: "As recognized"
        case .sentence: "Capitalize sentences"
        case .lowercase: "All lowercase"
        }
    }
}

struct Style: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = "New style"
    var removeFillers = true
    var collapseRepeats = true
    var capitalization = Capitalization.sentence
    var dropFinalPeriod = false
    var singleLine = false
    var useAI = false
    var instructions = ""
    /// Reject AI output that strays from the words that were spoken.
    var keepMyWording = true
}

struct AppRule: Codable, Identifiable, Equatable {
    var id = UUID()
    var bundleID = ""
    var name = ""
    var styleID = UUID()
}

struct Replacement: Codable, Identifiable, Equatable {
    var id = UUID()
    var from = ""
    var to = ""
}

enum CommandAction: String, Codable, CaseIterable, Identifiable {
    case insert, deleteSentence, pressReturn
    var id: String { rawValue }
    var title: String {
        switch self {
        case .insert: "Insert text"
        case .deleteSentence: "Delete what I just said"
        case .pressReturn: "Press Return at the end"
        }
    }
}

struct VoiceCommand: Codable, Identifiable, Equatable {
    var id = UUID()
    var enabled = true
    var phrase = ""
    var action = CommandAction.insert
    /// `\n` and `\t` are understood.
    var text = ""
}

struct Transform: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = "New edit"
    var instructions = ""
}

enum IndicatorAnimation: String, Codable, CaseIterable, Identifiable {
    case bars, wave, pulse, still
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum IndicatorPosition: String, Codable, CaseIterable, Identifiable {
    case topLeft, top, topRight, bottomLeft, bottom, bottomRight, pointer
    var id: String { rawValue }
    var title: String {
        switch self {
        case .topLeft: "Top left"
        case .top: "Top center"
        case .topRight: "Top right"
        case .bottomLeft: "Bottom left"
        case .bottom: "Bottom center"
        case .bottomRight: "Bottom right"
        case .pointer: "Next to the pointer"
        }
    }
}

struct Look: Codable, Equatable {
    var visible = true
    var accent = "#FF7A59"
    var background = "#17181C"
    var opacity = 0.94
    var scale = 1.0
    var cornerRadius = 22.0
    var margin = 48.0
    var position = IndicatorPosition.bottom
    var animation = IndicatorAnimation.bars
    var showLabel = true
    /// Shows the recognized words in the indicator during a dictation.
    var liveText = true
    var liveCharacters = 84.0
    var menuIcon = "waveform"
    var startSound = "Pop"
    var stopSound = "Bottle"
    var volume = 0.4
}

enum MicMode: String, Codable, CaseIterable, Identifiable {
    case whileDictating, alwaysReady
    var id: String { rawValue }
    var title: String { self == .whileDictating ? "Only while dictating" : "Always ready" }
}

enum InsertMethod: String, Codable, CaseIterable, Identifiable {
    case paste, type
    var id: String { rawValue }
    var title: String { self == .paste ? "Paste, then restore my clipboard" : "Type it out" }
}

struct Settings: Codable, Equatable {
    var shortcuts: [Shortcut] = []
    var styles: [Style] = []
    var defaultStyleID = UUID()
    var appRules: [AppRule] = []
    var fillers: [String] = ["um", "uh", "umm", "uhh", "erm"]
    var vocabulary: [String] = []
    var replacements: [Replacement] = []
    var snippets: [Replacement] = []
    var commandsEnabled = true
    var commands: [VoiceCommand] = []
    var transforms: [Transform] = []
    var look = Look()
    var micMode = MicMode.whileDictating
    var reduceNoise = false
    var insertMethod = InsertMethod.paste
    var addTrailingSpace = false
    var aiTimeout = 4.0
    var maxMinutes = 5.0
    var keepHistory = true
    var historyDays = 7

    static func makeDefaults() -> Settings {
        var s = Settings()
        let natural = Style(name: "Natural")
        let polished = Style(name: "Polished", useAI: true,
            instructions: "Make it read like clear, well-written prose. Fix grammar and false starts.")
        let casual = Style(name: "Casual message", capitalization: .lowercase, dropFinalPeriod: true)
        let terminal = Style(name: "Terminal", singleLine: true)
        let verbatim = Style(name: "Word for word", removeFillers: false, collapseRepeats: false,
                             capitalization: .asSpoken)
        s.styles = [natural, polished, casual, terminal, verbatim]
        s.defaultStyleID = natural.id
        s.appRules = [
            AppRule(bundleID: "com.mitchellh.ghostty", name: "Ghostty", styleID: terminal.id),
            AppRule(bundleID: "com.apple.Terminal", name: "Terminal", styleID: terminal.id),
        ]
        s.shortcuts = [
            Shortcut(keyCode: 61),
            Shortcut(enabled: false, keyCode: 54, doubleTapHandsFree: false, action: .editSelection),
        ]
        s.commands = [
            VoiceCommand(phrase: "new line", text: "\\n"),
            VoiceCommand(phrase: "new paragraph", text: "\\n\\n"),
            VoiceCommand(phrase: "scratch that", action: .deleteSentence),
            VoiceCommand(enabled: false, phrase: "press enter", action: .pressReturn),
        ]
        s.transforms = [
            Transform(name: "Fix spelling and grammar", instructions: "Fix spelling, grammar and punctuation. Change nothing else."),
            Transform(name: "Make it shorter", instructions: "Make it shorter while keeping every important point."),
            Transform(name: "Make it more formal", instructions: "Rewrite it in a polite, professional tone."),
            Transform(name: "Turn into bullet points", instructions: "Rewrite it as a short list with one bullet point per line."),
        ]
        return s
    }

    func style(id: UUID?) -> Style? { styles.first { $0.id == id } }

    func style(for shortcut: Shortcut?, bundleID: String?) -> Style {
        if let chosen = style(id: shortcut?.styleID) { return chosen }
        if let rule = appRules.first(where: { $0.bundleID == bundleID }), let s = style(id: rule.styleID) { return s }
        return style(id: defaultStyleID) ?? styles.first ?? Style(name: "Natural")
    }

    // MARK: Tolerant loading

    /// Missing or unreadable top-level entries fall back to defaults instead of losing the whole file.
    static func decode(_ data: Data) -> (settings: Settings, problems: [String])? {
        guard let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let base = try? JSONEncoder().encode(makeDefaults()),
              var merged = try? JSONSerialization.jsonObject(with: base) as? [String: Any]
        else { return nil }
        var problems: [String] = []
        let blanks = blankItems()
        for key in merged.keys.sorted() {
            guard let value = saved[key] else { continue }
            var trial = merged
            if let old = merged[key] as? [String: Any], let new = value as? [String: Any] {
                trial[key] = old.merging(new) { $1 }
            } else if let blank = blanks[key], let list = value as? [[String: Any]] {
                // Fills in options added since this file was saved.
                trial[key] = list.map { blank.merging($0) { $1 } }
            } else {
                trial[key] = value
            }
            if parse(trial) != nil { merged = trial } else { problems.append(key) }
        }
        guard let result = parse(merged) else { return nil }
        return (result, problems)
    }

    private static func blankItems() -> [String: [String: Any]] {
        func blank(_ value: some Encodable) -> [String: Any] {
            (try? JSONEncoder().encode(value)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        }
        return ["shortcuts": blank(Shortcut()), "styles": blank(Style()), "appRules": blank(AppRule()), "replacements": blank(Replacement()),
                "snippets": blank(Replacement()), "commands": blank(VoiceCommand()), "transforms": blank(Transform())]
    }

    private static func parse(_ object: [String: Any]) -> Settings? {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return try? JSONDecoder().decode(Settings.self, from: data)
    }
}

// MARK: - Store

enum Paths {
    static let support = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Murmur", isDirectory: true)
    static let settings = support.appendingPathComponent("settings.json")
    static let history = support.appendingPathComponent("history.json")

    /// Writes a file only this user account can read.
    static func writePrivate(_ data: Data, to url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

@MainActor final class SettingsStore: ObservableObject {
    @Published var settings: Settings
    @Published var saveError: String?
    private let url: URL
    private var bag = Set<AnyCancellable>()

    init(url: URL = Paths.settings) {
        self.url = url
        var loaded: Settings?
        if let data = try? Data(contentsOf: url) {
            let result = Settings.decode(data)
            if result == nil || !(result!.problems.isEmpty) {
                // Keep the unreadable original so nothing the user wrote is lost.
                let backup = url.deletingPathExtension().appendingPathExtension("backup-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.copyItem(at: url, to: backup)
            }
            loaded = result?.settings
        }
        settings = loaded ?? .makeDefaults()
        if loaded == nil { save(settings) }
        $settings.dropFirst().removeDuplicates()
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] in self?.save($0) }
            .store(in: &bag)
    }

    func flush() { save(settings) }

    private func save(_ value: Settings) {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try Paths.writePrivate(encoder.encode(value), to: url)
            saveError = nil
        } catch { saveError = error.localizedDescription }
    }
}
