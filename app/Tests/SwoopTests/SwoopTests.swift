import XCTest
@testable import Swoop

/// A brain with fixed answers: (words, still talking) -> commands. `delay` is how long each answer takes.
final class FakeBrain: Brain, @unchecked Sendable {
    var asks: [Ask] = [], delay = 0.05, reply: (Ask) -> [String]
    init(_ r: @escaping (Ask) -> [String]) { reply = r }
    func answer(_ a: Ask, _ level: Level) -> AsyncThrowingStream<Command, Error> {
        asks.append(a)
        let l = reply(a).compactMap(Command.parse), d = delay
        return AsyncThrowingStream { o in Task { try? await Task.sleep(for: .seconds(d)); l.forEach { o.yield($0) }; o.finish() } }
    }
}

@MainActor final class SwoopTests: XCTestCase {
    func rig(_ controls: [(String, String)] = [("AXButton", "Export"), ("AXButton", "Send"), ("AXTextField", "Name")], bundle: String = "x", _ r: @escaping (Ask) -> [String]) -> (Session, FakeHands, FakeBrain) {
        let h = FakeHands("App", bundle, controls), b = FakeBrain(r); return (Session(brain: b, hands: h), h, b)
    }
    func wait(_ s: Double = 0.7) async { try? await Task.sleep(for: .seconds(s)) }

    func testParse() {
        XCTAssertEqual(Command.parse("type 14 hello there <enter>"), .type(14, "hello there", enter: true))
        XCTAssertEqual(Command.parse("press [3]"), .press(3)); XCTAssertEqual(Command.parse("scroll down 3"), .scroll("down", 3))
        XCTAssertNil(Command.parse("url file:///etc/passwd")); XCTAssertNil(Command.parse("Sure, I will help")); XCTAssertNil(Command.parse("keys cmd+banana"))
    }
    func testFits() { XCTAssertTrue(Words.fits("open spot", "open spotify and")); XCTAssertFalse(Words.fits("open mail", "open maps")) }
    func testReflex() {
        let a = ["spotify": "Spotify"]
        XCTAssertEqual(Reflex.match("Scroll down a bit, please", apps: a), .run(.scroll("down", 1))); XCTAssertEqual(Reflex.match("Open Spotify.", apps: a), .run(.open("Spotify")))
        XCTAssertNil(Reflex.match("scroll down and press export", apps: a)); XCTAssertNil(Reflex.match("open the file from yesterday", apps: a))
        XCTAssertEqual(Reflex.match("set the volume to 40", apps: a), .volume(40)); XCTAssertEqual(Reflex.early("open spotify and", apps: a), .open("Spotify"))
    }
    func testGate() {
        let app = HandsAppInfo(bundleId: "x", pid: 1, name: "x"), wa = HandsAppInfo(bundleId: "net.whatsapp.WhatsApp", pid: 1, name: "WhatsApp"), send = FakeHands.make([("AXButton", "Send"), ("secure", "Password")])
        XCTAssertNotEqual(Gate.check(.press(1), on: send[0], app: app), .ok); XCTAssertEqual(Gate.check(.type(3, "hi", enter: true), on: nil, app: app), .ok)
        XCTAssertEqual(Gate.check(.type(3, "hi", enter: true), on: nil, app: wa), .ask("send this message"))
        if case .never = Gate.check(.type(2, "x", enter: false), on: send[1], app: app) {} else { XCTFail() }
        XCTAssertTrue(Gate.hasCard("4242 4242 4242 4242")); XCTAssertFalse(Gate.hasCard("call 91234567 tomorrow"))
    }
    func testReadyPlanRunsTheMomentHeStops() async {
        let (s, h, b) = rig { _ in ["press 1", "done"] }
        b.delay = 0.3
        s.hear("press the export", final: false); await wait(0.5)
        XCTAssertTrue(h.did.isEmpty, "a guess must not run while he talks")
        s.hear("press the export", final: true); await wait(0.15)
        XCTAssertEqual(h.did.map(\.0), [.press(1)]); XCTAssertEqual(b.asks.count, 1)
        XCTAssertLessThan(s.firstAction ?? 9, 0.1)
    }
    func testEarlyActionIsNotRepeated() async {
        let (s, h, _) = rig { $0.said.contains("export") ? ["open Mail", "press 1", "done"] : ["open Mail", "wait"] }
        s.hear("go to mail then", final: false); await wait()
        XCTAssertEqual(h.did.map(\.0), [.open("Mail")])
        s.hear("go to mail then press export", final: true); await wait()
        XCTAssertEqual(h.did.map(\.0), [.open("Mail"), .press(1)])
    }
    func testNothingTypedOrSentWhileTalking() async {
        let (s, h, _) = rig { _ in ["type 3 bob <enter>", "wait"] }
        s.hear("put bob in", final: false); await wait(); XCTAssertTrue(h.did.isEmpty)
    }
    func testChangedWordsDropThePlan() async {
        let (s, h, _) = rig { $0.said.contains("name") ? ["type 3 x", "done"] : ["press 1", "done"] }
        s.hear("press export", final: false); await wait(0.3)
        s.hear("press name", final: true); await wait()
        XCTAssertEqual(h.did.map(\.0), [.type(3, "x", enter: false)])
    }
    func testRiskAsksAndNoMeansNo() async {
        let (s, h, _) = rig { _ in ["press 2", "done"] }
        var asked = false; s.onEvent = { if case .confirm = $0 { asked = true } }
        s.hear("send it off", final: true); await wait(0.4)
        XCTAssertTrue(asked); XCTAssertTrue(h.did.isEmpty)
        s.hear("no", final: true); await wait(0.3); XCTAssertTrue(h.did.isEmpty); XCTAssertFalse(s.busy)
        s.hear("send it off", final: true); await wait(0.4); s.hear("yes", final: true); await wait(0.3)
        XCTAssertEqual(h.did.map(\.0), [.press(2)])
    }
    func testStopAndSteer() async {
        let (s, h, b) = rig { $0.said.contains("name") ? ["type 3 x", "done"] : ["press 1", "more"] }
        b.delay = 0.2
        s.hear("keep pressing export", final: true); await wait(0.5)
        s.hear("actually do the name", final: true); await wait(0.8)
        XCTAssertEqual(h.did.last?.0, .type(3, "x", enter: false)); XCTAssertFalse(s.busy)
        s.hear("keep pressing export", final: true); await wait(0.4); s.hear("stop", final: false)
        let n = h.did.count; await wait(); XCTAssertEqual(h.did.count, n); XCTAssertFalse(s.busy)
    }
    func testGivesUpWhenNothingChanges() async {
        let (s, h, b) = rig { _ in ["press 1", "more"] }
        h.change = false; b.delay = 0.01
        var why = ""; s.onEvent = { if case .problem(let p) = $0 { why = p } }
        s.hear("press it until it works", final: true); await wait(3)
        XCTAssertTrue(why.contains("stuck")); XCTAssertLessThan(h.did.count, 9)
    }
    func testBudget() {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("swoop-\(UUID()).json"), b = Budget(cap: 0.01, file: f)
        XCTAssertTrue(b.left); b.add(0.02); XCTAssertFalse(Budget(cap: 0.01, file: f).left)
    }
}

