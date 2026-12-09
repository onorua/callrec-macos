# CallRec for macOS

CallRec is a native macOS app, controlled from a menu-bar icon, that detects calls, records both sides, and writes a local Whisper transcript after each call. It does not upload audio, save video, or require a virtual audio driver.

## Install from a disk image

On macOS 15 or later, open the DMG for your Mac (`arm64` means Apple Silicon). Drag **CallRec** to **Applications**, eject the disk image, and launch the installed app. The image includes Whisper and its model; you do not need build tools.

The development build is ad-hoc signed, not notarized. If macOS blocks it, check the source and checksum before using **System Settings → Privacy & Security → Open Anyway**. Then click the microphone icon in the menu bar and choose **Enable monitoring**.

## Build from source

Use macOS 15 or later, Xcode 16 Command Line Tools or newer (`xcode-select --install`), and CMake 3.24 or newer (`brew install cmake` if needed). Quit an older copy of CallRec before updating.

```sh
./install.sh
```

The installer builds and opens `~/Applications/CallRec.app`. The first build downloads whisper.cpp, SpeexDSP, multilingual Whisper large-v3-turbo (8-bit, 874 MB), and Silero voice activity detection (0.9 MB). CMake verifies their SHA-256 hashes. The app bundles both models; recording and transcription need no network, Python, ffmpeg, or Whisper CLI.

1. Click the menu-bar microphone icon and choose **Enable monitoring**. In **System Settings → Privacy & Security**, allow **Screen & System Audio Recording** and **Microphone**. Reopen CallRec if macOS asks. CallRec has no window: the menu-bar icon holds all controls, and the Dock icon only opens the recordings folder. If the menu-bar icon is missing, check that CallRec is running (it appears in the Dock) and that the menu bar has room; on a notched display macOS hides status items that do not fit.
2. Inform participants and obtain consent before recording. The local menu-bar indicator does **not** notify other participants.
3. Make a call. The microphone changes to a record circle during capture, then a text bubble during transcription. Click the icon and choose **Open recordings**, or click CallRec in the Dock, to find the `.wav` and its `.txt` transcript.
4. **Pause monitoring** stops active recordings. **Quit** (in the menu, from the Dock, or Cmd-Q) finalizes recordings and waits for queued transcripts. To monitor after login, add the app under **General → Login Items & Extensions**. CallRec remembers whether monitoring was enabled.

The installer uses a local ad-hoc signature. Rebuilding may require granting permissions again. Set `CALLREC_SIGN_IDENTITY` to a local signing identity to use it instead. To uninstall, quit and remove the app and its login item; recordings remain on disk.

## What counts as a call?

Once per second, CallRec asks Core Audio which apps have active input and output. It groups nested helpers by their enclosing app bundle. Playback alone, microphone alone, or input and output from different apps do not qualify. Audacity and CallRec itself are excluded.

For recognized browsers (Safari, Chrome, Firefox, Chromium, Brave, Edge, Vivaldi, Opera, Arc, Zen), a window title must also contain `meet`, `jitsi`, `whatsapp`, or `zoom`, case-insensitively. The title only gates the start: switching tabs does not end a recording. Each app has its own five-second grace period when either direction disappears.

This is a heuristic, not a conferencing API. Non-call apps opening both directions can trigger it. Unrecognized browsers use the ordinary app rule. An unattributed helper, hidden title, or app that releases its microphone while muted can prevent or shorten capture. To inspect active input/output and exclude an app by bundle ID:

```sh
~/Applications/CallRec.app/Contents/MacOS/CallRec status
defaults write com.onorua.callrec excludedBundleIDs -array com.apple.QuickTimePlayerX
```

## Audio and transcripts

Files live in `~/Recordings/calls/`, named by local start time, app, and a collision-resistant suffix. CallRec requests private file permissions and never deletes finalized calls.

| Channel | Source |
|---|---|
| Left | System default microphone. It can differ from the mic selected in the call app and can record speech while you are muted in that app. |
| Right | ScreenCaptureKit playback filtered to the detected application, not the entire desktop. Other tabs in the same browser can be audible. |

CallRec uses AVFAudio to convert both streams to 16 kHz PCM and places them by presentation timestamp in a stereo WAV (3.84 MB/min). Headphones reduce remote audio leaking into your microphone. This port does not use Linux's Ogg/Opus encoder, PipeWire configuration, or hook runner.

Whisper transcribes the original stereo mix once, so it hears the whole conversation. To label the resulting text, CallRec measures speech activity on the two tracks separately. It uses playback as a reference to reduce echo on the mic for this measurement only. Neither the WAV nor Whisper’s input changes.

**Me** means mic speech predominated; **Remote** means call-app playback predominated. **Unclear** means there was too little evidence for either side. Labels are estimates, not voice identification. Simultaneous speech may be missing from the mixed transcript.

Consecutive phrases from the same side form one paragraph. A speaker change or a pause longer than two seconds starts a new one. Times are approximate seconds from the start of the recording.

Silero filters non-speech from the mix. Whisper detects the conversation’s language and uses beam search (width 5) without prompting from previous text. Processing uses two-minute chunks to bound memory; words at chunk boundaries can be missed. Model output can contain mistakes. Transcription failures leave the WAV intact. To retry a **CallRec WAV** (this replaces its `.txt` on success):

```sh
~/Applications/CallRec.app/Contents/MacOS/CallRec transcribe "$HOME/Recordings/calls/example.wav"
```

If capture fails, CallRec keeps nonempty audio as `*.partial.wav` and skips transcription. Check the menu status or run `log stream --predicate 'process == "CallRec"'` for errors.

## Create a DMG on macOS

After `./install.sh`, run `./package.sh`. It packages the signed `build/CallRec.app` and writes a DMG and SHA-256 checksum to `dist/`. The macOS CI workflow also uploads both files as the **CallRec-macOS** artifact after tests pass.

## Verification

```sh
cmake -S . -B build-test -DCMAKE_BUILD_TYPE=Release
cmake --build build-test --parallel
ctest --test-dir build-test --output-on-failure
```

On macOS, tests cover detection, grace timing, timestamped stereo writes, partials, and actual inference on a speech fixture using the bundled model. The inference test needs Python 3 and does not request capture permissions. On Linux, CMake runs only the portable core tests.

**Live smoke test on a Mac:** play music alone; no recording should start. Then make a consented call using headphones. Speak on both sides, play audio in an unrelated app, and end the call. Check that the left channel contains your mic, the right contains only call-app playback, and the transcript contains speech from both sides. For browser calls, also switch tabs mid-call and confirm that recording continues.
