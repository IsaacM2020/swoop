import Foundation

/// Plain code every action passes before it runs. The brain cannot talk its way past it.
enum Gate {
    enum Verdict: Equatable { case ok, ask(String), never(String) }

    private static let labels: [(String, String)] = [
        (#"\b(place order|buy|purchase|pay|checkout|subscribe)\b"#, "buy something"), (#"\b(send|reply all)\b"#, "send a message"),
        (#"\b(post|publish|tweet)\b"#, "post something"), (#"\b(delete|remove|trash|erase|discard)\b"#, "delete something"), (#"\b(submit|confirm)\b"#, "submit this")]
    private static let risky: [String: String] = [
        "cmd+return": "send a message", "cmd+shift+d": "send a message", "cmd+delete": "delete something", "cmd+shift+delete": "empty the trash",
        "cmd+q": "quit this app", "alt+cmd+escape": "force quit an app",
        "cmd+shift+w": "close the whole window, every tab in it", "alt+cmd+w": "close every other tab"]
    static let chats: Set<String> = ["net.whatsapp.WhatsApp", "com.apple.MobileSMS", "com.tinyspeck.slackmacgap", "com.hnc.Discord",
                                     "ru.keepcoder.Telegram", "com.apple.mail", "com.microsoft.teams2"]
    static let terminals: Set<String> = ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty", "net.kovidgoyal.kitty"]
    /// Never read, never touched.
    static let hidden = ["passwords", "keychain", "1password", "bitwarden", "lastpass", "dashlane"]

    static func isHidden(_ app: HandsAppInfo) -> Bool { hidden.contains { app.bundleId.lowercased().contains($0) || app.name.lowercased().contains($0) } }

    static func check(_ c: Command, on e: Element?, app: HandsAppInfo, secretFocus: Bool = false) -> Verdict {
        func enter() -> Verdict {
            if chats.contains(app.bundleId) { return .ask("send this message") }
            if terminals.contains(app.bundleId) { return .ask("run this in the terminal") }
            return .ok
        }
        func typed(_ t: String) -> Verdict {
            if e?.node.secure == true || secretFocus { return .never("I don't type passwords. That one is yours") }
            return hasCard(t) ? .never("I don't type card numbers. That one is yours") : .ok
        }
        func label(_ name: String) -> Verdict { labels.first { name.lowercased().range(of: $0.0, options: .regularExpression) != nil }.map { .ask($0.1) } ?? .ok }
        switch c {
        case .press, .double: return label(e?.name ?? "")
        case .point(_, _, let what): return label(what)
        case .menu(let p):
            let last = p.last ?? ""
            if last.range(of: #"(?i)^(quit|log out|shut down|restart|force quit|empty|move to (trash|bin)|erase|close (all|window|other))"#, options: .regularExpression) != nil { return .ask(last.lowercased()) }
            return label(last)
        case .type(_, let t, let ret):
            let v = typed(t)
            return v == .ok && (ret || (t.contains("\n") && terminals.contains(app.bundleId))) ? enter() : v
        case .write(let t):
            let v = typed(t)
            return v == .ok && t.contains("\n") ? enter() : v
        case .keys(let k):
            let n = normKeys(k)
            if let why = risky[n] { return .ask(why) }
            return n == "return" ? enter() : .ok
        case .url(let u):
            return u.range(of: #"(?i)/(checkout|payment|pay|billing)([/?#]|$)"#, options: .regularExpression) != nil ? .ask("open a payment page") : .ok
        case .quit(let n):
            return n.range(of: #"(?i)terminal|iterm|warp|ghostty|kitty|claude|code|xcode"#, options: .regularExpression) != nil ? .ask("quit \(n), it may be working") : .ok
        default: return .ok
        }
    }

    /// "Reply" opens a box the first time and posts it the second: with words already in the box, it posts.
    static func posts(_ e: Element?, _ s: Screen) -> Bool {
        guard let n = e?.name.lowercased(), ["reply", "comment", "reply all"].contains(n) else { return false }
        return s.elements.contains { ["AXTextArea", "AXTextField"].contains($0.node.role) && !$0.node.value.isEmpty && $0.node.value != $0.name && $0.name.range(of: "(?i)reply|comment", options: .regularExpression) != nil }
    }

    static func normKeys(_ k: String) -> String {
        let same = ["command": "cmd", "meta": "cmd", "option": "alt", "control": "ctrl", "enter": "return", "backspace": "delete", "esc": "escape"]
        let p = k.lowercased().split(separator: "+").map { same[String($0)] ?? String($0) }
        return (p.dropLast().sorted() + p.suffix(1)).joined(separator: "+")
    }

    static func hasCard(_ t: String) -> Bool {
        guard let r = try? NSRegularExpression(pattern: #"(?:\d[ \-]?){12,18}\d"#) else { return false }
        return r.matches(in: t, range: NSRange(t.startIndex..., in: t)).contains { m in
            let d = t[Range(m.range, in: t)!].compactMap(\.wholeNumberValue)
            let sum = d.reversed().enumerated().reduce(0) { $0 + ($1.offset % 2 == 0 ? $1.element : ($1.element * 2 > 9 ? $1.element * 2 - 9 : $1.element * 2)) }
            return (13...19).contains(d.count) && sum % 10 == 0
        }
    }
}
