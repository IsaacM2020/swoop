import Foundation

/// Commands plain code understands: no AI, no wait, no cost.
enum Reflex {
    enum Move: Equatable { case run(Command), volume(Int), volumeBy(Int), media(String), clear }

    private static let keys: [String: String] = [
        "new tab": "cmd+t", "open a new tab": "cmd+t", "close tab": "cmd+w", "close this tab": "cmd+w", "close the tab": "cmd+w",
        "reopen tab": "cmd+shift+t", "reopen the tab": "cmd+shift+t", "next tab": "ctrl+tab", "previous tab": "ctrl+shift+tab",
        "go back": "cmd+[", "back": "cmd+[", "go forward": "cmd+]", "refresh": "cmd+r", "reload": "cmd+r", "refresh the page": "cmd+r",
        "undo": "cmd+z", "undo that": "cmd+z", "redo": "cmd+shift+z", "copy": "cmd+c", "copy that": "cmd+c", "paste": "cmd+v", "paste that": "cmd+v",
        "select all": "cmd+a", "save": "cmd+s", "save it": "cmd+s", "new window": "cmd+n", "close window": "cmd+w", "close this window": "cmd+w",
        "zoom in": "cmd+=", "zoom out": "cmd+-", "full screen": "ctrl+cmd+f", "press enter": "return", "press escape": "escape",
        "minimise this": "cmd+m", "minimize this": "cmd+m", "hide this": "cmd+h", "find": "cmd+f",
        "take a screenshot": "cmd+shift+3", "screenshot": "cmd+shift+3", "screenshot this": "cmd+shift+3", "take a screenshot of this": "cmd+shift+3", "screenshot this page": "cmd+shift+3",
        "delete this tab": "cmd+w", "close this": "cmd+w", "close it": "cmd+w", "close this one": "cmd+w",
        // what the ears make of "new tab" and "close this tab"
        "new town": "cmd+t", "close this time": "cmd+w", "close the time": "cmd+w", "up close this tab": "cmd+w", "open up a new tab": "cmd+t", "refresh this page": "cmd+r", "reload this page": "cmd+r"]
    private static let media: [String: String] = [
        "pause": "playpause", "pause the music": "pause", "pause music": "pause", "play music": "play", "play the music": "play", "resume": "play",
        "next song": "next track", "next track": "next track", "skip": "next track", "skip this song": "next track", "previous song": "previous track"]

    /// A finished sentence. nil means the brain has to read it.
    static func match(_ text: String, apps: [String: String]) -> Move? {
        var w = Words.norm(text)
        while let f = w.first, ["please", "can", "could", "you", "okay", "ok", "now", "just", "hey", "perfect", "great", "nice", "alright"].contains(f) { w.removeFirst() }
        while let l = w.last, ["please", "now", "thanks"].contains(l) { w.removeLast() }
        let s = w.joined(separator: " ")
        // "open x.com": a web address said out loud
        if w.count >= 2, w.count <= 6, ["open", "go"].contains(w[0]), let r = text.range(of: #"(?i)\b([a-z0-9-]+\.)+(com|org|net|io|ai|edu|gov|dev|app|co|sg|in|uk|me|tv)\b"#, options: .regularExpression),
           Words.norm(String(text[..<r.lowerBound])).allSatisfy(["please", "can", "could", "you", "okay", "ok", "now", "just", "hey", "open", "go", "to", "up"].contains),
           Words.norm(String(text[r.upperBound...])).allSatisfy(["please", "now", "thanks"].contains) { return .run(.url("https://" + text[r].lowercased())) }
        // the address alone: "docs.python.org"
        if let r = text.range(of: #"(?i)^\s*([a-z0-9-]+\.)+(com|org|net|io|ai|edu|gov|dev|app|co|sg|in|uk|me|tv)[.\s]*$"#, options: .regularExpression) {
            return .run(.url("https://" + text[r].lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". \n"))))
        }
        // "command shift T": the keys, said out loud
        if w.count >= 2, w.count <= 4, ["command", "control", "option"].contains(w[0]) {
            let k = w.map { ["command": "cmd", "control": "ctrl", "option": "alt"][$0] ?? $0 }.joined(separator: "+")
            if Input.parse(k) != nil { return .run(.keys(k)) }
        }
        if w.last.map({ ["top", "bottom"].contains($0) }) == true || s.hasSuffix("of the chat") || s.hasSuffix("of the page"), ["scroll", "go"].contains(w.first), let d = w.first(where: { ["top", "bottom"].contains($0) }),
           Set(w).isSubset(of: ["scroll", "go", "all", "the", "way", "up", "down", "to", "of", "chat", "page", "this", d]) { return .run(.scroll(d, 1)) }
        if let k = keys[s] { return .run(.keys(k)) }
        if let m = media[s] { return .media(m) }
        if ["clear", "clear that", "clear the screen", "clear the drawings"].contains(s) { return .clear }
        if w.first == "scroll", w.count <= 5, let d = w.first(where: { ["up", "down", "left", "right"].contains($0) }) {
            let little = s.contains("bit") || s.contains("little"), lots = s.contains("more") || s.contains("lot")
            guard Set(w).isSubset(of: ["scroll", d, "a", "bit", "little", "lot", "more", "page", "one"]) else { return nil }
            return .run(.scroll(d, little ? 1 : lots ? 4 : 2))
        }
        if ["volume up", "turn it up", "turn the volume up", "louder"].contains(s) { return .volumeBy(12) }
        if ["volume down", "turn it down", "turn the volume down", "quieter"].contains(s) { return .volumeBy(-12) }
        if s == "mute" { return .volume(0) }
        if w.contains("volume"), let n = w.compactMap({ Int($0) }).first, w.count <= 6, (0...100).contains(n) { return .volume(n) }
        if let a = appIn(w, apps) { return .run(.open(a)) }
        if w.count >= 2, ["quit", "exit"].contains(w[0]), let a = apps[w.dropFirst().filter { $0 != "app" && $0 != "the" }.joined(separator: " ")] { return .run(.quit(a)) }
        return nil
    }

    /// "open spotify" the moment it is heard: only when no longer app name starts the same way.
    static func early(_ partial: String, apps: [String: String]) -> Command? {
        var w = Words.norm(partial)
        while let f = w.first, ["please", "can", "could", "you", "okay", "ok", "hey"].contains(f) { w.removeFirst() }
        guard w.count >= 3, ["open", "launch"].contains(w[0]), ["and", "then"].contains(w.last!) else { return nil }
        return appIn(Array(w.dropLast()), apps).map { .open($0) }
    }

    private static func appIn(_ w: [String], _ apps: [String: String]) -> String? {
        guard let v = w.first, ["open", "launch", "start", "switch", "go"].contains(v) else { return nil }
        var rest = Array(w.dropFirst())
        if v == "go", rest.first == "back" { rest.removeFirst() }
        if v == "switch" || v == "go" { guard rest.first == "to" else { return nil }; rest.removeFirst() }
        if rest.first == "the" { rest.removeFirst() }
        if rest.last == "app" { rest.removeLast() }
        return apps[rest.joined(separator: " ")]
    }
}
