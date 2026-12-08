# Jazz Harmony Coach

Press **Record**, play, press **Stop**, then **Send to coach**. The coach answers with its own version of the passage, which the app plays with a piano sound while the keys light up on a full 88-key keyboard. Chord names sit above each piano roll as small labels. Then keep chatting about that take: ask for another version, a bluesier feel, a slower or simpler left hand. Each answer with notes becomes a new version clip you can play, scrub and compare.

## Start playing

1. On a Mac running macOS 14 or later, open **Jazz Harmony Coach.xcodeproj** in Xcode. If Xcode asks to finish its first-launch setup, let it finish.
2. Choose **Jazz Harmony Coach** and **My Mac** at the top of Xcode. Click the triangular **Run** button. The project uses local signing.
3. Plug in your MIDI keyboard. The top of the window shows how many MIDI sources are connected. Play with your keyboard’s own sound or your usual instrument software.
4. To try it with just your Mac, click **Play demo** for a Dm7 → G7 → Cmaj7 phrase. Or hold **A S D F G H J K** for the white keys from middle C to the next C. **W E T Y U** play the black keys. Keep the practice window active.
5. Press **Record** (or the Space bar), play, and press **Stop**. The take keeps every note with its timing and velocity, plus the sustain pedal. Each take has a piano roll: press play, or drag on it to move the playhead, and watch the keys light up (green for you, orange for the coach). Takes last for the current session.

## Practice a tune

Choose **ii–V–I**, then pick a key. Each recognized attack moves the chart forward one change at your pace. The arrows let you start on a particular change. In **Free play**, choose **Any** for a reading based only on the notes, or select a key to help identify rootless dominant voicings.

For example, B–D–F–A reads as Bm7b5 in free play. On a G7 change the same notes read as G9, with B as the third and A as the ninth.

## Steady the timing before the coach hears it

When you press **Stop**, the app estimates the take's tempo from your note onsets (it tries 50–200 BPM and checks how well your notes sit on an eighth-note grid), then snaps every note to the nearest eighth note at that tempo. Notes struck together stay together, no note is shorter than an eighth, and the pedal snaps too. Velocities are kept.

Above "Your take" you can change the **Tempo** (type a number or use the stepper), switch **Quantize to eighths** off, or flip between **Original** and **Quantized** to see and hear the difference. Faint lines on the piano roll mark eighths, beats and bars. The quantized take is what the coach receives: notes in seconds and in beats, the BPM, and a note telling the coach to stay on the same tempo and eighth-note grid. If a reply is slightly off the grid, the app moves it onto the grid instead of rejecting it. The tempo is locked once the coach has seen the take.

## Add model coaching

You need an OpenRouter API key. If you don't have one, create it at https://openrouter.ai/keys. There are two ways to give it to the app:

1. **In the app:** open **Jazz Harmony Coach → Settings** (⌘,), paste the key, and click **Save key**. The app stores it in macOS Keychain.
2. **Environment variable:** in Terminal, run `export OPENROUTER_API_KEY=your-key-here`, then start the app from that same Terminal window by running `".build/DerivedData/Build/Products/Debug/Jazz Harmony Coach.app/Contents/MacOS/Jazz Harmony Coach"`. An app opened from Finder, the Dock or Xcode's Run button can't see a variable set in Terminal, so for those use the Settings key field.

The environment variable wins over the saved key. Settings shows which one is in use. If neither is set, the app keeps working with rules-only coaching and tells you where to create a key.

In Settings you can also pick the coaching model: **GLM 5.4** (`z-ai/glm-5.4`), **DeepSeek V4 Pro** (`deepseek/deepseek-v4-pro-0813`), **Kimi K3.1 Pro** (`moonshotai/kimi-k3.1-pro`), **Claude Opus 5.5** (`anthropic/claude-opus-5.5`, the default), **Gemini 4 Neon** (`google/gemini-4-neon`), **GPT-6.2 Astra** (`openai/gpt-6.2-astra`), or any custom OpenRouter model slug from https://openrouter.ai/models. A saved choice that no longer exists moves to Opus 5.5.

Settings also shows the coach's system prompt in an editable box. Edit the teaching and style text freely; your edit is saved and used for every request, and **Reset to default** brings the original back. The required JSON reply format is added after your text by the app, so editing can't break playback.

Nothing goes to OpenRouter until you press **Send to coach**. The app then starts the take's conversation: it sends the take (notes, timing, velocity, pedal, detected chords, chart, key and rule ideas) and asks for a JSON answer: short advice, chord names and a timed note sequence. The app checks every note is playable before showing it, and plays the coach's version straight away.

## Check the OpenRouter connection

From Terminal in this folder, send one jazz-coaching request (a Dm7 → G7 → Cmaj7 phrase) and print the answer:

```sh
make openrouter-check
```

It uses `anthropic/claude-opus-5.5` by default. To try another model, run `make openrouter-check MODEL=openai/gpt-6.2-astra`. The check uses the same key order as the app: `OPENROUTER_API_KEY` first, then the key saved in Settings. If no key is found, it tells you to create one at https://openrouter.ai/keys. It also explains the common errors in plain words: an invalid key, no credits, rate limits, an unknown model, and no internet.

To check the full record-to-suggestion path, `make suggest-check` sends an unevenly played Dm7 → G7 → Cmaj7 take, tidied the way the app does it, and prints how many notes the coach's version has (default model `anthropic/claude-opus-5.5`, or pass `MODEL=`; add `FOLLOWUP='make it bluesier'` to also test a chat follow-up). If a model rejects structured output, the app repeats the request without it and relies on the prompt.

## Charts and tests

The bundled practice changes live in `Resources/Tunes.json`. Each tune has a title, an ID, a tonic pitch class (C = 0), and a sequence of bars. Each bar contains chord symbols in playing order. To adapt a text chart, expand repeats, put the symbols between each pair of bar lines into one array, and normalize suffixes such as M7 to maj7. This bar structure follows the approach of the [Jazz Chord Progressions Corpus](https://github.com/carey-bunks/Jazz-Chord-Progressions-Corpus).

Use **Product → Test** in Xcode to run the suite. From Terminal in this folder:

```sh
xcodebuild -scheme 'Jazz Harmony Coach' -destination 'platform=macOS' build
xcodebuild -scheme 'Jazz Harmony Coach' -destination 'platform=macOS' test
```

The generated project is included. If you change the target layout in `project.yml`, regenerate the project with XcodeGen.
