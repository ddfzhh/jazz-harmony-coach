import Foundation
import Combine
import HarmonyCore

/// One recorded take and its conversation with the coach.
struct PhraseRecord: Identifiable {
    let id = UUID()
    let number: Int
    /// The take exactly as played.
    let original: Clip
    let events: [ChordEvent]
    let candidates: [Suggestion]
    let context: String
    private let base: CoachRequest
    /// The tempo the app estimated from the onsets.
    let estimatedBPM: Double
    /// The tempo used for the grid. Changing it re-quantizes at once.
    var bpm: Double { didSet { quantized = Quantizer.quantize(original, bpm: bpm) } }
    /// Whether the coach gets the quantized take (and the app shows it by default).
    var quantizeOn = true
    /// Which version "Your take" shows and plays while quantizing is on.
    var showQuantized = true
    private(set) var quantized: QuantizedClip
    /// The conversation with the coach about this take. Empty until the take is sent.
    var thread: [ChatMessage] = []
    var status = ""
    var sending = false

    init(number: Int, original: Clip, events: [ChordEvent], candidates: [Suggestion], context: String,
         base: CoachRequest, estimatedBPM: Double) {
        self.number = number
        self.original = original
        self.events = events
        self.candidates = candidates
        self.context = context
        self.base = base
        self.estimatedBPM = estimatedBPM
        bpm = estimatedBPM
        quantized = Quantizer.quantize(original, bpm: estimatedBPM)
    }

    var isQuantizedShown: Bool { quantizeOn && showQuantized }
    /// What "Your take" shows, plays and lights up on the keyboard.
    var clip: Clip { isQuantizedShown ? quantized.clip : original }
    /// Grid point 0 in the shown clip's time.
    var gridOrigin: Double { isQuantizedShown ? 0 : quantized.origin }
    /// What the coach receives.
    var sentClip: Clip { quantizeOn ? quantized.clip : original }
    var tempo: TempoSetting { TempoSetting(bpm: bpm, quantized: quantizeOn) }
    var request: CoachRequest {
        base.with(recording: sentClip,
                  detectedChords: quantizeOn ? Quantizer.snap(events, bpm: bpm, origin: quantized.origin) : events,
                  tempo: tempo)
    }
    /// The tempo and quantizing can't change once the coach has seen the take.
    var tempoLocked: Bool { !thread.isEmpty || sending }
    var latestVersion: CoachSuggestion? { thread.last { $0.suggestion != nil }?.suggestion }

    var summary: String {
        events.isEmpty ? "\(original.notes.count) notes" : events.map(\.symbol).joined(separator: " → ")
    }
}

/// Sends a take and its conversation to the coach; replaced by a fake in tests.
typealias CoachService = (CoachRequest, [ChatMessage]) async throws -> CoachReply

@MainActor
final class Session: ObservableObject {
    @Published private(set) var held = Set<Int>()
    @Published private(set) var live: Chord?
    @Published private(set) var records: [PhraseRecord] = []
    @Published var selected: UUID?
    @Published private(set) var tune: Tune?
    @Published private(set) var key: Int?
    @Published private(set) var position = 0
    @Published private(set) var demoPlaying = false
    @Published private(set) var chartError: String?
    @Published private(set) var recordingSince: Date?
    @Published private(set) var pedalDown = false
    /// Asks the take view to scroll to a chat message (screenshot aid).
    @Published var scrollTarget: String?
    let tunes: [Tune]
    let player = ClipPlayer()
    private let settings: ProviderSettings?
    private let service: CoachService?
    lazy var input = InputController(onNote: { [weak self] pitch, down, velocity in
        self?.receive(pitch, down: down, velocity: velocity)
    }, onPedal: { [weak self] down in
        self?.pedal(down)
    }, onSpace: { [weak self] in
        self?.toggleRecording()
    })

    private var physical = Set<Int>()
    private var simulated = Set<Int>()
    private var recorder = Recorder()
    private var events: [ChordEvent] = []
    private var sounding: (chord: Chord, notes: [Int], time: Double)?
    private var began: Double?
    private var startingPosition = 0
    private var onset: Double?
    private var advanceOnAttack = false
    private var settle, demo: Task<Void, Never>?
    private var sends: [UUID: Task<Void, Never>] = [:]
    private var count = 0

    init(settings: ProviderSettings?, service: CoachService? = nil) {
        self.settings = settings
        self.service = service
        do {
            guard let url = Bundle.main.url(forResource: "Tunes", withExtension: "json") else {
                throw CocoaError(.fileNoSuchFile)
            }
            tunes = try JSONDecoder().decode([Tune].self, from: Data(contentsOf: url))
        } catch {
            tunes = []
            chartError = "Couldn’t load the practice charts."
        }
    }

