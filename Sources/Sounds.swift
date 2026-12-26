import AVFoundation

/// Plays Tomighty's sounds: crank (wind), crank reversed (rewind), looping tic-tac and desk bell.
@MainActor
final class SoundEngine {
    private let engine = AVAudioEngine()
    private let fx = AVAudioPlayerNode()
    private let ticker = AVAudioPlayerNode()
    private let bell = AVAudioPlayerNode()
    private var wind: AVAudioPCMBuffer?
    private var rewind: AVAudioPCMBuffer?
    private var tictac: AVAudioPCMBuffer?
    private var ring: AVAudioPCMBuffer?
    private var fxGeneration = 0
    private var tickGeneration = 0

    init() {
        wind = Self.load("crank")
        rewind = wind.flatMap(Self.reversed)
        tictac = Self.load("tictac")
        ring = Self.load("deskbell")

        // Each file has its own sample rate; the main mixer resamples.
        for (node, buf) in [(fx, wind), (ticker, tictac), (bell, ring)] {
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: buf?.format)
        }
        ticker.volume = 0.6

        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                               object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.startEngine() }
        }
        startEngine()
    }

    private static func load(_ name: String) -> AVAudioPCMBuffer? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "wav"),
              let file = try? AVAudioFile(forReading: url),
              let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                         frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buf)) != nil else { return nil }
        return buf
    }

    private static func reversed(_ src: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let out = AVAudioPCMBuffer(pcmFormat: src.format, frameCapacity: src.frameLength),
              let a = src.floatChannelData, let b = out.floatChannelData else { return nil }
        let n = Int(src.frameLength)
        out.frameLength = src.frameLength
        for ch in 0..<Int(src.format.channelCount) {
            for i in 0..<n { b[ch][i] = a[ch][n - 1 - i] }
        }
        return out
    }

    private func startEngine() {
        guard !engine.isRunning else { return }
        try? engine.start()
    }

    /// Plays wind/rewind/ring. A new immediate sound cancels pending delayed ones.
    func play(_ kind: SoundKind, after delay: TimeInterval = 0) {
        if delay <= 0 {
            fxGeneration += 1
            playNow(kind)
            return
        }
        let gen = fxGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.fxGeneration == gen else { return }
                self.playNow(kind)
            }
        }
    }

    private func playNow(_ kind: SoundKind) {
        startEngine()
        let (node, buf): (AVAudioPlayerNode, AVAudioPCMBuffer?) = switch kind {
        case .wind: (fx, wind)
        case .rewind: (fx, rewind)
        case .ring: (bell, ring)
        }
        guard let buf else { return }
        node.stop()
        node.scheduleBuffer(buf, at: nil, options: [])
        node.play()
    }

    /// Loops tictac.wav continuously, like Tomighty.
    func startTicking(after delay: TimeInterval = 0) {
        tickGeneration += 1
        let gen = tickGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.tickGeneration == gen, let buf = self.tictac else { return }
                self.startEngine()
                self.ticker.stop()
                self.ticker.scheduleBuffer(buf, at: nil, options: .loops)
                self.ticker.play()
            }
        }
    }

    func stopTicking() {
        tickGeneration += 1
        ticker.stop()
    }
}
