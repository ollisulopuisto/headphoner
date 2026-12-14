#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ "$(uname -s)" != Darwin ]]; then echo 'Run this on a Mac with macOS 14.2+ and current Apple command-line tools.' >&2; exit 1; fi
sdk=$(xcrun --sdk macosx --show-sdk-path)
if [[ ! -f "$sdk/System/Library/Frameworks/CoreAudio.framework/Headers/AudioHardwareTapping.h" ]]; then
  echo 'This Mac SDK lacks Core Audio taps. Use an SDK from macOS 14.2 or later.' >&2; exit 1
fi
app="$PWD/build/Headphoner.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/*.png "$app/Contents/Resources/"
cp Info.plist "$app/Contents/Info.plist"
xcrun --sdk macosx clang -isysroot "$sdk" -mmacosx-version-min=14.2 -std=gnu17 -O2 -Wall -Wextra -Werror \
  -fobjc-arc src/app.m src/engine.m src/peq.c -framework AppKit -framework Foundation -framework CoreAudio \
  -framework IOKit -framework Carbon -o "$app/Contents/MacOS/Headphoner"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
printf '%s\n' "$app"