    var isRecording: Bool { recordingSince != nil }
    var canSend: Bool { service != nil || settings?.hasKey == true }
    var bars: [[String]] { tune?.changes(in: key ?? tune?.tonic ?? 0) ?? [] }
    var changes: [String] { bars.flatMap { $0 } }
    var expected: String? { changes.indices.contains(position) ? changes[position] : nil }
    var record: PhraseRecord? { records.first { $0.id == selected } }
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    func choose(_ value: Tune?) {
        finishContext()
        tune = value
        if let value { key = value.tonic }
        position = 0
    }

    func transpose(_ pitch: Int?) {
        finishContext()
        key = pitch
    }

    func move(_ index: Int) {
        guard !changes.isEmpty else { return }
        finishContext()
        position = (index + changes.count) % changes.count
    }

    private func finishContext() {
        stopDemo()
        settle?.cancel()
        advanceOnAttack = false
    }

    // MARK: Recording

    func toggleRecording() {
        isRecording ? stopRecording() : startRecording()
    }

    func startRecording() {
        guard !isRecording else { return }
        player.pause()
        recorder = Recorder()
        events.removeAll()
        sounding = nil
        began = nil
        startingPosition = position
        recordingSince = Date()
        let time = now
        if !held.isEmpty { began = time }
        for pitch in held.sorted() { recorder.noteOn(pitch, velocity: 64, at: time) }
        if pedalDown { recorder.pedal(true, at: time) }
    }

    func stopRecording() {
        guard isRecording else { return }
        let time = now
        recognize(at: time)
        closeChord(at: time)
        let taken = events
        let clip = recorder.finish(at: time, chords: taken.map { ChordMark(symbol: $0.symbol, start: $0.start) })
        recordingSince = nil
        events.removeAll()
        began = nil
        guard !clip.notes.isEmpty else { return }
        addTake(clip: clip, events: taken)
    }

    /// Adds a finished take: estimates its tempo and quantizes it to eighth notes at that tempo.
    private func addTake(clip: Clip, events taken: [ChordEvent]) {
        let next = changes.isEmpty ? nil : changes[(position + 1) % changes.count]
        let candidates = Harmony.suggestions(for: taken, key: key, next: next)
        count += 1
        let keyName = key.map(Harmony.noteName)
        let estimate = (Quantizer.estimateTempo(clip).bpm * 2).rounded() / 2
        let request = CoachRequest(tune: tune?.title, key: keyName, changes: bars, startingChange: startingPosition,
                                   recording: clip, detectedChords: taken, ruleIdeas: candidates)
        let take = PhraseRecord(number: count, original: clip, events: taken, candidates: candidates,
                                context: [tune?.title, keyName].compactMap { $0 }.joined(separator: " · "),
                                base: request, estimatedBPM: estimate)
        records.insert(take, at: 0)
        selected = take.id
    }

    func setBPM(_ id: UUID, _ value: Double) {
        guard value.isFinite else { return }
        update(id) { guard !$0.tempoLocked else { return }; $0.bpm = min(max(value, Quantizer.manualRange.lowerBound), Quantizer.manualRange.upperBound) }
    }

    func setQuantize(_ id: UUID, _ on: Bool) {
        update(id) { guard !$0.tempoLocked else { return }; $0.quantizeOn = on }
    }

    func setShowQuantized(_ id: UUID, _ on: Bool) {
        update(id) { $0.showQuantized = on }
    }

    /// Screenshot hook: a loosely played ii-V-I take, as if just recorded.
    func loadJitteredSample() {
        let clip = Clip.sampleJittered()
        addTake(clip: clip, events: Clip.sampleJitteredChords(of: clip))
    }

    // MARK: Input

    func receive(_ note: Int, down: Bool, velocity: Int = 90, fromDemo: Bool = false) {
        let before = held
        if fromDemo {
            if down { simulated.insert(note) } else { simulated.remove(note) }
        } else {
            if down { physical.insert(note) } else { physical.remove(note) }
        }
        let after = physical.union(simulated)
        guard before != after else { return }
        let time = now
        if isRecording {
            if down { recorder.noteOn(note, velocity: velocity, at: time) } else { recorder.noteOff(note, at: time) }
        }
        if down {
            if began == nil { began = time }
            if onset == nil { onset = time }
        } else if onset != nil {
            recognize(at: time)
        }
        held = after
        if down {
            settle?.cancel()
            settle = Task {
                do { try await Task.sleep(for: .milliseconds(85)) } catch { return }
                recognize(at: now)
            }
        } else if sounding?.notes.contains(note) == true {
            closeChord(at: time)
        }
        live = Harmony.detect(held.sorted(), expected: expected, key: key)
    }

