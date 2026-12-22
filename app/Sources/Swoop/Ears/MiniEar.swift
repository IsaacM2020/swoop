import Foundation
#if canImport(FluidAudio)
import FluidAudio
#endif

/// The one ear: Fluid Speech Mini, Core ML build, on the Neural Engine through FluidAudio. It reads everything:
/// live partials, finished phrases, dictation, class. A 4 s read takes ~70 ms and ~60 ms of CPU, and the model sits at ~165 MB
/// (measured 27 Nov, on an M-series MacBook). Nothing goes through Python or the network.
/// Model files: `app/get_ears.sh`.
///
/// FluidAudio's reader is an actor; `Ears` reads on its own serial queue, so this wraps it in plain blocking calls. Only ever
/// called from that queue (never from Swift's own task threads), so the wait can't starve the task that does the work.
final class MiniEar: @unchecked Sendable {
    static var modelURL: URL {
        if let p = ProcessInfo.processInfo.environment["SWOOP_EAR_MODEL"] { return URL(fileURLWithPath: p) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Swoop/Fluid-Mini-CoreML")
    }

    static var installed: Bool { installed(at: modelURL) }

    /// All four Core ML pieces are there (the fetch script checks their sums; this only checks they are present).
    static func installed(at dir: URL) -> Bool {
        let fm = FileManager.default
        return ["Preprocessor", "Encoder", "Decoder", "JointDecision"].allSatisfy {
            fm.fileExists(atPath: dir.appendingPathComponent("\($0).mlmodelc/coremldata.bin").path)
        } && fm.fileExists(atPath: dir.appendingPathComponent("parakeet_vocab.json").path)
    }

    /// A wait longer than this means the Neural Engine is stuck; the read gives up and the phrase gets no text.
    static let readTimeout = 10.0
    /// The first load on a new Mac compiles the model for the Neural Engine (~20 s); after that it is cached by macOS.
    static let loadTimeout = 300.0

    private final class Box<T>: @unchecked Sendable { var value: T?; let done = DispatchSemaphore(value: 0) }

    #if canImport(FluidAudio)
    private let asr: AsrManager
    private init(asr: AsrManager) { self.asr = asr }
    #endif

    /// Load and warm the model, blocking. nil if it is missing or Core ML refused it.
    static func load(from dir: URL = modelURL) -> MiniEar? { load(dir, ultra: false) }
    /// Parakeet Ultra, if this Mac already has it in FluidAudio's folder.
    static func loadUltra() -> MiniEar? { load(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/FluidAudio/Models/parakeet-ultra"), ultra: true) }
    private static func load(_ dir: URL, ultra: Bool) -> MiniEar? {
        #if canImport(FluidAudio)
        guard ultra ? FileManager.default.fileExists(atPath: dir.appendingPathComponent("Encoder.mlmodelc/coremldata.bin").path) : installed(at: dir) else { return nil }
        let box = Box<MiniEar>()
        Task.detached(priority: .userInitiated) {
            do {
                let models = try await AsrModels.load(from: dir, version: ultra ? .v3 : .fluidParakeetMini)
                let asr = AsrManager()
                try await asr.initialize(models: models)
                _ = try? await asr.transcribe([Float](repeating: 0, count: Endpointer.rate / 2))   // first read pays the warm-up
                box.value = MiniEar(asr: asr)
            } catch {
                VoiceLog.write("mini ear load failed \(error)")
            }
            box.done.signal()
        }
        guard box.done.wait(timeout: .now() + loadTimeout) == .success else { VoiceLog.write("mini ear load timed out"); return nil }
        return box.value
        #else
        return nil
        #endif
    }

    /// Read 16 kHz mono samples, blocking. "" when it heard no words; nil when the read itself failed.
    func transcribe(_ wave: [Float]) -> String? {
        #if canImport(FluidAudio)
        let box = Box<String>()
        let asr = self.asr
        Task.detached(priority: .userInitiated) {
            do { box.value = try await asr.transcribe(wave).text.trimmingCharacters(in: .whitespacesAndNewlines) }
            catch { VoiceLog.write("mini ear read failed \(error)") }
            box.done.signal()
        }
        guard box.done.wait(timeout: .now() + Self.readTimeout) == .success else { VoiceLog.write("mini ear read timed out"); return nil }
        return box.value
        #else
        return nil
        #endif
    }
}
