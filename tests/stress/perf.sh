#!/bin/sh
# Performance & super-linear scaling regression suite (P1-14, P1-15).
# Usage: tests/stress/perf.sh [MAKE_BIN] [NOOP_MAX_SEC]
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
MAKE_BIN=${1:-"$root/scripts/wasm/make"}
NOOP_MAX_SEC=${2:-"1.2"}

tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

python3 - "$MAKE_BIN" "$NOOP_MAX_SEC" "$tmpdir" <<'PY'
import os, subprocess, sys, time

make_bin = os.path.abspath(sys.argv[1])
noop_max = float(sys.argv[2])
base = sys.argv[3]

def run_timed(cmd, cwd, expect_stdout=None):
    t0 = time.perf_counter()
    r = subprocess.run(cmd, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    dt = time.perf_counter() - t0
    if r.returncode != 0:
        raise RuntimeError(
            f"FAILED ({r.returncode}): {cmd}\nstderr:\n{r.stderr.decode(errors='replace')}"
        )
    if expect_stdout is not None:
        out = r.stdout.decode(errors="replace")
        if out != expect_stdout:
            raise RuntimeError(
                f"OUTPUT MISMATCH for {cmd}: expected {expect_stdout!r}, got {out[:200]!r}"
            )
    return dt

print(f"=== Performance Benchmark: {make_bin} ===")

# 1. 5,000-target project benchmark (REVIEW.md Area d)
proj = os.path.join(base, "proj5000")
N = 5000
os.makedirs(os.path.join(proj, "src"))
os.makedirs(os.path.join(proj, "obj"))
for k in range(15):
    os.makedirs(os.path.join(proj, f"alt{k}"))
t_old = time.time() - 100
t_mid = time.time() - 50
t_new = time.time() - 10
for i in range(N):
    for rel, ts in [(f"src/f{i}.c", t_old), (f"src/f{i}.h", t_old), (f"obj/f{i}.o", t_mid)]:
        p = os.path.join(proj, rel)
        with open(p, "w"):
            pass
        os.utime(p, (ts, ts))
app = os.path.join(proj, "app")
with open(app, "w"):
    pass
os.utime(app, (t_new, t_new))
with open(os.path.join(proj, "Makefile"), "w") as f:
    objs = " ".join(f"obj/f{i}.o" for i in range(N))
    f.write(f"OBJS := {objs}\n")
    f.write("app: $(OBJS)\n\t@touch $@\n")
    for k in range(15):
        f.write(f"obj/%.o: alt{k}/%.x\n\t@touch $@\n")
    f.write("obj/%.o: src/%.c src/%.h\n\t@touch $@\n")
    for i in range(N):
        f.write(f"obj/f{i}.o: src/f{(i + 1) % N}.h\n")

# Warm once, then take best of 2 runs to avoid cold-cache jitter.
t_noop_1 = run_timed([make_bin], proj)
t_noop_2 = run_timed([make_bin], proj)
t_noop = min(t_noop_1, t_noop_2)
t_dry = run_timed([make_bin, "-B", "-n"], proj)
print(f"5000-target no-op rebuild: {t_noop:.3f}s (runs: {t_noop_1:.3f}s, {t_noop_2:.3f}s; limit <= {noop_max:.2f}s)")
print(f"5000-target -B -n dry-run: {t_dry:.3f}s")
if t_noop > noop_max:
    raise RuntimeError(f"5000-target no-op rebuild took {t_noop:.3f}s > {noop_max:.2f}s limit")

# 2. P1-15 V15: K=4,000 targets on a single rule
d_v15 = os.path.join(base, "v15")
os.makedirs(d_v15)
with open(os.path.join(d_v15, "Makefile"), "w") as f:
    f.write(" ".join(f"t{i}" for i in range(4000)) + ":\n\t@echo ok\n")
t_v15 = run_timed([make_bin, "t0"], d_v15, expect_stdout="ok\n")
print(f"P1-15 V15 (4000 targets on 1 rule): {t_v15:.3f}s")

# 3. P1-15 S7: N=5,000 separate dep lines on one target
d_s7 = os.path.join(base, "s7")
os.makedirs(d_s7)
with open(os.path.join(d_s7, "Makefile"), "w") as f:
    f.write(".PHONY: all " + " ".join(f"d{i}" for i in range(5000)) + "\n")
    f.write("all:\n\t@echo done\n")
    for i in range(5000):
        f.write(f"all: d{i}\n")
    for i in range(5000):
        f.write(f"d{i}:\n")
t_s7 = run_timed([make_bin], d_s7, expect_stdout="done\n")
print(f"P1-15 S7 (5000 separate dep lines): {t_s7:.3f}s")

# 4. P1-15 V14: $(filter-out) 4,000 non-matching literal patterns x 4,000 words
d_v14 = os.path.join(base, "v14")
os.makedirs(d_v14)
with open(os.path.join(d_v14, "Makefile"), "w") as f:
    f.write("PATS := " + " ".join(f"p{i}" for i in range(4000)) + "\n")
    f.write("WORDS := " + " ".join(f"w{i}" for i in range(4000)) + "\n")
    f.write("OUT := $(words $(filter-out $(PATS),$(WORDS)))\n")
    f.write("all:\n\t@echo $(OUT)\n")
t_v14 = run_timed([make_bin], d_v14, expect_stdout="4000\n")
print(f"P1-15 V14 (4000x4000 filter-out):   {t_v14:.3f}s")

# 5. P1-15 V16: --shuffle=1 on 4,000 goals
d_v16 = os.path.join(base, "v16")
os.makedirs(d_v16)
goals = [f"g{i}" for i in range(4000)]
with open(os.path.join(d_v16, "Makefile"), "w") as f:
    f.write(".PHONY: " + " ".join(goals) + "\n")
    for g in goals:
        f.write(f"{g}:\n")
t_v16 = run_timed([make_bin, "--shuffle=1", "-s"] + goals, d_v16, expect_stdout="")
print(f"P1-15 V16 (--shuffle=1 4000 goals): {t_v16:.3f}s")

# 6. P1-15 S6: 2,000 pattern-specific variables
d_s6 = os.path.join(base, "s6")
os.makedirs(d_s6)
with open(os.path.join(d_s6, "Makefile"), "w") as f:
    for i in range(2000):
        f.write(f"p{i:04d}_%.o: V := {i}\n")
    f.write("all:\n\t@echo ok\n")
t_s6 = run_timed([make_bin], d_s6, expect_stdout="ok\n")
print(f"P1-15 S6 (2000 pattern-spec vars):  {t_s6:.3f}s")

# 7. P1-15 fnmatch: pathological multi-star wildcard
d_fnm = os.path.join(base, "fnm")
os.makedirs(d_fnm)
with open(os.path.join(d_fnm, "a" * 36 + "c"), "w"):
    pass
with open(os.path.join(d_fnm, "Makefile"), "w") as f:
    f.write("W := $(wildcard *a*a*a*a*a*a*a*a*b)\n")
    f.write("all:\n\t@echo [$(W)]\n")
t_fnm = run_timed([make_bin], d_fnm, expect_stdout="[]\n")
print(f"P1-15 fnmatch (pathological *):     {t_fnm:.3f}s")

for name, dt in [
    ("V15", t_v15),
    ("S7", t_s7),
    ("V14", t_v14),
    ("V16", t_v16),
    ("S6", t_s6),
    ("fnmatch", t_fnm),
]:
    if dt > 1.0:
        raise RuntimeError(f"Super-linear stress test {name} took {dt:.3f}s > 1.0s")

print(f"PASS: perf suite with {make_bin}")
PY
