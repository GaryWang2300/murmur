import Foundation

/// Turns recognized speech into the text to insert. Pure functions, no AI.
enum TextPipeline {
    struct Prepared: Equatable {
        var text: String
        var pressReturn = false
        /// True when the text must be inserted exactly, with no AI step.
        var skipAI = false
    }

    static func prepare(_ raw: String, settings: Settings, style: Style) -> Prepared {
        let spoken = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let snippet = settings.snippets.first(where: { !$0.from.isEmpty && bare($0.from) == bare(spoken) }) {
            return Prepared(text: unescape(snippet.to), skipAI: true)
        }
        var out = Prepared(text: spoken)
        // Fillers go first so a trailing "um" can't hide a command.
        if style.removeFillers { out.text = removeFillers(out.text, settings.fillers) }
        if settings.commandsEnabled { applyCommands(&out, settings.commands) }
        if style.collapseRepeats { out.text = collapseRepeats(out.text) }
        for r in settings.replacements where !r.from.isEmpty { out.text = replaceWords(out.text, r.from, unescape(r.to)) }
        out.text = tidy(out.text)
        if settings.snippets.contains(where: { !$0.from.isEmpty && containsWords(out.text, $0.from) }) { out.skipAI = true }
        return out
    }

    /// Runs after the optional AI step, so style choices always win.
    static func finish(_ text: String, settings: Settings, style: Style) -> String {
        // Lines are joined before capitals are added, so a removed line break leaves no stray capital.
        var t = style.singleLine ? guardLines(tidy(text), style: style) : tidy(text)
        switch style.capitalization {
        case .asSpoken: break
        case .sentence: t = capitalizeSentences(t)
        case .lowercase: t = t.lowercased()
        }
        for word in settings.vocabulary where !word.isEmpty { t = replaceWords(t, word, word) }
        for r in settings.replacements where !r.to.isEmpty && !r.to.contains("\\") { t = replaceWords(t, r.to, r.to) }
        if style.dropFinalPeriod, t.hasSuffix(".") && !t.hasSuffix("..") { t.removeLast() }
        for s in settings.snippets where !s.from.isEmpty { t = replaceWords(t, s.from, unescape(s.to)) }
        return guardLines(t, style: style)
    }

    /// A pasted newline can run a command in a terminal, so trailing ones are always removed.
    static func guardLines(_ text: String, style: Style) -> String {
        var t = text
        if style.singleLine {
            t = t.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }.joined(separator: " ")
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Steps

    static func applyCommands(_ p: inout Prepared, _ commands: [VoiceCommand]) {
        // Longest phrase first, so "new line please" wins over "new line".
        for c in commands.filter({ $0.enabled && !$0.phrase.trimmingCharacters(in: .whitespaces).isEmpty })
            .sorted(by: { $0.phrase.count > $1.phrase.count }) {
            let phrase = wordPattern(c.phrase)
            switch c.action {
            case .insert:
                let value = unescape(c.text)
                if value.contains("\n") || value.contains("\t") {
                    // Keep sentence punctuation before the break, drop commas and punctuation after it.
                    // "Add a new line to the file" is a sentence, not a command.
                    let notANoun = "(?<!\\b(?:a|the|this|each|every|another|any)[ \\t])"
                    p.text = sub(p.text, "[ \\t,]*\(notANoun)\(phrase)[ \\t]*[,.;:!?]*[ \\t]*", value)
                } else {
                    p.text = sub(p.text, phrase, value)
                }
            case .deleteSentence:
                // Removes the sentence (or fragment) spoken right before the phrase.
                while let r = p.text.range(of: "[,.;:!?]*\\s*\(phrase)[,.;:!?]*\\s*", options: [.regularExpression, .caseInsensitive]) {
                    let before = p.text[..<r.lowerBound]
                    let cut = before.lastIndex(where: { ".!?\n".contains($0) }).map { before.index(after: $0) } ?? before.startIndex
                    let tail = p.text[r.upperBound...]
                    p.text = String(before[..<cut]) + (cut == before.startIndex ? "" : " ") + tail
                }
            case .pressReturn:
                if let r = p.text.range(of: "[ ,]*\(phrase)[,.;:!?\\s]*$", options: [.regularExpression, .caseInsensitive]) {
                    p.text.removeSubrange(r)
                    p.pressReturn = true
                }
            }
        }
    }

    static func removeFillers(_ text: String, _ fillers: [String]) -> String {
        let words = fillers.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !words.isEmpty else { return text }
        let any = "(?:" + words.map(wordPattern).joined(separator: "|") + ")"
        var t = sub(text, "[,]\\s*\(any)\\s*(?=[.!?])", "")
        t = sub(t, "([,])\\s*\(any)\\s*[,]", "$1", template: true)
        return sub(t, "\(any)[,]?\\s*", "")
    }

    static func collapseRepeats(_ text: String) -> String {
        // "had had" and "that that" are normal English.
        sub(text, "\\b(?!(?:had|that|very|really|no|bye)\\b)([\\p{L}']+)(?:\\s+\\1\\b)+", "$1", template: true)
    }

    static func capitalizeSentences(_ text: String) -> String {
        var out = "", start = true, previous: Character = " "
        for ch in text {
            if start, ch.isLetter { out += ch.uppercased(); start = false }
            else {
                if ch.isNumber { start = false }
                if ch == "\n" || (ch.isWhitespace && ".!?".contains(previous)) { start = true }
                out.append(ch)
            }
            previous = ch
        }
        return out
    }

    static func tidy(_ text: String) -> String {
        var t = sub(text, "[ \\t]{2,}", " ")
        t = sub(t, "[ \\t]+([,.;:!?])(?=\\s|$)", "$1", template: true)
        t = sub(t, "^[\\s,;:]+", "")
        t = sub(t, "[ \\t]*\\n[ \\t]*", "\n")
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Helpers

    static func wordPattern(_ phrase: String) -> String {
        let words = phrase.split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }
        return "(?<![\\p{L}\\p{N}_])" + words.joined(separator: "\\s+") + "(?![\\p{L}\\p{N}_])"
    }

    static func tokens(_ text: String) -> [String] {
        text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    static func replaceWords(_ text: String, _ from: String, _ to: String) -> String { sub(text, wordPattern(from), to) }

    static func containsWords(_ text: String, _ phrase: String) -> Bool {
        text.range(of: wordPattern(phrase), options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\t", with: "\t")
    }

    private static func bare(_ s: String) -> String {
        s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func sub(_ text: String, _ pattern: String, _ with: String, template: Bool = false) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return text }
        return re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
            withTemplate: template ? with : NSRegularExpression.escapedTemplate(for: with))
    }
}