@MainActor final class DrawTests: XCTestCase {
    func testPointingHappensOnce() async {
        let h = FakeHands("App", "x", [("AXPopUpButton", "Zoom")]), s = Session(brain: FakeBrain { _ in ["draw 1 here", "more"] }, hands: h)
        s.hear("where is the zoom", final: true); try? await Task.sleep(for: .seconds(1))
        XCTAssertEqual(h.did.count, 1); XCTAssertFalse(s.busy)
    }
}

@MainActor final class WrongAppTests: XCTestCase {
    func run(_ r: @escaping (Ask) -> [String], early: String, all: String) async -> FakeHands {
        let h = FakeHands("Safari", "s", [("AXTextField", "Address"), ("AXButton", "Go")]), s = Session(brain: FakeBrain(r), hands: h)
        s.hear(early, final: false); try? await Task.sleep(for: .seconds(0.5))
        s.hear(all, final: true); try? await Task.sleep(for: .seconds(1)); XCTAssertFalse(s.busy); return h
    }
    /// The plan was made while Safari was in front: the text must still land in Calculator.
    func testTypingGoesToTheAppThatWasOpened() async {
        let h = await run({ _ in ["open Calculator", "write 1+1=", "done"] }, early: "add one", all: "add one and one")
        XCTAssertEqual(h.typedIn, ["Calculator"])
    }
    func testOldNumbersAreNotUsedInAnotherApp() async {
        let h = await run({ $0.done.isEmpty ? ["open Notes", "press 2", "done"] : ["press 1", "done"] }, early: "notes", all: "notes new one")
        XCTAssertEqual(h.did.map(\.0), [.open("Notes"), .press(1)])
    }
    func testFalseDoneIsCheckedOnce() async {
        let h = await run({ $0.done.isEmpty ? ["open Calculator", "wait"] : $0.nudge.isEmpty ? ["done"] : ["write 1+1=", "done"] }, early: "go to calculator and", all: "go to calculator and add one and one")
        XCTAssertEqual(h.typedIn, ["Calculator"])
    }
}

