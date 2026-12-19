import Foundation

/// What helps to write a message to a session, none of it going to the hub (the web app's
/// `composerAids.ts`): the prompts sent from this device, a quote taken from the transcript and
/// what was dictated. Nothing here sends a message.
public enum ComposerAids {
    /// Prompts kept per session, and sessions kept: the oldest go first.
    public static let historyPerSession = 20
    public static let historySessions = 30
    /// A longer prompt is not kept (it is a pasted file, not a prompt to recall).
    public static let historyEntryMax = 4000
    /// What a quote takes of a selection.
    public static let quoteMax = 2000

    /// The list with one more prompt on top: no duplicate, blank or oversize prompt, capped. A `!`
    /// shell command never reaches here (the `!` mode sends no message); a prompt that starts with
    /// `!` is not kept either, so a command is never offered again as a message.
    public static func remembered(_ list: [String], adding prompt: String) -> [String] {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= historyEntryMax, !text.hasPrefix("!") else {
            return Array(list.prefix(historyPerSession))
        }
        return Array(([text] + list.filter { $0 != text }).prefix(historyPerSession))
    }

    /// A selection as a Markdown quote, cut at its limit; empty when nothing is selected.
    public static func quote(of selected: String) -> String {
        let clean = selected
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "" }
        let cut = clean.count > quoteMax
            ? String(clean.prefix(quoteMax)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
            : clean
        return cut.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.isEmpty ? ">" : "> \($0)" }
            .joined(separator: "\n")
    }

    /// The box with a quote added after what is there, and a blank line for the answer.
    public static func withQuote(_ text: String, selected: String) -> String {
        let quote = quote(of: selected)
        guard !quote.isEmpty else { return text }
        var before = text
        while let last = before.last, last.isWhitespace { before.removeLast() }
        return (before.isEmpty ? "" : "\(before)\n\n") + quote + "\n\n"
    }

    /// What was said added to the box, with one space between, never a double one.
    public static func withSpoken(_ text: String, spoken: String) -> String {
        let said = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty else { return text }
        if text.isEmpty || text.last?.isWhitespace == true { return text + said }
        return "\(text) \(said)"
    }

    /// The speech recognizer's locale for the app's language (`HubLanguage.current`).
    public static func speechLocaleIdentifier(for language: String) -> String {
        switch language {
        case "fr": "fr-FR"
        case "es": "es-ES"
        case "zh-Hans", "zh": "zh-CN"
        default: "en-US"
        }
    }
}
