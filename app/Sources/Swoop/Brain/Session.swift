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
    func read(_ s: Screen) async -> String                          // every word of the page
    func under(_ x: Int, _ y: Int, _ s: Screen) async -> String     // the name of what is at a point of the picture
}
extension Hands {
    func read(_ s: Screen) async -> String { "" }
    func under(_ x: Int, _ y: Int, _ s: Screen) async -> String { "" }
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
    static let maxRounds = 14, longRounds = 90, stuckAfter = 3, longCost = 0.25
    var hold = false                          // nobody knows yet whether this sentence is for Swoop: think, but do nothing
    var spent: () -> Double = { 0 }
    private var plan = "", notes: [String] = [], long = false, heardAs: [String] = []
    private var left: (goal: String, done: [String], notes: [String], plan: String, at: Date)?     // a long job that was stopped: "carry on" picks it up

    init(brain: Brain, hands: Hands) { self.brain = brain; self.hands = hands }

    // MARK: words in

    /// He started making sound: read the screen now, so it is ready when the words are.
    func wake() { Task { await refresh(maxAge: 0.3) } }

    /// `also`: other ways the same sound was heard.
    func hear(_ text: String, final: Bool, also: [String] = []) {
        if !final { if let l = heardAs.last, Words.fits(l, text) { heardAs.removeLast() }; heardAs.append(text) }
        else {
            // every hearing about as long as the final one is worth a look; the beginnings of it are not
            let n = Words.norm(text), all = also + heardAs.reversed().filter { Words.norm($0).count >= max(1, n.count - 1) }
            var seen: Set = [n.joined(separator: " ")]
            heardAs = all.filter { seen.insert(Words.norm($0).joined(separator: " ")).inserted }.prefix(3).map { $0 }
            differs = also.contains { Words.norm($0) != n }
        }
        defer { if final, !busy { heardAs = [] } }
        take(text, final: final)
    }
    private var differs = false               // the two ears did not agree on the sentence
    private func take(_ text: String, final: Bool) {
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
        if !hold, let c = Reflex.early(words, apps: hands.apps), !ran.contains(key(c, nil)) {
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
        if !busy, let l = left, Date().timeIntervalSince(l.at) < 900, Words.resumes(sentence) {
            dropAll(); left = nil; busy = true; loose = nil; base = l.goal; done = l.done; notes = l.notes; plan = l.plan; long = true
            let e = epoch
            log?("carrying on with: \(l.goal)"); emit(.doing("Carrying on"))
            main = chain { await self.work(l.goal, first: nil, e) }
            return
        }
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
        let use = ready.flatMap { !steer && !differs && Words.norm($0.said) == Words.norm(said) && $0.failed == nil ? $0 : nil }
        if use == nil { drop(&ready) }
        dropOld()
        ready = nil
        main = chain { await self.work(said, first: use, e) }
    }

    // MARK: the loop

    private func work(_ said: String, first: Job?, _ e: Int) async {
        var round = 0, dull = 0, looks = 0, strong = false, checked = false, image: Data?, nudge = "", page = "", job = first
        let began = spent(); var draft = "", checks = 0, last = false, rethink = 12, shelf: [(at: String, text: String)] = []; var duds = Set<String>()                 // presses that changed nothing
        var past = Set<String>(), refused = 0                      // what earlier rounds of this request already did
        let again = Words.repeats(said)
        if let j = first { log?(String(format: "ready plan used, started %.2fs before he stopped", ended.timeIntervalSince(j.born))) }
        while e == epoch {
            let s: Screen
            if let j = job { s = j.screen } else { s = await refresh(maxAge: round == 0 ? 0.8 : 0) }
            guard e == epoch else { return }
            // after 26 steps, two rethinks have not been enough: the bigger AI does the rest
            let j = job ?? launch(said, s, released: true, level: strong || long && round >= 26 ? .strong : long ? .deep : .quick, image: image, nudge: nudge, page: page)
            job = nil; image = nil; nudge = ""; page = long ? shelf.map { "[\($0.at)]\n\($0.text.prefix(12000))" }.joined(separator: "\n\n") : ""; strong = false
            j.released = true; j.poke()
            let before = s.print
            var end: Command?, failed = false, acts = 0, looked = false, shown = 0, scrolled = 0, replan = false, repeated = "", mine = Set<String>(), went = false, reads = false
            while let c = await next(j) {
                guard e == epoch else { drop(j); return }
                if c.ends { end = c; break }
                switch c {
                case .say(let t):
                    let line = t.hasPrefix("\n") ? draft + t : t
                    draft = line
                    if !long { emit(.say(line)); if line == t { done.append("said: \(t)") } else { done[done.count - 1] = "said: \(line)" }; acted() }
                case .ask(let t): emit(.ask(t)); earlier.append("you asked: \(t)"); drop(j); pause(); return
                case .look: looked = true
                case .plan(let t): plan = t; long = true; log?("plan: \(t)")
                case .note(let t): if !notes.contains(t) { notes.append(String(t.prefix(1500))) }; if notes.count > 40 { notes.removeFirst() }; log?("note: \(t.prefix(120))")
                case .read:
                    if went { screen = await settle(loading: true); guard e == epoch else { drop(j); return } }          // the new page first, not the one before
                    reads = true; page = await hands.read(j.screen); done.append("read the page \(j.screen.title.prefix(40))"); acted()
                    guard e == epoch else { drop(j); return }
                    if page.isEmpty { page = "(this page has no readable text: use look)" }
                    // the last few pages stay at hand in a long job, so it need not go back for something it has read
                    let at = j.screen.url.isEmpty ? j.screen.title : j.screen.url
                    if !page.hasPrefix("(") { shelf.removeAll { $0.at == at }; shelf.append((at, page)); if shelf.count > 4 { shelf.removeFirst() } }
                    if long { page = shelf.map { "[\($0.at)]\n\($0.text.prefix(12000))" }.joined(separator: "\n\n") }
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
                    if !again, Words.once(c, name: element(c, j.screen)?.name ?? ""), past.contains(k), duds.remove(k) == nil { repeated = describe(c, j.screen); break }
                    // "close this" is one close, however many times the plan says it
                    if case .keys(let x) = c, Gate.normKeys(x) == "cmd+w", mine.contains(k), !Words.many(said) { log?("one close is enough"); continue }
                    mine.insert(k)
                    acts += 1
                    switch c { case .draw, .ring: shown += 1; default: break }
                    if case .scroll = c { scrolled += 1 }
                    switch c { case .open, .url: went = true; case .find: looked = true; default: break }
                    guard let ok = await act(c, moved ? now : j.screen, early: false) else { drop(j); return }
                    if !ok { failed = true }
                }
                if failed || replan || !repeated.isEmpty { break }
            }
            drop(j)
            guard e == epoch else { return }
            if j.all.isEmpty, j.failed == nil { round += 1; dull += 1; if dull > 5 { giveUp("I didn't get an answer I could use"); return }; nudge = "Your last answer held no command. Answer with commands, one per line."; continue }
            if let err = j.failed, end == nil, acts == 0 {
                if round == 0, dull == 0, !(err is BrainError) { dull += 1; continue }     // one retry for a dropped connection
                fail(err); return
            }
            if end == .ignore { log?("not for me"); if acts == 0, done.isEmpty { reset(); emit(.done) } else { close(said, done) }; return }
            // a long job is checked by the bigger AI before he hears the result
            if long, end == .done, !failed, !looked, !reads {
                if checks < 3, acts > 0 || checks == 0 {
                    checks += 1; round += 1; strong = true; checked = true
                    nudge = "Nobody has seen this yet. \(draft.isEmpty ? "" : "Your draft answer: \(draft)\n")Check it hard before it goes out. Is every part of the request done? Does every fact come from your notes or this screen? Does anything clash: a list that should be sorted but is not, a bigger number noted elsewhere, a part left out, an estimate given as fact? If all is right: done. If only the wording is wrong: say the better answer, then done. If the work is wrong or unfinished: say nothing, write a note of what is wrong and do what is missing now, then more."
                    emit(.doing("Checking it")); log?("checking the result")
                    if acts > 0 { _ = await settle() }
                    continue
                }
                finishLong(draft); close(said, done); return
            }
            if end == .task, !long { long = true; log?("long job"); emit(.doing("Working on it")) }
            if shown > 0, shown == acts, !failed, !looked, !long { close(said, done); return }
            past.formUnion(mine)
            if !repeated.isEmpty {
                refused += 1; round += 1
                log?("not again: \(repeated)")
                if refused > (long ? 8 : 1) { if long { finishLong(draft) }; close(said, done); return }
                nudge = "You already did this and it ran: \(repeated). Do not do it again. If a part of the request is still missing, do it another way. If not: done"
                continue
            }
            if scrolled > 0, scrolled == acts, !failed, !looked, !long, !Words.hunting(said), Words.scrolls(said) { close(said, done); return }
            if replan { round += 1; if round < Self.longRounds { continue } }
            if end == .done, acts == 0, !checked, !done.isEmpty, done.allSatisfy({ !$0.hasPrefix("said") }), !looked {
                checked = true; round += 1
                nudge = "Check: only what is under Already done has happened. Is any part of the request still missing? If so do it now. If nothing is missing: done"
                continue
            }
            if end == .done && !failed && !looked && !reads || (end == .wait && acts == 0 && !looked && !reads && !long) { close(said, done); return }
            round += 1
            // more steps than a quick order needs: from here on it thinks before each one
            if round >= 5, !long { long = true; log?("this is a long one"); emit(.doing("Working on it")) }
            if round >= Self.longRounds { giveUp("I did \(Self.longRounds) steps and it still isn't finished. Say carry on if you want more"); return }
            if spent() - began > Self.longCost { giveUp(String(format: "That has cost %.0f¢ so far, so I stopped. Say carry on to keep going", (spent() - began) * 100)); return }
            // going round in circles, or simply long: the bigger AI takes one look at the whole job and sets the course again
            if long, round >= rethink {
                rethink = round + 14; strong = true; image = await hands.picture(s); log?("stepping back")
                nudge = "\(round) steps so far. Step back: what is really known from the notes, what is missing, and why has it not worked? If the last steps repeat each other, that way is a dead end: write a new plan with a different way, and do its first step. If there is enough for a good answer, give it, and say plainly what could not be found."
            }
            if reads && acts == 0 { continue }                             // nothing moved: read, then think
            let after = await settle(loading: went || end == .wait)
            guard e == epoch else { return }
            if j.all.contains(.look) { looks += 1; if long || looks == 1 { image = await hands.picture(after) } } else { looks = 0 }
            if looks > (long ? 5 : 2) { giveUp("I couldn't work that one out. Try saying it another way"); return }
            if looks >= 2, looked, !long { nudge = "You have seen the screenshot. Act now, or ask one question." }
            if after.print == before && !looked || failed {
                dull += 1
                if !failed { duds.formUnion(mine) }
                nudge = failed ? "The last command did not work: \(done.last ?? ""). Do that part again from this new list." : "Nothing on screen changed after that. The same press once more is a real mouse click; or hover, find, look, or try another way."
                if dull >= Self.stuckAfter * (long && !plan.isEmpty ? 3 : 2) { if long, !notes.isEmpty, !last { last = true; dull = 0; strong = true; nudge = "This is going nowhere, so stop trying. Do not press or open anything more. From your notes and the pages above: say the best answer you can give, name plainly what you could not find, then done."; continue }; giveUp("I got stuck, so I stopped"); return }
                if dull % Self.stuckAfter == 0 { long = true; strong = true; image = await hands.picture(after); emit(.doing("Thinking harder")) }
            } else { dull = max(0, dull - 1) }
        }
    }

    private func finishLong(_ draft: String) { if !draft.isEmpty { emit(.say(draft)); done.append("said: \(draft)"); log?("answer: \(draft)") } }

    /// A guess came back while he is still talking: is its first command already certain?
    private func early(_ j: Job) {
        guard !hold, talking, !busy, question == nil, Words.fits(j.said, words), let c = j.all.first(where: { ran.contains(key($0, j.screen)) == false }) else { return }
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
        if verdict == .ok, case .point(let x, let y, _) = c { let real = await hands.under(x, y, s); guard e == epoch else { return nil }; if !real.isEmpty { verdict = Gate.check(.point(x, y, real), on: nil, app: s.app) } }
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
        switch c { case .closeTabs, .find, .menu: told = d.text; default: break }
        done.append("\(what) -> \(told)")
        log?("\(early ? "early " : "")\(what) -> \(d.text)")
        return d.ok
    }

    private func acted() { if firstAction == nil { firstAction = Date().timeIntervalSince(ended) } }

    /// Wait for the screen to stop changing: two reads the same, 1.6 s at most. A page that is still loading gets up to 6.
    private func settle(loading: Bool = false) async -> Screen {
        var last = await refresh(maxAge: 0)
        let end = Date().addingTimeInterval(6)
        while loading, last.elements.count < 14, Date() < end {
            try? await Task.sleep(for: .milliseconds(250))
            let n = last.elements.count; last = await refresh(maxAge: 0)
            if last.elements.count == n, n > 3, last.url.isEmpty { break }          // an app that simply has few controls
        }
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(120))
            let s = await refresh(maxAge: 0)
            if s.print == last.print, !s.elements.isEmpty { return s }
            last = s
        }
        return last
    }

    // MARK: calls

    private func launch(_ said: String, _ s: Screen, released: Bool, level: Level = .quick, image: Data? = nil, nudge: String = "", page: String = "") -> Job {
        nextId += 1
        let j = Job(id: nextId, said: said, screen: s, released: released)
        let stream = brain.answer(Ask(said: said, done: done, earlier: earlier, screen: s.text, image: image, nudge: nudge, before: before, also: released ? heardAs : [], notes: notes, plan: plan, page: page, long: long), level)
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
        keep()
        if was, !base.isEmpty || !words.isEmpty { earlier.append("\(base.isEmpty ? words : base) -> they stopped it") }
        reset()
        hands.clearDrawings()
        emit(.stopped(was ? why : "Listening"))
    }

    private func keep() { if long, busy, !base.isEmpty { left = (base, done, notes, plan, Date()) } }
    /// For the listener that is always on: what Swoop did last, in words.
    var lastDone: String { earlier.last.map { "Swoop's last job: \($0)" } ?? "" }
    var asking: Bool { question != nil }
    var place: String { screen.map { "\($0.app.name)\($0.title.isEmpty ? "" : ", \($0.title.prefix(80))")" } ?? "" }
    /// The words so far were not for Swoop: forget them.
    func forget() { guard !busy else { return }; reset() }

    private func reset() {
        plan = ""; notes = []; long = false; heardAs = []; differs = false
        epoch += 1
        trailing?.cancel(); main?.cancel(); dropAll(); answer(false)
        main = nil; busy = false; base = ""; words = ""; talking = false; done = []; ran = []; lastLaunch = .distantPast; guess = ""; loose = nil; before = ""; guesses = 0
    }
    private func pause() { keep(); plan = ""; notes = []; long = false; heardAs = []; busy = false; main = nil; base = ""; ran = []; done = []; guess = ""; before = "" }
    private func close(_ said: String, _ what: [String]) {
        let at = screen.map { " [then in front: \($0.app.name)\($0.title.isEmpty ? "" : ", \($0.title.prefix(50))")]" } ?? ""
        earlier.append("\"\(said)\" -> \(what.isEmpty ? "nothing done" : what.suffix(5).joined(separator: "; "))\(at)")
        if earlier.count > 10 { earlier.removeFirst(earlier.count - 10) }
        plan = ""; notes = []; long = false; heardAs = []
        log?(String(format: "done. first action %.2fs after he stopped, all %.2fs", firstAction ?? 0, Date().timeIntervalSince(ended)))
        loose = what.isEmpty ? ((before.isEmpty ? "" : before + " ") + said, Date()) : nil
        busy = false; base = ""; words = ""; done = []; ran = []; guess = ""; before = ""
        emit(.done)
    }
    private func giveUp(_ why: String) { keep(); log?("gave up: \(why)"); if !base.isEmpty { earlier.append("\"\(base)\" -> not finished: \(why)") }; reset(); emit(.problem(why)) }
    private func fail(_ e: Error) {
        switch e {
        case BrainError.overBudget: giveUp("Today's $1 is used up. Instant commands still work")
        case BrainError.http(let c, let why): giveUp("The AI server said no (\(c)) \(why.prefix(60))")
        default: giveUp("No connection")
        }
    }
    private func emit(_ e: Event) { onEvent?(e) }

    private func element(_ c: Command, _ s: Screen) -> Element? {
        switch c { case .press(let n), .type(let n, _, _), .draw(let n, _), .hover(let n), .double(let n), .right(let n): return s[n]; case .write: return nil; default: return nil }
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
        case .hover(let n): return "point at \(nm(n))"
        case .double(let n): return "double-click \(nm(n))"
        case .right(let n): return "right-click \(nm(n))"
        case .point(_, _, let t): return "click \(t.prefix(40))"
        case .ring(_, _, let t): return "circle \(t.prefix(40))"
        case .menu(let p): return "menu \(p.joined(separator: " > "))"
        case .find(let t): return "find \"\(t.prefix(40))\""
        case .draw(let n, let t): return "show \(nm(n)) \(t.prefix(40))"
        default: return "\(c)"
        }
    }
}
