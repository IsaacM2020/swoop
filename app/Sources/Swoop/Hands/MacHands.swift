import AppKit

/// The app he was in before Swoop's own bar took the keyboard.
final class LastFront: @unchecked Sendable {
    static let shared = LastFront()
    private(set) var app: NSRunningApplication?
    private var token: NSObjectProtocol?
    func start() {
        app = NSWorkspace.shared.frontmostApplication.flatMap { $0.processIdentifier == getpid() ? nil : $0 }
        token = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, a.processIdentifier != getpid() { self?.app = a }
        }
    }
}

@MainActor final class MacHands: Hands {
    private let sys = SystemHands()
    private let q = DispatchQueue(label: "swoop.hands", qos: .userInteractive)
    let apps: [String: String]
    var showCursor = true
    var onDraw: (([Double], String) -> Void)?, onClear: (() -> Void)?

    init() {
        var found: [String: String] = [:]
        for d in ["/System/Applications/Utilities", "/System/Applications", "/Applications/Utilities", NSHomeDirectory() + "/Applications", "/Applications", "/System/Library/CoreServices"] {
            for f in (try? FileManager.default.contentsOfDirectory(atPath: d)) ?? [] where f.hasSuffix(".app") {
                let n = String(f.dropLast(4))
                if d.hasSuffix("CoreServices"), n != "Finder" { continue }
                found[Words.norm(n).joined(separator: " ")] = n
            }
        }
        for (say, real) in ["chrome": "Google Chrome", "vs code": "Visual Studio Code", "vscode": "Visual Studio Code", "settings": "System Settings", "word": "Microsoft Word",
                            "excel": "Microsoft Excel", "powerpoint": "Microsoft PowerPoint", "teams": "Microsoft Teams", "whats app": "WhatsApp", "imessage": "Messages", "claude code": "Claude"] where found[say] == nil {
            if found.values.contains(real) { found[say] = real }
        }
        apps = found
    }

    private func off<T>(_ f: @escaping (SystemHands) throws -> T) async -> T? {
        let s = sys
        return await withCheckedContinuation { c in q.async { c.resume(returning: try? f(s)) } }
    }

    func look() async -> Screen {
        guard let app = try? sys.frontApp() else { return Screen(app: .init(bundleId: "", pid: 0, name: "nothing")) }
        if Gate.isHidden(app) { return Screen(app: app, hidden: true) }
        let pid = app.pid, extra = found.pid == pid && Date().timeIntervalSince(found.at) < 12 ? found.nodes : []
        let r = await off { h in (try h.axSnapshot(pid: pid, maxNodes: 1500, listPreview: 40), h.menuNames(pid: pid), h.selection(pid: pid)) }
        var nodes = r?.0 ?? []
        let web = nodes.first { $0.role == "AXWebArea" && !$0.value.isEmpty }, title = nodes.first { $0.role == "AXWindow" }?.label ?? ""
        nodes.removeAll { $0.role == "AXWindow" || $0.role == "AXWebArea" }
        var s = Screen.build(app, nodes)
        s.title = title.isEmpty ? web?.label ?? "" : title; s.url = web?.value ?? ""; s.menus = r?.1 ?? []; s.selected = r?.2 ?? ""
        for n in extra { let id = s.elements.count + 1; s.elements.append(Element(id: id, node: n)); s.found.append(id) }
        return s
    }
    private var found: (pid: Int, nodes: [SnapNode], at: Date) = (0, [], .distantPast)
    private var last: (name: String, at: Date) = ("", .distantPast)
    private var shot: CGRect?                       // the window as it was when its picture was taken

    func read(_ s: Screen) async -> String { s.hidden ? "" : await off { $0.words(pid: s.app.pid, limit: 9000) } ?? "" }

    private func spot(_ x: Int, _ y: Int, _ pid: Int) -> CGPoint? {
        guard let b = shot ?? Capture.bounds(pid: pid) else { return nil }
        return CGPoint(x: b.minX + b.width * Double(x) / 1000, y: b.minY + b.height * Double(y) / 1000)
    }
    func under(_ x: Int, _ y: Int, _ s: Screen) async -> String {
        guard let p = spot(x, y, s.app.pid) else { return "" }
        return await off { $0.under(pid: s.app.pid, x: p.x, y: p.y) } ?? ""
    }
    /// A real click. In a test it goes to the test window alone.
    private func click(_ x: Double, _ y: Double, _ kind: String, _ pid: Int) async {
        if Rig.pid != nil { _ = await off { $0.under(pid: pid, x: x, y: y, press: true) }; return }
        try? sys.pointer(x: x, y: y, kind: kind, restore: true)
    }
    private func inside(_ f: [Double], _ pid: Int) -> Bool { Capture.bounds(pid: pid)?.contains(CGPoint(x: f[0] + f[2] / 2, y: f[1] + f[3] / 2)) ?? true }

