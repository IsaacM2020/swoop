import AppKit
import SwiftUI

@MainActor @Observable final class BarModel {
    enum Phase { case loading, idle, listening, acting, confirm, problem }
    var phase = Phase.loading { didSet { if phase != oldValue { since = Date() } } }
    var words = ""
    var note = "Waking up"
    var typed = ""
    var spent = 0.0
    var mic = false
    var loud = 0.0                       // his voice, 0 to 1, smoothed
    var steps: [String] = []             // what it did for this request
    var small = false                    // resting: only the bird
    var hop = 0                          // goes up by one when a request is finished
    var since = Date()
    @ObservationIgnored var send: (String) -> Void = { _ in }
    @ObservationIgnored var toggleMic: () -> Void = {}
    @ObservationIgnored var stop: () -> Void = {}
    @ObservationIgnored var answer: (Bool) -> Void = { _ in }
    func hear(_ level: Float) {
        let x = min(1, max(0, (Double(level) - 0.002) / 0.05)), to = pow(x, 0.6), next = loud + (to - loud) * (to > loud ? 0.55 : 0.16)
        if abs(next - loud) > 0.004 || (next < 0.004 && loud != 0) { loud = next < 0.004 ? 0 : next }
    }
}

/// Swoop at the top of the screen: a bird on a wire, what it heard, and what it did.
struct BarView: View {
    @Bindable var m: BarModel
    var away = StreamCursor.shared.model            // the bird is out on the screen while this shows it
    @State private var blink = false
    @State private var over = false
    @Environment(\.colorScheme) private var scheme
    private var dark: Bool { scheme == .dark }
    private var ink: Color { dark ? Ink.cream : Ink.deep }
    private var small: Bool { m.small && !over && m.typed.isEmpty }
    private var live: Bool { m.phase == .listening && m.loud > 0 || m.phase == .loading || m.phase == .acting }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            top
            if !small { bottom.transition(.opacity) }
        }
        .frame(width: small ? 118 : 470, alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(colors: dark ? [Color(red: 0.10, green: 0.13, blue: 0.26), Color(red: 0.16, green: 0.17, blue: 0.33)] : [Color(red: 0.80, green: 0.90, blue: 0.98), Color(red: 1.0, green: 0.95, blue: 0.88)], startPoint: .top, endPoint: .bottom))
        }
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(m.phase == .confirm ? Ink.rust : ink.opacity(0.14), lineWidth: m.phase == .confirm ? 2.5 : 1))
        .onHover { over = $0 }
        .animation(.spring(duration: 0.4, bounce: 0.25), value: small)
        .animation(.spring(duration: 0.3, bounce: 0.2), value: m.steps)
        .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(.random(in: 2...5.5))); blink = true; try? await Task.sleep(for: .milliseconds(130)); blink = false } }
        .help(String(format: "%.2f cents of $1 used today", m.spent * 100))
    }

    private var top: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !live)) { c in
            let t = c.date.timeIntervalSinceReferenceDate, w = small ? 118.0 : 470.0, loud = m.phase == .listening ? m.loud : 0
            ZStack(alignment: .topLeading) {
                Wire(loud: loud, t: t).stroke(ink.opacity(0.55), style: .init(lineWidth: 2, lineCap: .round)).frame(width: w, height: 26).offset(y: 40)
                // the sun by day, the moon by night: the bird stands out against it
                Circle().fill(RadialGradient(colors: dark ? [Ink.cream.opacity(0.95), Color(red: 0.86, green: 0.86, blue: 0.92)] : [.white, Color(red: 1, green: 0.90, blue: 0.66)], center: .center, startRadius: 2, endRadius: 24))
                    .frame(width: 42, height: 42).offset(x: 17, y: 5)
                bird(t).frame(width: 46, height: 46).offset(x: 13, y: 1 + Wire.y(36, w, 26, loud: loud, t: t))
                if !small {
                    HStack(spacing: 10) {
                        TextField("", text: $m.typed, prompt: Text(m.words.isEmpty ? "Say it or type it" : m.words).foregroundStyle(ink.opacity(m.words.isEmpty ? 0.5 : 1)))
                            .textFieldStyle(.plain).font(.system(size: 16, weight: .semibold, design: .rounded)).foregroundStyle(ink)
                            .onSubmit { let t = m.typed; m.typed = ""; if !t.isEmpty { m.send(t) } }
                        if m.phase == .acting { pill("Stop", Ink.rust, .white, m.stop) }
                        Button(action: m.toggleMic) {
                            Image(systemName: m.mic ? "mic.fill" : "mic.slash.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(m.mic ? .white : ink.opacity(0.7))
                                .frame(width: 28, height: 28).background(m.mic ? Ink.rust : ink.opacity(0.1), in: Circle())
                        }.buttonStyle(.plain).help("Control Option S")
                    }.padding(.leading, 70).padding(.trailing, 14).frame(width: w, height: 46)
                } else {
                    Image(systemName: m.mic ? "mic.fill" : "mic.slash.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(m.mic ? Ink.rust : ink.opacity(0.4)).offset(x: 82, y: 19)
                }
            }.frame(width: w, height: 66, alignment: .topLeading)
        }
    }

    @ViewBuilder private func bird(_ t: Double) -> some View {
        let out = away.visible && away.opacity > 0.05
        let asleep = m.phase == .loading, up = m.phase == .listening && m.loud > 0.25
        Swallow(flap: m.phase == .acting ? sin(t * 22) * 0.8 : 0, shut: asleep || blink ? 1 : 0, tilt: m.phase == .confirm ? -16 : up ? -7 : asleep ? 14 : 0, open: m.phase == .confirm)
            .rotationEffect(.degrees(m.phase == .problem ? 180 : 0), anchor: UnitPoint(x: 0.55, y: 0.92))        // something went wrong: it hangs upside down
            .phaseAnimator([0.0, -9, 0], trigger: m.hop) { v, y in v.offset(y: y) } animation: { _ in .spring(duration: 0.22, bounce: 0.4) }
            .opacity(out ? 0 : 1).animation(.easeOut(duration: 0.12), value: out)
            .animation(.spring(duration: 0.45, bounce: 0.35), value: m.phase)
    }

    private var bottom: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !m.steps.isEmpty {
                HStack(spacing: 6) {
                    ForEach(Array(m.steps.suffix(3).enumerated()), id: \.element) { _, s in
                        Text(s).font(.system(size: 11.5, weight: .semibold, design: .rounded)).lineLimit(1).foregroundStyle(ink.opacity(0.85))
                            .padding(.horizontal, 9).padding(.vertical, 4).background(ink.opacity(0.09), in: Capsule())
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
            }
            HStack(alignment: .center, spacing: 8) {
                Text(m.note).font(.system(size: 13, weight: .medium, design: .rounded)).foregroundStyle(ink.opacity(m.phase == .confirm || m.phase == .problem ? 1 : 0.75)).lineLimit(6).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if m.phase == .confirm { pill("No", ink.opacity(0.12), ink) { m.answer(false) }; pill("Yes", Ink.rust, .white) { m.answer(true) } }
                else { Text(String(format: m.spent < 0.1 ? "%.1f¢" : "%.0f¢", m.spent * 100)).font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(ink.opacity(0.55)) }
            }
        }.padding(.leading, m.phase == .problem ? 66 : 18).padding(.trailing, 18).padding(.top, 3).padding(.bottom, 13).frame(minHeight: m.phase == .problem ? 44 : 0, alignment: .top)
    }
    private func pill(_ t: String, _ back: Color, _ front: Color, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Text(t).font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(front).padding(.horizontal, 14).padding(.vertical, 6).background(back, in: Capsule()) }.buttonStyle(.plain)
    }
}

