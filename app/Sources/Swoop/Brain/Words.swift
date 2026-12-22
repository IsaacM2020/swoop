import Foundation

enum Words {
    static func norm(_ s: String) -> [String] {
        s.lowercased().replacingOccurrences(of: "’", with: "'").map { $0.isLetter || $0.isNumber || $0 == " " ? String($0) : ($0 == "'" ? "" : " ") }
            .joined().split(separator: " ").map(String.init)
    }

    /// Is an answer to `seen` still an answer to `now`? Speech only grew, and the last word may have been half heard.
    static func fits(_ seen: String, _ now: String) -> Bool {
        let a = norm(seen), b = norm(now)
        if a.count > b.count { return false }
        if a.isEmpty || Array(b.prefix(a.count)) == a { return true }
        return Array(a.dropLast()) == Array(b.prefix(a.count - 1)) && b[a.count - 1].hasPrefix(a.last!)
    }

    private static let stops: Set<String> = ["stop", "cancel", "abort", "pause", "wait", "nevermind"], soft: Set<String> = ["it", "that", "no", "okay", "ok", "please", "now", "just", "thanks", "swoop"]
    /// "Stop", "no no stop it", "pause, pause, stop". Not "stop the music", which is a request. "Pause" alone is the music unless something is running.
    static func isStop(_ s: String, busy: Bool) -> Bool {
        let w = norm(s), t = w.joined(separator: " ")
        if ["never mind", "forget it", "forget it thanks", "leave it", "stop everything"].contains(t) { return true }
        guard w.allSatisfy({ stops.contains($0) || soft.contains($0) }) else { return false }
        return w.contains { busy || w.count > 1 ? stops.contains($0) : ["stop", "cancel", "abort", "nevermind"].contains($0) }
    }
    private static let yeses: Set<String> = ["yes", "yeah", "yep", "yup", "sure", "okay", "ok", "confirm", "correct"], doubt: Set<String> = ["no", "not", "dont", "wait", "stop", "but", "actually", "instead", "change", "cancel"]
    private static let agree: Set<String> = ["yes", "yeah", "yep", "yup", "sure", "okay", "ok", "confirm", "correct", "please", "go", "ahead", "do", "it", "send", "that", "you", "can", "now", "thanks", "quit", "delete", "post", "uh", "um", "the", "message", "then", "just"]
    /// A clear yes and nothing else: "yeah, you can send it". One word outside the list, or any doubt, is not a yes.
    static func isYes(_ s: String) -> Bool {
        let w = norm(s)
        guard !w.isEmpty, w.allSatisfy(agree.contains), !w.contains(where: doubt.contains) else { return false }
        return yeses.contains(w[0]) || ["go ahead", "do it", "send it", "delete it", "post it", "quit it"].contains(w.joined(separator: " "))
    }
    static func isNo(_ s: String) -> Bool { let w = norm(s); return w.count <= 4 && (["no", "nope", "dont", "nah"].contains(w.first ?? "")) && w.allSatisfy { ["no", "nope", "nah", "dont", "thanks", "send", "do", "it", "that"].contains($0) } }

    /// "Carry on", said about a long job that was stopped.
    static func resumes(_ s: String) -> Bool { let t = norm(s).filter { !["please", "okay", "ok", "yes", "now", "with", "that", "it", "yeah"].contains($0) }.joined(separator: " "); return ["carry on", "continue", "keep going", "go on", "resume", "keep working", "finish"].contains(t) }

    static let joins: Set<String> = ["and", "then"]
    /// How many parts of the request are already complete: every "and" or "then" closes one.
    static func parts(_ s: String) -> Int { var n = 0, last = false; for (i, w) in norm(s).enumerated() { let j = joins.contains(w); if j, !last, i > 1 { n += 1 }; last = j }; return n }

