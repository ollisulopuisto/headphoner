#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Parse shell and Python sources without creating caches or running either language's scripts.
while IFS= read -r -d '' file; do bash -n "$file"; done < <(git ls-files -z -- '*.sh')
python3 -I - <<'PY'
import ast
from pathlib import Path
import subprocess
for path in subprocess.check_output(['git', 'ls-files', '-z', '--', '*.py']).split(b'\0'):
    if path:
        file = Path(path.decode('utf-8'))
        ast.parse(file.read_bytes(), filename=str(file))
PY

if [[ ${1:-} == --portable ]]; then exit 0; fi
if [[ $# != 0 || $(uname -s) != Darwin ]]; then
  echo 'Run on a Mac for native static analysis, or pass --portable for shell/Python syntax checks.' >&2
  exit 1
fi

sdk=$(xcrun --sdk macosx --show-sdk-path)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/headphoner-lint.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
# Let warnings or analysis reports fail CI without needing a third-party linter install.
for file in src/app.m src/catalog.m src/engine.m src/peq.c; do
  args=()
  if [[ $file == *.m ]]; then args+=(-fobjc-arc); fi
  if ! xcrun --sdk macosx clang --analyze -isysroot "$sdk" -mmacosx-version-min=14.2 \
       -std=gnu17 -Wall -Wextra -Werror -Xclang -analyzer-output=text \
       ${args[@]+"${args[@]}"} "$file" -o "$tmp/report" 2>"$tmp/diagnostics"; then
    cat "$tmp/diagnostics" >&2; exit 1
  fi
  if [[ -s "$tmp/diagnostics" ]]; then cat "$tmp/diagnostics" >&2; exit 1; fi
done
printf '%s\n' 'PASS: shell/Python syntax and Clang static analysis'
