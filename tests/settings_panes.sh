#!/bin/bash
# Open the built app on each Settings pane, check its window and take a picture.
# For CI: it overwrites Headphoner's settings, so it refuses to run elsewhere.
set -euo pipefail
[[ ${CI:-} == true ]] || { echo 'Runs in CI only: it changes Headphoner settings.' >&2; exit 1; }
app=$1 out=$2 id=local.jackpeq.prototype
mkdir -p "$out"
cat > "$out/window.swift" <<'SWIFT'
import CoreGraphics
import Foundation
let pid = Int(CommandLine.arguments[1])!
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
for w in list where w[kCGWindowOwnerPID as String] as? Int == pid && w[kCGWindowLayer as String] as? Int == 0 {
    let b = w[kCGWindowBounds as String] as! [String: Any]
    print(w[kCGWindowNumber as String]!, b["Width"]!, b["Height"]!)
}
SWIFT
swiftc "$out/window.swift" -o "$out/window"
defaults write "$id" OnboardingDoneV1 -bool true
pid=
trap '[[ -z "$pid" ]] || kill "$pid" 2>/dev/null || true; rm -f "$out/window" "$out/window.swift"' EXIT
heights=
for pane in general presets shortcuts; do
  defaults write "$id" SettingsPane "$pane"
  "$app/Contents/MacOS/Headphoner" & pid=$!
  found=
  for _ in {1..40}; do
    sleep .5
    kill -0 "$pid" || { echo "Headphoner stopped on the $pane pane" >&2; exit 1; }
    found=$("$out/window" "$pid" | head -1)
    [[ -z "$found" ]] || break
  done
  [[ -n "$found" ]] || { echo "No window for the $pane pane" >&2; exit 1; }
  sleep 1
  read -r window width height <<< "$("$out/window" "$pid" | head -1)"
  echo "$pane: ${width} x ${height}"
  screencapture -x -o -l "$window" "$out/$pane.png" || echo "No picture of $pane" >&2
  [[ "$width" == 680 ]] || { echo "$pane is $width pt wide, not 680" >&2; exit 1; }
  heights+="$height "
  kill "$pid"; wait "$pid" 2>/dev/null || true; pid=
done
[[ $(tr ' ' '\n' <<< "$heights" | sed '/^$/d' | sort -u | wc -l) -eq 3 ]] || { echo "Panes should have their own heights: $heights" >&2; exit 1; }
