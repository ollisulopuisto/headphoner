#!/bin/bash
# Make the signed update feed from the release's ZIP and, if there is one, a test version's.
# Usage: make_appcast.sh OUT RELEASE_TAG RELEASE_DIR [TEST_TAG TEST_DIR]
# Each directory holds one ZIP. Needs SPARKLE_DIR, SPARKLE_ED_PRIVATE_KEY and GITHUB_REPOSITORY.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
[[ $# -eq 3 || $# -eq 5 ]] || { sed -n 3p "$0" >&2; exit 1; }
: "${SPARKLE_DIR:?}" "${SPARKLE_ED_PRIVATE_KEY:?}" "${GITHUB_REPOSITORY:?}"
out=$1
# generate_appcast updates a feed that is already there; always start from nothing.
rm -f "$out" "$out.test"
trap 'rm -f "$out.test"' EXIT
generate() { # feed tag directory [options]
  local feed=$1 tag=$2 dir=$3; shift 3
  printf '%s' "$SPARKLE_ED_PRIVATE_KEY" | "$SPARKLE_DIR/bin/generate_appcast" --ed-key-file - \
    --download-url-prefix "https://github.com/$GITHUB_REPOSITORY/releases/download/$tag/" \
    --link "https://github.com/$GITHUB_REPOSITORY/releases" \
    --maximum-versions 1 "$@" -o "$feed" "$dir"
}
generate "$out" "$2" "$3"
if [[ $# -eq 5 ]]; then
  generate "$out.test" "$4" "$5" --channel test
  python3 -I "$here/appcast.py" merge "$out" "$out.test"
  printf '%s' "$SPARKLE_ED_PRIVATE_KEY" | "$SPARKLE_DIR/bin/sign_update" --ed-key-file - "$out"
fi
cat "$out"
# The app requires a signed feed, signed archives and its bundle ID.
printf '%s' "$SPARKLE_ED_PRIVATE_KEY" | "$SPARKLE_DIR/bin/sign_update" --verify --ed-key-file - "$out" \
  || { echo '::error::The feed signature does not verify' >&2; exit 1; }
[[ $(grep -c '<item>' "$out") -eq $(grep -c 'sparkle:edSignature=' "$out") ]] \
  || { echo '::error::An archive is not signed' >&2; exit 1; }
grep -q '<sparkle:bundleIdentifier>local.jackpeq.prototype</sparkle:bundleIdentifier>' "$out" \
  || { echo '::error::Feed lacks the bundle identifier' >&2; exit 1; }
