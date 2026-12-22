import AppKit
import SwiftUI

@MainActor @Observable final class BarModel {
    enum Phase { case loading, idle, listening, acting, confirm, problem }
    var phase = Phase.loading { didSet { if phase != oldValue { since = Date() } } }
    var words = ""
    var note = ""                        // the second line. Empty: there is none
    var finished = false                 // the note is the last thing it did
    var answer = false                   // the note is something to read
    var typed = ""
    var spent = 0.0
    var mic = false
    var loud = 0.0                       // his voice, 0 to 1, smoothed
    var steps: [String] = []             // what it did for this request
    var small = false                    // resting: only the bird
    var side = HorizontalAlignment.center    // both: see Spot
    var low = false
    var hop = 0                          // goes up by one when a request is finished
    var since = Date()
    @ObservationIgnored var send: (String) -> Void = { _ in }
    @ObservationIgnored var toggleMic: () -> Void = {}
    @ObservationIgnored var stop: () -> Void = {}
    @ObservationIgnored var reply: (Bool) -> Void = { _ in }
    func hear(_ level: Float) {
        let x = min(1, max(0, (Double(level) - 0.002) / 0.05)), to = pow(x, 0.6), next = loud + (to - loud) * (to > loud ? 0.55 : 0.16)
        if abs(next - loud) > 0.004 || (next < 0.004 && loud != 0) { loud = next < 0.004 ? 0 : next }
    }
}

/// Swoop at the top of the screen. At rest it is a small mark; while he talks it is one line of text; a second line appears only when there is something to say.
struct BarView: View {
    static let wide = 400.0, rest = 60.0, row = 42.0, restRow = 30.0
    @Bindable var m: BarModel
    var still = false                               // for pictures: a text field cannot be drawn into one
    var away = StreamCursor.shared.model            // the swallow is out on the screen while this shows it
    @State private var over = false
    @Environment(\.colorScheme) private var scheme
    private var ink: Color { scheme == .dark ? Ink.white : Ink.black }
    private var paper: Color { scheme == .dark ? Ink.black : Ink.white }
    private var small: Bool { m.small && !over && m.typed.isEmpty }
    private var second: Bool { !small && !m.note.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if small { resting } else { top }
            if second { bottom.transition(.opacity) }
        }
        .frame(width: small ? Self.rest : Self.wide, alignment: .leading)
        .background(paper.opacity(0.97))
        .clipShape(RoundedRectangle(cornerRadius: small ? Self.restRow / 2 : Self.row / 2, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: small ? Self.restRow / 2 : Self.row / 2, style: .continuous).strokeBorder(ink.opacity(0.1), lineWidth: 0.5))
        .onHover { over = $0 }
        .animation(.spring(duration: 0.32, bounce: 0.08), value: small)
        .animation(.spring(duration: 0.28, bounce: 0), value: m.note)
    }

    private func mark(_ size: Double) -> some View {
        let out = away.visible && away.opacity > 0.05
        return Swallow(fold: m.phase == .acting ? 0.7 : 0).fill(ink).frame(width: size, height: size).rotationEffect(.degrees(45))
            .opacity(out ? 0 : m.phase == .loading ? 0.35 : 1)
            .phaseAnimator([1.0, 1.18, 1], trigger: m.hop) { v, k in v.scaleEffect(k) } animation: { _ in .spring(duration: 0.2, bounce: 0.2) }
            .animation(.easeOut(duration: 0.2), value: m.phase).animation(.easeOut(duration: 0.12), value: out)
    }
    /// On: a small dot in the one colour. Off: the same dot, empty.
    private var dot: some View {
        Circle().fill(m.mic ? Ink.accent : .clear).overlay(Circle().strokeBorder(m.mic ? .clear : ink.opacity(0.35), lineWidth: 1)).frame(width: 7, height: 7)
            .scaleEffect(1 + (m.mic ? m.loud * 0.5 : 0))
    }

    private var resting: some View {
        HStack(spacing: 10) { mark(17); dot }.frame(width: Self.rest, height: Self.restRow)
    }

    private var top: some View {
        HStack(spacing: 11) {
            mark(19)
            if still { Text(m.words.isEmpty ? "Ask, or press ⌃⌥S to talk" : m.words).font(.system(size: 14)).foregroundStyle(ink.opacity(m.words.isEmpty ? 0.4 : 1)).frame(maxWidth: .infinity, alignment: .leading) }
            else { TextField("", text: $m.typed, prompt: Text(m.words.isEmpty ? (m.mic ? "Listening" : "Ask, or press ⌃⌥S to talk") : m.words).foregroundStyle(ink.opacity(m.words.isEmpty ? 0.4 : 1)))
                .textFieldStyle(.plain).font(.system(size: 14)).foregroundStyle(ink)
                .onSubmit { let t = m.typed; m.typed = ""; if !t.isEmpty { m.send(t) } } }
            if m.phase == .acting { quietButton("Stop", m.stop) }
            else if over { Text(String(format: m.spent < 0.1 ? "%.1f¢" : "%.0f¢", m.spent * 100)).font(.system(size: 12)).monospacedDigit().foregroundStyle(ink.opacity(0.4)).help("Used today, of $1") }
            Button(action: m.toggleMic) { dot.frame(width: 24, height: 24).contentShape(Rectangle()) }.buttonStyle(.plain).help(m.mic ? "Mic on. ⌃⌥S to turn off" : "Mic off. ⌃⌥S to talk")
                .accessibilityLabel(m.mic ? "Turn the mic off" : "Turn the mic on")
        }
        .padding(.leading, 14).padding(.trailing, 9).frame(width: Self.wide, height: Self.row)
        .overlay(alignment: .bottom) {
            if m.phase == .listening, m.loud > 0 {
                TimelineView(.animation(minimumInterval: 1 / 30)) { c in
                    Wire(loud: m.loud, t: c.date.timeIntervalSinceReferenceDate).stroke(Ink.accent, style: .init(lineWidth: 1.2, lineCap: .round))
                }.frame(height: 9).padding(.horizontal, 44).padding(.bottom, 2).opacity(min(1, m.loud * 2.5)).allowsHitTesting(false)
            }
        }
    }

    private var bottom: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            if m.finished { Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(ink.opacity(0.55)) }
            Text(m.note).font(.system(size: 13)).foregroundStyle(ink.opacity(m.phase == .confirm || m.phase == .problem || m.answer ? 1 : 0.55)).lineLimit(8).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if m.phase == .confirm {
                quietButton("No") { m.reply(false) }
                Button { m.reply(true) } label: { Text("Yes").font(.system(size: 13, weight: .medium)).foregroundStyle(.white).padding(.horizontal, 13).padding(.vertical, 4).background(Ink.accent, in: Capsule()) }.buttonStyle(.plain)
            }
        }.padding(.leading, 44).padding(.trailing, 14).padding(.bottom, 12).frame(width: Self.wide, alignment: .leading)
    }
    private func quietButton(_ t: String, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Text(t).font(.system(size: 13, weight: .medium)).foregroundStyle(ink.opacity(0.7)).padding(.horizontal, 8).padding(.vertical, 4).contentShape(Rectangle()) }.buttonStyle(.plain)
    }
}

