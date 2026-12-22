import Foundation

/// One line of the brain's answer. The whole language is in ../../prompt.txt.
enum Command: Equatable {
    case open(String), quit(String), url(String), closeTabs(String)
    case press(Int), type(Int, String, enter: Bool), write(String), keys(String)
    case scroll(String, Int), draw(Int, String), say(String), ask(String), look
    case done, more, wait

    static func parse(_ raw: String) -> Command? {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "`"))
        guard !line.isEmpty else { return nil }
        let cut = line.firstIndex(of: " ")
        let word = (cut.map { String(line[..<$0]) } ?? line).lowercased()
        let rest = cut.map { String(line[line.index(after: $0)...]).trimmingCharacters(in: .whitespaces) } ?? ""
        func numbered() -> (Int, String)? {
            let p = rest.split(separator: " ", maxSplits: 1).map(String.init)
            guard let f = p.first, let n = Int(f.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))) else { return nil }
            return (n, p.count > 1 ? unquote(p[1]) : "")
        }
        switch word {
        case "open": return rest.isEmpty ? nil : .open(unquote(rest))
        case "quit": return rest.isEmpty ? nil : .quit(unquote(rest))
        case "url": return rest.hasPrefix("http://") || rest.hasPrefix("https://") || rest.hasPrefix("spotify:search:") ? .url(rest.replacingOccurrences(of: " ", with: "+")) : nil
        case "closetabs": let w = unquote(rest).filter { $0.isLetter || $0.isNumber || " .-".contains($0) }.trimmingCharacters(in: .whitespaces); return w.count < 2 ? nil : .closeTabs(w)
        case "press": return numbered().map { .press($0.0) }
        case "type":
            guard let (n, t) = numbered() else { return nil }
            let (text, enter) = takeEnter(t)
            return .type(n, text, enter: enter)
        case "write": return rest.isEmpty ? nil : .write(unquote(rest).replacingOccurrences(of: "<enter>", with: "\n"))
        case "keys": return Input.parse(rest) == nil ? nil : .keys(rest.lowercased())
        case "scroll":
            let p = rest.lowercased().split(separator: " ").map(String.init)
            guard let d = p.first, ["up", "down", "left", "right", "top", "bottom"].contains(d) else { return nil }
            return .scroll(d, min(20, max(1, p.count > 1 ? Int(p[1]) ?? 1 : 1)))
        case "draw": return numbered().map { .draw($0.0, $0.1) }
        case "say": return rest.isEmpty ? nil : .say(unquote(rest))
        case "ask": return rest.isEmpty ? nil : .ask(unquote(rest))
        case "look": return .look
        case "done": return .done
        case "more": return .more
        case "wait": return .wait
        default: return nil
        }
    }

    private static func takeEnter(_ s: String) -> (String, Bool) {
        guard s.lowercased().hasSuffix("<enter>") else { return (s, false) }
        return (unquote(String(s.dropLast(7)).trimmingCharacters(in: .whitespaces)), true)
    }
    private static func unquote(_ s: String) -> String {
        s.count > 1 && s.hasPrefix("\"") && s.hasSuffix("\"") ? String(s.dropFirst().dropLast()) : s
    }

    func pointing(at n: Int) -> Command {
        switch self { case .press: .press(n); case .type(_, let t, let e): .type(n, t, enter: e); case .draw(_, let t): .draw(n, t); default: self }
    }

    /// Points at a control by its number, which only means something on the list it came from.
    var numbered: Bool { switch self { case .press, .type, .draw: true; default: false } }

    /// Ends an answer.
    var ends: Bool { self == .done || self == .more || self == .wait }
}
