import Foundation
import ScreenCaptureKit
import AVFoundation
import CoreMedia

// Drives Wiz bulbs from whatever audio the Mac itself is playing (system output,
// not the microphone) — captured via ScreenCaptureKit's audio-only stream so no
// virtual audio driver (BlackHole, Loopback, ...) needs to be installed. macOS will
// prompt for Screen & System Audio Recording permission the first time start() runs.
//
// Deliberately broadband, not bass-only: the target use case (game audio — gunshots,
// explosions, footsteps) has energy all over the spectrum, not just in the kick/bass
// range a music-focused analyzer would isolate. Brightness comes from a fast-attack/
// fast-decay envelope follower on overall RMS (jumps to full brightness the instant
// something loud happens, then falls back toward dark within a few hundred ms if
// nothing else does — a punchy flash, not a smoothed level meter), normalized against
// a short, adaptive "recent loudness ceiling" so it works whether the source is quiet
// dialogue or a loud firefight. Hue rotates on the same kind of transient (any sudden
// broadband jump), for color variety independent of the brightness flash.
final class MusicSyncService: NSObject, ObservableObject {
    @Published var isRunning = false
    @Published var statusMessage = ""
    @Published var sensitivity: Double {
        didSet { defaults.set(sensitivity, forKey: sensitivityKey) }
    }
    @Published var selectedIPs: Set<String> {
        didSet { defaults.set(Array(selectedIPs), forKey: selectedIPsKey) }
    }

    private let defaults = UserDefaults.standard
    private let sensitivityKey = "musicSyncSensitivity"
    private let selectedIPsKey = "musicSyncSelectedIPs"

    private var stream: SCStream?
    private let audioQueue = DispatchQueue(label: "com.wonnahome.musicSyncAudio")
    private var targetIPs: [String] = []

    // Per-bulb send throttle — SCStream delivers audio far faster than a Wiz bulb's
    // embedded chip should be asked to accept new UDP frames.
    private let minSendInterval: TimeInterval = 0.05
    private var lastSendTime: [String: Date] = [:]

    // Analysis state, touched only from the audio queue.
    private var recentPeak: Float = 0.05          // slow "recent loudness ceiling" for AGC
    private var shortTermAvg: Float = 0.02         // fast trailing average, for onset detection
    private var punchEnvelope: Float = 0           // fast-attack/fast-decay brightness driver
    private var hueOffset: Double = 0
    private var lastBeatTime: Date = .distantPast

    // Time constants (seconds) for the exponential follows above — expressed as time
    // constants rather than fixed per-chunk multipliers since SCStream's chunk size
    // (and therefore the real time each chunk spans) isn't guaranteed constant.
    private let peakTimeConstant: Float = 1.2
    private let punchDecayTimeConstant: Float = 0.09
    private let avgTimeConstant: Float = 0.3
    private let silenceFloor: Float = 0.003

    override init() {
        let storedSensitivity = UserDefaults.standard.double(forKey: "musicSyncSensitivity")
        self.sensitivity = storedSensitivity == 0 ? 1.0 : storedSensitivity
        let storedIPs = UserDefaults.standard.stringArray(forKey: "musicSyncSelectedIPs") ?? []
        self.selectedIPs = Set(storedIPs)
        super.init()
    }

    func toggleSelection(ip: String) {
        if selectedIPs.contains(ip) {
            selectedIPs.remove(ip)
        } else {
            selectedIPs.insert(ip)
        }
    }

    func start() {
        guard !isRunning else { return }
        let ips = Array(selectedIPs)
        guard !ips.isEmpty else {
            statusMessage = "Önce en az bir ampul seç"
            return
        }

        targetIPs = ips
        recentPeak = 0.05
        shortTermAvg = 0.02
        punchEnvelope = 0
        hueOffset = 0
        lastBeatTime = .distantPast
        lastSendTime = [:]
        statusMessage = "Başlatılıyor..."

        Task {
            do {
                let content = try await SCShareableContent.current
                guard let display = content.displays.first else {
                    await MainActor.run { self.statusMessage = "Ekran bulunamadı ❌" }
                    return
                }

                let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
                let config = SCStreamConfiguration()
                config.capturesAudio = true
                config.sampleRate = 48000
                config.channelCount = 2
                // We only need audio, but SCStream always captures some video internally —
                // shrink it to near-nothing instead of paying for real frames we'll discard.
                config.width = 2
                config.height = 2
                config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

                let newStream = SCStream(filter: filter, configuration: config, delegate: self)
                try newStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
                try await newStream.startCapture()

                self.stream = newStream
                await MainActor.run {
                    self.isRunning = true
                    self.statusMessage = "Müzik senkronu açık 🎶"
                }
            } catch {
                await MainActor.run {
                    self.statusMessage = "Başlatılamadı — Sistem Ayarları › Gizlilik ve Güvenlik › Ekran ve Sistem Sesi Kaydı'nı kontrol et (\(error.localizedDescription))"
                }
            }
        }
    }

    func stop() {
        guard let activeStream = stream else { return }
        stream = nil
        isRunning = false
        statusMessage = ""
        Task {
            try? await activeStream.stopCapture()
        }
    }

    // MARK: - Audio analysis (runs entirely on audioQueue)

