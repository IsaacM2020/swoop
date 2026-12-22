import Foundation
import ApplicationServices

/// A pretend Mac: a made-up screen, and every action is only written down.
@MainActor final class FakeHands: Hands {
    var apps = ["spotify": "Spotify", "notes": "Notes", "safari": "Safari", "calculator": "Calculator", "mail": "Mail", "claude": "Claude", "claude code": "Claude", "xcode": "Xcode"]
    var screen: Screen, did: [(Command, Date)] = [], moves: [Reflex.Move] = [], change = true, typedIn: [String] = [], goneOnce = false
    static let inside: [String: [(String, String)]] = ["Calculator": [("AXStaticText", "0")] + "0123456789".map { ("AXButton", String($0)) } + [("AXButton", "Multiply"), ("AXButton", "Equals")],
        "Notes": [("AXButton", "New Note"), ("AXRow", "Shopping"), ("AXTextArea", "Note body")], "Mail": [("AXButton", "New Message"), ("AXButton", "Reply")],
        "Claude": [("AXButton", "New session"), ("AXButton", "Show sidebar"), ("AXRow", "Physics notes"), ("AXTextArea", "Message Claude")]]
    init(_ app: String, _ bundle: String = "x", _ controls: [(String, String)]) {
        screen = Screen(app: .init(bundleId: bundle, pid: 7, name: app), elements: Self.make(controls))
    }
    static func make(_ c: [(String, String)]) -> [Element] {
        c.enumerated().map { i, x in
            Element(id: i + 1, node: SnapNode(ref: "r\(i)", role: x.0, subrole: "", label: x.1, desc: "", help: "", ident: "", value: "", frame: [0, Double(i) * 20, 100, 18], secure: x.0 == "secure",
                                              actions: ["AXPress"], depth: 1, focused: false, selected: false, region: "content", rows: -1, path: []))
        }
    }
    func look() async -> Screen { screen.at = Date(); return screen }
    func perform(_ c: Command, on s: Screen) async -> Did {
        if goneOnce { goneOnce = false; screen.elements = Self.make([("AXButton", "Back")] + screen.elements.map { ($0.node.role, $0.name) }); return .gone }      // the page redrew itself
        did.append((c, Date()))
        if case .open(let a) = c {
            screen.app = .init(bundleId: a, pid: 100 + abs(a.lowercased().hashValue % 9999), name: a); screen.elements = Self.make(Self.inside[a] ?? [("AXButton", "\(a) menu")]); return Did(text: "ok")
        }
        if case .url = c { screen.app = .init(bundleId: "safari", pid: 55, name: "Safari"); screen.elements = Self.make([("AXTextField", "Address"), ("AXLink", "First result")]); return Did(text: "ok") }
        switch c { case .write, .type: typedIn.append(s.app.name); default: break }
        if change { screen.elements = Self.make(screen.elements.map { ($0.node.role, $0.name) } + [("AXStaticText", "change \(did.count)")]) }
        return Did(text: "ok")
    }
    func reflex(_ m: Reflex.Move) async -> Did { moves.append(m); if case .run(let c) = m { return await perform(c, on: screen) }; return Did(text: "ok") }
    func picture(_ s: Screen) async -> Data? { nil }
    func clearDrawings() {}
}

