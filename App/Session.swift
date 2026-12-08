import Foundation
import Combine
import HarmonyCore

/// One recorded take and, once sent, the coach's version of it.
struct PhraseRecord: Identifiable {
    let id = UUID()
    let number: Int
    let clip: Clip
    let events: [ChordEvent]
    let candidates: [Suggestion]
    let context: String
    let request: CoachRequest
    var coach: CoachSuggestion?
    var status = ""
    var sending = false

    var summary: String {
        events.isEmpty ? "\(clip.notes.count) notes" : events.map(\.symbol).joined(separator: " → ")
    }
}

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
    let tunes: [Tune]
    let player = ClipPlayer()
    private let settings: ProviderSettings?
    lazy var input = InputController(onNote: { [weak self] pitch, down, velocity in
        self?.receive(pitch, down: down, velocity: velocity)
    }, onPedal: { [weak self] down in
        self?.pedal(down)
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

    init(settings: ProviderSettings?) {
        self.settings = settings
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
    var canSend: Bool { settings?.hasKey == true }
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
        let next = changes.isEmpty ? nil : changes[(position + 1) % changes.count]
        let candidates = Harmony.suggestions(for: taken, key: key, next: next)
        count += 1
        let keyName = key.map(Harmony.noteName)
        let request = CoachRequest(tune: tune?.title, key: keyName, changes: bars, startingChange: startingPosition,
                                   recording: clip, detectedChords: taken, ruleIdeas: candidates)
        let take = PhraseRecord(number: count, clip: clip, events: taken, candidates: candidates,
                                context: [tune?.title, keyName].compactMap { $0 }.joined(separator: " · "), request: request)
        records.insert(take, at: 0)
        selected = take.id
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

    func send(_ id: UUID) {
        guard let index = records.firstIndex(where: { $0.id == id }), !records[index].sending else { return }
        guard let settings, settings.hasKey else {
            update(id) { $0.status = "Add an OpenRouter key in Settings first." }
            return
        }
        let request = records[index].request
        update(id) { $0.sending = true; $0.status = "Asking the coach…" }
        sends[id] = Task {
            defer { sends[id] = nil }
            do {
                let suggestion = try await settings.suggest(request)
                update(id) { $0.coach = suggestion; $0.status = ""; $0.sending = false }
                if selected == id { player.play(.init(take: id, part: .coach), clip: suggestion.clip) }
            } catch is CancellationError {
                update(id) { $0.sending = false; $0.status = "" }
            } catch {
                update(id) { $0.sending = false; $0.status = error.localizedDescription }
            }
        }
    }

    /// Screenshot hook: attach the bundled example answer to the selected take and park the playhead mid-clip.
    func showSampleCoaching() {
        guard let id = selected ?? records.first?.id else { return }
        let sample = CoachSuggestion.sample
        update(id) { $0.coach = sample }
        player.seek(.init(take: id, part: .coach), clip: sample.clip, to: sample.clip.duration * 0.4)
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