    private func process(_ buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData else { return }
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return }
        let channelCount = max(1, Int(buffer.format.channelCount))
        let sampleRate = Float(buffer.format.sampleRate)

        var sumSq: Float = 0
        for frame in 0..<frameCount {
            var mixed: Float = 0
            for ch in 0..<channelCount {
                mixed += channelData[ch][frame]
            }
            sumSq += (mixed / Float(channelCount)) * (mixed / Float(channelCount))
        }
        let overallRMS = sqrt(sumSq / Float(frameCount))

        // Real elapsed time this chunk spans — used to make every exponential follower
        // below independent of SCStream's actual (not-guaranteed-constant) chunk size.
        let elapsed = Float(frameCount) / sampleRate

        // Adaptive ceiling: rises instantly to any new peak, otherwise decays with
        // peakTimeConstant — a few seconds, so it tracks "how loud things have been
        // lately" without permanently flattening dynamics after a single loud moment.
        let peakDecay = exp(-elapsed / peakTimeConstant)
        recentPeak = max(overallRMS, recentPeak * peakDecay)

        // True silence (nothing playing) should read as exactly dark, not some noisy
        // ratio of near-zero over near-zero.
        let rawLevel: Double = overallRMS < silenceFloor
            ? 0
            : Double(overallRMS / max(recentPeak, 0.001)) * sensitivity

        // Brightness driver: instant attack (jumps straight to the new level), fast
        // exponential decay — a flash that fades, not a smoothed level meter, so quiet
        // stretches actually go dark between hits instead of sitting at a mid glow.
        let punchDecay = exp(-elapsed / punchDecayTimeConstant)
        if rawLevel > Double(punchEnvelope) {
            punchEnvelope = Float(rawLevel)
        } else {
            punchEnvelope *= punchDecay
        }
        punchEnvelope = min(punchEnvelope, 1.5)

        // Onset detection for hue changes: any sudden jump over the recent trailing
        // average counts, not just bass — a gunshot or a kick drum both qualify.
        let now = Date()
        let onsetThreshold = shortTermAvg * Float(max(1.15, 1.6 / max(sensitivity, 0.3)))
        if overallRMS > onsetThreshold, overallRMS > silenceFloor * 2, now.timeIntervalSince(lastBeatTime) > 0.09 {
            lastBeatTime = now
            hueOffset = (hueOffset + 35 + Double.random(in: 0..<25)).truncatingRemainder(dividingBy: 360)
        }
        let avgDecay = exp(-elapsed / avgTimeConstant)
        shortTermAvg = shortTermAvg * avgDecay + overallRMS * (1 - avgDecay)

        // Gamma-shaped so quiet moments stay noticeably dim and only real peaks reach
        // full brightness, instead of a linear map that sits in the middle too often.
        let shaped = pow(Double(min(punchEnvelope, 1)), 1.6)
        let dimming = Int(min(100, max(2, 2 + shaped * 98)))
        let (r, g, b) = MusicSyncService.hsvToRGB(hue: hueOffset, saturation: 0.85, value: 1.0)

        for ip in targetIPs {
            if now.timeIntervalSince(lastSendTime[ip] ?? .distantPast) >= minSendInterval {
                lastSendTime[ip] = now
                WizService.setColorFast(ip: ip, red: r, green: g, blue: b, dimming: dimming)
            }
        }
    }

    private static func hsvToRGB(hue: Double, saturation: Double, value: Double) -> (r: Int, g: Int, b: Int) {
        let h = hue.truncatingRemainder(dividingBy: 360) / 60
        let c = value * saturation
        let x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
        let m = value - c
        let components: (Double, Double, Double)
        switch Int(h) {
        case 0: components = (c, x, 0)
        case 1: components = (x, c, 0)
        case 2: components = (0, c, x)
        case 3: components = (0, x, c)
        case 4: components = (x, 0, c)
        default: components = (c, 0, x)
        }
        return (
            Int(((components.0 + m) * 255).rounded()),
            Int(((components.1 + m) * 255).rounded()),
            Int(((components.2 + m) * 255).rounded())
        )
    }

    private static func pcmBuffer(from sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        // Must mirror the sample buffer's actual layout (SCStream delivers interleaved
        // audio) via the CMFormatDescription-based initializer — standardFormat(...)
        // always builds a non-interleaved format, which mismatches the real buffer list
        // and made withAudioBufferList below throw on every single frame.
        guard let formatDescription = sampleBuffer.formatDescription else {
            return nil
        }
        let format = AVAudioFormat(cmAudioFormatDescription: formatDescription)

        var pcm: AVAudioPCMBuffer?
        try? sampleBuffer.withAudioBufferList { audioBufferList, _ in
            pcm = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: audioBufferList.unsafePointer)
        }
        return pcm
    }
}

extension MusicSyncService: SCStreamOutput, SCStreamDelegate {
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of outputType: SCStreamOutputType) {
        guard outputType == .audio, sampleBuffer.isValid else { return }
        guard let pcm = MusicSyncService.pcmBuffer(from: sampleBuffer) else { return }
        process(pcm)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async {
            self.isRunning = false
            self.statusMessage = "Yayın durdu: \(error.localizedDescription)"
            self.stream = nil
        }
    }
}
