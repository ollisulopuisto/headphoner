# Headphoner

Automatic headphone EQ for Mac.

The app uses the Headphoner name. It retains the existing macOS bundle identifier and preference keys so earlier prototype presets and shortcuts are still available. Quit an older copy before opening Headphoner. macOS may ask for System Audio Recording again, especially after a change in signing.

A local, experimental Mac menu-bar app for parametric EQ on the built-in 3.5 mm headphone output. It has ten editable preset names, local PEQ import, manual selection and explicit jack-mode assignment. It does not identify headphone models, and does not collect Wi-Fi or app activity. EQ is system-wide by design on the supported output. Per-app EQ is out of scope.

## Run on an Apple silicon Mac

Requires macOS 14.2 or later, a supported built-in jack, and a working `DCIDMode` signal. This repo contains source only. Build locally with Apple's current command-line tools:

```sh
./tests/run.sh
./build-mac.sh
open "build/Headphoner.app"
```

The native build script does not install tools, a driver or the app itself, and does not contact any service. To verify the app can see the jack without opening the UI or granting audio access:

```sh
"build/Headphoner.app/Contents/MacOS/Headphoner" --jack
```

## First five minutes

The headphone icon opens the menu. Plain headphones mean bypass; green with an overlapping number means that preset is active. The PEQ menu lists presets directly. Click a named imported preset to choose it, including from bypass. Empty slots are hidden from the dropdown. Open Manage Presets to import settings in the ten fixed numbered slots. The Active radio column applies a preset and only shows a selected radio when EQ is processing. The row actions menu holds Rename, Replace, Remove Assignment, and Remove Imported Copy. The checkmark means that preset is processing; a dash means the tap is still checking. Imported presets are unavailable while the built-in headphone jack is inactive.

To start Headphoner when you sign in, choose **Settings…** from the menu bar icon and select **Open at Login** in the **General** pane. If macOS asks for approval, allow Headphoner in System Settings → General → Login Items. Clear the checkbox to stop opening it at login.


1. Keep the built-in headphone output selected in macOS Sound settings. Plug in directly, keep the first test at a low, comfortable volume, and open Headphoner.
2. Use **Import…** from an empty slot to choose a local Equalizer APO/AutoEq parametric `.txt` file or paste PEQ text copied straight from autoeq.app. `examples/cut-test.txt` tests an audible cut. The example is **not** a headphone correction. To rename the slot, choose **Rename…** in its actions menu.
3. Keep low-volume audio playing when you click a preset’s **Active** radio. The app first verifies the tap sees a signal with direct playback still on. Only then does it switch to EQ. While the input is silent it keeps direct playback and waits for the first sound; only a tap that stops delivering buffers, or a failed cut-over, returns it to bypass. A first tap start may ask for **System Audio Recording**. That access lets the app process playback in memory; it neither stores nor sends it. If access is denied, check **System Settings > Privacy & Security > Screen & System Audio Recording** before retrying. Do not give it microphone, location or screen capture permission for this prototype.
4. **Assign…** in **Auto-switch by jack mode** associates the current low or high impedance mode with a preset. Headphoner asks before moving an existing assignment. Auto-switch only applies when EQ is armed and exactly one preset matches the mode. Choose **Remove Assignment** in a preset’s actions menu to clear its mapping. Replacing a slot’s PEQ also clears its mapping.
5. **Bypass** stops and removes the tap. Quitting also stops it. After quitting and reopening the app defaults to bypass. On unplug or a route change the manual choice is discarded. If two presets have the same reading, both show `manual only` and you choose either from the menu. Resolve conflicting assignments before relying on automatic selection. A low-mode reading cannot identify a particular model if an unknown pair is plugged in. Missing or unsupported modes leave the tap off.

Works with UTF-8 text and `Preamp: -6.0 dB` plus normal `Filter n: ON PK Fc 1000 Hz Gain -4 dB Q 1.0` lines. The prototype supports PK, LS, HS, LP, HP, NO, AP and BP, up to 32 enabled bands. Uses the supplied Q for shelves (defaults to 0.7071 when omitted), not a shelf-slope field. It does not silently approximate unknown syntax or types. Does not import `GraphicEQ`, `Include`, per-channel instructions, or raw convolution data. Presets and the exact imported text are copied to normal local app preferences; no access to the source file is needed after import.

### Switch back to the presets window

Settings has three panes: **General** (⌘1), **Presets** (⌘2) and **Shortcuts** (⌘3). **Manage Presets…** opens Presets; **Settings…** opens the pane you used last.

