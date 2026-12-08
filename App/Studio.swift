import SwiftUI
import AppKit
import HarmonyCore

private let mint = Color(red: 0.59, green: 0.90, blue: 0.72)
private let amber = Color(red: 1, green: 0.77, blue: 0.48)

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
            Studio(session: session, settings: settings, input: session.input)
                .frame(minWidth: 920, minHeight: 630)
                .background(WindowReader { session.input.attachKeyboard(to: $0) })
                .onAppear { session.input.start(); WindowSnapshot.scheduleIfRequested(session: session) }
                .onDisappear { session.input.stop() }
        }
        .defaultSize(width: 1140, height: 740)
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

private struct Studio: View {
    @ObservedObject var session: Session
    @ObservedObject var settings: ProviderSettings
    @ObservedObject var input: InputController
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "pianokeys").font(.title2).foregroundStyle(mint)
                    .frame(width: 42, height: 42).background(mint.opacity(0.09), in: RoundedRectangle(cornerRadius: 11))
                Text("Jazz Harmony Coach").font(.system(size: 26, weight: .medium, design: .serif))
                Spacer()
                Text(input.status).font(.callout).foregroundStyle(.secondary)
                Button(action: session.toggleDemo) {
                    Label(session.demoPlaying ? "Stop demo" : "Play demo", systemImage: session.demoPlaying ? "stop.fill" : "play.fill")
                }.controlSize(.large)
                SettingsLink { Image(systemName: "slider.horizontal.3") }.help("Open Settings")
            }.padding(.horizontal, 24).padding(.vertical, 16)
            Divider()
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
            }.padding(.horizontal, 26).frame(height: 56)
            Divider()
            HStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack { Eyebrow("Live harmony"); Spacer(); Text("\(session.held.count) held").font(.caption.monospaced()).foregroundStyle(mint) }
                            Text(session.live?.symbol ?? (session.held.isEmpty ? "Ready to play" : "Listening…"))
                                .font(.system(size: 44, weight: .medium, design: .serif)).minimumScaleFactor(0.7)
                                .foregroundStyle(session.live == nil ? Color.white.opacity(0.76) : mint)
                            Text(session.held.isEmpty ? "Play a chord on your MIDI or computer keyboard." :
                                    session.held.sorted().map(noteLabel).joined(separator: "   ·   ") + (session.live?.isRootless == true ? "    /    rootless" : ""))
                                .font(.callout).foregroundStyle(.secondary)
                            Piano(held: session.held).frame(height: 110).padding(.top, 10)
                            Text("Computer keys    A S D F G H J K    ·    W E T Y U for black keys")
                                .font(.caption).foregroundStyle(.secondary)
                        }.padding(20).background(LinearGradient(colors: [Color(red: 0.12, green: 0.21, blue: 0.18), Color(red: 0.10, green: 0.14, blue: 0.13)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 14))
                        HStack { Eyebrow("Phrase history"); Spacer(); Text("\(session.records.count)").monospacedDigit().foregroundStyle(.secondary) }
                        if session.records.isEmpty {
                            Text("Pause for 1.5 seconds to save your phrase.").font(.callout).foregroundStyle(.secondary)
                        }
                        ForEach(session.records) { record in
                            Button { session.selected = record.id } label: {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(String(format: "%02d", record.number)).font(.caption.monospaced()).foregroundStyle(mint)
                                    Text(record.events.map(\.symbol).joined(separator: "   →   ")).lineLimit(2).font(.headline)
                                    Spacer()
                                    Text(record.context).font(.caption).foregroundStyle(.secondary)
                                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(.white.opacity(session.selected == record.id ? 0.08 : 0.025), in: RoundedRectangle(cornerRadius: 8))
                            }.buttonStyle(.plain)
                        }
                    }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Label("Coaching notes", systemImage: "waveform").font(.system(size: 23, weight: .medium, design: .serif)).foregroundStyle(amber)
                        if !settings.hasKey {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Rules-only coaching").font(.headline)
                                Text("Add an OpenRouter key in Settings for streamed feedback after each phrase.").font(.callout).foregroundStyle(.secondary)
                                SettingsLink { Text("Open Settings") }.buttonStyle(.link)
                            }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(amber.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                        }
                        if let record = session.record {
                            Eyebrow("Phrase \(record.number) · voicings")
                            ForEach(record.events.indices, id: \.self) { index in
                                let event = record.events[index]
                                HStack {
                                    Text(event.symbol).fontWeight(.semibold)
                                    Text(event.voicing.map(noteLabel).joined(separator: " ")).font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    Text(String(format: "%.2fs", event.start)).font(.caption.monospaced()).foregroundStyle(.secondary)
                                }
                            }
                            if !record.coaching.isEmpty || !record.status.isEmpty {
                                Divider()
                                Eyebrow("Coach")
                                if !record.coaching.isEmpty { Text(record.coaching).textSelection(.enabled) }
                                if !record.status.isEmpty { Text(record.status).font(.caption).foregroundStyle(.secondary) }
                            }
                            Divider()
                            Eyebrow("Try next")
                            ForEach(record.candidates.indices, id: \.self) { index in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(record.candidates[index].title).font(.headline)
                                    Text(record.candidates[index].detail).font(.callout).foregroundStyle(.secondary)
                                }
                            }
                        } else {
                            Divider()
                            Text("Your first phrase").font(.headline)
                            Text("Play a few chords, then pause. Your voicings and suggestions will appear here.").foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
                }.frame(minWidth: 300, idealWidth: 340, maxWidth: 360)
            }
        }.background(Color(red: 0.078, green: 0.089, blue: 0.086))
            .preferredColorScheme(.dark).tint(mint)
    }
}

