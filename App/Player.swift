import AVFoundation
import Foundation
import HarmonyCore

/// Plays one clip at a time through Apple's built-in General MIDI piano and publishes the playhead
/// and the keys under it. Everything here runs on the main actor; the timer hops back onto it.
@MainActor
final class ClipPlayer: ObservableObject {
    enum Part: Hashable {
        case mine
        /// A coach version, identified by its chat message.
        case version(UUID)
    }
    struct Target: Hashable {
        let take: UUID
        let part: Part
    }

    @Published private(set) var target: Target?
    @Published private(set) var position: Double = 0
    @Published private(set) var isPlaying = false
    /// Keys pressed at the playhead (not pedal-sustained), for the on-screen keyboard.
    @Published private(set) var lit: Set<Int> = []
    @Published private(set) var audioProblem: String?

    private var clip: Clip?
    private var startPosition = 0.0
    private var startedAt = 0.0
    private var timer: Timer?
    private var sounding: [Int: Int] = [:]  // note index -> pitch
    private var engine: AVAudioEngine?
    private let sampler = AVAudioUnitSampler()
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    func position(of target: Target) -> Double { self.target == target ? position : 0 }
    func isPlaying(_ target: Target) -> Bool { self.target == target && isPlaying }

    func toggle(_ target: Target, clip: Clip) {
        isPlaying(target) ? pause() : play(target, clip: clip)
    }

    func play(_ target: Target, clip: Clip) {
        guard !clip.notes.isEmpty else { return }
        select(target, clip)
        if position >= clip.duration - 0.02 { position = 0 }
        prepareAudio()
        startPosition = position
        startedAt = now
        isPlaying = true
        timer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    func pause() {
        timer?.invalidate()
        timer = nil
        isPlaying = false
        silence()
    }

    func stop() {
        pause()
        target = nil
        clip = nil
        position = 0
        lit = []
    }

    /// Moves the playhead (dragging on the piano roll). Keeps playing if it was playing.
    func seek(_ target: Target, clip: Clip, to time: Double) {
        select(target, clip)
        position = min(max(0, time), clip.duration)
        startPosition = position
        startedAt = now
        silence()
        lit = clip.pitches(at: position)
        if isPlaying { tick() }
    }

    private func select(_ target: Target, _ clip: Clip) {
        guard self.target != target || self.clip != clip else { return }
        pause()
        self.target = target
        self.clip = clip
        position = 0
        lit = []
    }

    private func tick() {
        guard isPlaying, let clip else { return }
        position = startPosition + (now - startedAt)
        if position >= clip.duration {
            position = clip.duration
            pause()
            lit = []
            return
        }
        lit = clip.pitches(at: position)
        let wanted = Set(clip.active(at: position, sustain: true))
        for index in Set(sounding.keys).subtracting(wanted) {
            guard let pitch = sounding.removeValue(forKey: index) else { continue }
            if !sounding.values.contains(pitch) { sampler.stopNote(UInt8(pitch), onChannel: 0) }
        }
        for index in wanted.subtracting(sounding.keys).sorted() {
            let note = clip.notes[index]
            if sounding.values.contains(note.pitch) { sampler.stopNote(UInt8(note.pitch), onChannel: 0) }
            sounding[index] = note.pitch
            sampler.startNote(UInt8(note.pitch), withVelocity: UInt8(note.velocity), onChannel: 0)
        }
    }

    private func silence() {
        for pitch in Set(sounding.values) { sampler.stopNote(UInt8(pitch), onChannel: 0) }
        sounding.removeAll()
    }

    private func prepareAudio() {
        guard engine == nil else { return }
        let engine = AVAudioEngine()
        engine.attach(sampler)
        engine.connect(sampler, to: engine.mainMixerNode, format: nil)
        do {
            try engine.start()
            self.engine = engine
            // Apple's General MIDI bank ships with macOS; program 0 is the acoustic grand piano.
            let bank = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
            try sampler.loadSoundBankInstrument(at: bank, program: 0, bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB),
                                                bankLSB: UInt8(kAUSampler_DefaultBankLSB))
        } catch {
            audioProblem = "Piano sound unavailable: \(error.localizedDescription)"
        }
    }
}