/// Where the bar is, worked out from the place he dragged it to.
struct Spot: Equatable {
    var left: Double, top: Double                    // of the wide bar, in screen points, y up
    var side = HorizontalAlignment.center            // where the small mark sits inside the wide bar
    var low = false                                  // near the bottom: the second line grows upwards

    /// Always whole and on screen. Against a side edge, the mark rests at that edge.
    static func fit(left: Double, top: Double, in v: CGRect) -> Spot {
        let l = min(max(left, v.minX + 8), v.maxX - 8 - BarView.wide), t = min(max(top, v.minY + 8 + BarView.row), v.maxY - 8)
        return Spot(left: l, top: t, side: l < v.minX + 60 ? .leading : l > v.maxX - 60 - BarView.wide ? .trailing : .center, low: t - BarPanel.size.height < v.minY)
    }
    var origin: NSPoint { NSPoint(x: left - (BarPanel.size.width - BarView.wide) / 2, y: low ? top - BarView.row - BarPanel.edge : top + BarPanel.edge - BarPanel.size.height) }
}

/// Barely there: a crisp line of contact, and a little air under it.
struct Lift: ViewModifier {
    func body(content: Content) -> some View { content.shadow(color: .black.opacity(0.10), radius: 0.75, y: 0.5).shadow(color: .black.opacity(0.07), radius: 5, y: 2) }
}

private struct BarRoot: View {
    var m: BarModel
    var body: some View {
        BarView(m: m).frame(width: BarView.wide, alignment: Alignment(horizontal: m.side, vertical: .center))
            .modifier(Lift()).padding(.vertical, BarPanel.edge)
            .frame(width: BarPanel.size.width, height: BarPanel.size.height, alignment: m.low ? .bottom : .top)
    }
}

