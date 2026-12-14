#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp "${TMPDIR:-/tmp}/jackpeq.XXXXXXXX")
trap 'rm -f "$out"' EXIT
${CC:-cc} -std=gnu17 -Wall -Wextra -Werror -O2 src/peq.c tests/test.c -lm -o "$out"
"$out"
