#!/bin/bash
# Make a feed with Sparkle's real tools, a throwaway key and copies of the CI build:
# a release alone, then with a test version. Usage: appcast_feed.sh APP
set -euo pipefail
cd "$(dirname "$0")/.."
app=$1 tmp=$(mktemp -d "${TMPDIR:-/tmp}/headphoner-feed.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
export SPARKLE_DIR="${HEADPHONER_SPARKLE_DIR:?}" GITHUB_REPOSITORY=example/headphoner
cat > "$tmp/key.swift" <<'SWIFT'
import CryptoKit
let key = Curve25519.Signing.PrivateKey()
print(key.rawRepresentation.base64EncodedString(), key.publicKey.rawRepresentation.base64EncodedString())
SWIFT
swiftc "$tmp/key.swift" -o "$tmp/key"
read -r SPARKLE_ED_PRIVATE_KEY public <<< "$("$tmp/key")"
export SPARKLE_ED_PRIVATE_KEY
pack() { # build directory
  mkdir -p "$tmp/$2"
  /usr/bin/ditto "$app" "$tmp/app-$1/Headphoner.app"
  /usr/bin/plutil -replace CFBundleVersion -string "$1" "$tmp/app-$1/Headphoner.app/Contents/Info.plist"
  /usr/bin/plutil -replace SUPublicEDKey -string "$public" "$tmp/app-$1/Headphoner.app/Contents/Info.plist"
  /usr/bin/codesign --force --sign - "$tmp/app-$1/Headphoner.app"
  /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$tmp/app-$1/Headphoner.app" "$tmp/$2/Headphoner-$1.zip"
}
pack 900 release; pack 901 test
fail() { echo "FAIL: $1" >&2; exit 1; }

./scripts/make_appcast.sh "$tmp/feed.xml" v1.0.0 "$tmp/release" > /dev/null
[[ $(grep -c '<item>' "$tmp/feed.xml") -eq 1 ]] || fail 'one release, one item'
! grep -q '<sparkle:channel>' "$tmp/feed.xml" || fail 'a release has no channel'

./scripts/make_appcast.sh "$tmp/feed.xml" v1.0.0 "$tmp/release" v1.0.1-test.901 "$tmp/test"
[[ $(grep -c '<item>' "$tmp/feed.xml") -eq 2 ]] || fail 'the release and the test version'
xmllint --noout "$tmp/feed.xml"
channel() { xmllint --xpath "string(//item[*[local-name()='version']='$1']/*[local-name()='channel'])" "$tmp/feed.xml"; }
url() { xmllint --xpath "string(//item[*[local-name()='version']='$1']/enclosure/@url)" "$tmp/feed.xml"; }
[[ -z $(channel 900) && $(channel 901) == test ]] || fail 'only the test version is on the test channel'
[[ $(url 900) == */v1.0.0/Headphoner-900.zip && $(url 901) == */v1.0.1-test.901/Headphoner-901.zip ]] || fail 'download addresses'

# The signature must really cover the merged feed.
sed -i '' 's/<sparkle:channel>test/<sparkle:channel>none/' "$tmp/feed.xml"
if printf '%s' "$SPARKLE_ED_PRIVATE_KEY" | "$SPARKLE_DIR/bin/sign_update" --verify --ed-key-file - "$tmp/feed.xml" 2>/dev/null; then
  fail 'a changed feed still verifies'
fi
echo 'PASS: update feed with a release and a test version'