/// Talks to the real model word by word at speaking speed, on the pretend Mac, and prints when each action came.
enum Bench {
    static let apps = ["Spotify", "Notes", "Safari", "Calculator", "Mail", "Claude", "WhatsApp", "Xcode", "Finder", "Messages"]
    /// What he says, and what must have happened by the end (every part, in any order).
    static let lines: [(String, [String])] = [
        ("scroll down a bit", ["scroll"]), ("open spotify and then play some jazz", ["open(\"Spotify\")", "jazz"]), ("open calculator and work out 347 times 28", ["347*28", "in Calculator"]),
        ("search youtube for simple harmonic motion", ["harmonic"]), ("press the export button", ["press(3)"]), ("where do I change the zoom", ["draw(4"]),
        ("open notes and make a new note saying buy milk", ["open(\"Notes\")", "buy milk", "in Notes"]), ("what does the total say", ["1,284"]),
        ("open mail and start a new message", ["open(\"Mail\")", "press(1)"]), ("open calculator and do 15 plus 90", ["15+90", "in Calculator"]),
        ("open notes then search google for ib physics past papers", ["open(\"Notes\")", "google.com/search"]), ("undo that and then press share", ["press(2)"]),
        ("open cloud code app on my mac", ["open(\"Claude\")"]), ("scroll down to the bottom please", ["scroll(\"bottom\""]), ("open x.com on safari", ["x.com"]), ("can you go back to the claude app", ["open(\"Claude\")"]),
        ("take a screenshot please", ["shift+3"]), ("open claude and ask it why the sky is blue", ["open(\"Claude\")", "sky", "in Claude"])]
    /// A real window has about 125 controls, so the cost test uses one that full (SWOOP_BIG=1).
    static var filler: [(String, String)] {
        guard ProcessInfo.processInfo.environment["SWOOP_BIG"] != nil else { return [] }
        let w = ["north", "review", "draft", "paper", "market", "team", "final", "monday", "budget", "photo", "river"]
        return (0..<115).map { i in (["AXRow", "AXLink", "AXStaticText", "AXButton"][i % 4], (0..<5).map { w[(i * 7 + $0 * 3 + i / 11) % 11] }.joined(separator: " ")) }
    }
    @MainActor static func run(_ given: [String]) {
        Log.echo = false
        Task { @MainActor in
            guard let brain = try? CloudBrain(budget: Budget(), apps: Bench.apps) else { print("no key"); exit(1) }
            brain.warm()
            await withTaskGroup(of: Void.self) { g in
                for (t, must) in given.isEmpty ? lines : given.map({ ($0, []) }) { g.addTask { await one(t, must, brain) } }
            }
            print(brain.tally.line); exit(0)
        }
        RunLoop.main.run()
    }
    @MainActor static func one(_ text: String, _ must: [String], _ brain: CloudBrain) async {
        let h = FakeHands("Report editor", "x", [("AXButton", "Undo"), ("AXButton", "Share"), ("AXButton", "Export"), ("AXPopUpButton", "Zoom"), ("AXTextArea", "Body"), ("AXStaticText", "Total 1,284"), ("AXButton", "New Note")] + filler)
        let s = Session(brain: brain, hands: h), text = Words.fix(text, Words.fixes())
        if ProcessInfo.processInfo.environment["SWOOP_LOG"] != nil { s.log = { print("        ", $0) } }
        var over = false, say = ""
        s.onEvent = { switch $0 { case .done, .problem, .ask: over = true; case .say(let t): say = t; default: break }
            if case .problem(let p) = $0 { say = "PROBLEM " + p }; if case .confirm = $0 { s.answer(true) } }
        s.wake()
        let w = text.split(separator: " ").map(String.init)
        for i in 1...w.count { s.hear(w.prefix(i).joined(separator: " "), final: false); try? await Task.sleep(for: .milliseconds(330)) }
        let quiet = Date()
        try? await Task.sleep(for: .milliseconds(450))                       // the silence that ends a sentence, plus the last read
        s.hear(text, final: true)
        for _ in 0..<150 where !over { try? await Task.sleep(for: .milliseconds(100)) }
        let acts = h.did.map { String(format: "%+.2fs %@", $0.1.timeIntervalSince(quiet), "\($0.0)") }.joined(separator: " | ")
        let all = acts + say + h.typedIn.map { " in \($0)" }.joined(), lost = must.filter { !all.lowercased().contains($0.lowercased()) } + (must.first?.contains("open(") == true && !text.contains("new") && !text.contains("spotify") ? ["(pressed something nobody asked for)"].filter { _ in h.did.contains { if case .press = $0.0 { true } else { false } } } : [])
        print("\(!over ? "HUNG " : lost.isEmpty ? "RIGHT" : "WRONG missing \(lost)") \"\(text)\"\n     \(acts)\(say.isEmpty ? "" : "  says: \(say)")\n     first action \(s.firstAction.map { String(format: "%.2fs", $0) } ?? "early") after the sentence was closed")
    }
}