private func noteLabel(_ midi: Int) -> String { Harmony.noteName(midi) + String(midi / 12 - 1) }

private struct Piano: View {
    let held: Set<Int>
    private func black(_ pitch: Int) -> Bool { [1, 3, 6, 8, 10].contains(pitch % 12) }
    var body: some View {
        let low = min(48, (held.min() ?? 48) / 12 * 12)
        let high = min(127, max(83, (held.max() ?? 83) / 12 * 12 + 11))
        let whites = (low...high).filter { !black($0) }
        GeometryReader { geo in
            let width = geo.size.width / CGFloat(whites.count)
            ZStack(alignment: .topLeading) {
                ForEach(Array(whites.enumerated()), id: \.element) { index, pitch in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(held.contains(pitch) ? mint : Color(white: 0.91))
                        .overlay(alignment: .bottom) {
                            if pitch % 12 == 0 { Text(noteLabel(pitch)).font(.system(size: 9, design: .monospaced)).foregroundStyle(.black.opacity(0.65)).padding(.bottom, 6) }
                        }
                        .frame(width: max(1, width - 1.4)).offset(x: width * CGFloat(index))
                }
                ForEach(Array(whites.enumerated()), id: \.element) { index, pitch in
                    if pitch < high && black(pitch + 1) {
                        RoundedRectangle(cornerRadius: 2.5)
                            .fill(held.contains(pitch + 1) ? amber : Color(white: 0.115))
                            .frame(width: width * 0.63, height: geo.size.height * 0.61)
                            .offset(x: width * (CGFloat(index) + 0.68))
                    }
                }
            }
        }.accessibilityElement(children: .ignore).accessibilityLabel("Held notes").accessibilityValue(held.sorted().map(noteLabel).joined(separator: ", "))
    }
}

/// Development aid: `JHC_SNAPSHOT=/path/out.png` renders the main window to a PNG after a few seconds
/// (`JHC_SNAPSHOT_DEMO=1` plays the demo first). The app draws its own window, so no screen-recording access is needed.
@MainActor
private enum WindowSnapshot {
    static func scheduleIfRequested(session: Session) {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["JHC_SNAPSHOT"], !path.isEmpty else { return }
        if env["JHC_SNAPSHOT_DEMO"] == "1" { session.toggleDemo() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            guard let view = NSApp.windows.first(where: { $0.isVisible && $0.title == "Jazz Harmony Coach" })?.contentView?.superview,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }
}
