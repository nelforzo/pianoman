import AVFoundation
import Foundation
import PianomanCore

/// Plays piano tones with `AVAudioUnitSampler` and metronome clicks with an
/// `AVAudioPlayerNode`, using the system General MIDI DLS sound bank.
@MainActor
public final class PianoSampler {
    public enum Failure: Error, Sendable {
        case noInstrumentBank
        case instrumentLoadFailed(String)
        case engineStartFailed(String)
    }

    private let engine = AVAudioEngine()
    private let sampler = AVAudioUnitSampler()
    private let clickPlayer = AVAudioPlayerNode()

    private var clickFormat: AVAudioFormat?
    private var normalClickBuffer: AVAudioPCMBuffer?
    private var accentClickBuffer: AVAudioPCMBuffer?

    private var engineStarted = false
    public private(set) var loadError: String?

    public init() {
        let deviceFormat = engine.outputNode.outputFormat(forBus: 0)
        let sampleRate = deviceFormat.sampleRate > 0 ? deviceFormat.sampleRate : 48_000
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)
        clickFormat = format
        normalClickBuffer = Self.makeClickBuffer(format: format, frequency: 1320, amplitude: 0.32)
        accentClickBuffer = Self.makeClickBuffer(format: format, frequency: 1760, amplitude: 0.45)

        engine.attach(sampler)
        engine.attach(clickPlayer)
        engine.connect(sampler, to: engine.mainMixerNode, format: nil)
        if let format {
            engine.connect(clickPlayer, to: engine.mainMixerNode, format: format)
        }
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

    /// Output latency reported by the audio device, in seconds. Used to
    /// compensate target times so notes judged "on the beat" match what the
    /// player hears.
    public var outputLatency: TimeInterval {
        guard engine.isRunning else { return 0 }
        let latency = engine.outputNode.presentationLatency
        guard latency.isFinite, latency > 0 else { return 0 }
        return min(latency, 0.5)
    }

    // MARK: - Piano tones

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

    // MARK: - Metronome

    /// Sample-accurately schedules all clicks at their absolute clock times
    /// (same clock as `referenceNow`, e.g. `CACurrentMediaTime()`).
    public func scheduleClicks(_ clicks: [TempoClick], referenceNow: TimeInterval) {
        guard ensureRunning(),
              let normalBuffer = normalClickBuffer,
              let accentBuffer = accentClickBuffer else { return }

        clickPlayer.stop()

        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let baseHost = mach_absolute_time()

        func hostTicks(forSeconds seconds: Double) -> UInt64 {
            let nanoseconds = max(0, seconds) * 1_000_000_000
            return UInt64(nanoseconds * Double(timebase.denom) / Double(timebase.numer))
        }

        var scheduledAny = false
        for click in clicks {
            let delta = click.time - referenceNow
            guard delta >= -0.02 else { continue }
            let hostTime = baseHost + hostTicks(forSeconds: max(0, delta))
            clickPlayer.scheduleBuffer(
                click.isAccent ? accentBuffer : normalBuffer,
                at: AVAudioTime(hostTime: hostTime),
                options: [],
                completionHandler: nil
            )
            scheduledAny = true
        }

        if scheduledAny {
            clickPlayer.play()
        }
    }

    public func stopClicks() {
        clickPlayer.stop()
    }

    private static func makeClickBuffer(
        format: AVAudioFormat?,
        frequency: Double,
        amplitude: Float
    ) -> AVAudioPCMBuffer? {
        guard let format else { return nil }
        let sampleRate = format.sampleRate
        let frameCapacity = AVAudioFrameCount(sampleRate * 0.06)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCapacity) else {
            return nil
        }
        buffer.frameLength = frameCapacity
        guard let channel = buffer.floatChannelData?[0] else { return nil }

        let frameCount = Int(frameCapacity)
        for index in 0..<frameCount {
            let t = Double(index) / sampleRate
            let attack = t < 0.002 ? t / 0.002 : 1.0
            let envelope = attack * exp(-t * 65.0)
            channel[index] = Float(sin(2.0 * Double.pi * frequency * t) * envelope) * amplitude
        }
        return buffer
    }
}
