import SwiftUI
import AppKit
import HarmonyCore

private let mint = Color(red: 0.59, green: 0.90, blue: 0.72)
private let amber = Color(red: 1, green: 0.77, blue: 0.48)
private let recordRed = Color(red: 0.86, green: 0.27, blue: 0.27)

@main
struct JazzHarmonyCoachApp: App {
    @StateObject private var settings: ProviderSettings
    @StateObject private var session: Session

    init() {
        let provider = ProviderSettings()
        _settings = StateObject(wrappedValue: provider)
        _session = StateObject(wrappedValue: Session(settings: provider))
    }

    var body: some Scene {
        Window("Jazz Harmony Coach", id: "studio") {
            Studio(session: session, settings: settings, input: session.input, player: session.player)
                .frame(minWidth: 1000, minHeight: 760)
                .background(WindowReader { session.input.attachKeyboard(to: $0) })
                .onAppear {
                    if !WindowSnapshot.isDemo { session.input.start() }
                    WindowSnapshot.scheduleIfRequested(session: session)
                }
                .onDisappear { session.input.stop() }
        }
        .defaultSize(width: 1320, height: 960)
        Settings { ProviderSettingsView(settings: settings) }
    }
}

private struct WindowReader: NSViewRepresentable {
    let attach: (NSWindow?) -> Void
    final class Reader: NSView {
        var attach: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); attach?(window) }
    }
    func makeNSView(context: Context) -> Reader {
        let view = Reader()
        view.attach = attach
        return view
    }
    func updateNSView(_ nsView: Reader, context: Context) {}
}

private struct Eyebrow: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased()).font(.system(size: 10, weight: .semibold, design: .monospaced))
            .tracking(1.2).foregroundStyle(.secondary)
    }
}

private func bpmText(_ bpm: Double) -> String {
    bpm == bpm.rounded() ? String(Int(bpm)) : String(format: "%.1f", bpm)
}

private func noteLabel(_ midi: Int) -> String { Harmony.pitchLabel(midi) }

private func clock(_ seconds: Double) -> String {
    let value = max(0, seconds)
    return String(format: "%d:%04.1f", Int(value) / 60, value.truncatingRemainder(dividingBy: 60))
}

