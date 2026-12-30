#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp "${TMPDIR:-/tmp}/headphoner.XXXXXXXX")
catalog=$(mktemp "${TMPDIR:-/tmp}/headphoner-catalog.XXXXXXXX")
trap 'rm -f "$out" "$catalog"' EXIT
${CC:-cc} -std=gnu17 -Wall -Wextra -Werror -O2 src/peq.c tests/test.c -lm -o "$out"
"$out"

${CC:-cc} -std=gnu17 -Wall -Wextra -Werror -O2 src/peq.c tests/catalog_check.c -lm -o "$catalog"
python3 -I tests/test_catalog.py "$catalog"

${CC:-cc} -std=gnu17 -Wall -Wextra -Werror -O2 tests/login_item.c -o "$out"
"$out"

python3 -I tests/test_benchmark_audio.py
python3 -I tests/test_appcast.py
if [[ $(uname -s) == Darwin ]]; then
    xcrun --sdk macosx clang -std=gnu17 -Wall -Wextra -Werror -fobjc-arc tests/preset_prefs.m -framework Foundation -o "$out"
    "$out"
fi
