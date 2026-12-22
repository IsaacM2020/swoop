import Foundation

/// One line of the brain's answer. The whole language is in ../../prompt.txt.
enum Command: Equatable {
    case open(String), quit(String), url(String), closeTabs(String)
    case press(Int), type(Int, String, enter: Bool), write(String), keys(String)
    case scroll(String, Int), draw(Int, String), say(String), ask(String), look
    case hover(Int), double(Int), right(Int), point(Int, Int, String), ring(Int, Int, String), menu([String]), find(String), read
    case plan(String), note(String), task, ignore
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
        case "hover": return numbered().map { .hover($0.0) }
        case "double": return numbered().map { .double($0.0) }
        case "right": return numbered().map { .right($0.0) }
        case "point", "ring":
            let p = rest.split(separator: " ", maxSplits: 2).map(String.init)
            guard p.count == 3, let x = Int(p[0]), let y = Int(p[1]), (0...1000).contains(x), (0...1000).contains(y) else { return nil }
            return word == "ring" ? .ring(x, y, unquote(p[2])) : .point(x, y, unquote(p[2]))
        case "menu": let p = rest.components(separatedBy: ">").map { unquote($0.trimmingCharacters(in: .whitespaces)) }.filter { !$0.isEmpty }; return p.count < 2 ? nil : .menu(p)
        case "find": let t = unquote(rest); return t.count < 2 ? nil : .find(t)
        case "read": return .read
        case "plan": return rest.isEmpty ? nil : .plan(rest)
        case "note": return rest.isEmpty ? nil : .note(unquote(rest))
        case "task": return .task
        case "ignore": return .ignore
        case "done": return .done
        case "more": return .more
        case "wait": return .wait
        default: return nil
        }
    }

    /// One line, which can hold two commands: the server sometimes loses the line break, and "look", "more" arrives as "lookmore".
    static func parseAll(_ raw: String) -> [Command] {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let word = t.split(separator: " ").first.map { $0.lowercased() } ?? ""
        for end in ["more", "done", "task", "wait", "ignore"] where t.count > end.count && t.lowercased().hasSuffix(end) {
            let head = String(t.dropLast(end.count))
            guard let c = parse(end), let last = head.last, last != " " else { continue }
            if ["look", "read"].contains(head.lowercased()) { return [parse(head)!, c] }
            // "press 27more", "scroll down 3more", "</enter>more"; words that merely end that way ("say one more", "type 3 undone") are left alone
            if last.isNumber && ["press", "double", "right", "hover", "scroll"].contains(word) || head.lowercased().hasSuffix("<enter>"), let h = parse(head) { return [h, c] }
        }
        return parse(raw).map { [$0] } ?? []
    }

    private static func takeEnter(_ s: String) -> (String, Bool) {
        guard s.lowercased().hasSuffix("<enter>") else { return (s, false) }
        return (unquote(String(s.dropLast(7)).trimmingCharacters(in: .whitespaces)), true)
    }
    private static func unquote(_ s: String) -> String {
        s.count > 1 && s.hasPrefix("\"") && s.hasSuffix("\"") ? String(s.dropFirst().dropLast()) : s
    }

    func pointing(at n: Int) -> Command {
        switch self { case .press: .press(n); case .type(_, let t, let e): .type(n, t, enter: e); case .draw(_, let t): .draw(n, t); case .hover: .hover(n); case .double: .double(n); case .right: .right(n); default: self }
    }

    /// Points at a control by its number, which only means something on the list it came from.
    var numbered: Bool { switch self { case .press, .type, .draw, .hover, .double, .right: true; default: false } }

    /// Ends an answer.
    var ends: Bool { self == .done || self == .more || self == .wait || self == .ignore || self == .task }
}