While Settings, Welcome, or Paste Text is open, Headphoner appears in the Dock and Command-Tab switcher. Close its last window and it returns to the menu bar only. Closing a window does not quit Headphoner or bypass EQ.

Native check: open Manage Presets, switch to Finder, then use Command-Tab to return. Open Paste Text, close either window, and verify the remaining window still keeps Headphoner in the switcher. Close the last window and verify the Dock entry disappears while the menu bar icon stays. Reopen Manage Presets and repeat. Minimize is not close.

## Choose a preset by headphone model

Choose **Choose by Model…** from Welcome or an empty slot's **Import…** menu. Search for a model or brand, check the exact model and any variant in its name, then use **Add to Slot**. Adding a preset does not start EQ or assign it to a jack mode. If there is no match, paste parametric text or import a local file instead. No matching or lookup happens over the network.

The included catalog contains 648 selected Harman-target presets authored by oratory1990 and distributed through OPRA. It contains EQ settings and credits only, not AutoEq results, raw measurements, photos, or the original PDFs. **Source & License…** shows the credits, includes the full [CC BY-SA 4.0 text](Resources/Catalog/CC-BY-SA-4.0.txt), and can open an original source in your browser on request. See [catalog credits and provenance](Resources/Catalog/Credits.txt). The adapted data retains CC BY-SA 4.0 independently of the app code.

To reproduce the catalog from a clean local OPRA checkout at the pinned revision in Credits, run `python3 -I scripts/build_oratory_catalog.py /path/to/OPRA Resources/Catalog` and `./tests/run.sh`. This workflow does not fetch data at app build or runtime.

## Optional Terminal logs

Launch the **bundle**, not its inner executable, for logging and normal permission attribution. From this directory:

```sh
open -n -W --stderr "$(tty)" "./build/Headphoner.app" --args --debug
```

The console contains status and counts, not samples, filenames or audio content. In particular, `output-signal` proves the render callback produced nonzero samples, not that the headphones played them. Do not give Terminal audio permission just for this app.

## What has and has not been tested

The ARM64 source compiled and linked against the macOS SDK. Portable tests checked import, preamp, filter response, left/right isolation, clipping protection and profile selection including collisions and bypass. They ran with address and undefined-behavior sanitizers. A separate short diagnostic reached the built-in headphone output on a Mac. This source import does not claim native playback or AppKit validation of the full app. Apple's process tap and the private aggregate are the Mac-only part; they are not verified merely because a binary links. No CPU or latency result is claimed.

## Native acceptance and measurements

Do these before using EQ as the default for a long session. Keep the headphone off your ears or the volume low if playing a test signal. Keep macOS output and sample rate fixed between paired comparisons.

- **I/O and permissions:** Run `--jack` unplugged and with one headphone pair connected, then try the others and repeat the first. If two pairs report the same mode, do not rely on it to distinguish them. Remove the assignment and choose the preset manually. Deny system audio access on the first attempt, verify ordinary playback continues or returns, then grant it and retry. If the app reports it cannot exclude itself or an unsupported layout, stay in bypass and report the text.
- **Quick actual PEQ check:** Import `examples/filter-only-test.txt` into an empty slot. While a steady voice or music is playing at low volume, click its **Active** radio, wait for the status to show EQ rather than Waiting for audio, then toggle **Bypass**. The midrange should become hollow and return to normal, without a volume adjustment. This test uses one real PEQ filter and zero preamp gain. Do not use it as a correction preset.
- **Audio route:** Try both the neutral and cut example. At modest volume, verify the cut is heard and a nominal -6 dB preamp actually reduces level, rather than hearing a parallel dry stream. Use sparse, quiet pulses or an external recording to check no duplicated pulse, echo, feedback or rising gain. The implementation excludes its own Core Audio process and mutes the captured feed only while reading; these properties still need an end-to-end check. Verify bypass, quit, unplug, switching away, sleep/wake, and denied permission/failed start all leave normal direct sound. Repeat with Safari/video and another player. Some sources may not be captured or may use a different route. Test a 20-minute listening run for crackles, dropouts, residual silence, or audio level jumps.
- **Added latency:** Measure *direct hard bypass* versus *neutral PEQ*, not different headphones or DACs. For a repeatable relative result, play a periodic quiet impulse and record an unchanged physical/reference timing signal and the jack output on a protected, properly attenuated external recorder/interface; have the same recording setup and reference in both cases. Compare median and spread across at least 20 pulses. An audible impression or the device's buffer frames alone is not an end-to-end measurement. The app does not force or modify buffer sizes.
- **CPU:** With the same content, sample rate and volume, record Activity Monitor CPU for Headphoner plus `coreaudiod` in bypass, neutral EQ, and a real multi-band preset. Let playback settle and record at least a minute per state; note peak, typical range, Mac model, OS, sample rate and active filters. Include the short idle test to catch a watchdog false positive.