private struct Studio: View {
    @ObservedObject var session: Session
    @ObservedObject var settings: ProviderSettings
    @ObservedObject var input: InputController
    @ObservedObject var player: ClipPlayer
    @State private var showRules = false
    @State private var draft = ""
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            practiceBar
            Divider()
            keyboardPanel
            Divider()
            HStack(spacing: 0) {
                takesList.frame(width: 270)
                Divider()
                detail
            }
        }
        .background(Color(red: 0.078, green: 0.089, blue: 0.086))
        .preferredColorScheme(.dark).tint(mint)
        .task {  // screenshot aid: JHC_SNAPSHOT_SETTINGS=1 opens Settings after a moment
            guard ProcessInfo.processInfo.environment["JHC_SNAPSHOT_SETTINGS"] == "1" else { return }
            try? await Task.sleep(for: .seconds(2))
            openSettings()
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "pianokeys").font(.title2).foregroundStyle(mint)
                .frame(width: 42, height: 42).background(mint.opacity(0.09), in: RoundedRectangle(cornerRadius: 11))
            Text("Jazz Harmony Coach").font(.system(size: 26, weight: .medium, design: .serif))
            Spacer()
            if session.pedalDown {
                Text("PEDAL").font(.caption.monospaced().weight(.semibold)).foregroundStyle(mint)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(mint.opacity(0.15), in: Capsule())
            }
            Text(input.status).font(.callout).foregroundStyle(.secondary)
            RecordButton(session: session)
            Button(action: session.toggleDemo) {
                Label(session.demoPlaying ? "Stop demo" : "Play demo", systemImage: session.demoPlaying ? "stop.fill" : "play.fill")
            }.controlSize(.large)
            SettingsLink { Image(systemName: "slider.horizontal.3") }.help("Open Settings")
        }.padding(.horizontal, 24).padding(.vertical, 14)
    }

    private var practiceBar: some View {
        HStack(spacing: 16) {
            Eyebrow("Practice")
            Picker("Chart", selection: Binding(get: { session.tune?.id ?? "" }, set: { id in
                session.choose(session.tunes.first { $0.id == id })
            })) {
                Text("Free play").tag("")
                ForEach(session.tunes) { Text($0.title).tag($0.id) }
            }.labelsHidden().fixedSize()
            Picker("Key", selection: Binding(get: { session.key ?? -1 }, set: { session.transpose($0 < 0 ? nil : $0) })) {
                if session.tune == nil { Text("Any").tag(-1) }
                ForEach(0..<12) { Text(Harmony.noteName($0)).tag($0) }
            }.fixedSize()
            Spacer()
            if let expected = session.expected {
                Button { session.move(session.position - 1) } label: { Image(systemName: "chevron.left") }
                Text("\(session.position + 1) / \(session.changes.count)   \(expected)").monospaced().foregroundStyle(mint)
                Button { session.move(session.position + 1) } label: { Image(systemName: "chevron.right") }
            } else if let error = session.chartError { Text(error).foregroundStyle(amber) }
        }.padding(.horizontal, 26).frame(height: 50)
    }

    private var keyColors: [Int: Color] {
        var colors: [Int: Color] = [:]
        let playback = player.target.map { $0.part == .mine } == true ? mint : amber
        for pitch in player.lit { colors[pitch] = playback }
        for pitch in session.held { colors[pitch] = mint }
        return colors
    }

    private var liveTitle: String {
        if let live = session.live { return live.symbol }
        if !session.held.isEmpty { return "Listening…" }
        return session.isRecording ? "Recording…" : "Ready to play"
    }

    private var heldText: String {
        if session.held.isEmpty {
            return session.isRecording ? "Every note, its timing, how hard you play and the pedal are being recorded."
                : "Press Record, play, then press Stop."
        }
        return session.held.sorted().map(noteLabel).joined(separator: "  ·  ") + (session.live?.isRootless == true ? "   /   rootless" : "")
    }

    private var keyboardPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(liveTitle).font(.system(size: 30, weight: .medium, design: .serif))
                    .foregroundStyle(session.live == nil ? Color.white.opacity(0.76) : mint)
                Text(heldText).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                LegendDot(color: mint, text: "You")
                LegendDot(color: amber, text: "Coach")
            }
            Piano(colors: keyColors).frame(height: 130)
            Text("88 keys, A0 to C8   ·   Computer keys A S D F G H J K and W E T Y U also play")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 22).padding(.vertical, 14)
        .background(LinearGradient(colors: [Color(red: 0.12, green: 0.21, blue: 0.18), Color(red: 0.10, green: 0.14, blue: 0.13)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private var takesList: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Eyebrow("Takes"); Spacer(); Text("\(session.records.count)").monospacedDigit().foregroundStyle(.secondary) }
            if session.records.isEmpty {
                Text("No takes yet. Press Record (or the Space bar), play, then press Stop.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(session.records) { record in
                        Button { session.selected = record.id } label: { TakeRow(record: record, selected: session.selected == record.id) }
                            .buttonStyle(.plain)
                    }
                }
            }
        }.padding(18)
    }

    private var detail: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if !settings.hasKey {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Coach not connected").font(.headline)
                                Text("Recording and playback work offline. Add an OpenRouter key in Settings to chat with the coach.")
                                    .font(.callout).foregroundStyle(.secondary)
                                SettingsLink { Text("Open Settings") }.buttonStyle(.link)
                            }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(amber.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                        }
                        if let problem = player.audioProblem { Text(problem).font(.callout).foregroundStyle(amber) }
                        if let record = session.record {
                            takeDetail(record)
                        } else {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Record a take").font(.system(size: 24, weight: .medium, design: .serif))
                                Text("1. Press Record (or the Space bar).\n2. Play anything: chords, a melody, a whole chorus. Every note, when you hit it, how hard, and the sustain pedal are captured.\n3. Press Stop, then Send to coach.\n4. Chat with the coach: ask for another version, a different feel, a simpler left hand. Each version plays back with its keys lit in orange.")
                                    .foregroundStyle(.secondary).lineSpacing(4)
                            }
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: session.record?.thread.count) { _, _ in scrollToEnd(proxy) }
                .onChange(of: session.record?.sending) { _, _ in scrollToEnd(proxy) }
                .onChange(of: session.selected) { _, _ in scrollToEnd(proxy) }
                .onChange(of: session.scrollTarget) { _, id in if let id { proxy.scrollTo(id, anchor: .top) } }
            }
            if let record = session.record {
                Divider()
                composer(record)
            }
        }
    }

    /// Waits a moment so new rows have their final size before scrolling to the end of the conversation.
    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
    }

    @ViewBuilder
    private func takeDetail(_ record: PhraseRecord) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(String(format: "Take %02d", record.number)).font(.system(size: 24, weight: .medium, design: .serif))
            Text(record.context).foregroundStyle(.secondary)
            Spacer()
            if record.thread.isEmpty {
                Button { session.send(record.id) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "paperplane.fill")
                        Text("Send to coach")
                    }.padding(.horizontal, 4)
                }
                .buttonStyle(.borderedProminent).tint(amber).foregroundStyle(.black).controlSize(.large)
                .disabled(!session.canSend)
            }
        }
        ClipCard(title: record.isQuantizedShown ? "Your take · quantized" : "Your take", color: mint,
                 target: .init(take: record.id, part: .mine), clip: record.clip, bpm: record.bpm, gridOrigin: record.gridOrigin,
                 controls: AnyView(TempoControls(record: record, session: session)), player: player)
        if record.thread.isEmpty && !record.sending {
            Text("Press Send to coach, or type a request below (for example “make it bluesy”). The coach answers with a version that plays back with its keys lit in orange. Then keep chatting for more versions.")
                .font(.callout).foregroundStyle(.secondary).padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(amber.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        }
        ForEach(record.thread) { message in
            ChatBubble(message: message, take: record.id, gridBPM: record.quantizeOn ? record.bpm : nil, player: player).id(message.id)
        }
        if record.sending {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("The coach is thinking…").foregroundStyle(.secondary)
            }.padding(.vertical, 4)
        }
        if !record.status.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(record.status).font(.callout).foregroundStyle(amber)
                if record.thread.last?.role == .user && !record.sending {
                    Button("Try again") { session.retry(record.id) }
                }
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(amber.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
        }
        if !record.candidates.isEmpty {
            DisclosureGroup(isExpanded: $showRules) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(record.candidates.indices, id: \.self) { index in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.candidates[index].title).font(.headline)
                            Text(record.candidates[index].detail).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }.padding(.top, 6)
            } label: { Eyebrow("Quick rule ideas (offline)") }
        }
    }

    private func composer(_ record: PhraseRecord) -> some View {
        let submit = {
            let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !record.sending, session.canSend else { return }
            draft = ""
            session.say(record.id, text)
        }
        return HStack(alignment: .bottom, spacing: 10) {
            ChatInput(text: $draft, placeholder: "Ask the coach: another version, bluesier, slower, simpler left hand…", onSubmit: submit)
                .frame(height: 54)
                .padding(6)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            Button(action: submit) {
                Image(systemName: "arrow.up").font(.headline).frame(width: 26, height: 26)
            }
            .buttonStyle(.borderedProminent).tint(amber).foregroundStyle(.black).clipShape(Circle())
            .disabled(record.sending || !session.canSend || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .help("Send (Return). Shift-Return adds a new line.")
        }.padding(.horizontal, 22).padding(.vertical, 12)
    }
}