    func picture(_ s: Screen) async -> Data? {
        if s.hidden || Gate.isHidden(s.app) { return nil }
        shot = Capture.bounds(pid: s.app.pid)
        return try? await sys.captureWindow(pid: s.app.pid)
    }

    func clearDrawings() { onClear?() }

    func reflex(_ m: Reflex.Move) async -> Did {
        if Rig.pid != nil { guard case .run = m else { return Did(text: "not in a test", ok: false) } }
        func script(_ s: String) -> Bool { var e: NSDictionary?; NSAppleScript(source: s)?.executeAndReturnError(&e); return e == nil }
        switch m {
        case .run(let c): return await perform(c, on: Screen(app: (try? sys.frontApp()) ?? .init(bundleId: "", pid: 0, name: "")))
        case .volume(let n): return Did(text: "volume \(n)", ok: script("set volume output volume \(n)"))
        case .volumeBy(let n): return Did(text: n > 0 ? "louder" : "quieter", ok: script("set volume output volume ((output volume of (get volume settings)) + \(n))"))
        case .media(let c):
            let spotify = NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == "com.spotify.client" }
            // "pause" means what is playing now. When that is not Spotify, it is a video: the keyboard's own play/pause key reaches it
            if !spotify || c == "playpause" {
                var e: NSDictionary?
                let playing = spotify && NSAppleScript(source: "tell application id \"com.spotify.client\" to player state as string")?.executeAndReturnError(&e).stringValue == "playing"
                if !playing {
                    guard spotify || c == "playpause" || c == "pause" || c == "play" else { return Did(text: "Spotify isn't open", ok: false) }
                    Input.playPause(); return Did(text: "play or pause")
                }
            }
            return Did(text: c, ok: script("tell application id \"com.spotify.client\" to \(c)"))
        case .clear: onClear?(); return Did(text: "cleared")
        }
    }

    /// Keys and clicks go to whatever is in front, so the right app must be there first. If not, nothing is sent.
    private func front(_ app: HandsAppInfo) async -> Bool {
        if Rig.pid != nil { return true }
        for i in 0..<16 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid_t(app.pid) { return true }
            if i % 6 == 0, let r = NSRunningApplication(processIdentifier: pid_t(app.pid)) {
                r.activate(options: [.activateAllWindows])
                if i > 0, let u = r.bundleURL { let c = NSWorkspace.OpenConfiguration(); c.activates = true; _ = try? await NSWorkspace.shared.openApplication(at: u, configuration: c) }
            }
            try? await Task.sleep(for: .milliseconds(60))
        }
        return false
    }

    private func aim(_ f: [Double], _ label: String) async {
        guard showCursor else { return }
        let secs = StreamCursor.shared.handle("aim", frame: f, label: String(label.prefix(40)))
        if secs > 0 { try? await Task.sleep(for: .seconds(min(secs, 0.18))) }        // the picture may still be gliding: the press doesn't wait for it
        _ = StreamCursor.shared.handle("click", frame: nil, label: "")
    }

    private func paste(_ t: String) async {
        let pb = NSPasteboard.general, old = pb.pasteboardItems?.map { i -> NSPasteboardItem in
            let c = NSPasteboardItem()
            for ty in i.types { if let d = i.data(forType: ty) { c.setData(d, forType: ty) } }
            return c
        }
        pb.clearContents(); pb.setString(t, forType: .string)
        try? sys.keys(combo: "cmd+v")
        try? await Task.sleep(for: .milliseconds(180))
        pb.clearContents()
        if let old, !old.isEmpty { pb.writeObjects(old) }
    }

    func perform(_ c: Command, on s: Screen) async -> Did {
        let pid = s.app.pid
        let missing = Did.gone, notFront = Did(text: "\(s.app.name) would not come to the front, nothing was sent", ok: false)
        switch c {
        case .open where Rig.pid != nil, .quit where Rig.pid != nil, .closeTabs where Rig.pid != nil: return Did(text: "not possible in this browser", ok: false)      // a test never touches the real Mac
        case .open(let said):
            let n = Words.norm(said).joined(separator: " ")
            guard let name = apps[n] ?? apps.filter({ n.count > 2 && $0.key.hasPrefix(n) || n.hasPrefix($0.key + " ") }).min(by: { $0.key.count < $1.key.count })?.value else { return Did(text: "no app called \(said)", ok: false) }
            guard let app = try? await sys.openApp(name: name) else { return Did(text: "couldn't open \(name)", ok: false) }
            return Did(text: "opened \(app.name)")
        case .quit(let said):
            let n = Words.norm(said).joined(separator: " "), real = (apps[n] ?? said).lowercased()
            guard let a = NSWorkspace.shared.runningApplications.first(where: { $0.activationPolicy == .regular && $0.localizedName?.lowercased() == real }) else { return Did(text: "\(said) isn't open") }
            return Did(text: "quit \(a.localizedName ?? said)", ok: a.terminate())
        case .url(let u):
            guard let url = URL(string: u) ?? URL(string: u.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? "") else { return Did(text: "bad address", ok: false) }
            if Rig.pid != nil { Rig.go(u); try? await Task.sleep(for: .seconds(1)); return Did(text: "opened it") }
            let browser = NSWorkspace.shared.urlForApplication(toOpen: url), ok = NSWorkspace.shared.open(url)
            for _ in 0..<40 where ok && NSWorkspace.shared.frontmostApplication?.bundleURL?.standardizedFileURL != browser?.standardizedFileURL { try? await Task.sleep(for: .milliseconds(50)) }
            return Did(text: "opened it", ok: ok)
        case .closeTabs(let w):
            let chrome = s.app.bundleId == "com.google.Chrome", app = chrome ? "com.google.Chrome" : "com.apple.Safari", title = chrome ? "title" : "name"
            guard NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == app }) else { return Did(text: "no browser is open", ok: false) }
            // the word was cut down to letters, numbers, dots and dashes when it was read, so it can't break out of this script
            let script = """
            tell application id "\(app)"
              set n to 0
              repeat with w in windows
                repeat with i from (count of tabs of w) to 1 by -1
                  set t to tab i of w
                  if ((URL of t as text) contains "\(w)") or ((\(title) of t as text) contains "\(w)") then
                    close t
                    set n to n + 1
                  end if
                end repeat
              end repeat
              return n
            end tell
            """
            var err: NSDictionary?
            guard let r = NSAppleScript(source: script)?.executeAndReturnError(&err), err == nil else { return Did(text: "couldn't read the tabs: allow Swoop to control the browser in Privacy, Automation", ok: false) }
            return Did(text: "closed \(r.int32Value) tabs")
        case .press(let n):
            guard let e = s[n], var f = await off({ $0.axFrame(pid: pid, ref: e.node.ref) }) ?? nil else { return missing }
            if e.node.region != "menu", !inside(f, pid) { _ = await off { $0.reveal(pid: pid, ref: e.node.ref) }; try? await Task.sleep(for: .milliseconds(250)); if let g = await off({ $0.axFrame(pid: pid, ref: e.node.ref) }), let g { f = g } }
            if e.node.region != "menu" { await aim(f, e.name) }
            // the quiet way first. The same control again a moment later means it did nothing: now with a real click
            let k = e.node.role + e.name, again = k == last.name && Date().timeIntervalSince(last.at) < 15
            last = (k, again ? .distantPast : Date())
            if !again, e.node.actions.contains("AXPress"), await off({ try $0.axPerform(pid: pid, ref: e.node.ref, action: "AXPress") }) == true { return Did(text: "pressed") }
            guard await front(s.app) else { return notFront }
            guard inside(f, pid) else { return Did(text: "that control is off the screen", ok: false) }
            await click(f[0] + f[2] / 2, f[1] + f[3] / 2, "click", pid)
            return Did(text: "clicked")
        case .hover(let n), .double(let n), .right(let n):
            guard let e = s[n], let f = await off({ $0.axFrame(pid: pid, ref: e.node.ref) }) ?? nil else { return missing }
            await aim(f, e.name)
            guard await front(s.app) else { return notFront }
            let x = f[0] + f[2] / 2, y = f[1] + f[3] / 2
            if case .hover = c {
                if Rig.pid == nil { Input.move(x: x, y: y) }
                try? await Task.sleep(for: .milliseconds(350)); return Did(text: "pointing at it")
            }
            if case .double = c { await click(x, y, "double", pid); return Did(text: "double-clicked") }
            await click(x, y, "right", pid); return Did(text: "right-clicked")
        case .point(let px, let py, let what):
            guard let p = spot(px, py, pid) else { return Did(text: "no window", ok: false) }
            await aim([p.x - 1, p.y - 1, 2, 2], what)
            guard await front(s.app) else { return notFront }
            await click(p.x, p.y, "click", pid)
            return Did(text: "clicked there")
        case .ring(let px, let py, let note):
            guard let p = spot(px, py, pid) else { return Did(text: "no window", ok: false) }
            onDraw?([p.x - 34, p.y - 22, 68, 44], note)
            return Did(text: "circled it")
        case .menu(let said):
            guard let path = await off({ $0.menuPath(pid: pid, said) }) ?? nil else { return Did(text: "no menu item \(said.joined(separator: " > ")): use find, or look in another menu", ok: false) }
            guard await front(s.app) else { return notFront }
            return Did(text: "chose \(path.joined(separator: " > "))", ok: await off { try $0.menuPress(pid: pid, path: path) } == true)
        case .find(let t):
            var hits = await off { try $0.axFind(pid: pid, query: t, limit: 12) } ?? []
            hits = hits.filter { $0.region == "menu" || $0.frame.count == 4 && $0.frame[2] > 0 && $0.frame[3] > 0 }
            found = (pid, hits, Date())
            return Did(text: hits.isEmpty ? "nothing here is called \(t)" : "found \(hits.count)", ok: true)
        case .type(let n, let t, let enter):
            guard let e = s[n], let f = await off({ $0.axFrame(pid: pid, ref: e.node.ref) }) ?? nil else { return missing }
            await aim(f, e.name)
            guard await front(s.app) else { return notFront }
            // a long text (a note, a document) is added to; a one-line field is replaced
            let add = e.node.role == "AXTextArea" && !Gate.chats.contains(s.app.bundleId)
            if await off({ $0.axFocus(pid: pid, ref: e.node.ref) }) != true { try? sys.pointer(x: f[0] + f[2] / 2, y: f[1] + f[3] / 2, kind: "click", restore: true) }
            try? await Task.sleep(for: .milliseconds(60))
            var text = t
            if add {
                let old = await off { $0.axValue(pid: pid, ref: e.node.ref) } ?? ""
                if !old.isEmpty, t.hasPrefix(old) { text = String(t.dropFirst(old.count)) }        // it repeated what was there
                else if !old.isEmpty, !old.hasSuffix("\n") { text = "\n" + t }
                try? sys.keys(combo: "cmd+down")
            } else { try? sys.keys(combo: "cmd+a") }
            await paste(text)
            if enter { try? sys.keys(combo: "return") }
            return Did(text: enter ? "typed and entered" : "typed")
        case .write(let t):
            guard await front(s.app) else { return notFront }
            if t.count > 24, !t.contains("\n") { await paste(t) } else { _ = await off { try $0.typeText(t) } }     // off the main thread: the bar stays alive
            return Did(text: "typed")
        case .keys(let k):
            guard await front(s.app) else { return notFront }
            return Did(text: "pressed", ok: (try? sys.keys(combo: k)) != nil)
        case .scroll(let d, let n):
            if Rig.pid != nil { for _ in 0..<n { try? sys.keys(combo: ["up": "pageup", "top": "home", "bottom": "end"][d] ?? "pagedown") }; try? await Task.sleep(for: .milliseconds(300)); return Did(text: "scrolled \(d)") }
            guard let f = (await off { try $0.windowFrames(pid: pid) } ?? []).first else { return Did(text: "no window to scroll", ok: false) }
            let far = d == "top" || d == "bottom", at = CGPoint(x: f[0] + f[2] / 2, y: f[1] + f[3] / 2), natural = UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true
            let step = Int32(far ? 4000 : 28) * (natural ? -1 : 1)           // with natural scrolling on, macOS flips these events too
            for _ in 0..<(far ? 40 : n * 10) {
                let v: Int32 = d == "up" || d == "top" ? step : d == "down" || d == "bottom" ? -step : 0, h: Int32 = d == "left" ? step : d == "right" ? -step : 0
                if let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: v, wheel2: h, wheel3: 0) {
                    e.location = at; e.setIntegerValueField(.eventSourceUserData, value: Input.tag); e.post(tap: .cghidEventTap)
                }
                try? await Task.sleep(for: .milliseconds(7))
            }
            return Did(text: far ? "scrolled to the \(d)" : "scrolled \(d)")
        case .draw(let n, let note):
            guard let e = s[n], let f = await off({ $0.axFrame(pid: pid, ref: e.node.ref) }) ?? nil else { return missing }
            onDraw?(f, note)
            return Did(text: "circled it")
        default: return Did(text: "")
        }
    }
}
