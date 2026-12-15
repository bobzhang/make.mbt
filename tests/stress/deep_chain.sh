#!/bin/sh
# Stress regression test (P0-1): 10,000-deep linear dependency chain.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
MAKE_BIN=${1:-"$root/scripts/wasm/make"}
DEPTH=${2:-10000}

tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

python3 - "$DEPTH" "$tmpdir/Makefile" <<'PY'
import sys
depth = int(sys.argv[1])
out = sys.argv[2]
with open(out, "w") as f:
    f.write("all: t0\n")
    for i in range(depth):
        f.write(f"t{i}: t{i + 1}\n\t@true\n")
    f.write(f"t{depth}:\n\t@echo base\n")
PY

"$MAKE_BIN" -f "$tmpdir/Makefile" -n > "$tmpdir/out.txt"
first=$(head -n 1 "$tmpdir/out.txt")
if [ "$first" != "echo base" ]; then
  echo "FAIL: deep_chain ($DEPTH) with $MAKE_BIN: expected first line 'echo base', got '$first'" >&2
  exit 1
fi
lines=$(wc -l < "$tmpdir/out.txt" | tr -d ' ')
expected=$((DEPTH + 1))
if [ "$lines" -ne "$expected" ]; then
  echo "FAIL: deep_chain ($DEPTH) with $MAKE_BIN: expected $expected lines, got $lines" >&2
  exit 1
fi
echo "PASS: deep_chain ($DEPTH) with $MAKE_BIN"