/// Tempo, the Quantize switch, and the Original / Quantized view for "Your take".
private struct TempoControls: View {
    let record: PhraseRecord
    @ObservedObject var session: Session

    var body: some View {
        let bpm = Binding(get: { record.bpm }, set: { session.setBPM(record.id, $0) })
        HStack(spacing: 10) {
            Eyebrow("Tempo")
            TextField("BPM", value: bpm, format: .number.precision(.fractionLength(0...1)))
                .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 62)
                .accessibilityLabel("Tempo in beats per minute").disabled(record.tempoLocked)
            Stepper("Tempo", value: bpm, in: Quantizer.manualRange, step: 1).labelsHidden().disabled(record.tempoLocked)
            Text("BPM").foregroundStyle(.secondary)
            if record.bpm != record.estimatedBPM && !record.tempoLocked {
                Button("Use estimate \(bpmText(record.estimatedBPM))") { session.setBPM(record.id, record.estimatedBPM) }
                    .buttonStyle(.link).font(.caption)
            }
            Divider().frame(height: 16)
            Toggle("Quantize to eighths", isOn: Binding(get: { record.quantizeOn }, set: { session.setQuantize(record.id, $0) }))
                .toggleStyle(.switch).controlSize(.small).disabled(record.tempoLocked)
            if record.tempoLocked {
                Image(systemName: "lock.fill").foregroundStyle(.secondary).help("The coach already has this take, so its tempo and quantizing are locked.")
            }
            Spacer()
            Picker("View", selection: Binding(get: { record.showQuantized }, set: { session.setShowQuantized(record.id, $0) })) {
                Text("Original").tag(false)
                Text("Quantized").tag(true)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 190).disabled(!record.quantizeOn)
        }
    }
}

