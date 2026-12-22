import AppKit
import Carbon.HIToolbox

enum Log {
    static let file = Budget.folder.appendingPathComponent("swoop.log")
    private static let q = DispatchQueue(label: "swoop.log")
    static var echo = false
    static func line(_ s: String) {
        let t = "\(Date().formatted(.iso8601.time(includingFractionalSeconds: true))) \(s)\n"
        if echo { print(t, terminator: "") }
        q.async {
            if let h = try? FileHandle(forWritingTo: file) { h.seekToEndOfFile(); h.write(Data(t.utf8)); try? h.close() }
            else { try? Data(t.utf8).write(to: file) }
        }
    }
}

@MainActor final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let cost = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    func menuWillOpen(_ m: NSMenu) { cost.title = String(format: "%.1f¢ of $1 used today", budget.today * 100) }
    let model = BarModel(), overlay = Overlay(), hands = MacHands(), budget = Budget()
    private var panel: BarPanel!, session: Session?, item: NSStatusItem!
    private let ears = Ears()
    private lazy var mic = Mic(ears)
    private var monitors: [Any] = [], lastEsc = Date.distantPast, moved = 0.0, movedAt = Date.distantPast, hot: EventHotKeyRef?
    private static weak var me: AppController?

    func applicationDidFinishLaunching(_ n: Notification) {
        Self.me = self
        LastFront.shared.start()
        panel = .make(model)
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Swallow.icon(18); item.button?.setAccessibilityLabel("Swoop")
        let menu = NSMenu(); menu.delegate = self
        menu.addItem(cost); menu.addItem(.separator())
        menu.addItem(withTitle: "Show Swoop (Control Option S)", action: #selector(show), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings and API key", action: #selector(openSettings), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Move it back to the top", action: #selector(home), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Teach it a word it mishears", action: #selector(openWords), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open the log", action: #selector(openLog), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Swoop", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        hands.onDraw = { [overlay] in overlay.draw($0, $1) }
        hands.onClear = { [overlay] in overlay.clear() }
        do {
            let b = try CloudBrain(budget: budget, apps: Array(Set(hands.apps.values)))
            b.warm()
            let s = Session(brain: b, hands: hands)
            s.onEvent = { [weak self] in self?.saw($0) }
            s.log = { Log.line($0) }
            session = s
        } catch BrainError.noKey { Settings.make(); noKey = true } catch { model.phase = .problem; model.note = "Can't start: \(error)" }
        model.spent = budget.today
        model.send = { [weak self] t in self?.overlay.clear(); self?.model.words = t; self?.session?.wake(); self?.session?.hear(t, final: true) }
        model.toggleMic = { [weak self] in self?.toggleMic() }
        model.stop = { [weak self] in self?.session?.halt("Stopped") }
        model.reply = { [weak self] in self?.session?.answer($0) }
        hotkey(); watchHim()
        ears.onLevel = { [weak self] l in Task { @MainActor in self?.model.hear(l) } }
        StreamCursor.shared.perch = { [weak self] in self?.panel.mark }
        rest()
        ears.onFrame = { [weak self] f in Task { @MainActor in self?.heard(f) } }
        panel.orderFrontRegardless()
        if !AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) { Log.line("no Accessibility permission yet") }
        Task {
            let ok = await ears.load()
            if noKey { model.phase = .problem; model.note = "Add your API key: bird in the menu bar, Settings"; return }
            model.phase = ok ? .idle : .problem
            model.note = ok ? "" : "The speech model didn't load. You can still type"
        }
    }

    @objc private func home() { panel.home() }
    @objc private func show() { panel.orderFrontRegardless(); panel.makeKey() }
    @objc private func openWords() { _ = Words.fixes(); NSWorkspace.shared.open(Words.file) }
    /// Nothing for 7 seconds: only the bird stays.
    private func rest() {
        Task { while true {
            try? await Task.sleep(for: .seconds(1))
            let still = (model.phase == .idle || model.phase == .listening) && model.loud < 0.15 && session?.busy != true && !panel.isKeyWindow
            quiet = still ? quiet + 1 : 0
            let s = quiet >= (said ? 15 : 7)
            if s != model.small { model.small = s; if s { model.words = ""; model.steps = []; model.note = ""; model.finished = false; model.answer = false } }
        } }
    }
    private var quiet = 0, noKey = false
    @objc private func openSettings() { Settings.make(); NSWorkspace.shared.open([Settings.file], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration()) }
    @objc private func openLog() { NSWorkspace.shared.open(Log.file) }

    private func toggleMic() {
        panel.orderFrontRegardless()
        if model.mic { mic.stop(); ears.reset(); model.mic = false; if model.phase == .listening { model.phase = .idle }; if model.phase == .idle { model.note = ""; model.words = "" }; return }
        Task {
            guard await AudioIO.askMic() else { model.phase = .problem; model.note = "Allow the mic in System Settings, Privacy"; return }
            guard AXIsProcessTrusted() else { model.phase = .problem; model.note = "Allow Swoop in System Settings, Privacy, Accessibility"; return }
            ears.reset()
            do { try mic.start() } catch { model.phase = .problem; model.note = "Couldn't open the mic"; return }
            model.mic = true; model.phase = .listening; model.note = ""; model.words = ""
            session?.wake()
        }
    }

    private func heard(_ f: STTFrame) {
        guard model.mic else { return }
        switch f {
        case .started: session?.wake()
        case .partial(let t): model.words = t; quiet = 0; model.small = false; if session?.busy == false, model.phase == .listening { model.steps = []; model.note = ""; model.finished = false; model.answer = false }; session?.hear(t, final: false)
        case .final(let t): model.words = t; Log.line("heard: \(t)"); if session?.busy == false { overlay.clear() }; session?.hear(t, final: true)
        }
    }

    private func saw(_ e: Session.Event) {
        model.spent = budget.today; model.finished = false
        let rest: BarModel.Phase = model.mic ? .listening : .idle
        switch e {
        case .doing(let t):
            let line = t.prefix(1).uppercased() + t.dropFirst()
            model.phase = .acting; model.note = line; said = false; model.answer = false; quiet = 0; model.small = false
            if model.steps.last != line { model.steps.append(String(line.prefix(26))) }
        case .say(let t): model.note = t; said = true; model.answer = true
        case .ask(let t): model.phase = rest; model.note = t; said = true; model.answer = true; panel.orderFrontRegardless()
        case .confirm(let t): model.phase = .confirm; model.note = t; panel.orderFrontRegardless()
        case .done: model.phase = rest; Log.line(String(format: "spent today $%.4f", budget.today)); if !said { model.finished = !model.steps.isEmpty; if model.steps.isEmpty { model.note = "Nothing to do there" } }; if !model.steps.isEmpty { model.hop += 1 }
        case .stopped(let t): model.phase = rest; model.note = t
        case .problem(let t): model.phase = .problem; model.note = t
        case .listening: model.phase = rest
        }
    }
    private var said = false          // the note is an answer he should have time to read

    /// His mouse always wins, and Esc twice stops everything. Swoop's own clicks carry a tag and don't count.
    private func watchHim() {
        let mine = { (e: NSEvent) in e.cgEvent?.getIntegerValueField(.eventSourceUserData) == Input.tag }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .leftMouseDragged], handler: { [weak self] e in
            guard let self, self.model.phase == .acting, !mine(e) else { return }
            if Date().timeIntervalSince(self.movedAt) > 0.4 { self.moved = 0 }
            self.movedAt = Date(); self.moved += abs(e.deltaX) + abs(e.deltaY)
            if self.moved > 60 || e.type == .leftMouseDown { self.moved = 0; self.session?.halt("You took over") }
        }) { monitors.append(m) }
        let esc = { [weak self] (e: NSEvent) in
            guard let self, e.keyCode == UInt16(kVK_Escape), !mine(e) else { return }
            if Date().timeIntervalSince(self.lastEsc) < 1 { self.session?.halt("Stopped"); self.overlay.clear(); self.lastEsc = .distantPast } else { self.lastEsc = Date() }
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: esc) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { esc($0); return $0 }) { monitors.append(m) }
    }

    private func hotkey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in MainActor.assumeIsolated { AppController.me?.toggleMic() }; return noErr }, 1, &spec, nil, nil)
        RegisterEventHotKey(UInt32(kVK_ANSI_S), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x53574F50, id: 1), GetApplicationEventTarget(), 0, &hot)
    }
}

@main enum Main {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if args.count > 2, args[1] == "--eval" { Eval.run(args[2], only: args.count > 3 ? args[3] : nil); return }
        if args.count > 1, args[1] == "--bench" { Bench.run(Array(args.dropFirst(2))); return }
        if args.count > 2, args[1] == "--hear" { Bench.hear(Array(args.dropFirst(2))); return }
        if args.count > 1, args[1] == "--look" { Bench.look(); return }
        if args.count > 2, args[1] == "--do" { _ = NSApplication.shared; Bench.real(args[2]); return }
        if args.count > 2, args[1] == "--picture" { _ = NSApplication.shared; Bench.picture(args[2]); return }
        if args.count > 2, args[1] == "--echo" { Bench.echo(args[2]); return }
        if args.count > 2, args[1] == "--icon" { _ = NSApplication.shared; Bench.save(AppIcon(), args[2], 1); return }
        if args.count > 1, args[1] == "--scroll" { Bench.scroll(); return }
        let app = NSApplication.shared, c = AppController()
        app.delegate = c
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(c) { app.run() }
    }
}
