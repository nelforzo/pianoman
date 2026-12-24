import AVFoundation
import Foundation

/// Plays piano tones with `AVAudioUnitSampler`, using the system General MIDI
/// DLS sound bank (or a bundled `Piano.sf2` if one is added later).
@MainActor
public final class PianoSampler {
    public enum Failure: Error, Sendable {
        case noInstrumentBank
        case instrumentLoadFailed(String)
        case engineStartFailed(String)
    }

    private let engine = AVAudioEngine()
    private let sampler = AVAudioUnitSampler()
    private var engineStarted = false
    public private(set) var loadError: String?

    public init() {
        engine.attach(sampler)
        engine.connect(sampler, to: engine.mainMixerNode, format: nil)
        loadInstrument()
    }

    private func loadInstrument() {
        let systemDLS = URL(
            fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls"
        )

        guard FileManager.default.fileExists(atPath: systemDLS.path) else {
            loadError = Failure.noInstrumentBank.localizedDescription
            return
        }

        do {
            // kAUSampler_DefaultMelodicBankMSB (0x79), bank LSB 0, GM program 0 = piano.
            try sampler.loadSoundBankInstrument(
                at: systemDLS,
                program: 0,
                bankMSB: 0x79,
                bankLSB: 0x00
            )
        } catch {
            loadError = "Could not load piano instrument: \(error.localizedDescription)"
        }
    }

    /// Starts the audio engine if needed. Call once at startup to avoid a
    /// delay on the first note.
    @discardableResult
    public func ensureRunning() -> Bool {
        guard loadError == nil else { return false }
        if engineStarted, engine.isRunning { return true }
        do {
            engine.prepare()
            try engine.start()
            engineStarted = true
            return true
        } catch {
            loadError = "Could not start audio engine: \(error.localizedDescription)"
            return false
        }
    }

    public func noteOn(midiNote: Int, velocity: Int = 96) {
        guard (0...127).contains(midiNote), ensureRunning() else { return }
        let clampedVelocity = UInt8(clamping: max(1, min(127, velocity)))
        sampler.startNote(UInt8(midiNote), withVelocity: clampedVelocity, onChannel: 0)
    }

    public func noteOff(midiNote: Int) {
        guard (0...127).contains(midiNote) else { return }
        sampler.stopNote(UInt8(midiNote), onChannel: 0)
    }

    /// Plays a short self-releasing note (used for the "Hear it" hint).
    public func playNote(midiNote: Int, velocity: Int = 96, duration: TimeInterval = 0.7) {
        noteOn(midiNote: midiNote, velocity: velocity)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            self?.noteOff(midiNote: midiNote)
        }
    }
}
