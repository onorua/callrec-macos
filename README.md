# CallRec for macOS

CallRec is a native macOS app, controlled from a menu-bar icon, that detects calls, records both sides, and can write a local Whisper transcript after each call. It does not upload audio, save video, or require a virtual audio driver.

## Install from a disk image

On macOS 15 or later, open the DMG for your Mac (`arm64` means Apple Silicon). Drag **CallRec** to **Applications**, eject the disk image, and launch the installed app. The image includes the inference engines, not model weights. Recording works immediately without a model or network connection. You do not need build tools.

The development build is ad-hoc signed, not notarized. If macOS blocks it, check the source and checksum before using **System Settings → Privacy & Security → Open Anyway**. Then click the microphone icon in the menu bar and choose **Enable monitoring**.

## Build from source

Use macOS 15 or later, Xcode 16 Command Line Tools or newer (`xcode-select --install`), and CMake 3.24 or newer (`brew install cmake` if needed). Quit an older copy of CallRec before updating.

```sh
./install.sh
```

The installer uses CMake and Swift Package Manager to build whisper.cpp (Metal), SpeexDSP, and a native [SpeakerKit](https://github.com/argmaxinc/argmax-oss-swift/tree/v1.1.1#speakerkit) helper. It installs a fresh signed bundle in `~/Applications/CallRec.app`. Neither the source build nor the DMG downloads inference weights.

## Set up transcription

Open the CallRec menu to see which model sets are installed. Choose **Transcription models** to install Whisper large-v3-turbo Q8 and Silero (875 MB). For numbered remote speakers, also install **Community-1 models** (11 MB) and enable **Identify remote speakers (Community-1)**.

A checkmark and **Installed (Verify)** mean all expected files are present. Select that item to check their hashes and repair damaged files. **Incomplete (Repair)** means files are missing or empty. These downloads are explicit; recording, transcription, and diarization do not fetch models or send audio. No Python or ffmpeg is required.

CallRec verifies each file against its pinned SHA-256 before publishing a complete model set in `~/Library/Application Support/CallRec/Models/`. A failed install leaves any installed set in place. App updates do not replace this folder. To reclaim space, quit and delete it; recordings stay intact.

For offline import, pass a source directory containing the manifest’s filenames and subdirectories. For Whisper, an old CallRec bundle’s `Contents/Resources` works; import before replacing it or use the old mounted DMG. For Community-1, use the [SpeakerKit Core ML snapshot](https://huggingface.co/argmaxinc/speakerkit-coreml/tree/556fc52a13327837688f02289457cded017802e9), **not** the Python/Torch snapshot. See `resources/whisper-v1.txt` and `resources/community-1-v1.txt` for exact revisions and files. The Core ML weights are attributed to Argmax and pyannote under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

```sh
app="$HOME/Applications/CallRec.app/Contents/MacOS/CallRec" # or /Applications/CallRec.app/Contents/MacOS/CallRec
"$app" install-models whisper /path/to/old/CallRec.app/Contents/Resources
"$app" install-models community-1 /path/to/speakerkit-coreml
```

Omit the source directory to download. Without installed models the WAV stays on disk. Choose **Transcribe recording…** and select the finalized WAV. If Whisper or Silero is missing, choose **Install and Transcribe** to download the models and retry that recording. On success, Finder selects the `.txt` beside the WAV. An error preserves any previous transcript.

## Record a call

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

By default, Whisper transcribes the original stereo mix once, so it hears the whole conversation. To label the resulting text, CallRec measures speech activity on the two tracks separately. It uses playback as a reference to reduce echo on the mic for this measurement only. Neither the WAV nor Whisper’s input changes.

**Me** means mic speech predominated; **Remote** means call-app playback predominated. **Unclear** means there was too little evidence for either side. Labels are estimates, not voice identification. Simultaneous speech may be missing from the mixed transcript.

With **Identify remote speakers** enabled, SpeakerKit runs Community‑1 once on the full right track, not on the mixed audio. Whisper decodes the mic (with echo suppression) and playback separately. Remote words get the exclusive speaker turn with the greatest time overlap. **Remote 1**, **Remote 2**, etc. identify voices within this recording only; unmatched words stay **Remote**. Mic speech stays **Me**. To suppress echo, CallRec drops a multiword mic phrase when at least 70% of its words also occur in order in nearby playback (within 1.5 seconds). This can hide a genuine repetition; single-word replies are kept. IDs persist across ASR chunks. Full-call diarization needs more memory on longer recordings, and timestamps and voice assignments remain estimates.

Consecutive phrases from the same speaker form one paragraph. A speaker change or a pause longer than two seconds starts a new one. Times are approximate seconds from the start of the recording.

Silero filters non-speech from the mix. Whisper detects the conversation’s language and uses beam search (width 5) without prompting from previous text. Processing uses two-minute chunks to bound memory; words at chunk boundaries can be missed. Model output can contain mistakes. Transcription failures leave the WAV intact. To retry a **CallRec WAV** (this replaces its `.txt` on success):

```sh
~/Applications/CallRec.app/Contents/MacOS/CallRec transcribe "$HOME/Recordings/calls/example.wav"
# Opt in per CLI invocation; the menu preference applies to GUI jobs only.
~/Applications/CallRec.app/Contents/MacOS/CallRec transcribe --community-1 "$HOME/Recordings/calls/example.wav"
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

Portable tests cover detection, stereo placement, voice overlap matching and turn grouping. On macOS the default tests also check missing models, offline imports, hash failures, and replacement. To run the real inference fixture, configure with `-DCALLREC_TEST_INFERENCE=ON`, install both model sets with the built app, and run CTest. CI tests both modes after packaging the model-free DMG. `CALLREC_MODEL_DIR` overrides the model root for isolated tests. No inference test requests capture permissions.

**Live smoke test on a Mac:** play music alone; no recording should start. Then make a consented call using headphones. Speak on both sides, play audio in an unrelated app, and end the call. Check that the left channel contains your mic, the right contains only call-app playback, and the transcript contains speech from both sides. For browser calls, also switch tabs mid-call and confirm that recording continues. Before releasing numbered labels, compare a consented call against CallScribe: two alternating remote speakers, mic echo, overlap, and one remote speaker returning after two minutes. Check for missing or duplicated words and stable labels; measure elapsed time and peak memory on the target Mac.
