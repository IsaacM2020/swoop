import Foundation

enum VoiceLog { static func write(_ s: String) { Log.line(s) } }
enum STTFrame { case started, partial(String), final(String) }

/// The mic's samples in, words out. Everything stays on the Mac.
/// While he talks the phrase so far is read again every 0.25 s; when he goes quiet it is read once more.
final class Ears: @unchecked Sendable {
    var onFrame: (@Sendable (STTFrame) -> Void)?
    var onLevel: (@Sendable (Float) -> Void)?       // how loud he is, for the wire the bird sits on
    private let vad = DispatchQueue(label: "swoop.vad"), readQ = DispatchQueue(label: "swoop.read", qos: .userInteractive)
    private var end = Endpointer(), mini: MiniEar?, reading = false, last = 0.0, lastText = "", blanks = 0
    static let every = 0.25

    init() { end.endMs = 480 }                 // how long a silence ends a sentence

    func load() async -> Bool { await withCheckedContinuation { c in readQ.async { if self.mini == nil { self.mini = MiniEar.load() }; c.resume(returning: self.mini != nil) } } }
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
            let t = wave.count > Endpointer.rate / 5 ? self.mini?.transcribe(wave.count < Endpointer.rate + 800 ? wave + [Float](repeating: 0, count: Endpointer.rate + 800 - wave.count) : wave) ?? "" : ""
            self.vad.async {
                if !final { self.reading = false }
                let real = t.contains(where: \.isLetter)
                if final { self.lastText = ""; if real { self.onFrame?(.final(Words.fix(t, Words.fixes()))) }; return }
                guard self.end.inSpeech else { return }          // the sentence already ended: its final read is on the way
                if !real { self.blanks += 1; if self.blanks >= 6 { self.end.dropAsNoise(); self.blanks = 0 }; return }
                self.blanks = 0
                if t != self.lastText { self.lastText = t; self.onFrame?(.partial(Words.fix(t, Words.fixes()))) }
            }
        }
    }
}
