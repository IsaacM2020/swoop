import AppKit
import SwiftUI

/// Two inks and one accent. Nothing else in Swoop has a colour.
enum Ink {
    static let black = Color(red: 0.07, green: 0.07, blue: 0.08), white = Color(red: 0.98, green: 0.98, blue: 0.97)
    static let accent = Color(red: 0.93, green: 0.36, blue: 0.18)
}

/// The mark: an S made of two sweeps, one coming down and one going back up. Bar, menu bar and app icon all use this one shape.
struct Logo: Shape {
    func path(in r: CGRect) -> Path {
        // the lower sweep is the upper one turned half way round
        func half(_ flip: Bool) -> Path {
            func p(_ x: Double, _ y: Double) -> CGPoint { let u = flip ? 100 - x : x, v = flip ? 100 - y : y; return CGPoint(x: r.minX + u / 100 * r.width, y: r.minY + v / 100 * r.height) }
            var a = Path()
            a.move(to: p(83, 22))
            a.addCurve(to: p(17, 34), control1: p(64, -3), control2: p(17, 2))
            a.addCurve(to: p(60, 58.5), control1: p(17, 55), control2: p(43, 57))
            a.addCurve(to: p(38, 34), control1: p(46, 49), control2: p(38, 44))
            a.addCurve(to: p(83, 22), control1: p(38, 20), control2: p(61, 12))
            a.closeSubpath()
            return a
        }
        // one solid shape where the two meet, so no hairline shows at small sizes
        func q(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: r.minX + x / 100 * r.width, y: r.minY + y / 100 * r.height) }
        var seam = Path()
        seam.move(to: q(61, 60)); seam.addQuadCurve(to: q(39, 40), control: q(46, 55)); seam.addQuadCurve(to: q(61, 60), control: q(54, 45)); seam.closeSubpath()
        return half(false).union(half(true)).union(seam)
    }

    /// For the menu bar: macOS colours it to match.
    @MainActor static func icon(_ size: CGFloat) -> NSImage {
        let i = NSImage(size: NSSize(width: size, height: size), flipped: true) { r in
            NSColor.black.setFill(); NSBezierPath(cgPath: Logo().path(in: r.insetBy(dx: 0.5, dy: 0.5)).cgPath).fill(); return true
        }
        i.isTemplate = true
        return i
    }
}

/// Swoop's own pointer: an ordinary arrow with soft corners. Its tip is the top left corner of the box.
struct Pointer: Shape {
    func path(in r: CGRect) -> Path {
        let pts = [(2.0, 2.0), (22.5, 10.5), (13.0, 13.4), (9.4, 22.8)].map { CGPoint(x: r.minX + $0.0 / 24 * r.width, y: r.minY + $0.1 / 24 * r.height) }, round = [1.4, 2.0, 1.6, 2.0]
        var p = Path()
        p.move(to: CGPoint(x: (pts[3].x + pts[0].x) / 2, y: (pts[3].y + pts[0].y) / 2))
        for i in 0..<4 { p.addArc(tangent1End: pts[i], tangent2End: pts[(i + 1) % 4], radius: round[i] / 24 * r.width) }
        p.closeSubpath()
        return p
    }
}

/// A thin line that moves with his voice, and is not there when he is quiet.
struct Wire: Shape {
    var loud: Double, t: Double
    func path(in r: CGRect) -> Path {
        var p = Path()
        for x in stride(from: 0.0, through: r.width, by: 2) {
            let u = x / r.width, y = r.midY + sin(.pi * u) * loud * r.height * 0.5 * (sin(u * 19 - t * 9) * 0.65 + sin(u * 33 + t * 12) * 0.35)
            x == 0 ? p.move(to: CGPoint(x: x, y: y)) : p.addLine(to: CGPoint(x: x, y: y))
        }
        return p
    }
}

/// The app icon.
struct AppIcon: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 185, style: .continuous).fill(Ink.black).frame(width: 824, height: 824)
            .overlay(Logo().fill(Ink.white).frame(width: 500, height: 500))
            .frame(width: 1024, height: 1024)
    }
}

/// Everything drawn, on one sheet, to look at after a change.
struct LookSheet: View {
    var body: some View {
        let c = StreamCursorModel(); c.position = CGPoint(x: 30, y: 30); c.visible = true; c.opacity = 1; c.label = "Videos"
        let d = StreamCursorModel(); d.position = CGPoint(x: 30, y: 30); d.visible = true; d.opacity = 1; d.pressT = 0.3
        return HStack(spacing: 24) {
            AppIcon().frame(width: 1024, height: 1024).scaleEffect(0.14).frame(width: 150, height: 150)
            Logo().fill(Ink.black).frame(width: 60, height: 60); Image(nsImage: Logo.icon(17))
            HStack(spacing: 11) { Logo().fill(Ink.white).frame(width: 19, height: 19); Text("Go to the videos tab").font(.system(size: 14)).foregroundStyle(Ink.white) }.padding(14).background(Ink.black, in: Capsule())
            StreamCursorView(model: c).frame(width: 110, height: 90); StreamCursorView(model: d).frame(width: 80, height: 90)
            StreamCursorView(model: c).frame(width: 110, height: 90).background(Color(white: 0.2))
        }.padding(20).background(.white)
    }
}
