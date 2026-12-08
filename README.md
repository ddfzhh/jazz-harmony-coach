# Jazz Harmony Coach

Play a chord and see its name, bass note and voicing on the piano. Pause for 1.5 seconds to collect the chords into a phrase and get ideas for your next pass.

## Start playing

1. On a Mac running macOS 14 or later, open **Jazz Harmony Coach.xcodeproj** in Xcode. If Xcode asks to finish its first-launch setup, let it finish.
2. Choose **Jazz Harmony Coach** and **My Mac** at the top of Xcode. Click the triangular **Run** button. The project uses local signing.
3. Plug in your MIDI keyboard. The top of the window shows how many MIDI sources are connected. Play with your keyboard’s own sound or your usual instrument software.
4. To try it with just your Mac, click **Play demo** for a Dm7 → G7 → Cmaj7 phrase. Or hold **A S D F G H J K** for the white keys from middle C to the next C. **W E T Y U** play the black keys. Keep the practice window active.
5. Select a phrase in **Phrase history** to inspect its voicings and suggestions. History lasts for the current session.

## Practice a tune

Choose **Autumn Leaves**, **All the Things You Are**, or **ii–V–I**, then pick a key. Each recognized attack moves the chart forward one change at your pace. The arrows let you start on a particular change. In **Free play**, choose **Any** for a reading based only on the notes, or select a key to help identify rootless dominant voicings.

For example, B–D–F–A reads as Bm7b5 in free play. On a G7 change the same notes read as G9, with B as the third and A as the ninth.

## Add model coaching

You need an OpenRouter API key. If you don't have one, create it at https://openrouter.ai/keys. There are two ways to give it to the app:

1. **In the app:** open **Jazz Harmony Coach → Settings** (⌘,), paste the key, and click **Save key**. The app stores it in macOS Keychain.
2. **Environment variable:** in Terminal, run `export OPENROUTER_API_KEY=your-key-here`, then start the app from that same Terminal window by running `".build/DerivedData/Build/Products/Debug/Jazz Harmony Coach.app/Contents/MacOS/Jazz Harmony Coach"`. An app opened from Finder, the Dock or Xcode's Run button can't see a variable set in Terminal, so for those use the Settings key field.

The environment variable wins over the saved key. Settings shows which one is in use. If neither is set, the app keeps working with rules-only coaching and tells you where to create a key.

In Settings you can also pick the coaching model: **Claude Opus 5.5** (`anthropic/claude-opus-5.5`), **Claude Sonnet 4.6**, **Gemini 3.1 Pro Preview**, or any custom OpenRouter model slug from https://openrouter.ai/models.

After each phrase the app sends the voicings, chord names, timing, chart, key and rule suggestions to OpenRouter. The model's feedback appears as it arrives.

## Check the OpenRouter connection

From Terminal in this folder, send one jazz-coaching request (a Dm7 → G7 → Cmaj7 phrase) and print the answer:

```sh
make openrouter-check
```

It uses `anthropic/claude-opus-5.5` by default. To try another model, run `make openrouter-check MODEL=anthropic/claude-sonnet-4.6`. The check uses the same key order as the app: `OPENROUTER_API_KEY` first, then the key saved in Settings. If no key is found, it tells you to create one at https://openrouter.ai/keys. It also explains the common errors in plain words: an invalid key, no credits, rate limits, an unknown model, and no internet.

## Charts and tests

The bundled practice changes live in `Resources/Tunes.json`. Each tune has a title, an ID, a tonic pitch class (C = 0), and a sequence of bars. Each bar contains chord symbols in playing order. To adapt a text chart, expand repeats, put the symbols between each pair of bar lines into one array, and normalize suffixes such as M7 to maj7. This bar structure follows the approach of the [Jazz Chord Progressions Corpus](https://github.com/carey-bunks/Jazz-Chord-Progressions-Corpus).

Use **Product → Test** in Xcode to run the suite. From Terminal in this folder:

```sh
xcodebuild -scheme 'Jazz Harmony Coach' -destination 'platform=macOS' build
xcodebuild -scheme 'Jazz Harmony Coach' -destination 'platform=macOS' test
```

The generated project is included. If you change the target layout in `project.yml`, regenerate the project with XcodeGen.
