# Headphoner audio benchmarks

The harness reports two different things: added delay measured through the physical jack, and CPU time used by the app and the audio daemon. Compile time, the Mac's reported buffer size and offline filter tests are not substitutes for either. The harness only reads WAV files and process counters. It does not enable EQ, change audio routing, grant permissions, or upload anything.

## Added latency at the jack

- Keep the same Mac, output route, volume, sample rate, source and recorder settings for both runs. Use a low test level. Use an appropriate attenuated input or external recorder, not a direct unprotected connection to a microphone input. Capture both channels on the same recorder clock: channel 1 is a fixed reference signal independent of Headphoner, channel 2 is the headphone jack's return. The other headphone channel is **not** an independent reference because both channels go through Headphoner.
- Play at least 20 short, widely spaced pulses (one per second works). Start and end with silence. Record with **Bypass EQ**, then repeat with `examples/neutral.txt` imported and genuinely active. Don't count “Waiting for audio” as processing. Use the same gain and threshold settings for both, and verify neither capture clips. Export separate stereo 16-bit PCM WAV files at the same sample rate.
- Run from the repository root:

```sh
python3 -I scripts/benchmark_audio.py latency --bypass dry.wav --neutral wet.wav > latency.json
```

The output gives each capture's median, P95, median absolute deviation, minimum and maximum, plus the difference between the medians. This estimates **added** delay relative to the same independent reference, not the Mac's absolute playback delay. Missing, overlapping or ambiguous pulse matches abort rather than silently bias the result. The fixed threshold has a measurable onset bias when the return waveform or level differs, which is why this comparison uses neutral EQ and unchanged levels. The detector groups peaks inside `--debounce-ms`; echoes closer than that are not ruled out. If the defaults fail, inspect the waveform and choose the same thresholds and matching window for both files. Don't average a broken capture into the result.

## CPU cost

Find the exact PIDs for the Headphoner process being tested and `coreaudiod` in Activity Monitor. Keep the other test or installed Headphoner copy closed unless you are testing an interaction between copies. Play the same local content at the same volume and sample rate. Let each mode settle, then capture 60 seconds in bypass, in neutral EQ, and in a representative multiband profile. Repeat the triplet with the order reversed to expose unrelated load. The example PID values below are placeholders; use the actual PIDs.

```sh
python3 -I scripts/benchmark_audio.py cpu --label bypass \
  --process Headphoner=1234 --process coreaudiod=5678 > cpu-bypass.json
```

Re-run with labels `neutral` and `multiband`. CPU time is sampled from the OS process counter; 100% is one core. Compare whole-run and median interval use. Report both processes separately: `coreaudiod` includes other audio work, so unrelated playback or devices make the comparison noisy. Record the app SHA, Mac model, macOS version, output device, app and recording rates, source/profile, test duration and pulse count with the results. Include any dropped audio or watchdog events.

## Results

No physical Mac results have been recorded for this harness yet. The automated test fabricates two WAV files with a known 8 ms difference and confirms it is recovered, plus fails the comparison when a pulse is missing. That 8 ms is a test fixture, **not** measured Headphoner latency. Keep recordings private; the benchmark result can be shared as the JSON summaries and test setup only.
