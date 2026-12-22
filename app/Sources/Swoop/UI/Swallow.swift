import SwiftUI

enum Ink {
    static let navy = Color(red: 0.13, green: 0.22, blue: 0.47), deep = Color(red: 0.08, green: 0.14, blue: 0.32), rust = Color(red: 0.91, green: 0.36, blue: 0.20)
    static let cream = Color(red: 1.0, green: 0.95, blue: 0.86), beak = Color(red: 0.16, green: 0.16, blue: 0.2)
}

/// The bird. Drawn by code in a 100 x 100 box, facing right, so it can blink, breathe, flap and peck.
struct Swallow: View {
    var flying = false
    var flap = 0.0          // -1 wings down ... 1 wings up
    var shut = 0.0          // 0 eyes open ... 1 closed
    var tilt = 0.0          // head, in degrees
    var open = false        // beak
    var body: some View {
        Canvas { g, size in
            g.scaleBy(x: size.width / 100, y: size.height / 100)
            flying ? fly(g) : perch(g)
        }
    }
    private func path(_ f: (inout Path) -> Void) -> Path { var p = Path(); f(&p); return p }
    private func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

    private func head(_ g: GraphicsContext, _ x: Double, _ y: Double, _ r: Double) {
        var g = g
        g.translateBy(x: x, y: y); g.rotate(by: .degrees(tilt))
        let gap = open ? 3.4 : 0.0
        g.fill(path { $0.move(to: p(r * 0.78, -6 - gap / 2)); $0.addLine(to: p(r + 13, 0 - gap)); $0.addLine(to: p(r * 0.86, 1 - gap / 2)); $0.closeSubpath() }, with: .color(Ink.beak))
        g.fill(path { $0.move(to: p(r * 0.86, 1 + gap / 2)); $0.addLine(to: p(r + 11, 1 + gap)); $0.addLine(to: p(r * 0.78, 6 + gap / 2)); $0.closeSubpath() }, with: .color(Ink.beak))
        let ball = Path(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
        g.fill(ball, with: .color(Ink.navy))
        var c = g; c.clip(to: ball)
        c.fill(Path(ellipseIn: CGRect(x: -r * 0.2, y: r * 0.05, width: r * 1.7, height: r * 1.5)), with: .color(Ink.rust))        // the red throat
        c.fill(Path(ellipseIn: CGRect(x: r * 0.42, y: -r * 0.72, width: r * 0.9, height: r * 0.5)), with: .color(Ink.rust))      // and forehead
        let ey = -r * 0.12, ex = r * 0.3
        if shut > 0.6 {
            g.stroke(path { $0.move(to: p(ex - 5, ey)); $0.addQuadCurve(to: p(ex + 5, ey), control: p(ex, ey + 5)) }, with: .color(.white), style: .init(lineWidth: 2.4, lineCap: .round))
        } else {
            let h = 12.5 * (1 - shut)
            g.fill(Path(ellipseIn: CGRect(x: ex - 6.2, y: ey - h / 2, width: 12.4, height: h)), with: .color(.white))
            g.fill(Path(ellipseIn: CGRect(x: ex - 2.6, y: ey - h * 0.34, width: 8, height: h * 0.68)), with: .color(.black))
            g.fill(Path(ellipseIn: CGRect(x: ex + 1.6, y: ey - h * 0.26, width: 2.8, height: h * 0.24)), with: .color(.white))
        }
    }

    private func perch(_ g: GraphicsContext) {
        // the forked tail hangs behind the wire
        g.fill(path { $0.move(to: p(30, 66)); $0.addQuadCurve(to: p(3, 99), control: p(14, 80)); $0.addQuadCurve(to: p(26, 82), control: p(17, 90)); $0.addQuadCurve(to: p(17, 103), control: p(23, 92)); $0.addQuadCurve(to: p(44, 76), control: p(34, 90)); $0.closeSubpath() }, with: .color(Ink.deep))
        for x in [50.0, 58] { g.stroke(path { $0.move(to: p(x, 82)); $0.addLine(to: p(x + 1, 91)) }, with: .color(Ink.beak), style: .init(lineWidth: 2.6, lineCap: .round)) }
        let body = path { $0.move(to: p(68, 38)); $0.addCurve(to: p(56, 86), control1: p(84, 58), control2: p(76, 86)); $0.addCurve(to: p(26, 68), control1: p(42, 88), control2: p(30, 80)); $0.addCurve(to: p(48, 26), control1: p(26, 50), control2: p(34, 32)); $0.closeSubpath() }
        g.fill(body, with: .color(Ink.cream))
        var c = g; c.clip(to: body)
        c.fill(Path(ellipseIn: CGRect(x: 8, y: 14, width: 46, height: 68)), with: .color(Ink.navy))
        // folded wing, lifts a little when it is excited
        var w = g; w.translateBy(x: 48, y: 48); w.rotate(by: .degrees(flap * 26)); w.translateBy(x: -48, y: -48)
        w.fill(path { $0.move(to: p(50, 43)); $0.addCurve(to: p(13, 86), control1: p(58, 66), control2: p(34, 80)); $0.addCurve(to: p(50, 43), control1: p(20, 62), control2: p(32, 42)) }, with: .color(Ink.deep))
        head(g, 60, 31, 21)
    }

    private func fly(_ g: GraphicsContext) {
        let lift = -flap * 34
        func wing(_ dx: Double, _ c: Color) {
            g.fill(path { $0.move(to: p(40 + dx, 48)); $0.addQuadCurve(to: p(20 + dx, 50 + lift * 1.25), control: p(44 + dx, 50 + lift)); $0.addQuadCurve(to: p(62 + dx, 52), control: p(52 + dx, 50 + lift * 0.75)); $0.closeSubpath() }, with: .color(c))
        }
        wing(9, Ink.deep)
        g.fill(path { $0.move(to: p(30, 47)); $0.addQuadCurve(to: p(-2, 40), control: p(14, 46)); $0.addQuadCurve(to: p(20, 51), control: p(10, 47)); $0.addQuadCurve(to: p(-2, 62), control: p(9, 55)); $0.addQuadCurve(to: p(32, 58), control: p(16, 60)); $0.closeSubpath() }, with: .color(Ink.deep))
        let body = path { $0.move(to: p(24, 52)); $0.addCurve(to: p(78, 44), control1: p(36, 36), control2: p(62, 34)); $0.addCurve(to: p(24, 52), control1: p(80, 66), control2: p(44, 68)) }
        g.fill(body, with: .color(Ink.cream))
        var c = g; c.clip(to: body)
        c.fill(Path(ellipseIn: CGRect(x: 14, y: 26, width: 64, height: 28)), with: .color(Ink.navy))
        head(g, 73, 46, 14.5)
        wing(0, Ink.navy)
    }
}

/// The telephone wire it sits on. It swings with his voice.
struct Wire: Shape {
    var loud: Double, t: Double
    static func y(_ x: Double, _ w: Double, _ h: Double, loud: Double, t: Double) -> Double {
        let u = x / w, sag = 4 * u * (1 - u) * h * 0.22, hold = sin(.pi * u)                     // tied at both ends
        return h * 0.4 + sag + hold * loud * h * 0.42 * (sin(u * 21 - t * 13) * 0.6 + sin(u * 37 + t * 17) * 0.4)
    }
    func path(in r: CGRect) -> Path {
        var p = Path()
        for x in stride(from: 0.0, through: r.width, by: 2) {
            let q = CGPoint(x: x, y: Self.y(x, r.width, r.height, loud: loud, t: t))
            x == 0 ? p.move(to: q) : p.addLine(to: q)
        }
        return p
    }
}