Use the [repeatable audio benchmark](docs/audio-benchmark.md) to compare measured jack timing and CPU cost rather than deriving either from a compile or listening impression.

References: [Apple's Core Audio taps sample](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps.md), [Apple on headphone jack load detection](https://support.apple.com/en-us/108351), [IOKit property access](https://developer.apple.com/documentation/iokit/1514293-ioregistryentrycreatecfproperty), [reported `DCIDMode` field](https://ark.marianposaceanu.com/macbook-headphone-jack-high-impedance-mode).

## 0.2.3 route observation test

The 0.2.2 ZIP remains the baseline. This build observes output, jack/data source and nominal-rate changes, confirms the new route with a second read after about 215 ms, and fails open while it settles. A two-second safety poll remains for missing notifications. The faster audio-health timer only runs while the sensitive route is checking or active. It doesn't re-read IOKit every tick. During bounce, manual selection is dropped; no unverified or ambiguous preset applies. Buffer policy and audio code are unchanged.

For a short A/B, quit each app before starting the other. Use the same Mac, output, volume, 48 kHz and preset. Test unplug/replug, bypass and reselect; compare Activity Monitor CPU/wakeups for Headphoner and coreaudiod for one minute in bypass and one minute during the same active playback. Confirm normal output returns and note any slow or missed event. The timer frequency reduction is a code fact, not a CPU, wakeup or latency measurement. True added latency needs a separate reference/loopback measurement.

## 0.3.0 slots and shortcuts

The app keeps the same bundle ID and existing ProfilesV1 store. Slots 1–3 retain their own names, imported text and taught jack mode; 4–10 start empty. The dropdown has only imported presets, numbered by slot. A 10 badge means slot 10; bypass or preflight has no number. Manage presets has compact Presets and Shortcuts tabs.

Global defaults: Control+Option+E toggles EQ; Control+Option+1–9 chooses slots 1–9; Control+Option+0 chooses slot 10. Use Edit (then press the new combo, or Escape to cancel) or Clear. Empty slots do not register a global shortcut; cleared bindings stay cleared on relaunch. If macOS refuses an assigned chord, the menu still works. Recording uses key events only in the settings window while editing, and global handling uses individual registered chords, not keyboard monitoring. No Accessibility or Input Monitoring prompt is expected. Some shortcuts can conflict with VoiceOver or another app.

Native check: confirm the old preset and its jack mapping are still in place. Import a test file into slot 10. In another app use the toggle and slot 10 shortcuts; confirm the numbered badge and Bypass behavior. Then edit or clear one binding and reopen Headphoner to confirm the change persists. The source, portable tests and bundle were checked; native global key handling, settings layout and actual audio on this build were not exercised here.

0.3.1 hides the dropdown EQ toggle when the jack reports Unplugged; this does not disarm EQ or change its audio routing.

## Unreleased: paste import and first-run onboarding

Each slot's **Import…** is now a menu: the existing file picker, or **Paste Text…** for parametric EQ text copied straight from autoeq.app (no save-a-file step). Pasted text goes through the same parser, validation, local preference copy and taught-mapping reset as a file import.

On first launch with no imported presets, a Welcome window offers **Choose by Model…**, **Paste Text…**, **Import File…** (all target the first empty slot; existing presets are never overwritten) or **Skip**. EQ stays off until you apply a preset yourself.

Native import check: in a fresh test profile, open **Paste Text…** from Welcome. Use Manage Presets to import `examples/cut-test.txt` into the same slot while the paste window is open, then submit valid PEQ text in the paste window. The file preset should remain untouched and the paste window should explain that the slot is now in use. Also check that Cancel or switching to a different slot clears the draft, and that a successful paste into an empty slot persists after quit and reopen.

### Optional signed updater

The normal local build remains offline and has no updater. For the opt-in release build, see [building and signing Headphoner on your Mac](docs/local-update-build.md). Released versions look for a new one once a day and ask before installing; Settings > General turns that off and has **Offer test versions too**. Versions up to 2026.12.30 check only when you choose **Check for Updates…**.
