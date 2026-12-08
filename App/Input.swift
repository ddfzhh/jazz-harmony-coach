import AppKit
import Combine
import CoreMIDI

private enum InputChange {
    case note(group: UInt8, channel: UInt8, pitch: UInt8, velocity: UInt8, down: Bool)
    case pedal(down: Bool)
    case silence(group: UInt8, channel: UInt8)
}

private func readInput(_ list: UnsafePointer<MIDIEventList>) -> [InputChange] {
    var changes: [InputChange] = []
    withUnsafeMutablePointer(to: &changes) { outputBuffer in
        MIDIEventListForEachEvent(list, { context, _, message in
            guard message.type == .channelVoice1, let context else { return }
            let voice = message.channelVoice1
            let output = context.assumingMemoryBound(to: [InputChange].self)
            switch voice.status {
            case .noteOn, .noteOff:
                output.pointee.append(.note(group: message.group, channel: voice.channel,
                                            pitch: voice.note.number, velocity: voice.note.velocity,
                                            down: voice.status == .noteOn && voice.note.velocity > 0))
            case .controlChange where voice.controlChange.index == 64:
                output.pointee.append(.pedal(down: voice.controlChange.data >= 64))
            case .controlChange where [120, 123].contains(voice.controlChange.index):
                output.pointee.append(.silence(group: message.group, channel: voice.channel))
            default:
                break
            }
        }, outputBuffer)
    }
    return changes
}

private struct NoteOwner: Hashable {
    let source: MIDIEndpointRef
    let group: UInt8
    let channel: UInt8
}

final class InputController: ObservableObject {
    @Published private(set) var sourceCount = 0
    @Published private(set) var status = "Waiting for MIDI"
    weak var keyboardWindow: NSWindow?

    private let onNote: (Int, Bool, Int) -> Void
    private let onPedal: (Bool) -> Void
    private let onSpace: () -> Void
    private var client: MIDIClientRef = 0
    private var port: MIDIPortRef = 0
    private var connected: Set<MIDIEndpointRef> = []
    private var notes: [NoteOwner: Set<Int>] = [:]
    private var monitor: Any?
    private var focusObserver: NSObjectProtocol?
    private var retry: DispatchWorkItem?
    private var attempts = 0
    private static let keyboardOwner = NoteOwner(source: 0, group: 0, channel: 0)
    private static let keyPitches: [UInt16: Int] = [
        0: 60, 13: 61, 1: 62, 14: 63, 2: 64, 3: 65, 17: 66,
        5: 67, 16: 68, 4: 69, 32: 70, 38: 71, 40: 72
    ]

    /// `onNote(pitch, down, velocity)`; `onPedal(down)` reports the sustain pedal (CC64).
    init(onNote: @escaping (Int, Bool, Int) -> Void, onPedal: @escaping (Bool) -> Void = { _ in },
         onSpace: @escaping () -> Void = {}) {
        self.onSpace = onSpace
        self.onNote = onNote
        self.onPedal = onPedal
    }

    func attachKeyboard(to window: NSWindow?) {
        if keyboardWindow !== window { release(Self.keyboardOwner) }
        keyboardWindow = window
    }