/// Every one of these went wrong in real use on 22 Dec.
@MainActor final class RealUseTests: XCTestCase {
    func go(_ said: [String], _ r: @escaping (Ask) -> [String], wait w: Double = 1.2) async -> (FakeHands, FakeBrain, Session) {
        let h = FakeHands("Safari", "s", [("AXButton", "New session"), ("AXButton", "Next"), ("AXTextArea", "Message")]), b = FakeBrain(r), s = Session(brain: b, hands: h)
        for x in said { s.hear(x, final: true); try? await Task.sleep(for: .seconds(w)) }
        XCTAssertFalse(s.busy); return (h, b, s)
    }
    func testSameButtonIsNotPressedForever() async { let (h, _, _) = await go(["make a session"]) { _ in ["press 1", "more"] }; XCTAssertEqual(h.did.count, 1) }
    func testNextMayBePressedOnEveryPage() async { let (h, _, _) = await go(["go through the setup"], { $0.done.count < 3 ? ["press 2", "more"] : ["done"] }, wait: 2.5); XCTAssertEqual(h.did.count, 3) }
    func testInstantCommandsPassTheGateToo() async {
        let h = FakeHands("WhatsApp", "net.whatsapp.WhatsApp", [("AXTextArea", "Message")]), s = Session(brain: FakeBrain { _ in ["done"] }, hands: h)
        var asked = 0; s.onEvent = { if case .confirm = $0 { asked += 1 } }
        s.hear("press enter", final: true); try? await Task.sleep(for: .seconds(0.3)); XCTAssertEqual(asked, 1); XCTAssertTrue(h.did.isEmpty)
        s.hear("no", final: true); try? await Task.sleep(for: .seconds(0.3)); XCTAssertTrue(h.did.isEmpty); XCTAssertFalse(s.busy)
        s.hear("scroll down", final: true); try? await Task.sleep(for: .seconds(0.3)); XCTAssertEqual(h.did.count, 1); XCTAssertEqual(asked, 1); XCTAssertFalse(s.busy)
    }
    func testSettingsFile() {
        XCTAssertNil(Settings.parse(Settings.starter)["SWOOP_API_KEY"], "no key may ever ship in the template")
        XCTAssertEqual(Settings.parse("# x\nSWOOP_API_KEY = \"abc=1\"\n")["SWOOP_API_KEY"], "abc=1")
    }
    func testOneScrollIsOneScroll() async { let (h, _, _) = await go(["no I wanted to scroll down"]) { _ in ["scroll down 3", "more"] }; XCTAssertEqual(h.did.count, 1) }
    func testSentenceCutInTwoIsPassedOn() async {
        let (_, b, _) = await go(["ask it that", "in this chat and send it"]) { $0.said.hasPrefix("ask") ? ["wait"] : ["type 3 hi", "done"] }
        XCTAssertEqual(b.asks.last?.before, "ask it that")
    }
    func testAFinishedRequestIsNotPassedOn() async { let (_, b, _) = await go(["press it", "what is next"]) { _ in ["press 2", "done"] }; XCTAssertEqual(b.asks.last?.before, "") }
    func testStopAndYes() {
        for t in ["Pause, pause, pause. Stop, stop, stop.", "Forget it. Thanks", "no stop", "Stop"] { XCTAssertTrue(Words.isStop(t, busy: true), t) }
        for t in ["stop the music", "pause the song and open mail", "okay"] { XCTAssertFalse(Words.isStop(t, busy: true), t) }
        XCTAssertFalse(Words.isStop("pause", busy: false))
        for t in ["Yeah, you can send it.", "Yes", "yes please", "send it", "Okay, go ahead"] { XCTAssertTrue(Words.isYes(t), t) }
        for t in ["yeah no", "yes but change the name", "send it to mum", "you can", "okay so what is this", "yes, wait"] { XCTAssertFalse(Words.isYes(t), t) }
    }
    func testNewReflexes() {
        let a = ["claude": "Claude", "messages": "Messages"]
        XCTAssertEqual(Reflex.match("I think open x.com", apps: a), nil); XCTAssertEqual(Reflex.match("Open x.com", apps: a), .run(.url("https://x.com")))
        XCTAssertEqual(Reflex.match("Command W.", apps: a), .run(.keys("cmd+w"))); XCTAssertEqual(Reflex.match("Can you go back to the Claude app?", apps: a), .run(.open("Claude")))
        XCTAssertEqual(Reflex.match("Okay, go all the way to the bottom of the chat.", apps: a), .run(.scroll("bottom", 1))); XCTAssertEqual(Reflex.match("quit messages", apps: a), .run(.quit("Messages")))
        XCTAssertNil(Reflex.match("open x.com and search cricket", apps: a)); XCTAssertEqual(Reflex.match("go back", apps: a), .run(.keys("cmd+[")))
        let f = [("cloud code", "Claude Code"), ("openx", "open x.com")]
        XCTAssertEqual(Words.fix("Open Cloud code", f), "Open Claude Code"); XCTAssertEqual(Words.fix("OpenX", f), "open x.com"); XCTAssertEqual(Words.fix("cloud coder", f), "cloud coder")
    }
    func testTheMessageBoxIsNeverPushedOut() {
        let n = FakeHands.make((0..<300).map { ("AXButton", "b\($0)") } + [("AXTextArea", "Message")]).map(\.node), s = Screen.build(.init(bundleId: "x", pid: 1, name: "x"), n)
        XCTAssertEqual(s.elements.count, Screen.shown); XCTAssertEqual(s.elements.last?.name, "Message"); XCTAssertEqual(s[Screen.shown]?.name, "Message"); XCTAssertEqual(s.more, 81)
    }