private struct ChatBubble: View {
    let message: ChatMessage
    let take: UUID
    let gridBPM: Double?
    @ObservedObject var player: ClipPlayer

    var body: some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 80)
                Text(message.text).textSelection(.enabled).padding(.horizontal, 12).padding(.vertical, 8)
                    .background(mint.opacity(0.16), in: RoundedRectangle(cornerRadius: 12))
            }
        case .assistant:
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "waveform").foregroundStyle(amber)
                    Eyebrow(message.version.map { "Coach · version \($0)" } ?? "Coach")
                }
                if !message.text.isEmpty { Text(message.text).textSelection(.enabled) }
                if let version = message.suggestion {
                    ClipCard(title: "Version \(message.version ?? 1)", color: amber,
                             target: .init(take: take, part: .version(message.id)), clip: version.clip, bpm: gridBPM, player: player)
                        .id("clip-\(message.id)")
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(amber.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

/// Multi-line chat box: Return sends, Shift-Return starts a new line. Typing here never triggers the
/// Space-bar record shortcut or the computer-keyboard notes, because the text view is the first responder.
private struct ChatInput: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onSubmit: () -> Void

    final class Field: NSTextView {
        var submit: () -> Void = {}
        override func keyDown(with event: NSEvent) {
            let isReturn = event.keyCode == 36 || event.keyCode == 76
            if isReturn, !hasMarkedText() {  // leave Return alone while composing Chinese or Japanese text
                if event.modifierFlags.contains(.shift) { insertNewlineIgnoringFieldEditor(nil) } else { submit() }
                return
            }
            super.keyDown(with: event)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ChatInput
        init(_ parent: ChatInput) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let view = Field()
        view.submit = onSubmit
        view.delegate = context.coordinator
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.font = .systemFont(ofSize: 14)
        view.textColor = .labelColor
        view.insertionPointColor = .labelColor
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.textContainerInset = NSSize(width: 2, height: 2)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        scroll.documentView = view
        let hint = NSTextField(labelWithString: placeholder)
        hint.textColor = .placeholderTextColor
        hint.font = .systemFont(ofSize: 14)
        hint.translatesAutoresizingMaskIntoConstraints = false
        hint.tag = 77
        view.addSubview(hint)
        NSLayoutConstraint.activate([hint.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 7),
                                     hint.topAnchor.constraint(equalTo: view.topAnchor, constant: 2)])
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? Field else { return }
        view.submit = onSubmit
        if view.string != text { view.string = text }
        view.viewWithTag(77)?.isHidden = !text.isEmpty
    }
}

private struct RecordButton: View {
    @ObservedObject var session: Session
    var body: some View {
        Button(action: session.toggleRecording) {
            HStack(spacing: 8) {
                Image(systemName: session.isRecording ? "stop.fill" : "record.circle")
                if let since = session.recordingSince {
                    TimelineView(.periodic(from: since, by: 0.1)) { context in
                        Text("Stop  " + clock(context.date.timeIntervalSince(since))).monospacedDigit()
                    }
                } else {
                    Text("Record")
                }
            }.padding(.horizontal, 6)
        }
        .buttonStyle(.borderedProminent).tint(recordRed).controlSize(.large)
        .help(session.isRecording ? "Stop recording (Space)" : "Start recording (Space)")
    }
}

private struct TakeRow: View {
    let record: PhraseRecord
    let selected: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(String(format: "TAKE %02d", record.number)).font(.caption.monospaced()).foregroundStyle(mint)
                Spacer()
                if record.latestVersion != nil { Image(systemName: "sparkles").foregroundStyle(amber).help("Coach answered") }
            }
            Text(record.summary).font(.headline).lineLimit(2)
            Text("\(record.clip.notes.count) notes · \(String(format: "%.1f s", record.clip.duration)) · \(bpmText(record.bpm)) BPM")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(selected ? 0.08 : 0.025), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct LegendDot: View {
    let color: Color
    let text: String
    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 12, height: 12)
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// One clip with a play/pause button and a piano roll you can drag to scrub.
private struct ClipCard: View {
    let title: String
    let color: Color
    let target: ClipPlayer.Target
    let clip: Clip
    var bpm: Double? = nil
    var gridOrigin: Double = 0
    var controls: AnyView? = nil
    @ObservedObject var player: ClipPlayer

    var body: some View {
        let position = player.position(of: target)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button { player.toggle(target, clip: clip) } label: {
                    Image(systemName: player.isPlaying(target) ? "pause.fill" : "play.fill").frame(width: 20)
                }
                .buttonStyle(.borderedProminent).tint(color).foregroundStyle(.black).controlSize(.large)
                .help(player.isPlaying(target) ? "Pause" : "Play")
                Text(title).font(.headline)
                Spacer()
                Text("\(clock(position)) / \(clock(clip.duration))").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            if let controls { controls }
            PianoRoll(clip: clip, position: position, color: color, bpm: bpm, gridOrigin: gridOrigin) { time in
                player.seek(target, clip: clip, to: time)
            }.frame(height: 92)
        }
        .onChange(of: clip) { _, _ in if player.target == target { player.stop() } }
        .padding(14).background(color.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(color.opacity(player.target == target ? 0.5 : 0.12)))
    }
}

