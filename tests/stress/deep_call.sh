#!/bin/sh
# Stress regression test (P0-1): 3,000-deep recursive $(call) expansion.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
MAKE_BIN=${1:-"$root/scripts/wasm/make"}
DEPTH=${2:-3000}

tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

python3 - "$DEPTH" "$tmpdir/Makefile" <<'PY'
import sys
depth = int(sys.argv[1])
out = sys.argv[2]
with open(out, "w") as f:
    f.write("rec = $(if $(1),$(call rec,$(wordlist 2,99999,$(1))),done)\n")
    f.write("LIST := " + " ".join(["a"] * depth) + "\n")
    f.write("all:\n\t@echo $(call rec,$(LIST))\n")
PY

out=$("$MAKE_BIN" -f "$tmpdir/Makefile")
if [ "$out" != "done" ]; then
  echo "FAIL: deep_call ($DEPTH) with $MAKE_BIN: expected 'done', got '$out'" >&2
  exit 1
fi
echo "PASS: deep_call ($DEPTH) with $MAKE_BIN"