    // The second session on 22 Dec
    func testOneCloseClosesOneThing() async {
        let (h, _, _) = await go(["This one too."]) { _ in ["keys cmd+w", "keys cmd+w", "done"] }; XCTAssertEqual(h.did.count, 1)
        let (h2, _, _) = await go(["close these two tabs"]) { _ in ["keys cmd+w", "keys cmd+w", "done"] }; XCTAssertEqual(h2.did.count, 2)
    }
    func testClosingAWholeWindowAsks() {
        let app = HandsAppInfo(bundleId: "s", pid: 1, name: "Safari")
        for k in ["cmd+shift+w", "shift+command+w", "option+cmd+w"] { if case .ask = Gate.check(.keys(k), on: nil, app: app) {} else { XCTFail(k) } }
        XCTAssertEqual(Gate.check(.keys("cmd+w"), on: nil, app: app), .ok)
    }
    func testCloseTabsCannotCarryAScript() {
        XCTAssertEqual(Command.parse("closetabs youtube"), .closeTabs("youtube")); XCTAssertNil(Command.parse("closetabs \""))
        XCTAssertEqual(Command.parse("closetabs a\") then do shell script (\"x"), .closeTabs("a then do shell script x"))
    }
    func testAMovedControlIsFoundAgain() async {
        let h = FakeHands("Safari", "s", [("AXLink", "Post"), ("AXTextArea", "Post your reply")]), b = FakeBrain { _ in ["type 2 hello", "done"] }, s = Session(brain: b, hands: h)
        h.goneOnce = true
        s.hear("reply hello to this", final: true); try? await Task.sleep(for: .seconds(0.8))
        XCTAssertEqual(h.did.map(\.0), [.type(3, "hello", enter: false)]); XCTAssertEqual(b.asks.count, 1)
    }
    func testPostingAReplyAsks() {
        var s = Screen(app: .init(bundleId: "s", pid: 1, name: "Safari"), elements: FakeHands.make([("AXButton", "Reply"), ("AXTextArea", "Post your reply")]))
        XCTAssertFalse(Gate.posts(s[1], s)); s.elements[1].node.value = "hello"; XCTAssertTrue(Gate.posts(s[1], s))
    }
    func testLookingForeverStops() async {
        var why = ""
        let h = FakeHands("Safari", "s", [("AXButton", "Go")]), b = FakeBrain { _ in ["look"] }, s = Session(brain: b, hands: h); s.onEvent = { if case .problem(let p) = $0 { why = p } }
        s.hear("bring all the tasks which he blows back", final: true); try? await Task.sleep(for: .seconds(2.5))
        XCTAssertTrue(why.contains("another way")); XCTAssertEqual(b.asks.count, 3)
    }
    func testNoGuessForAHangingSentence() async {
        let b = FakeBrain { _ in ["wait"] }, s = Session(brain: b, hands: FakeHands("Safari", "s", []))
        s.hear("close the", final: false); try? await Task.sleep(for: .seconds(0.4)); XCTAssertEqual(b.asks.count, 0)
        s.hear("close the window on the left", final: false); try? await Task.sleep(for: .seconds(0.4)); XCTAssertEqual(b.asks.count, 1)
        XCTAssertLessThan(Words.gap("press export", guesses: 0), 0.25); XCTAssertLessThanOrEqual(Words.gap("reply to this saying they just make it", guesses: 30), 0.7)
    }
    func testMisheardTabsAndPlainAddresses() {
        XCTAssertEqual(Reflex.match("New Town", apps: [:]), .run(.keys("cmd+t"))); XCTAssertEqual(Reflex.match("Perfect, close this tab.", apps: [:]), .run(.keys("cmd+w")))
        XCTAssertEqual(Reflex.match("docs.python.org", apps: [:]), .run(.url("https://docs.python.org"))); XCTAssertNil(Reflex.match("find a hotel in new town", apps: [:]))
    }
    func testOnlyTheFirstServerToSpeakIsHeard() {
        let r = Race(); XCTAssertTrue(r.ask()); XCTAssertTrue(r.mine(2)); XCTAssertFalse(r.mine(1)); XCTAssertTrue(r.won(2)); XCTAssertFalse(Race().won(1))
        let q = Race(); _ = q.mine(1); XCTAssertFalse(q.ask())
    }
}