extension Bench {
    /// Sound files played into the ears at real speed, through the real model, onto the pretend Mac.
    @MainActor static func hear(_ files: [String]) {
        Task { @MainActor in
            let ears = Ears(), t0 = Date()
            guard await ears.load(), let brain = try? CloudBrain(budget: Budget(), apps: Bench.apps) else { print("ears or key missing"); exit(1) }
            print(String(format: "ears loaded in %.1fs", Date().timeIntervalSince(t0)))
            brain.warm(); ears.loadSecond()
            for _ in 0..<60 where !ears.both { try? await Task.sleep(for: .seconds(1)) }
            print(String(format: "second ear after %.0fs", Date().timeIntervalSince(t0)))
            for f in files {
                guard let wave = try? AudioIO.fileSamples(f) else { print("can't read \(f)"); continue }
                let h = FakeHands("Report editor", "x", [("AXButton", "Undo"), ("AXButton", "Export"), ("AXPopUpButton", "Zoom"), ("AXTextArea", "Body"), ("AXButton", "New Note")])
                let s = Session(brain: brain, hands: h)
                var over = false, final = "", first: Date?, n = 0
                s.onEvent = { if case .done = $0 { over = true }; if case .problem(let p) = $0 { print(p); over = true } }
                ears.reset()
                ears.onFrame = { x in Task { @MainActor in
                    switch x {
                    case .started: s.wake()
                    case .partial(let t): n += 1; if first == nil { first = Date() }; s.hear(t, final: false)
                    case .final(let t, let also): final += t + (also.first.map { Words.norm($0) == Words.norm(t) ? " " : " {or: \($0)} " } ?? " "); over = false; s.hear(t, final: true, also: also)
                    } } }
                let start = Date(), loud = Double(wave.lastIndex { abs($0) > 0.02 } ?? wave.count) / 16000
                let all = wave + [Float](repeating: 0, count: 16000 * 2)
                for i in stride(from: 0, to: all.count, by: 1600) {
                    ears.feed(Array(all[i..<min(all.count, i + 1600)]))
                    let due = start.addingTimeInterval(Double(i + 1600) / 16000).timeIntervalSinceNow
                    if due > 0 { try? await Task.sleep(for: .seconds(due)) }
                }
                for _ in 0..<50 where !over { try? await Task.sleep(for: .milliseconds(100)) }
                print("heard \"\(final)\" (\(n) live guesses)\n   " + h.did.map { String(format: "%+.2fs %@", $0.1.timeIntervalSince(start) - loud, "\($0.0)") }.joined(separator: " | "))
            }
            exit(0)
        }
        RunLoop.main.run()
    }
    /// How long reading the front window takes. Prints counts only.
    @MainActor static func look() {
        Task { @MainActor in
            print("accessibility \(AXIsProcessTrusted())")
            let h = MacHands()
            for k in 0..<3 { let t = Date(), s = await h.look(); print(String(format: "%d controls, %d characters, %.0f ms", s.elements.count, s.text.count, Date().timeIntervalSince(t) * 1000)); if ProcessInfo.processInfo.environment["SWOOP_SHOW"] != nil, k == 0 { print(s.text) } }
            print("\(h.apps.count) apps known"); exit(0)
        }
        RunLoop.main.run()
    }
}

extension Bench {
    /// One typed-at-speaking-speed request on the real Mac. Anything that needs a yes gets a no.
    @MainActor static func real(_ text: String) {
        Log.echo = true
        LastFront.shared.start()
        Task { @MainActor in
            guard let h = Optional(MacHands()), let b = try? CloudBrain(budget: Budget(), apps: Array(Set(h.apps.values))) else { print("no key"); exit(1) }
            b.warm()
            let s = Session(brain: b, hands: h); h.showCursor = ProcessInfo.processInfo.environment["SWOOP_POINTER"] != nil; StreamCursor.shared.perch = { CGPoint(x: 900, y: 80) }
            var over = false
            s.log = { Log.line($0) }; b.odd = { Log.line($0) }
            s.onEvent = { e in switch e { case .done: over = true; case .problem(let p): print("PROBLEM \(p)"); over = true; case .confirm(let q): print("asked: \(q)"); s.answer(false); over = true; case .say(let t): print("says: \(t)"); default: break } }
            s.wake()
            _ = await h.look(); try? await Task.sleep(for: .seconds(1)); s.spent = { b.tally.dollars }
            // "a || b": one sentence after the other, each when the last is finished
            let all = text.components(separatedBy: " || ")
            for (k, t) in all.enumerated() {
                over = false; print("SAY \(t)")
                let w = t.split(separator: " ").map(String.init)
                for i in 1...min(w.count, 14) { s.hear(w.prefix(i).joined(separator: " "), final: false); try? await Task.sleep(for: .milliseconds(200)) }
                try? await Task.sleep(for: .milliseconds(450)); s.hear(t, final: true)
                if k < all.count - 1 { for _ in 0..<300 where !over { try? await Task.sleep(for: .milliseconds(100)) }; try? await Task.sleep(for: .seconds(1)) }
            }
            for _ in 0..<(Int(ProcessInfo.processInfo.environment["SWOOP_WAIT"] ?? "") ?? 20) * 10 where !over { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .milliseconds(500))
            let v = await h.look()
            print("END \(v.title) | \(v.url) | \(b.tally.line)"); print("front: \(v.app.name)"); if v.app.name == "Calculator" { print(v.elements.filter { $0.node.role == "AXStaticText" }.map(\.line).joined(separator: "\n")) }
            exit(0)
        }
        RunLoop.main.run()
    }
}