/// Takes typing without bringing Swoop to the front, so the app he is in stays the one being worked on.
final class BarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    /// The window never changes size: only the bar drawn in it does. Its empty part is fully clear, so clicks go through to what is behind.
    static let size = NSSize(width: 510, height: 330), edge = 16.0             // edge: room for the whole shadow, so it is never cut off
    private var m: BarModel!, spot = Spot(left: 0, top: 0)
    var mouse: () -> NSPoint = { NSEvent.mouseLocation }         // tests move their own
    var store = UserDefaults.standard

    static func make(_ m: BarModel) -> BarPanel {
        let p = BarPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.m = m
        let host = NSHostingView(rootView: BarRoot(m: m))
        host.sizingOptions = []
        p.contentView = host
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.level = .statusBar; p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.restore()
        // a screen was unplugged or changed size: stay visible
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak p] _ in MainActor.assumeIsolated { p?.restore() } }
        return p
    }

    private func visible(_ x: Double, _ y: Double) -> CGRect {
        (NSScreen.screens.first { $0.frame.contains(CGPoint(x: x, y: y)) } ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }
    private func put(_ left: Double, _ top: Double) {
        spot = .fit(left: left, top: top, in: visible(left + BarView.wide / 2, top - BarView.row / 2))
        m.side = spot.side; m.low = spot.low
        setFrameOrigin(spot.origin)
    }
    func restore() {
        if let p = store.array(forKey: "spot") as? [Double], p.count == 2 { put(p[0], p[1]); return }
        let v = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        put(v.midX - BarView.wide / 2, v.maxY)
    }
    func home() { store.removeObject(forKey: "spot"); restore() }

    /// The middle of the mark, y down: where the swallow takes off from.
    var mark: CGPoint {
        let w = m.small ? BarView.rest : BarView.wide, h = m.small ? BarView.restRow : BarView.row, free = BarView.wide - w
        let x = spot.left + (spot.side == .leading ? 0 : spot.side == .trailing ? free : free / 2) + 23
        let y = spot.low ? spot.top - BarView.row + h / 2 : spot.top - h / 2
        return CGPoint(x: x, y: (NSScreen.screens.first?.frame.height ?? 900) - y)
    }

    /// Press and move: the bar comes along, wherever it was grabbed. Press and let go: an ordinary click on the button or text under it.
    override func sendEvent(_ e: NSEvent) {
        guard e.type == .leftMouseDown, m.typed.isEmpty else { super.sendEvent(e); return }      // with words typed, a drag selects them
        let from = mouse(), l = spot.left, t = spot.top
        var moving = false
        while let n = nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let at = mouse(), dx = at.x - from.x, dy = at.y - from.y
            if n.type == .leftMouseUp {
                if moving { store.set([spot.left, spot.top], forKey: "spot") } else { NSApp.postEvent(n, atStart: true); super.sendEvent(e) }
                return
            }
            if moving || hypot(dx, dy) > 4 { moving = true; put(l + dx, t + dy) }
        }
    }
}

struct Mark: Identifiable { let id = UUID(); var rect: CGRect; var note: String }
@MainActor @Observable final class MarksModel { var marks: [Mark] = [] }

/// Outlines and notes over whatever is on screen. Clicks go straight through.
@MainActor final class Overlay {
    private let m = MarksModel()
    private var win: NSWindow?, fade: Task<Void, Never>?
    func draw(_ f: [Double], _ note: String) {
        guard let s = NSScreen.screens.first else { return }
        let w = win ?? {
            let w = NSWindow(contentRect: s.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isOpaque = false; w.backgroundColor = .clear; w.ignoresMouseEvents = true; w.level = .screenSaver
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.contentView = NSHostingView(rootView: MarksView(m: m))
            return w
        }()
        win = w
        w.setFrame(s.frame, display: true); w.orderFrontRegardless()
        withAnimation(.spring(duration: 0.35)) { m.marks.append(Mark(rect: CGRect(x: f[0], y: f[1], width: f[2], height: f[3]), note: note)) }
        fade?.cancel()
        fade = Task { try? await Task.sleep(for: .seconds(20)); if !Task.isCancelled { clear() } }
    }
    func clear() { fade?.cancel(); m.marks = []; win?.orderOut(nil) }
}

private struct MarksView: View {
    var m: MarksModel
    var body: some View {
        GeometryReader { g in
            ForEach(m.marks) { k in
                let r = k.rect.insetBy(dx: -6, dy: -5), below = r.maxY + 44 < g.size.height
                RoundedRectangle(cornerRadius: min(12, r.height / 2), style: .continuous).strokeBorder(Ink.accent, lineWidth: 2).shadow(color: .black.opacity(0.2), radius: 3, y: 1)
                    .frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
                if !k.note.isEmpty {
                    Text(k.note).font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.white).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 10).padding(.vertical, 5).background(Ink.black.opacity(0.94), in: RoundedRectangle(cornerRadius: 9, style: .continuous)).frame(maxWidth: 280)
                        .position(x: min(max(r.midX, 150), g.size.width - 150), y: below ? r.maxY + 22 : r.minY - 22)
                }
            }
        }.ignoresSafeArea()
    }
}
