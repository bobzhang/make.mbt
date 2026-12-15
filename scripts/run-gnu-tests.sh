#!/bin/sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
target=${1:-wasm}
if [ "$#" -gt 0 ]; then
  shift
fi
export PATH="$HOME/.moon/bin:$PATH"
moon build --release --target "$target" cmd/make || exit 1
work="$root/_build/gnu-tests-$target"
rm -rf "$work"
mkdir -p "$work"
cp -R "$root/tests/gnu/." "$work/"
sed -e 's/@[A-Z_]*@//g' "$work/config-flags.pm.in" > "$work/config-flags.pm"
cd "$work" || exit 1
perl run_make_tests.pl -make "$root/scripts/$target/make" "$@" 2>&1 | tee "$work/results.log"
echo "=== Summary ==="
awk '
/FAILED \([0-9]+\/[0-9]+ passed\)/ {
  s = $0
  sub(/.*FAILED \(/, "", s)
  sub(/ passed\).*/, "", s)
  split(s, a, "/")
  passed += a[1]
  total += a[2]
  failed_lines[++nf] = $0
}
/ok +\([0-9]+ passed\)/ {
  s = $0
  sub(/.*ok +\(/, "", s)
  sub(/ passed\).*/, "", s)
  passed += s
  total += s
}
END {
  printf "Total passed: %d / %d\n", passed + 0, total + 0
  if (nf > 0) {
    print "Failed scripts:"
    for (i = 1; i <= nf; i++) print "  " failed_lines[i]
  }
}
' "$work/results.log"
exit 0