/// Time runs left to right, pitch bottom to top. Chord names sit above the roll where each chord starts.
private struct PianoRoll: View {
    let clip: Clip
    let position: Double
    let color: Color
    var bpm: Double? = nil
    var gridOrigin: Double = 0
    let onScrub: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let duration = max(clip.duration, 0.5)
            Canvas { context, size in
                let band: CGFloat = 20
                let pitches = clip.notes.map(\.pitch)
                let low = (pitches.min() ?? 60) - 2, high = (pitches.max() ?? 72) + 2
                let rowHeight = (size.height - band) / CGFloat(high - low + 1)
                func x(_ time: Double) -> CGFloat { CGFloat(time / duration) * size.width }
                func y(_ pitch: Int) -> CGFloat { band + CGFloat(high - pitch) * rowHeight }
                context.fill(Path(CGRect(x: 0, y: band, width: size.width, height: size.height - band)), with: .color(.white.opacity(0.035)))
                for pitch in low...high where PianoRange.isBlack(pitch) {
                    context.fill(Path(CGRect(x: 0, y: y(pitch), width: size.width, height: rowHeight)), with: .color(.black.opacity(0.22)))
                }
                for pitch in low...high where pitch % 12 == 0 {
                    context.fill(Path(CGRect(x: 0, y: y(pitch) + rowHeight - 0.5, width: size.width, height: 0.5)), with: .color(.white.opacity(0.12)))
                    context.draw(Text(noteLabel(pitch)).font(.system(size: 8, design: .monospaced)).foregroundColor(.white.opacity(0.45)),
                                 at: CGPoint(x: 3, y: y(pitch) + rowHeight / 2), anchor: .leading)
                }
                if let bpm {  // faint grid: eighths, beats, and a brighter line at the start of every 4/4 bar
                    let eighth = 30 / bpm
                    var step = Int((-gridOrigin / eighth).rounded(.up))
                    while true {
                        let time = gridOrigin + Double(step) * eighth
                        if time > duration + 1e-6 { break }
                        if time >= -1e-6 {
                            let place = ((step % 8) + 8) % 8
                            let alpha = place == 0 ? 0.34 : (place % 2 == 0 ? 0.17 : 0.07)
                            context.fill(Path(CGRect(x: x(time), y: band, width: place == 0 ? 1.2 : 0.8, height: size.height - band)),
                                         with: .color(.white.opacity(alpha)))
                        }
                        step += 1
                    }
                }
                for span in clip.pedal {
                    context.fill(Path(CGRect(x: x(span.start), y: size.height - 3, width: max(1, x(span.end) - x(span.start)), height: 3)),
                                 with: .color(.white.opacity(0.3)))
                }
                for mark in clip.chords {
                    let cx = x(mark.start)
                    context.fill(Path(CGRect(x: cx, y: band - 4, width: 1, height: size.height - band + 4)), with: .color(color.opacity(0.25)))
                    context.draw(Text(mark.symbol).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundColor(color),
                                 at: CGPoint(x: cx + 4, y: 2), anchor: .topLeading)
                }
                for note in clip.notes {
                    let rect = CGRect(x: x(note.start), y: y(note.pitch) + 0.5,
                                      width: max(2, x(note.end) - x(note.start) - 1), height: max(2, rowHeight - 1))
                    let on = note.start <= position && position < note.end
                    let shade = on ? color : color.opacity(0.3 + 0.4 * Double(note.velocity) / 127)
                    context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(shade))
                    if on { context.stroke(Path(roundedRect: rect, cornerRadius: 2), with: .color(.white), lineWidth: 1) }
                }
                let head = min(max(x(position), 1), size.width - 1)
                context.fill(Path(CGRect(x: head - 1, y: band - 2, width: 2, height: size.height - band + 2)), with: .color(.white))
                context.fill(Path(ellipseIn: CGRect(x: head - 5, y: band - 8, width: 10, height: 10)), with: .color(.white))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                onScrub(Double(min(max(value.location.x / max(geo.size.width, 1), 0), 1)) * duration)
            })
            .help("Drag to move the playhead")
        }
    }
}

