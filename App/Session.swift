import Foundation
import Combine
import HarmonyCore

struct PhraseRecord: Identifiable {
    let id = UUID()
    let number: Int
    let events: [ChordEvent]
    let candidates: [Suggestion]
    let context: String
    var coaching = ""
    var status = ""
}

private struct CoachingRequest: Encodable {
    let tune: String?
    let key: String?
    let changes: [[String]]
    let startingChange: Int
    let events: [ChordEvent]
    let candidates: [Suggestion]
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
    let tunes: [Tune]
    private let settings: ProviderSettings?
    lazy var input = InputController { [weak self] pitch, down in
        self?.receive(pitch, down: down)
    }

    private var physical = Set<Int>()
    private var simulated = Set<Int>()
    private var events: [ChordEvent] = []
    private var sounding: (chord: Chord, notes: [Int], time: Double)?
    private var began: Double?
    private var startingPosition = 0
    private var onset: Double?
    private var advanceOnAttack = false
    private var settle, idle, demo: Task<Void, Never>?
    private var streams: [UUID: Task<Void, Never>] = [:]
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
        finish()
        advanceOnAttack = false
    }

    func receive(_ note: Int, down: Bool, fromDemo: Bool = false) {
        let before = held
        if fromDemo {
            if down { simulated.insert(note) } else { simulated.remove(note) }
        } else {
            if down { physical.insert(note) } else { physical.remove(note) }
        }
        let after = physical.union(simulated)
        guard before != after else { return }
        let time = now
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
        idle?.cancel()
        idle = Task {
            do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
            finish()
        }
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
        guard let sounding, let began else { return }
        events.append(ChordEvent(symbol: sounding.chord.symbol, voicing: sounding.notes,
                                 start: sounding.time - began, duration: max(0, time - sounding.time)))
        self.sounding = nil
    }

    private func finish() {
        settle?.cancel()
        idle?.cancel()
        recognize(at: now)
        closeChord(at: now)
        began = nil
        guard !events.isEmpty else { return }
        let next = changes.isEmpty ? nil : changes[(position + 1) % changes.count]
        let candidates = Harmony.suggestions(for: events, key: key, next: next)
        count += 1
        let keyName = key.map(Harmony.noteName)
        let phrase = PhraseRecord(number: count, events: events, candidates: candidates,
                                  context: [tune?.title, keyName].compactMap { $0 }.joined(separator: " · "))
        let payload = CoachingRequest(tune: tune?.title, key: keyName, changes: bars, startingChange: startingPosition,
                                      events: events, candidates: candidates)
        events.removeAll()
        records.insert(phrase, at: 0)
        selected = phrase.id
        guard let settings, settings.hasKey else { return }
        streams[phrase.id] = Task {
            defer { streams[phrase.id] = nil }
            update(phrase.id) { $0.status = "Listening back…" }
            do {
                let json = try JSONEncoder().encode(payload)
                try await settings.stream(phraseJSON: String(decoding: json, as: UTF8.self)) { delta in
                    self.update(phrase.id) { $0.coaching += delta }
                }
                update(phrase.id) { $0.status = "" }
            } catch {
                update(phrase.id) { $0.status = error.localizedDescription }
            }
        }
    }

    private func update(_ id: UUID, _ edit: (inout PhraseRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        edit(&records[index])
    }

    func toggleDemo() {
        if demoPlaying { stopDemo(); return }
        choose(tunes.first { $0.id == "ii-v-i" })
        transpose(0)
        demoPlaying = true
        demo = Task {
            for voicing in [[50, 57, 60, 65], [55, 59, 62, 65], [48, 55, 59, 64]] {
                for pitch in voicing { receive(pitch, down: true, fromDemo: true) }
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                for pitch in voicing { receive(pitch, down: false, fromDemo: true) }
                do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            }
            demoPlaying = false
        }
    }

    private func stopDemo() {
        demo?.cancel()
        for note in simulated { receive(note, down: false, fromDemo: true) }
        demoPlaying = false
    }
}