    /// He asked for the same thing more than once.
    static func repeats(_ s: String) -> Bool { norm(s).contains { ["again", "twice", "times", "more", "keep", "every", "each", "all", "both", "until", "till", "few", "several"].contains($0) || (Int($0) ?? 0) > 1 || ["two", "three", "four", "five"].contains($0) } }
    /// More than one tab or window was meant.
    static func many(_ s: String) -> Bool { repeats(s) || !Set(norm(s)).isDisjoint(with: ["tabs", "windows", "them", "these", "those", "everything"]) }
    static func scrolls(_ s: String) -> Bool { !Set(norm(s)).isDisjoint(with: ["scroll", "down", "up", "top", "bottom", "page", "left", "right", "lower", "further"]) }
    private static let hanging: Set<String> = ["the", "a", "an", "my", "your", "his", "her", "our", "to", "of", "for", "with", "from", "by", "about", "regarding", "saying", "called", "named", "which", "is", "are", "was", "or", "but", "if", "can", "could", "open", "find", "search", "close"]
    /// "Open the" can only be answered with "wait", so nobody is asked. "And" is different: it closes the part before it.
    static func hangs(_ s: String) -> Bool { norm(s).last.map(hanging.contains) ?? true }
    /// Seconds between two guesses. The first come fast; a long sentence is far from its end, and words being dictated change nothing until they stop.
    static func gap(_ s: String, guesses: Int) -> Double {
        let w = norm(s), dictating = w.count > 4 && !Set(w.dropLast(2)).isDisjoint(with: ["saying", "says", "write", "type", "tell"])
        return min(dictating ? 0.7 : 0.55, 0.22 + 0.06 * Double(guesses) + (dictating ? 0.25 : 0))
    }
    /// Scrolling to find something goes on; "scroll down" is one scroll.
    static func hunting(_ s: String) -> Bool { !Set(norm(s)).isDisjoint(with: ["until", "till", "find", "look", "looking", "where", "and", "then", "read", "see"]) }
    /// Actions that make no sense twice in a row. "Next" and "Continue" do, on the page after.
    static func once(_ c: Command, name: String) -> Bool {
        switch c {
        case .press: let n = norm(name); return !(n.count == 1 && n[0].count == 1) && Set(n).isDisjoint(with: ["next", "continue", "more", "skip", "load", "add", "increase", "decrease", "plus", "minus", "forward", "previous", "ok"])
        case .url, .quit, .menu, .double: return true
        case .keys(let k): return !["tab", "return", "enter", "up", "down", "left", "right", "escape", "esc", "space", "delete", "cmd+v"].contains(k.split(separator: "+").last.map(String.init) ?? k) && k != "cmd+v"
        case .type(_, _, let e): return e
        default: return false
        }
    }

    /// Names the ears get wrong, one per line: heard = meant. His to edit (menu bar S, "Teach it a word").
    static let file = Budget.folder.appendingPathComponent("words.txt")
    static let starter = "# heard = meant, one per line. Save the file and it works at once.\ncloud code = Claude Code\nclot code = Claude Code\nclaud code = Claude Code\ncloud core = Claude Code\ncloud app = Claude app\neye message = iMessage\ni message = iMessage\nclosest tab = close this tab\nopenx = open x.com\n"
    static func fixes() -> [(String, String)] {
        if !FileManager.default.fileExists(atPath: file.path) { try? starter.write(to: file, atomically: true, encoding: .utf8) }
        return ((try? String(contentsOf: file, encoding: .utf8)) ?? starter).split(separator: "\n").compactMap { l in
            let p = l.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            return l.hasPrefix("#") || p.count != 2 || p[0].isEmpty ? nil : (p[0], p[1])
        }
    }
    static func fix(_ s: String, _ f: [(String, String)]) -> String {
        f.reduce(s) { t, p in t.replacingOccurrences(of: "\\b" + NSRegularExpression.escapedPattern(for: p.0) + "\\b", with: NSRegularExpression.escapedTemplate(for: p.1), options: [.regularExpression, .caseInsensitive]) }
    }
    private static let filler: Set<String> = ["can", "could", "would", "will", "you", "please", "okay", "ok", "uh", "um", "hey", "so", "now", "just", "the", "a", "and", "then", "i", "want", "to"]

    static func empty(_ s: String) -> Bool { norm(s).allSatisfy(filler.contains) }
}
