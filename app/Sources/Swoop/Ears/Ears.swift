import Foundation

enum VoiceLog { static func write(_ s: String) { Log.line(s) } }
enum STTFrame { case started, partial(String), final(String, also: [String]) }

/// The mic's samples in, words out. Everything stays on the Mac.
/// While he talks the phrase so far is read again every 0.25 s; when he goes quiet it is read once more.
final class Ears: @unchecked Sendable {
    var onFrame: (@Sendable (STTFrame) -> Void)?
    var onLevel: (@Sendable (Float) -> Void)?       // how loud he is, for the thin line in the bar
    private let vad = DispatchQueue(label: "swoop.vad"), readQ = DispatchQueue(label: "swoop.read", qos: .userInteractive)
    private var end = Endpointer(), mini: MiniEar?, second: MiniEar?, reading = false, last = 0.0, lastText = "", blanks = 0
    static let every = 0.25

    static let quiet = 520.0
    init() { end.endMs = Self.quiet }                 // how long a silence ends a sentence

    func load() async -> Bool { await withCheckedContinuation { c in readQ.async { if self.mini == nil { self.mini = MiniEar.load() }; c.resume(returning: self.mini != nil) } } }
    /// A second, different speech model reads every finished sentence too. Where the two disagree, the brain sees both and what is on screen.
    func loadSecond() { secondQ.async { if self.second == nil, let m = MiniEar.loadUltra() { self.readQ.async { self.second = m } } } }
    var both: Bool { second != nil }
    private let secondQ = DispatchQueue(label: "swoop.read2", qos: .userInteractive)
    func reset() { vad.async { self.end.reset(); self.lastText = ""; self.blanks = 0 } }

    /// The Mac is playing something: a phrase must be clearly louder than what is left of it.
    func echo(_ on: Bool) { vad.async { self.end.overEcho = on } }

    func feed(_ x: [Float]) {
        vad.async {
            for e in self.end.feed(x) {
                switch e {
                case .started: self.blanks = 0; self.onFrame?(.started)
                case .ended(let wave): self.read(wave, final: true)
                }
            }
            self.onLevel?(self.end.level)
            let now = ProcessInfo.processInfo.systemUptime
            if self.end.inSpeech, !self.reading, now - self.last > Self.every { self.last = now; self.reading = true; self.read(self.end.current, final: false) }
        }
    }

    private func read(_ wave: [Float], final: Bool) {
        readQ.async {
            let long = wave.count < Endpointer.rate + 800 ? wave + [Float](repeating: 0, count: Endpointer.rate + 800 - wave.count) : wave, ok = wave.count > Endpointer.rate / 5
            var other = ""; let both = DispatchGroup()
            if final, ok, let two = self.second { self.secondQ.async(group: both) { other = two.transcribe(long) ?? "" } }
            let t = ok ? self.mini?.transcribe(long) ?? "" : ""
            if final { _ = both.wait(timeout: .now() + 0.4) }
            let also = other.contains(where: \.isLetter) ? [Words.fix(other, Words.fixes())] : []
            self.vad.async {
                if !final { self.reading = false }
                let real = t.contains(where: \.isLetter)
                if final { self.lastText = ""; if real { self.onFrame?(.final(Words.fix(t, Words.fixes()), also: also)) } else if let a = also.first { self.onFrame?(.final(a, also: [])) }; self.end.endMs = Self.quiet; return }
                guard self.end.inSpeech else { return }          // the sentence already ended: its final read is on the way
                if !real { self.blanks += 1; if self.blanks >= 6 { self.end.dropAsNoise(); self.blanks = 0 }; return }
                self.blanks = 0
                // "open the...": he is still thinking, so a pause there does not end the sentence so soon
                self.end.endMs = Words.hangs(t) || Words.joins.contains(Words.norm(t).last ?? "") ? 1000 : Self.quiet
                if t != self.lastText { self.lastText = t; self.onFrame?(.partial(Words.fix(t, Words.fixes()))) }
            }
        }
    }
}
