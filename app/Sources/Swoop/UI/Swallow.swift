import AppKit
import SwiftUI

/// Two inks and one accent. Nothing else in Swoop has a colour.
enum Ink {
    static let black = Color(red: 0.07, green: 0.07, blue: 0.08), white = Color(red: 0.98, green: 0.98, blue: 0.97)
    static let accent = Color(red: 0.93, green: 0.36, blue: 0.18)        // the swallow's red throat
}

/// The swallow: one shape, seen from above, beak up. The same shape is the mark, the menu bar icon, the app icon and the pointer.
struct Swallow: Shape {
    var fold = 0.0                      // 0 wings spread ... 1 swept back
    var animatableData: Double { get { fold } set { fold = newValue } }
    /// Where the tip of the beak is, as a share of the box.
    static let beak = UnitPoint(x: 0.5, y: 0.04)

    func path(in r: CGRect) -> Path {
        let f = fold
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: r.minX + x / 100 * r.width, y: r.minY + y / 100 * r.height) }
        func side(_ s: Double) -> [(CGPoint, CGPoint)] {           // s: 1 right, -1 left. Each step: control, end
            let q = { (x: Double, y: Double) in p(50 + s * x, y) }, tipX = 48 - 20 * f, tipY = 56 + 20 * f
            return [(q(5.5, 9), q(6.5, 17)), (q(8, 23), q(13, 25)), (q(37 - 11 * f, 28 + 8 * f), q(tipX, tipY)),
                    (q(27 - 6 * f, 42 + 8 * f), q(9, 50)), (q(7, 60), q(8.5, 68)), (q(12, 84), q(20, 97)), (q(7, 86), q(0, 74))]
        }
        var path = Path()
        path.move(to: p(50, 4))
        for (c, e) in side(1) { path.addQuadCurve(to: e, control: c) }
        // the other half, walked back from the tail to the beak
        let l = side(-1), starts = [p(50, 4)] + l.map(\.1)
        for i in l.indices.reversed() { path.addQuadCurve(to: starts[i], control: l[i].0) }
        path.closeSubpath()
        return path
    }

    /// For the menu bar: macOS colours it to match.
    @MainActor static func icon(_ size: CGFloat) -> NSImage {
        let i = NSImage(size: NSSize(width: size, height: size), flipped: true) { r in
            NSColor.black.setFill(); NSBezierPath(cgPath: Swallow().path(in: r.insetBy(dx: 0.5, dy: 0.5)).applying(CGAffineTransform(translationX: size / 2, y: size / 2).rotated(by: .pi / 4).translatedBy(x: -size / 2, y: -size / 2)).cgPath).fill(); return true
        }
        i.isTemplate = true
        return i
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
            .overlay(Swallow().fill(Ink.white).frame(width: 520, height: 520).rotationEffect(.degrees(45)).offset(x: 32, y: -31))
            .frame(width: 1024, height: 1024)
    }
}