/// Full 88-key keyboard, A0 to C8. `colors` lights keys: green for you, orange for the coach.
private struct Piano: View {
    let colors: [Int: Color]
    var body: some View {
        let whites = PianoRange.whiteKeys
        GeometryReader { geo in
            let width = geo.size.width / CGFloat(whites.count)
            ZStack(alignment: .topLeading) {
                ForEach(Array(whites.enumerated()), id: \.element) { index, pitch in
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(colors[pitch] ?? Color(white: 0.91))
                        .overlay(alignment: .bottom) {
                            if colors[pitch] != nil || pitch % 12 == 0 {
                                Text(colors[pitch] != nil ? Harmony.noteName(pitch) : noteLabel(pitch))
                                    .font(.system(size: 8, weight: colors[pitch] != nil ? .bold : .regular, design: .monospaced))
                                    .foregroundStyle(.black.opacity(0.7)).fixedSize().padding(.bottom, 4)
                            }
                        }
                        .frame(width: max(1, width - 1)).offset(x: width * CGFloat(index))
                }
                ForEach(Array(whites.enumerated()), id: \.element) { index, pitch in
                    if pitch < PianoRange.high && PianoRange.isBlack(pitch + 1) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(colors[pitch + 1] ?? Color(white: 0.115))
                            .frame(width: width * 0.62, height: geo.size.height * 0.62)
                            .offset(x: width * (CGFloat(index) + 0.69))
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Piano, 88 keys")
        .accessibilityValue(colors.keys.sorted().map(noteLabel).joined(separator: ", "))
    }
}

/// Development aid. `JHC_SNAPSHOT_DEMO=1` records the demo take, attaches the bundled example coach answer
/// and parks the playhead mid-clip, with MIDI input off and the window at its default size so live playing
/// doesn't mix in. `JHC_SNAPSHOT=/path/out.png` also renders the window to a PNG after 6 s.
@MainActor
private enum WindowSnapshot {
    static var isQuantizeSample: Bool { ProcessInfo.processInfo.environment["JHC_SNAPSHOT_QUANTIZE"] == "1" }
    static var isDemo: Bool { ProcessInfo.processInfo.environment["JHC_SNAPSHOT_DEMO"] == "1" || isQuantizeSample }

    static func scheduleIfRequested(session: Session) {
        let env = ProcessInfo.processInfo.environment
        if isDemo {
            DispatchQueue.main.async {
                guard let window = NSApp.windows.first(where: { $0.title == "Jazz Harmony Coach" }) else { return }
                let screen = NSScreen.screens.max { $0.visibleFrame.height < $1.visibleFrame.height } ?? NSScreen.main
                let area = screen?.visibleFrame ?? window.frame
                let size = NSSize(width: min(1320, area.width), height: min(1180, area.height))
                window.setFrame(NSRect(x: area.minX + 40, y: area.maxY - size.height - 20, width: size.width, height: size.height), display: true)
            }
            if isQuantizeSample {
                session.loadJitteredSample()
                if env["JHC_SNAPSHOT_VIEW"] == "original", let id = session.selected { session.setShowQuantized(id, false) }
            } else {
                session.toggleDemo()
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { session.showSampleChat() }
            }
        }
        guard let path = env["JHC_SNAPSHOT"], !path.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            guard let view = NSApp.windows.first(where: { $0.isVisible && $0.title == "Jazz Harmony Coach" })?.contentView?.superview,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }
}