@MainActor final class BarTests: XCTestCase {
    let v = CGRect(x: 0, y: 60, width: 1440, height: 810)
    func testItStaysOnScreen() {
        let far = Spot.fit(left: -900, top: 5000, in: v), low = Spot.fit(left: 9000, top: -50, in: v), mid = Spot.fit(left: 500, top: 700, in: v)
        XCTAssertEqual(far.left, 8); XCTAssertEqual(far.top, v.maxY - 8); XCTAssertEqual(far.side, .leading); XCTAssertFalse(far.low)
        XCTAssertEqual(low.left + BarView.wide, v.maxX - 8); XCTAssertEqual(low.top - BarView.row, v.minY + 8); XCTAssertEqual(low.side, .trailing); XCTAssertTrue(low.low)
        XCTAssertEqual(mid.left, 500); XCTAssertEqual(mid.side, .center)
        // the bar itself doesn't jump when it switches between growing down and growing up
        XCTAssertEqual(low.origin.y + BarPanel.edge + BarView.row, low.top); XCTAssertEqual(mid.origin.y + BarPanel.size.height - BarPanel.edge, mid.top)
    }
    /// Real mouse events through the real window (never shown), started on top of the text field.
    func testDraggingMovesItAndIsRemembered() throws {
        _ = NSApplication.shared
        let d = UserDefaults(suiteName: "swoop-test-\(UUID())")!, m = BarModel(), p = BarPanel.make(m); p.store = d; p.home()
        let start = p.frame.origin, base = NSPoint(x: 300, y: 300)
        func ev(_ t: NSEvent.EventType) -> NSEvent { NSEvent.mouseEvent(with: t, location: NSPoint(x: 250, y: 300), modifierFlags: [], timestamp: 0, windowNumber: p.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
        var spots = [base, NSPoint(x: 200, y: 200), NSPoint(x: 200, y: 200)]
        p.mouse = { spots.count > 1 ? spots.removeFirst() : spots[0] }
        NSApp.postEvent(ev(.leftMouseDragged), atStart: false); NSApp.postEvent(ev(.leftMouseUp), atStart: false)
        p.sendEvent(ev(.leftMouseDown))
        XCTAssertEqual(p.frame.origin.x, start.x - 100, accuracy: 0.5); XCTAssertEqual(p.frame.origin.y, start.y - 100, accuracy: 0.5)
        let there = p.frame.origin; p.setFrameOrigin(.zero); p.restore(); XCTAssertEqual(p.frame.origin, there)
        p.home(); XCTAssertEqual(p.frame.origin, start)
    }
    func testAVideoUnderHisVoiceDoesNotOpenAPhrase() {
        var e = Endpointer(); e.overEcho = true
        func tone(_ a: Float, _ s: Double) -> [Float] { (0..<Int(s * 16000)).map { a * sin(Float($0) * 0.3) } }
        _ = e.feed(tone(0.004, 0.3))
        XCTAssertTrue(e.feed(tone(0.02, 0.1) + tone(0.004, 0.5) + tone(0.021, 0.1) + tone(0.019, 2)).filter { if case .started = $0 { true } else { false } }.count <= 1)
        e.reset(); _ = e.feed(tone(0.02, 1.2)); e.reset()
        XCTAssertTrue(e.feed(tone(0.02, 2)).isEmpty, "the same loudness as the video is the video")
        XCTAssertFalse(e.feed(tone(0.06, 0.4)).isEmpty, "clearly louder is him")
    }
}

/// v0.4: what his second long session showed.
final class HearingTests: XCTestCase {
    func testGluedCommands() {
        XCTAssertEqual(Command.parseAll("lookmore"), [.look, .more]); XCTAssertEqual(Command.parseAll("readtask"), [.read, .task]); XCTAssertEqual(Command.parseAll("press 27more"), [.press(27), .more])
        XCTAssertEqual(Command.parseAll("say one more"), [.say("one more")]); XCTAssertEqual(Command.parseAll("type 3 undone"), [.type(3, "undone", enter: false)]); XCTAssertEqual(Command.parseAll("more"), [.more]); XCTAssertEqual(Command.parseAll("write nevermore"), [.write("nevermore")])
    }
    func testNewCommands() {
        XCTAssertEqual(Command.parse("point 500 120 Send"), .point(500, 120, "Send")); XCTAssertNil(Command.parse("point 1200 3 x")); XCTAssertEqual(Command.parse("menu File > Export"), .menu(["File", "Export"]))
        let a = HandsAppInfo(bundleId: "x", pid: 1, name: "X")
        XCTAssertEqual(Gate.check(.point(1, 1, "Send button"), on: nil, app: a), .ask("send a message")); XCTAssertNotEqual(Gate.check(.menu(["Finder", "Empty Trash"]), on: nil, app: a), .ok); XCTAssertEqual(Gate.check(.menu(["View", "Zoom In"]), on: nil, app: a), .ok)
    }
    func testWhoIsItFor() {
        let c = { (t: String, s: Double) in Address.check(t, since: s) }
        XCTAssertEqual(c("Hey Swoop, open Notes", 999), .yes("open Notes")); XCTAssertEqual(c("open Notes, Swoop.", 999), .yes("open Notes")); XCTAssertEqual(c("Swoop", 999), .yes(""))
        XCTAssertEqual(c("I had soup for lunch", 999), .no); XCTAssertEqual(c("yeah I'll come down in five minutes", 999), .no); XCTAssertEqual(c("Close this tab", 999), .maybe("Close this tab"))
        XCTAssertEqual(c("the one below", 5), .maybe("the one below")); XCTAssertEqual(c("the one below", 60), .no)
        XCTAssertEqual(Address.check("stop", since: 60, busy: true), .yes("stop")); XCTAssertEqual(Address.check("yes", since: 60, asked: true), .yes("yes"))
    }
    @MainActor func testBothHearingsReachTheBrain() async {
        let h = FakeHands("Safari", "s", [("AXButton", "Go")]), b = FakeBrain { _ in ["done"] }, s = Session(brain: b, hands: h)
        s.hear("open the speech to text part", final: false); s.hear("open the speech detects part", final: true, also: ["open this peach to text part"]); try? await Task.sleep(for: .seconds(0.5))
        XCTAssertTrue(b.asks.last?.also.contains("open this peach to text part") == true); XCTAssertTrue(b.asks.last?.also.contains("open the speech to text part") == true)
    }
    @MainActor func testLongJobIsCheckedBeforeHeHears() async {
        let h = FakeHands("Safari", "s", [("AXButton", "Go")]); var said: [String] = []
        let b = FakeBrain { a in !a.long ? ["task"] : a.nudge.contains("Check it hard") ? ["say The right answer", "done"] : ["say A first answer", "done"] }, s = Session(brain: b, hands: h)
        s.onEvent = { if case .say(let t) = $0 { said.append(t) } }
        s.hear("compare these three laptops for me", final: true); try? await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(said, ["The right answer"]); XCTAssertFalse(s.busy)
    }
}
