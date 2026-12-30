#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ "$(uname -s)" != Darwin ]]; then echo 'Run this on a Mac with macOS 14.2+ and current Apple command-line tools.' >&2; exit 1; fi
sdk=$(xcrun --sdk macosx --show-sdk-path)
if [[ ! -f "$sdk/System/Library/Frameworks/CoreAudio.framework/Headers/AudioHardwareTapping.h" ]]; then
  echo 'This Mac SDK lacks Core Audio taps. Use an SDK from macOS 14.2 or later.' >&2; exit 1
fi
mode=${1:-local}
if [[ $# -gt 1 || ( "$mode" != local && "$mode" != --with-updater && "$mode" != --check-updater ) ]]; then
  echo 'Usage: ./build-mac.sh [--with-updater | --check-updater]' >&2; exit 1
fi
updater=$mode
if [[ "$mode" == --check-updater ]]; then
  # The same updater code, signed ad hoc and with a feed that cannot exist. For CI; never ship it.
  updater=--with-updater
  HEADPHONER_SIGN_IDENTITY=-
  HEADPHONER_UPDATE_FEED=https://headphoner.invalid/appcast.xml
  HEADPHONER_UPDATE_PUBLIC_KEY=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
fi
if [[ "$updater" == --with-updater ]]; then
  : "${HEADPHONER_SPARKLE_DIR:?Set to the verified official Sparkle 2.11.0 distribution directory}"
  : "${HEADPHONER_SIGN_IDENTITY:?Set to the local Developer ID Application identity}"
  : "${HEADPHONER_UPDATE_FEED:?Set to the chosen HTTPS appcast.xml URL}"
  : "${HEADPHONER_UPDATE_PUBLIC_KEY:?Set to the public Sparkle Ed25519 key only}"
  [[ "$mode" == --check-updater || "$HEADPHONER_SIGN_IDENTITY" == 'Developer ID Application: '* ]] || { echo 'Updater builds require a Developer ID Application identity.' >&2; exit 1; }
  [[ "$HEADPHONER_UPDATE_FEED" =~ ^https://[A-Za-z0-9.-]+(:[0-9]+)?/[^[:space:]?#]+$ ]] || { echo 'Use an HTTPS feed URL without credentials, query or fragment.' >&2; exit 1; }
  [[ "$HEADPHONER_UPDATE_PUBLIC_KEY" =~ ^[A-Za-z0-9+/]{43}=$ ]] || { echo 'Expected a base64-encoded 32-byte public key.' >&2; exit 1; }
  sparkle="$HEADPHONER_SPARKLE_DIR/Sparkle.framework"
  [[ -f "$sparkle/Versions/B/Sparkle" && -f "$HEADPHONER_SPARKLE_DIR/LICENSE" ]] || { echo 'Sparkle framework/license missing.' >&2; exit 1; }
  [[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$sparkle/Versions/B/Resources/Info.plist")" == '2.11.0' ]] || { echo 'This build expects Sparkle 2.11.0.' >&2; exit 1; }
  app="$PWD/build/updater/Headphoner.app"
  if [[ "$mode" == --check-updater ]]; then app="$PWD/build/updater-check/Headphoner.app"; fi
else
  app="$PWD/build/Headphoner.app"
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/*.png Resources/Headphoner.icns "$app/Contents/Resources/"
mkdir -p "$app/Contents/Resources/Catalog"
cp Resources/Catalog/{Oratory1990.json,CC-BY-SA-4.0.txt,Credits.txt} "$app/Contents/Resources/Catalog/"
plist="$app/Contents/Info.plist"
cp Info.plist "$plist"
extra=()
if [[ "$updater" == --with-updater ]]; then
  target="$app/Contents/Frameworks/Sparkle.framework"
  mkdir -p "$app/Contents/Frameworks"
  # Keep the versioned framework's symlinks and nested code intact.
  /usr/bin/ditto "$sparkle" "$target"
  cp "$HEADPHONER_SPARKLE_DIR/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
  add() { /usr/bin/plutil -insert "$1" "-$2" "$3" "$plist"; }
  add SUFeedURL string "$HEADPHONER_UPDATE_FEED"
  add SUPublicEDKey string "$HEADPHONER_UPDATE_PUBLIC_KEY"
  # Look once a day; installing restarts the app and its EQ, so it always asks first.
  add SUEnableAutomaticChecks bool true
  for key in SUAutomaticallyUpdate SUAllowsAutomaticUpdates SUEnableSystemProfiling; do add "$key" bool false; done
  for key in SUVerifyUpdateBeforeExtraction SURequireSignedFeed SURequireFeedBundleIdentifier; do add "$key" bool true; done
  extra=(-DJP_SPARKLE -F "$app/Contents/Frameworks" -framework Sparkle -Wl,-rpath,@executable_path/../Frameworks)
fi
xcrun --sdk macosx clang -isysroot "$sdk" -mmacosx-version-min=14.2 -std=gnu17 -O2 -Wall -Wextra -Werror \
  -fobjc-arc src/app.m src/catalog.m src/engine.m src/peq.c -framework AppKit -framework Foundation -framework CoreAudio \
  -framework IOKit -framework Carbon -framework ServiceManagement ${extra[@]+"${extra[@]}"} -o "$app/Contents/MacOS/Headphoner"
if [[ "$updater" == --with-updater ]]; then
  sign() {
    # Ad-hoc code has no team, so the hardened runtime would refuse to load the framework.
    if [[ "$mode" == --check-updater ]]; then /usr/bin/codesign --force --sign - "$1"; return; fi
    /usr/bin/codesign --force --timestamp --options runtime --sign "$HEADPHONER_SIGN_IDENTITY" "$1"
  }
  base="$target/Versions/B"
  for component in "$base/Autoupdate" "$base/Updater.app" "$base/XPCServices/Downloader.xpc" "$base/XPCServices/Installer.xpc"; do
    [[ -e "$component" ]] || { printf 'Missing Sparkle component: %s\n' "$component" >&2; exit 1; }
    sign "$component"
  done
  sign "$base"
  sign "$app"
  /usr/bin/codesign --verify --deep --strict "$app"
else
  /usr/bin/codesign --force --sign - "$app"
  /usr/bin/codesign --verify --strict "$app"
fi
printf '%s\n' "$app"
