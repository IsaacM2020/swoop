import Foundation

/// Always-on listening: is this sentence for Swoop?
/// Plain code settles the clear cases on the Mac. Only a sentence that sounds like an order is ever sent out, to Jev, a small model that does nothing but choose.
enum Address {
    enum Verdict: Equatable { case yes(String), maybe(String), no }

    private static let name = #"(?i)^\s*(?:(?:hey|hi|okay|ok|yo|so|um|uh)[,\s]+)*(?:swoop|swoops|swoope|swope|zwoop|swoob)\b[,.!?\s]*"#
    private static let greeted = #"(?i)^\s*(?:hey|okay|ok)[,\s]+(?:soup|scoop|sweep|snoop|swoo|stoop|group)\b[,.!?\s]*"#          // what the ears make of "hey Swoop"
    private static let last = #"(?i)[,\s]+swoop[.!?\s]*$"#
    private static let verbs: Set<String> = ["open", "close", "quit", "click", "press", "tap", "select", "choose", "scroll", "go", "search", "find", "type", "write", "play", "pause", "resume", "skip", "show", "circle", "point", "highlight", "read", "summarise", "summarize", "explain", "copy", "paste", "undo", "redo", "save", "refresh", "reload", "zoom", "mute", "turn", "switch", "take", "make", "create", "add", "download", "move", "minimise", "minimize", "hide", "fill", "change", "set", "compare", "check", "look", "tell", "what", "whats", "which", "where", "how", "why", "who", "continue", "stop", "do", "again", "next", "back", "now", "no", "and", "also", "start", "put", "give", "sort", "clear", "delete", "send", "reply", "launch", "bring", "get"]
    private static let soft: Set<String> = ["please", "can", "could", "would", "you", "okay", "ok", "uh", "um", "just", "so", "now", "alright", "perfect", "great", "nice", "yeah", "yes", "actually", "wait", "i", "want", "to", "lets", "let", "us", "me", "then"]

    /// `since`: seconds after Swoop last did something for him. `asked`: Swoop is waiting for a yes or no.
    static func check(_ text: String, since: Double, busy: Bool = false, asked: Bool = false) -> Verdict {
        for p in [name, greeted] { if let r = text.range(of: p, options: .regularExpression) { return .yes(String(text[r.upperBound...]).trimmingCharacters(in: .whitespaces)) } }
        if let r = text.range(of: last, options: .regularExpression) { return .yes(String(text[..<r.lowerBound])) }
        let w = Words.norm(text)
        guard !w.isEmpty else { return .no }
        if asked, Words.isYes(text) || Words.isNo(text) { return .yes(text) }
        if busy, Words.isStop(text, busy: true) { return .yes(text) }
        let first = w.first { !soft.contains($0) } ?? ""
        // just after a request the next words are often more of it; later on it has to sound like an order
        if since < 20 { return w.count == 1 && !verbs.contains(w[0]) ? .no : .maybe(text) }
        return verbs.contains(first) && w.count >= 2 ? .maybe(text) : .no
    }

    /// How sure Jev has to be. Right after a request less is needed than out of nowhere.
    static func sure(since: Double) -> Double { since < 20 ? 0.4 : 0.55 }          // of 48 test phrases, none meant for someone else scored above 0.30
    static func body(_ text: String, screen: String, last: String, model: String) -> [String: Any] {
        ["model": model, "state": "Screen: \(screen)\n\(last.isEmpty ? "" : last + "\n")Heard just now: \(text)",
         "questions": ["to": ["type": "choice", "instructions": "The always-on microphone of Swoop, a voice assistant that controls the user's Mac, heard the phrase below. It may be misheard. Is it an instruction or question for Swoop?",
            "criteria": ["swoop": "The user is telling Swoop to do something on this Mac or asking it something, or carrying on with what they just asked it.",
                         "other_person": "Someone is talking to another person, in the room or on a call. Orders about the physical world, chores, people or favours belong here.",
                         "nobody": "A video, music, a class, someone thinking aloud, or words aimed at nobody."]]]]
    }
}
