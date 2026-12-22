import Foundation

struct Did: Equatable { var text: String; var ok = true; var image: Data? = nil; static let gone = Did(text: "that control is gone", ok: false) }

/// What the session needs from a Mac. The real one is MacHands; tests use a fake.
@MainActor protocol Hands: AnyObject {
    var apps: [String: String] { get }                       // spoken name -> real app name
    func look() async -> Screen
    func perform(_ c: Command, on screen: Screen) async -> Did
    func reflex(_ m: Reflex.Move) async -> Did
    func picture(_ s: Screen) async -> Data?
    func clearDrawings()
}

/// The heart of Swoop. Words come in while he talks; commands go out as early as they are safe.
///
/// While he is talking, every new guess of the words starts one call: "if he stopped right here, what would you do?"
/// The answer is kept, and runs the moment he really stops. Its first command runs even earlier when it is already certain:
/// that part of the sentence is closed by an "and" or "then", and either nothing follows yet or two guesses in a row agree.
@MainActor final class Session {
    enum Event: Equatable { case doing(String), say(String), ask(String), confirm(String), done, stopped(String), problem(String), listening }

    private final class Job {
        let id: Int, said: String, screen: Screen
        var held: [Command] = [], all: [Command] = [], released: Bool, over = false, failed: Error?, task: Task<Void, Never>?
        var wake: CheckedContinuation<Void, Never>?
        let born = Date()
        init(id: Int, said: String, screen: Screen, released: Bool) {
            self.id = id; self.said = said; self.screen = screen; self.released = released
        }
        func poke() { let w = wake; wake = nil; w?.resume() }
    }

    var onEvent: ((Event) -> Void)?
    var log: ((String) -> Void)?
    private let brain: Brain, hands: Hands
    private(set) var busy = false
    private var base = ""                     // an unfinished request: new words are added to it
    private var words = ""
    private var talking = false
    private var done: [String] = [], earlier: [String] = []
    private var ran = Set<String>()           // done while he was still talking: the final plan must not do it again
    private var ready: Job?, older: [Job] = [], main: Task<Void, Never>?
    private var guess = ""                    // the first command of the guess before this one
    private var loose: (said: String, at: Date)?   // he paused in the middle: the next words may belong to these
    private var before = "", guesses = 0      // how many plans this sentence has cost so far
    private var screen: Screen?, nextId = 0, epoch = 0, lastLaunch = Date.distantPast, trailing: Task<Void, Never>?
    private var question: CheckedContinuation<Bool, Never>?
    private(set) var ended = Date()           // when the last sentence ended: speed is measured from here
    private(set) var firstAction: Double?
    static let maxRounds = 14, stuckAfter = 3

    init(brain: Brain, hands: Hands) { self.brain = brain; self.hands = hands }

    // MARK: words in

    /// He started making sound: read the screen now, so it is ready when the words are.
    func wake() { Task { await refresh(maxAge: 0.3) } }

