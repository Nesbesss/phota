import Foundation

/// Nobody talks the way they write. This takes out what you didn't mean to say, and leaves the rest alone.
nonisolated enum Tidy {
    /// Little words that you sometimes say twice while you're thinking. Not "very", or "bye".
    private static let doubles = "the|a|an|i|to|of|and|in|is|it|we|you|he|she|they|for|with|my|de|het|een|ik|je|en|van|we|dat|in|op|met"

    static func clean(_ said: String, _ language: String = "en") -> String {
        var s = said.replacingOccurrences(of: "\u{00A0}", with: " ")
        func swap(_ pattern: String, _ new: String, _ options: NSRegularExpression.Options = [.caseInsensitive]) {
            guard let r = try? NSRegularExpression(pattern: pattern, options: options) else { return }
            s = r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: new)
        }
        // "Move it to, um, Thursday" becomes "Move it to Thursday".
        let hums = "u+h+m*|u+m+|e+h+m+|e+u+h+|e+r+m+|h+m{2,}" + (language == "nl" ? "|e+h+" : "")
        // After "Hey" or "Well" the comma belongs there.
        swap("(^|[.!?]\\s+)(hey|hi|hello|oh|ok|okay|yes|yeah|no|well|so|hoi|hallo|ja|nee|nou|dus|oké)\\s*,\\s*(?:\(hums)|ah|eh)\\b\\s*,", "$1$2,")
        swap("\\s*,\\s*(?:\(hums)|ah|eh)\\b\\s*,", " ")
        swap("\\s*,\\s*(?:\(hums))\\s*([.!?])", "$1")
        swap("([\"“‘(])(?:\(hums))\\b[,.]?\\s*", "$1")
        swap("(?<![\\p{L}'’-])(?:\(hums))(?![\\p{L}'’-])\\s*[,.…]*", " ")
        for _ in 0..<2 { swap("(?<![\\p{L}'’])(\(doubles))(?:\\s*,?\\s+\\1)+(?![\\p{L}'’])", "$1") }
        // Said on its own, it's an order and not a word.
        let (line, part) = language == "nl" ? ("nieuwe regel", "nieuwe alinea") : ("new line|newline", "new paragraph")
        for (words, mark) in [(part, "\n\n"), (line, "\n")] {
            swap("(^|[.,!?;:])\\s*(?:\(words))\\s*(?:[.,!?;:]+|$)\\s*", "$1\(mark)")
        }
        // "7:00 uur" is how a train says it.
        if language == "nl" { swap("\\b(\\d{1,2}):00 uur", "$1 uur") }
        swap("[ \\t]{2,}", " ")
        swap("\\s+([,.!?;:])", "$1")
        swap("([,;:])\\1+", "$1")
        swap(",\\s*([.!?])", "$1")
        swap("(^|\\n)[ \\t,.;:]+(?=\\S)", "$1")
        swap(",(\\n)", "$1")
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        // After a "um" at the start, the next word needs its capital. The same goes for a new line.
        let hadCapital = said.first { $0.isLetter }?.isUppercase ?? false
        if hadCapital { s = capital(s) }
        return s
    }

    private static func capital(_ s: String) -> String {
        var out = "", isNext = true
        for c in s { if isNext, c.isLetter { out += c.uppercased(); isNext = false } else { out.append(c); if ".!?\n".contains(c) { isNext = true } else if !c.isWhitespace, !"\"'“‘(".contains(c) { isNext = false } } }
        // "3.5" and "phota.app" stay the way they are: a capital only comes after a space.
        guard out.count == s.count else { return s }
        var last: Character = " ", fixed = ""
        for (a, b) in zip(s, out) { fixed.append(last.isWhitespace || "\"'“‘(".contains(last) ? b : a); last = a }
        return fixed
    }
}
