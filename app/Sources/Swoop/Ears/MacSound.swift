import CoreAudio
import Foundation

/// Is another app playing sound right now? macOS keeps a list of who is using the speakers; reading it needs no permission and hears nothing.
enum MacSound {
    static func playing() -> Bool {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), size: UInt32 = 0
        let sys = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &size) == noErr, size > 0 else { return false }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(sys, &a, 0, nil, &size, &ids) == noErr else { return false }
        return ids.contains { number($0, kAudioProcessPropertyIsRunningOutput) == 1 && number($0, kAudioProcessPropertyPID).map(Int32.init(bitPattern:)) != getpid() }
    }
    private static func number(_ o: AudioObjectID, _ what: AudioObjectPropertySelector) -> UInt32? {
        var a = AudioObjectPropertyAddress(mSelector: what, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), v: UInt32 = 0, n = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(o, &a, 0, nil, &n, &v) == noErr ? v : nil
    }
}

/// The mic, with the Mac's own sound taken out while something is playing, so a video is never mistaken for him.
/// Not left on all the time: macOS turns other apps down a little while it runs, and it costs some processor.
final class Mic: @unchecked Sendable {
    private let audio = AudioIO(voiceProcessing: false), ears: Ears, q = DispatchQueue(label: "swoop.mic")
    private var timer: DispatchSourceTimer?, on = false, silent = 0
    init(_ e: Ears) { ears = e }

    func start() throws { try q.sync {
        on = MacSound.playing(); silent = 0
        audio.voiceProcessing = on; ears.echo(on)
        let e = ears
        try audio.start { e.feed($0) }
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + 0.3, repeating: 0.3)
        t.setEventHandler { [weak self] in self?.check() }
        t.resume(); timer = t
    } }
    func stop() { q.sync { timer?.cancel(); timer = nil; audio.stop() } }

    private func check() {
        if MacSound.playing() { silent = 0; if !on { flip(true) } }
        else { silent += 1; if on, silent > 20 { flip(false) } }          // six quiet seconds: a video between two sentences is still a video
    }
    private func flip(_ to: Bool) {
        on = to
        ears.reset()                                                       // what was half heard may be the video
        ears.echo(to); audio.setEchoCancel(to)
    }
}