import SwiftUI
extension Bench {
    /// Every look of the bar, light and dark, in one picture.
    @MainActor static func picture(_ to: String) {
        func bar(_ f: (BarModel) -> Void) -> BarModel { let m = BarModel(); m.phase = .idle; m.spent = 0.004; f(m); return m }
        let all = [bar { $0.small = true; $0.phase = .listening; $0.mic = true }, bar { _ in }, bar { $0.phase = .listening; $0.mic = true; $0.loud = 0.8; $0.words = "Open Spotify and then play" },
                   bar { $0.phase = .acting; $0.mic = true; $0.words = "Open Spotify and then play some jazz"; $0.note = "Open Spotify" },
                   bar { $0.phase = .listening; $0.mic = true; $0.words = "Open Spotify and then play some jazz"; $0.note = "Press \"Jazz Classics\""; $0.finished = true },
                   bar { $0.phase = .confirm; $0.mic = true; $0.words = "Tell Sam I'll be there at six"; $0.note = "Send this message? \"I'll be there at six\"" },
                   bar { $0.phase = .idle; $0.words = "What does the total say?"; $0.note = "The total is 1,284."; $0.answer = true }]
        func col(_ d: ColorScheme) -> some View { VStack(spacing: 18) { ForEach(all.indices, id: \.self) { BarView(m: all[$0], still: true).modifier(Lift()) } }.padding(40).background(d == .dark ? Color(white: 0.2) : Color(white: 0.97)).environment(\.colorScheme, d) }
        save(HStack(alignment: .top, spacing: 0) { col(.light); col(.dark) }, to, 2)
    }
    @MainActor static func save(_ v: some View, _ to: String, _ scale: CGFloat) {
        let r = ImageRenderer(content: v); r.scale = scale
        if let c = r.cgImage { try? NSBitmapImageRep(cgImage: c).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: to)) }
    }
    /// Does "down" really go down? Tried on a little window of its own.
    @MainActor static func scroll() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        let w = NSWindow(contentRect: NSRect(x: 200, y: 300, width: 300, height: 300), styleMask: [.titled], backing: .buffered, defer: false), sv = NSTextView.scrollableTextView()
        (sv.documentView as! NSTextView).string = (0..<400).map { "line \($0)" }.joined(separator: "\n"); w.contentView = sv; w.level = .floating; w.orderFrontRegardless()
        Task { @MainActor in
            let h = MacHands(); try? await Task.sleep(for: .seconds(0.6))
            let s = Screen(app: .init(bundleId: "", pid: Int(getpid()), name: "Swoop"))
            for (d, n) in [("down", 1), ("top", 1), ("down", 3), ("up", 1), ("bottom", 1), ("top", 1)] { let a = sv.contentView.bounds.minY; let did = await h.perform(.scroll(d, n), on: s); try? await Task.sleep(for: .seconds(1.2)); print(d, did.text, "moved", Int(sv.contentView.bounds.minY - a)) }
            exit(0)
        }
        app.run()
    }
}

extension Bench {
    /// Plays a sound file on the speakers with the mic open, first with the plain mic and then the way Swoop listens. Prints how many of the file's words got in.
    @MainActor static func echo(_ file: String) {
        Task { @MainActor in
            guard await AudioIO.askMic() else { print("no mic permission"); exit(1) }
            let ears = Ears(); guard await ears.load() else { exit(1) }
            let count = Heard(); let top = Top(); ears.onFrame = { switch $0 { case .started: count.log("started"); case .partial(let t): count.log("partial \(Words.norm(t).count)"); case .final(let t, _): count.add(t); count.log("final \(Words.norm(t).count)") } }; ears.onLevel = { top.see($0) }
            func play() async { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/afplay"); p.arguments = [file]; try? p.run(); while p.isRunning { try? await Task.sleep(for: .milliseconds(100)) }; try? await Task.sleep(for: .seconds(1)) }
            let plain = AudioIO(voiceProcessing: false); try? plain.start { ears.feed($0) }
            await play(); plain.stop(); print("plain mic: \(count.take()) words of the file taken as his, loudest \(top.take())")
            ears.reset(); let mic = Mic(ears); try? mic.start()
            await play(); mic.stop(); print("Swoop's mic: \(count.take()) words of the file taken as his, loudest \(top.take())"); exit(0)
        }
        RunLoop.main.run()
    }
    final class Top: @unchecked Sendable { private var m: Float = 0; private let l = NSLock(); func see(_ x: Float) { l.lock(); m = max(m, x); l.unlock() }; func take() -> Float { l.lock(); defer { m = 0; l.unlock() }; return m } }
    final class Heard: @unchecked Sendable { private var n = 0; private let l = NSLock(); func log(_ s: String) { print("   ", s) }; func add(_ t: String) { l.lock(); n += Words.norm(t).count; l.unlock() }; func take() -> Int { l.lock(); defer { n = 0; l.unlock() }; return n } }
}
