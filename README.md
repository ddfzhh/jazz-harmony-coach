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

Open **Jazz Harmony Coach → Settings** (⌘,). Paste your OpenRouter API key, click **Save key**, and select Claude Sonnet, Gemini, or a custom OpenRouter model ID. The app stores the key in macOS Keychain. After each phrase it sends the voicings, chord names, timing, chart, key and rule suggestions to OpenRouter. The model’s feedback appears as it arrives. Removing the key returns the app to local rules-only coaching.

## Charts and tests

The bundled practice changes live in `Resources/Tunes.json`. Each tune has a title, an ID, a tonic pitch class (C = 0), and a sequence of bars. Each bar contains chord symbols in playing order. To adapt a text chart, expand repeats, put the symbols between each pair of bar lines into one array, and normalize suffixes such as M7 to maj7. This bar structure follows the approach of the [Jazz Chord Progressions Corpus](https://github.com/carey-bunks/Jazz-Chord-Progressions-Corpus).

Use **Product → Test** in Xcode to run the suite. From Terminal in this folder:

```sh
xcodebuild -scheme 'Jazz Harmony Coach' -destination 'platform=macOS' build
xcodebuild -scheme 'Jazz Harmony Coach' -destination 'platform=macOS' test
```

The generated project is included. If you change the target layout in `project.yml`, regenerate the project with XcodeGen.

## If Xcode asks to install components

The first time you open Xcode on a Mac, it may ask to install extra components. Click **Install** and enter your Mac password. If building from Terminal says "xcodebuild failed to load a required plug-in", run `sudo xcodebuild -runFirstLaunch` once, then try again.