    func pedal(_ down: Bool) {
        guard pedalDown != down else { return }
        pedalDown = down
        if isRecording { recorder.pedal(down, at: now) }
    }

    private func recognize(at time: Double) {
        guard let attack = onset else { return }
        onset = nil
        let nextPosition = advanceOnAttack && !changes.isEmpty ? (position + 1) % changes.count : position
        let target = changes.indices.contains(nextPosition) ? changes[nextPosition] : nil
        let notes = held.sorted()
        guard let chord = Harmony.detect(notes, expected: target, key: key) else { return }
        closeChord(at: attack)
        position = nextPosition
        if events.isEmpty { startingPosition = position }
        advanceOnAttack = true
        live = chord
        sounding = (chord, notes, attack)
    }

    private func closeChord(at time: Double) {
        defer { sounding = nil }
        guard isRecording, let sounding, let began else { return }
        events.append(ChordEvent(symbol: sounding.chord.symbol, voicing: sounding.notes,
                                 start: max(0, sounding.time - began), duration: max(0, time - sounding.time)))
    }

    // MARK: Coach

    /// Starts a take's conversation: sends the take with the student's first message (or a default ask).
    func send(_ id: UUID, text: String? = nil) {
        say(id, text ?? CoachChat.defaultAsk)
    }

    /// Adds a typed message to the take's conversation and asks the coach. The first message carries the take.
    func say(_ id: UUID, _ text: String) {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, let record = records.first(where: { $0.id == id }), !record.sending else { return }
        guard canSend else {
            update(id) { $0.status = "Add an OpenRouter key in Settings first." }
            return
        }
        update(id) { $0.thread.append(ChatMessage(role: .user, text: message)) }
        ask(id)
    }

    /// Repeats the last request after a failure, without adding a new student message.
    func retry(_ id: UUID) {
        guard let record = records.first(where: { $0.id == id }), !record.sending, record.thread.last?.role == .user else { return }
        ask(id)
    }

    private func ask(_ id: UUID) {
        guard let record = records.first(where: { $0.id == id }) else { return }
        let request = record.request
        let thread = record.thread
        update(id) { $0.sending = true; $0.status = "" }
        sends[id] = Task {
            defer { sends[id] = nil }
            do {
                let reply: CoachReply
                if let service {
                    reply = try await service(request, thread)
                } else if let settings {
                    reply = try await settings.chat(request, thread: thread)
                } else {
                    throw OpenRouterError.missingKey
                }
                let message = CoachChat.message(for: reply.suggestion, after: thread)
                update(id) { $0.thread.append(message); $0.status = ""; $0.sending = false }
                if selected == id, let version = message.suggestion {
                    player.play(.init(take: id, part: .version(message.id)), clip: version.clip)
                }
            } catch is CancellationError {
                update(id) { $0.sending = false }
            } catch {
                update(id) { $0.sending = false; $0.status = error.localizedDescription }
            }
        }
    }

    /// Screenshot hook: give the selected take a short example conversation with two playable versions.
    func showSampleChat() {
        guard let id = selected ?? records.first?.id else { return }
        let first = CoachChat.message(for: CoachSuggestion.sample, after: [])
        let second = CoachChat.message(for: CoachSuggestion.sampleBluesy, after: [first])
        update(id) {
            $0.thread = [ChatMessage(role: .user, text: CoachChat.defaultAsk), first,
                         ChatMessage(role: .user, text: "Make it more bluesy, and slower with a simpler left hand."), second]
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.scrollTarget = "clip-\(first.id)" }
        if let version = second.suggestion {
            player.seek(.init(take: id, part: .version(second.id)), clip: version.clip, to: version.clip.duration * 0.45)
        }
    }

    private func update(_ id: UUID, _ edit: (inout PhraseRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        edit(&records[index])
    }

    // MARK: Demo

    /// Records a Dm7 → G7 → Cmaj7 take, as if played on the keyboard.
    func toggleDemo() {
        if demoPlaying { stopDemo(); return }
        choose(tunes.first { $0.id == "ii-v-i" })
        transpose(0)
        if isRecording { stopRecording() }
        startRecording()
        demoPlaying = true
        demo = Task {
            for voicing in [[50, 57, 60, 65], [55, 59, 62, 65], [48, 55, 59, 64]] {
                for pitch in voicing { receive(pitch, down: true, velocity: 84, fromDemo: true) }
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                for pitch in voicing { receive(pitch, down: false, fromDemo: true) }
                do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            }
            demoPlaying = false
            stopRecording()
        }
    }

    private func stopDemo() {
        demo?.cancel()
        for note in Array(simulated) { receive(note, down: false, fromDemo: true) }
        if demoPlaying {
            demoPlaying = false
            stopRecording()
        }
    }
}
