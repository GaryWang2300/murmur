import AVFoundation
import AppKit

/// Converts any microphone format to the 16 kHz mono samples the speech model needs.
final class Resampler {
    static let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private var converter: AVAudioConverter?
    private let firstChannelOnly: Bool

    /// Voice processing can deliver extra reference channels; the cleaned voice is the first one.
    init(firstChannelOnly: Bool = false) { self.firstChannelOnly = firstChannelOnly }

    func convert(_ buffer: AVAudioPCMBuffer) -> [Float] {
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: Self.output)
            converter?.primeMethod = .none
            if firstChannelOnly, buffer.format.channelCount > 1 { converter?.channelMap = [0] }
        }
        guard let converter else { return [] }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * 16000 / buffer.format.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.output, frameCapacity: capacity) else { return [] }
        var given = false
        converter.convert(to: out, error: nil) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return buffer
        }
        guard let data = out.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: data, count: Int(out.frameLength)))
    }
}

/// Records into memory only. In "while dictating" mode the audio engine exists only during a dictation.
final class Recorder: @unchecked Sendable {
    enum Failure: LocalizedError {
        case noInput
        var errorDescription: String? { "No microphone was found." }
    }

    private let queue = DispatchQueue(label: "murmur.audio", qos: .userInteractive)
    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?
    private var samples: [Float] = []
    private var preroll: [Float] = []
    private var capturing = false
    private var announced = false
    private var alwaysReady = false
    private var reduceNoise = false
    private var filterFailed = false
    private var heardAnything = false
    private static let prerollCount = 8000 // half a second

    /// Both are called on the main thread.
    var onLevel: (@MainActor (Float) -> Void)?
    var onListening: (@MainActor () -> Void)?
    /// True while the noise filter is switched on but couldn't be used.
    var onFilterFailed: (@MainActor (Bool) -> Void)?

    var isMicOpen: Bool { queue.sync { engine != nil } }

    func setAlwaysReady(_ on: Bool) {
        queue.async { [self] in
            alwaysReady = on
            if on { try? open() } else if !lock.withLock({ capturing }) { close() }
        }
    }

    func setReduceNoise(_ on: Bool) {
        queue.async { [self] in
            guard on != reduceNoise else { return }
            reduceNoise = on
            report(failed: false)
            // A dictation in progress keeps its microphone; the change applies to the next one.
            if engine != nil, !lock.withLock({ capturing }) { close(); if alwaysReady { try? open() } }
        }
    }

    private func report(failed: Bool) {
        filterFailed = failed
        DispatchQueue.main.async { [onFilterFailed] in MainActor.assumeIsolated { onFilterFailed?(failed) } }
    }

    func start() async throws {
        try await onQueue { [self] in
            lock.withLock { samples = alwaysReady ? preroll : []; announced = false; capturing = true }
            do { try open() } catch { lock.withLock { capturing = false }; throw error }
        }
    }

    /// The most recent audio of the current dictation, for the live text.
    func recent(seconds: Double) -> [Float] { lock.withLock { Array(samples.suffix(Int(seconds * 16000))) } }

    /// Records a short tail so the last word isn't clipped.
    func stop(tail: Double = 0.2) async -> [Float] {
        try? await Task.sleep(for: .seconds(tail))
        return (try? await onQueue { [self] in
            let result = lock.withLock { capturing = false; defer { samples = [] }; return samples }
            if !alwaysReady { close() }
            return result
        }) ?? []
    }

    private func onQueue<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in queue.async { c.resume(with: Result(catching: work)) } }
    }

    private func open() throws {
        guard engine == nil else { return }
        guard reduceNoise, !filterFailed else { return try open(filtered: false) }
        do { try open(filtered: true) } catch {
            log("noise filter unavailable: \(error.localizedDescription)")
            report(failed: true)
            try open(filtered: false)
        }
    }

    private func open(filtered: Bool) throws {
        let e = AVAudioEngine()
        if filtered {
            try e.inputNode.setVoiceProcessingEnabled(true)
            // Turn other sound down as little as macOS allows.
            e.inputNode.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        lock.withLock { heardAnything = false }
        let format = e.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noInput }
        let resampler = Resampler(firstChannelOnly: filtered)
        e.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.receive(resampler.convert(buffer))
        }
        e.prepare()
        do { try e.start() } catch { e.inputNode.removeTap(onBus: 0); throw error }
        engine = e
        if filtered {
            // Some audio devices accept the filter but then deliver nothing.
            queue.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, self.engine === e, !self.lock.withLock({ self.heardAnything }) else { return }
                log("noise filter gave no audio, using the plain microphone")
                self.report(failed: true)
                self.close()
                try? self.open()
            }
        }
        // Plugging in headphones stops the engine, so reopen it and keep what was recorded.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e, queue: nil) { [weak self] _ in
            self?.queue.asyncAfter(deadline: .now() + 0.1) {
                // Turning on the filter also posts this. If the engine still runs, there is nothing to repair.
                guard let self, self.engine === e, !e.isRunning else { return }
                self.close()
                if self.alwaysReady || self.lock.withLock({ self.capturing }) { try? self.open() }
            }
        }
    }

    private func close() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        lock.withLock { preroll = [] }
    }

    private func receive(_ new: [Float]) {
        guard !new.isEmpty else { return }
        let (active, first) = lock.withLock { () -> (Bool, Bool) in
            heardAnything = true
            if capturing {
                samples += new
                defer { announced = true }
                return (true, !announced)
            }
            preroll = Array((preroll + new).suffix(Self.prerollCount))
            return (false, false)
        }
        guard active else { return }
        let rms = sqrt(new.reduce(0) { $0 + $1 * $1 } / Float(new.count))
        let level = max(0, min(1, (20 * log10(max(rms, 1e-6)) + 55) / 40))
        DispatchQueue.main.async { [onLevel, onListening] in
            MainActor.assumeIsolated { if first { onListening?() }; onLevel?(level) }
        }
    }
}

@MainActor enum Sounds {
    static let names: [String] = ((try? FileManager.default.contentsOfDirectory(atPath: "/System/Library/Sounds")) ?? [])
        .map { ($0 as NSString).deletingPathExtension }.sorted()

    static func play(_ name: String, volume: Double) {
        guard !name.isEmpty, volume > 0, let sound = NSSound(named: name)?.copy() as? NSSound else { return }
        sound.volume = Float(volume)
        sound.play()
    }
}