/// Takes typing without bringing Swoop to the front, so the app he is in stays the one being worked on.
final class BarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    /// The window never changes size: only the bar drawn in it does. Its empty part is fully clear, so clicks go through to what is behind.
    static let size = NSSize(width: 510, height: 330)
    static func make(_ m: BarModel) -> BarPanel {
        let p = BarPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: BarView(m: m).shadow(color: .black.opacity(0.22), radius: 9, y: 4).padding(.top, 8).frame(width: size.width, height: size.height, alignment: .top))
        host.sizingOptions = []
        p.contentView = host
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.level = .statusBar; p.isMovableByWindowBackground = true; p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        if let s = NSScreen.main?.visibleFrame { p.setFrameTopLeftPoint(NSPoint(x: s.midX - size.width / 2, y: s.maxY)) }
        return p
    }
}

struct Mark: Identifiable { let id = UUID(); var rect: CGRect; var note: String }
@MainActor @Observable final class MarksModel { var marks: [Mark] = [] }

/// Circles and notes over whatever is on screen. Clicks go straight through.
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
                let r = k.rect.insetBy(dx: -9, dy: -7), below = r.maxY + 44 < g.size.height
                Loop().stroke(Ink.rust, style: .init(lineWidth: 4, lineCap: .round, lineJoin: .round)).shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .frame(width: r.width + 14, height: r.height + 12).position(x: r.midX, y: r.midY)
                if !k.note.isEmpty {
                    Text(k.note).font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(.white).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 10).padding(.vertical, 5).background(Ink.rust, in: RoundedRectangle(cornerRadius: 12)).frame(maxWidth: 280)
                        .position(x: min(max(r.midX, 150), g.size.width - 150), y: below ? r.maxY + 22 : r.minY - 22)
                }
            }
        }.ignoresSafeArea()
    }
}

/// A circle as a hand draws it: once round and a bit, not quite meeting.
private struct Loop: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        for i in 0...64 {
            let a = -2.2 + Double(i) / 64 * 6.9, k = 1 - 0.07 * Double(i) / 64
            let q = CGPoint(x: r.midX + r.width / 2 * k * cos(a), y: r.midY + r.height / 2 * k * sin(a + 0.05))
            i == 0 ? p.move(to: q) : p.addLine(to: q)
        }
        return p
    }
}