    func start() {
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
                self?.handleKey(event) == true ? nil : event
            }
            focusObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
            ) { [weak self] notification in
                guard let self, let window = notification.object as? NSWindow,
                      window === self.keyboardWindow else { return }
                self.release(Self.keyboardOwner)
            }
        }
        guard client == 0 else { return }
        let creation = MIDIClientCreateWithBlock("Jazz Harmony Coach" as CFString, &client) { [weak self] _ in
            DispatchQueue.main.async { self?.refreshSources() }
        }
        guard creation == noErr else {
            client = 0
            scheduleRetry("MIDI unavailable (\(creation))")
            return
        }
        let result = MIDIInputPortCreateWithProtocol(client, "Notes" as CFString, ._1_0, &port) {
            [weak self] list, context in
            guard let context else { return }
            let source = MIDIEndpointRef(UInt(bitPattern: context))
            let changes = readInput(list)
            guard !changes.isEmpty else { return }
            DispatchQueue.main.async { self?.receive(changes, from: source) }
        }
        guard result == noErr else {
            MIDIClientDispose(client)
            client = 0
            scheduleRetry("MIDI input unavailable (\(result))")
            return
        }
        attempts = 0
        refreshSources()
    }

    /// CoreMIDI sometimes refuses the first client right after launch (for example -304 while the
    /// MIDI server is still starting). Keep trying for a while instead of staying deaf all session.
    private func scheduleRetry(_ failure: String) {
        attempts += 1
        guard attempts <= 30 else { status = failure; return }
        status = "Connecting to MIDI…"
        retry?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.start() }
        retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    private func refreshSources() {
        guard port != 0 else { return }
        let available = Set((0..<MIDIGetNumberOfSources()).map(MIDIGetSource).filter { $0 != 0 })
        for source in connected.subtracting(available) {
            MIDIPortDisconnectSource(port, source)
            connected.remove(source)
            for owner in notes.keys.filter({ $0.source == source }) { release(owner) }
        }
        for source in available.subtracting(connected) {
            let context = UnsafeMutableRawPointer(bitPattern: UInt(source))
            if MIDIPortConnectSource(port, source, context) == noErr { connected.insert(source) }
        }
        sourceCount = connected.count
        if sourceCount != available.count {
            status = "\(sourceCount) of \(available.count) MIDI sources connected"
        } else {
            status = sourceCount == 0 ? "No MIDI device" : "\(sourceCount) MIDI source\(sourceCount == 1 ? "" : "s")"
        }
    }

    private func receive(_ changes: [InputChange], from source: MIDIEndpointRef) {
        guard connected.contains(source) else { return }
        for change in changes {
            switch change {
            case let .note(group, channel, pitch, velocity, down):
                set(Int(pitch), down: down, velocity: Int(velocity), owner: NoteOwner(source: source, group: group, channel: channel))
            case let .pedal(down):
                onPedal(down)
            case let .silence(group, channel):
                release(NoteOwner(source: source, group: group, channel: channel))
            }
        }
    }

    /// Computer keys only act while the studio window is key and nothing is being typed (the chat box,
    /// a Settings field or a sheet), so the Space bar and the note keys never fire while typing.
    private func acceptsComputerKey(_ event: NSEvent) -> Bool {
        guard let window = keyboardWindow, window.isKeyWindow, event.window === window,
              window.attachedSheet == nil, !(window.firstResponder is NSText),
              event.modifierFlags.intersection([.command, .control, .option, .function]).isEmpty
        else { return false }
        return true
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        if event.keyCode == 49 {  // Space: start or stop recording
            guard event.type == .keyDown, acceptsComputerKey(event) else { return false }
            if !event.isARepeat { onSpace() }
            return true
        }
        guard let pitch = Self.keyPitches[event.keyCode] else { return false }
        if event.type == .keyUp {
            guard notes[Self.keyboardOwner]?.contains(pitch) == true else { return false }
            set(pitch, down: false, owner: Self.keyboardOwner)
            return true
        }
        guard acceptsComputerKey(event) else { return false }
        if !event.isARepeat { set(pitch, down: true, velocity: 90, owner: Self.keyboardOwner) }
        return true
    }

    private func set(_ pitch: Int, down: Bool, velocity: Int = 0, owner: NoteOwner) {
        if down {
            let alreadyHeld = notes.values.contains { $0.contains(pitch) }
            notes[owner, default: []].insert(pitch)
            if !alreadyHeld { onNote(pitch, true, velocity) }
        } else if notes[owner]?.remove(pitch) != nil {
            if notes[owner]?.isEmpty == true { notes.removeValue(forKey: owner) }
            if !notes.values.contains(where: { $0.contains(pitch) }) { onNote(pitch, false, 0) }
        }
    }

    private func release(_ owner: NoteOwner) {
        for pitch in notes[owner] ?? [] { set(pitch, down: false, owner: owner) }
    }

    func stop() {
        retry?.cancel()
        retry = nil
        attempts = 0
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let focusObserver { NotificationCenter.default.removeObserver(focusObserver) }
        monitor = nil
        focusObserver = nil
        if port != 0 { MIDIPortDispose(port) }
        if client != 0 { MIDIClientDispose(client) }
        port = 0
        client = 0
        connected.removeAll()
        for owner in Array(notes.keys) { release(owner) }
        sourceCount = 0
        status = "MIDI stopped"
    }
}