    func hear(_ text: String, final: Bool) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines), n = Words.norm(t).joined(separator: " ")
        guard !n.isEmpty else { return }
        if Words.isStop(t, busy: busy || question != nil) { if busy || question != nil || final { halt("Stopped") }; return }
        if question != nil {
            guard final else { return }
            if Words.isYes(t) { answer(true); return }
            answer(false)
            if Words.isNo(t) { return }
        }
        words = base.isEmpty ? t : base + " " + t
        if let l = loose, words == t { before = Date().timeIntervalSince(l.at) < 8 ? l.said : "" }
        talking = !final
        if final { finish(t) } else if !busy { partial() }
    }

    private func partial() {
        if let c = Reflex.early(words, apps: hands.apps), !ran.contains(key(c, nil)) {
            let s = screen ?? Screen(app: .init(bundleId: "", pid: 0, name: ""))
            ran.insert(key(c, nil))
            main = chain { await self.act(c, s, early: true); await self.refresh(maxAge: 0) }
            return
        }
        guard Words.norm(words).count >= 2, !Words.empty(words) else { return }
        trailing?.cancel()
        if Words.hangs(words) { return }
        let wait = Words.gap(words, guesses: guesses) - Date().timeIntervalSince(lastLaunch)
        if wait <= 0 { speculate(); return }
        // no new word for a third of a second: he may have finished, so ask now
        trailing = Task { try? await Task.sleep(for: .seconds(min(wait, 0.36))); if !Task.isCancelled, self.talking, !self.busy { self.speculate() } }
    }

    private func speculate() {
        let said = words
        if ready.map({ Words.norm($0.said) == Words.norm(said) && $0.failed == nil }) == true { return }
        lastLaunch = Date()
        let e = epoch
        Task {
            let s = await refresh(maxAge: 0.8)
            guard e == epoch, talking, words == said else { return }
            // a finished sentence plain code understands needs no plan
            if Reflex.match(said, apps: hands.apps) == nil {
                // the guess before this one is left to finish: it is paid for already, and it may show what is certain
                if let r = ready, !r.over { older.append(r) }
                guesses += 1
                ready = launch(said, s, released: false)
            }
        }
    }

    private func finish(_ sentence: String) {
        trailing?.cancel()
        ended = Date(); firstAction = nil; guesses = 0
        if base.isEmpty, ran.isEmpty, let m = Reflex.match(sentence, apps: hands.apps) {
            dropAll()
            busy = true; loose = nil
            let e = epoch
            main = chain {
                // instant commands pass the same gate as the brain's: "press enter" in a chat sends a message
                if case .run(let c) = m {
                    let s = await self.refresh(maxAge: 0.3)
                    guard e == self.epoch, await self.act(c, s, early: false) != nil, e == self.epoch else { return }
                    self.close(sentence, self.done); return
                }
                let d = await self.hands.reflex(m)
                self.acted()
                guard e == self.epoch else { return }
                self.log?("reflex \(sentence) -> \(d.text)")
                self.emit(.doing(d.text))
                self.close(sentence, [d.text])
            }
            return
        }
        // his words changed what was being done: finish the command in hand, then plan again with everything he said
        let steer = busy
        if steer { epoch += 1; main?.cancel(); dropAll() }
        busy = true; base = words
        let said = words, e = epoch
        let use = ready.flatMap { !steer && Words.norm($0.said) == Words.norm(said) && $0.failed == nil ? $0 : nil }
        if use == nil { drop(&ready) }
        dropOld()
        ready = nil
        main = chain { await self.work(said, first: use, e) }
    }

    // MARK: the loop

    private func work(_ said: String, first: Job?, _ e: Int) async {
        var round = 0, dull = 0, looks = 0, strong = false, checked = false, image: Data?, nudge = "", job = first
        var past = Set<String>(), refused = 0                      // what earlier rounds of this request already did
        let again = Words.repeats(said)
        if let j = first { log?(String(format: "ready plan used, started %.2fs before he stopped", ended.timeIntervalSince(j.born))) }
        while e == epoch {
            let s: Screen
            if let j = job { s = j.screen } else { s = await refresh(maxAge: round == 0 ? 0.8 : 0) }
            guard e == epoch else { return }
            let j = job ?? launch(said, s, released: true, strong: strong, image: image, nudge: nudge)
            job = nil; image = nil; nudge = ""
            j.released = true; j.poke()
            let before = s.print
            var end: Command?, failed = false, acts = 0, looked = false, shown = 0, scrolled = 0, replan = false, repeated = "", mine = Set<String>()
            while let c = await next(j) {
                guard e == epoch else { drop(j); return }
                if c.ends { end = c; break }
                switch c {
                case .say(let t): emit(.say(t)); done.append("said: \(t)"); acted()
                case .ask(let t): emit(.ask(t)); earlier.append("you asked: \(t)"); drop(j); pause(); return
                case .look: looked = true
                default:
                    // planned before he finished: what already ran while he talked is not done twice
                    if ran.remove(key(c, j.screen)) != nil { past.insert(key(c, j.screen)); continue }
                    let now = screen ?? j.screen, moved = now.app.pid != j.screen.app.pid
                    if moved, element(c, j.screen) != nil || c.numbered {        // its numbers belong to the app before: plan again
                        replan = true
                        break
                    }
                    // the same button, key or page again in a later round is a loop, unless he asked for more than one
                    let k = key(c, j.screen)
                    if !again, Words.once(c, name: element(c, j.screen)?.name ?? ""), past.contains(k) { repeated = describe(c, j.screen); break }
                    // "close this" is one close, however many times the plan says it
                    if case .keys(let x) = c, Gate.normKeys(x) == "cmd+w", mine.contains(k), !Words.many(said) { log?("one close is enough"); continue }
                    mine.insert(k)
                    acts += 1
                    if case .draw = c { shown += 1 }
                    if case .scroll = c { scrolled += 1 }
                    guard let ok = await act(c, moved ? now : j.screen, early: false) else { drop(j); return }
                    if !ok { failed = true }
                }
                if failed || replan || !repeated.isEmpty { break }
            }
            drop(j)
            guard e == epoch else { return }
            if let err = j.failed, end == nil, acts == 0 {
                if round == 0, dull == 0, !(err is BrainError) { dull += 1; continue }     // one retry for a dropped connection
                fail(err); return
            }
            if shown > 0, shown == acts, !failed, !looked { close(said, done); return }
            past.formUnion(mine)
            if !repeated.isEmpty {
                refused += 1; round += 1
                log?("not again: \(repeated)")
                if refused > 1 { close(said, done); return }
                nudge = "You already did this and it ran: \(repeated). Do not do it again. If a part of the request is still missing, do it another way. If not: done"
                continue
            }
            if scrolled > 0, scrolled == acts, !failed, !looked, !Words.hunting(said), Words.scrolls(said) { close(said, done); return }
            if replan { round += 1; if round < Self.maxRounds { continue } }
            if end == .done, acts == 0, !checked, !done.isEmpty, done.allSatisfy({ !$0.hasPrefix("said") }), !looked {
                checked = true; round += 1
                nudge = "Check: only what is under Already done has happened. Is any part of the request still missing? If so do it now. If nothing is missing: done"
                continue
            }
            if end == .done && !failed && !looked || (end == .wait && acts == 0 && !looked) { close(said, done); return }
            round += 1
            if round >= Self.maxRounds { giveUp("That took too many steps, so I stopped"); return }
            let after = await settle()
            guard e == epoch else { return }
            if looked { looks += 1; if looks == 1 { image = await hands.picture(after) } }
            if looks > 2 { giveUp("I couldn't work that one out. Try saying it another way"); return }
            if looks == 2, looked { nudge = "You have seen the screenshot. Act now, or ask one question." }
            if after.print == before && !looked || failed {
                dull += 1
                nudge = failed ? "The last command did not work: \(done.last ?? ""). Do that part again from this new list." : "Nothing on screen changed after that. Try another way."
                if dull >= Self.stuckAfter * 2 { giveUp("I got stuck, so I stopped"); return }
                if dull >= Self.stuckAfter, !strong { strong = true; image = await hands.picture(after); emit(.doing("Thinking harder")) }
            } else { dull = max(0, dull - 1) }
        }
    }

    /// A guess came back while he is still talking: is its first command already certain?
    private func early(_ j: Job) {
        guard talking, !busy, question == nil, Words.fits(j.said, words), let c = j.all.first(where: { ran.contains(key($0, j.screen)) == false }) else { return }
        switch c {
        case .open, .press, .scroll: break                       // typing, sending and answering wait for the end of the sentence
        case .url(let u): if u.contains("?") { return }          // a search is still growing
        default: return
        }
        let k = key(c, j.screen), w = Words.norm(j.said), again = guess == k
        guess = k
        guard Words.parts(j.said) > ran.count, again || Words.joins.contains(w.last ?? "") else { return }
        guard Gate.check(c, on: element(c, j.screen), app: j.screen.app) == .ok else { return }
        ran.insert(k); guess = ""
        log?("early (still talking: \"\(words)\")")
        main = chain { await self.act(c, j.screen, early: true); if j.screen.app.pid != 0 { await self.refresh(maxAge: 0) } }
    }

    /// nil: he said no, or it was stopped.
    @discardableResult private func act(_ c: Command, _ s: Screen, early: Bool) async -> Bool? {
        let e = epoch, what = describe(c, s)
        let secret = { if case .write = c { return s.elements.contains { $0.node.focused && $0.node.secure } }; return false }()
        var verdict = Gate.check(c, on: element(c, s), app: s.app, secretFocus: secret)
        if verdict == .ok, case .press = c, Gate.posts(element(c, s), s) { verdict = .ask("post this reply") }
        switch verdict {
        case .never(let why): giveUp(why); return nil
        case .ask(let why):
            emit(.confirm("\(why.prefix(1).uppercased() + why.dropFirst())? \(what)"))
            let yes = await withCheckedContinuation { question = $0 }
            guard e == epoch else { return nil }
            log?("asked: \(why) -> \(yes ? "yes" : "no")")
            if !yes { earlier.append("\(base) -> they said no to: \(what)"); reset(); emit(.stopped("Okay, left it")); return nil }
        case .ok: break
        }
        emit(.doing(what))
        var d = await hands.perform(c, on: s)
        guard e == epoch else { return nil }
        // the page redrew itself between reading and pressing: find the same control on the new page, once
        if d == .gone, let was = element(c, s) {
            let now = await refresh(maxAge: 0), same = now.elements.filter { $0.node.role == was.node.role && $0.name == was.name && !was.name.isEmpty }
            guard e == epoch else { return nil }
            if now.app.pid == s.app.pid, same.count == 1 { log?("found it again: \(what)"); d = await hands.perform(c.pointing(at: same[0].id), on: now); guard e == epoch else { return nil } }
        }
        if !early { acted() }
        switch c { case .open, .url, .quit: await refresh(maxAge: 0); default: break }      // another app is in front now
        guard e == epoch else { return nil }
        var told = d.ok ? "ok" : d.text
        if case .closeTabs = c { told = d.text }
        done.append("\(what) -> \(told)")
        log?("\(early ? "early " : "")\(what) -> \(d.text)")
        return d.ok
    }

    private func acted() { if firstAction == nil { firstAction = Date().timeIntervalSince(ended) } }

    /// Wait for the screen to stop changing: two reads the same, 1.6 s at most.
    private func settle() async -> Screen {
        var last = await refresh(maxAge: 0)
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(120))
            let s = await refresh(maxAge: 0)
            if s.print == last.print, !s.elements.isEmpty { return s }
            last = s
        }
        return last
    }

    // MARK: calls

    private func launch(_ said: String, _ s: Screen, released: Bool, strong: Bool = false, image: Data? = nil, nudge: String = "") -> Job {
        nextId += 1
        let j = Job(id: nextId, said: said, screen: s, released: released)
        let stream = brain.answer(Ask(said: said, done: done, earlier: earlier, screen: s.text, image: image, nudge: nudge, before: before), strong: strong)
        j.task = Task { @MainActor in
            do { for try await c in stream { j.held.append(c); j.all.append(c); j.poke(); if !j.released, !Task.isCancelled { self.early(j) } } } catch { j.failed = error }
            if !Task.isCancelled { self.log?("plan \(j.released ? "full" : "guess") \"\(said)\" did=\(self.done.count) app=\(s.app.name): \(j.all.map { "\($0)" }.joined(separator: " | "))\(j.failed.map { " FAILED \($0)" } ?? "")") }
            j.over = true; j.poke()
        }
        return j
    }

    private func next(_ j: Job) async -> Command? {
        while true {
            if j.released, !j.held.isEmpty { return j.held.removeFirst() }
            if j.over { return nil }
            await withCheckedContinuation { j.wake = $0 }
        }
    }

    private func drop(_ j: inout Job?) { if let x = j { drop(x) }; j = nil }
    private func drop(_ j: Job) { j.over = true; j.held = []; j.task?.cancel(); j.poke() }
    private func dropOld() { older.forEach { drop($0) }; older = [] }
    private func dropAll() { drop(&ready); dropOld() }

    /// One thing at a time, in order.
    private func chain(_ f: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let before = main
        return Task { await before?.value; if !Task.isCancelled { await f() } }
    }

    @discardableResult private func refresh(maxAge: Double) async -> Screen {
        if let s = screen, Date().timeIntervalSince(s.at) < maxAge { return s }
        let s = await hands.look()
        screen = s
        return s
    }

    // MARK: endings

    func answer(_ yes: Bool) { let q = question; question = nil; q?.resume(returning: yes) }

    func halt(_ why: String) {
        let was = busy || question != nil || !ran.isEmpty
        if was, !base.isEmpty || !words.isEmpty { earlier.append("\(base.isEmpty ? words : base) -> they stopped it") }
        reset()
        hands.clearDrawings()
        emit(.stopped(was ? why : "Listening"))
    }

    private func reset() {
        epoch += 1
        trailing?.cancel(); main?.cancel(); dropAll(); answer(false)
        main = nil; busy = false; base = ""; words = ""; talking = false; done = []; ran = []; lastLaunch = .distantPast; guess = ""; loose = nil; before = ""; guesses = 0
    }
    private func pause() { busy = false; main = nil; base = ""; ran = []; done = []; guess = ""; before = "" }
    private func close(_ said: String, _ what: [String]) {
        earlier.append("\"\(said)\" -> \(what.suffix(5).joined(separator: "; "))")
        if earlier.count > 6 { earlier.removeFirst(earlier.count - 6) }
        log?(String(format: "done. first action %.2fs after he stopped, all %.2fs", firstAction ?? 0, Date().timeIntervalSince(ended)))
        loose = what.isEmpty ? ((before.isEmpty ? "" : before + " ") + said, Date()) : nil
        busy = false; base = ""; words = ""; done = []; ran = []; guess = ""; before = ""
        emit(.done)
    }
    private func giveUp(_ why: String) { log?("gave up: \(why)"); if !base.isEmpty { earlier.append("\"\(base)\" -> not finished: \(why)") }; reset(); emit(.problem(why)) }
    private func fail(_ e: Error) {
        switch e {
        case BrainError.overBudget: giveUp("Today's $1 is used up. Instant commands still work")
        case BrainError.http(let c, let why): giveUp("The AI server said no (\(c)) \(why.prefix(60))")
        default: giveUp("No connection")
        }
    }
    private func emit(_ e: Event) { onEvent?(e) }

    private func element(_ c: Command, _ s: Screen) -> Element? {
        switch c { case .press(let n), .type(let n, _, _), .draw(let n, _): return s[n]; case .write: return nil; default: return nil }
    }
    /// The same action on a newer list has another number, so it is known by what it touches.
    private func key(_ c: Command, _ s: Screen?) -> String {
        // a video's picture and its title are two controls with one long name: the same thing twice
        if case .press(let n) = c { return "press \(s?[n].map { $0.name.count > 16 ? $0.name : "\($0.node.role) \($0.name)" } ?? "\(n)")" }
        if case .open(let a) = c { return "open \(hands.apps[Words.norm(a).joined(separator: " ")] ?? a)".lowercased() }
        return "\(c)"
    }
    private func describe(_ c: Command, _ s: Screen) -> String {
        let nm = { (n: Int) in "\"\((s[n]?.name ?? "\(n)").prefix(40))\"" }
        switch c {
        case .open(let a): return "open \(a)"
        case .quit(let a): return "quit \(a)"
        case .url(let u): return "go to \(u.prefix(80))"
        case .closeTabs(let w): return "close the \(w) tabs"
        case .press(let n): return "press \(nm(n))"
        case .type(let n, let t, let e): return "type \"\(t.prefix(60))\" in \(nm(n))\(e ? " and press return" : "")"
        case .write(let t): return "write \"\(t.prefix(60))\""
        case .keys(let k): return "press \(k)"
        case .scroll(let d, _): return "scroll \(d)"
        case .draw(let n, let t): return "show \(nm(n)) \(t.prefix(40))"
        default: return "\(c)"
        }
    }
}
