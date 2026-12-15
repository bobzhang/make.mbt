# Re-Review: `make.mbt` (GNU Make 4.4.90 → MoonBit Port)

**Reviewed commit:** `0401f0f` (`main`, after 10 fix commits since `REVIEW.md` at `af9b338` / `78c1027`)
**Reference C source:** `.repos/make/src` (GNU Make 4.4.90, commit `c63a5bc6`)
**Targets evaluated:** `scripts/wasm/make` (`moonrun`, primary) and `scripts/native/make`

---

## Executive Summary

The 10 fix commits since `REVIEW.md` made major genuine progress:

- **Test suites:** All **59 / 59** MoonBit unit tests pass on both `wasm` and `native`. All three stress/benchmark scripts (`tests/stress/deep_chain.sh`, `tests/stress/deep_call.sh`, `tests/stress/perf.sh`) pass on both `wasm` and `native`, cutting the 5,000-target no-op rebuild from 2.72s → **1.020s** on `wasm` and 0.86s → **0.335s** on `native`. Both full GNU Make Perl suites (`scripts/run-gnu-tests.sh wasm` and `scripts/run-gnu-tests.sh native`) pass **3,877 / 3,886 (99.77%)**, with the same 9 macOS `/usr/bin/ar` + `ranlib` failures in `features/archives`.
- **Verification of `REVIEW.md` fixes:** Of the 25 items marked `FIXED` in `REVIEW.md`, **19 are verified fixed**, **5 are only partially fixed or regressed on edge cases** (`P0-1`, `P1-11`, `P2-1`, `P2-4`, `P2-5`), and **1 (`P0-2`) is NOT fixed — its surrogateescape fix regressed into broader crashes on both `wasm` and `native`**.
- **New / remaining issues identified:** **2 P0**, **5 P1**, and **4 P2** findings:
  - **P0-1 (regression in `P0-2`):** PEP 383 lone low surrogates (`U+DC80..U+DCFF`) produced by `os_bytes_to_string_slice()` are rejected by MoonBit's stdlib host boundaries. Rerunning `REVIEW.md`'s exact P0-2 repro (`@echo $(B)` / `@printf '%s\n' '$(X)'`) still crashes `scripts/wasm/make` (`rc=1`, `argv_array_add_entry/unix failed: Inval`), exporting a raw-byte variable crashes `wasm` (`env_add_entry failed: Inval`), passing it to `$(wildcard $(B))` crashes `wasm` (`make_statx_job failed: Inval`) AND **aborts `scripts/native/make` with `SIGABRT` (`rc=-6`, `invalid surrogate pair`)**, and `native` silently drops `argv` entries containing lone surrogates.
  - **P0-2 (regression in `P0-1`):** `expand_string_into()` (`engine/expand.mbt:513-518`) retries `try_expand_string_sync()` at *every* level of `expand_string_into_async()`, turning any recursive `$(call)` that hits an async builtin (`$(wildcard)`, `$(shell)`, `$(info)`, `$(eval)`, `$(file)`) into **$O(D^2)$ / $O(D^3)$ re-expansion** (`depth=1000` with `wordlist` times out > 15s) and turning `f = $(if $(1),$(f))` (`EXP_COUNT_MAX` exhaustion) into a **~537M-step hang** on both `wasm` and `native`. Additionally, `try_recursively_expand_sync()` and `func_call_sync()` save/restore `v.exp_count` and `v.expanding`, diverging from C `expand.c:199,251` / `function.c:2689`.
  - **P1 regressions & gaps:** `build_reexec_args()` corrupts short options whose attached values contain `'f'` (e.g., `-C/tmp/from_dir -f Makefile`); unwrapped `@io.ReaderError`/`WriterError.TransportError` breaks `SIGPIPE` (`make -n | head -n 1` prints internal error & exits 2) and `$(file <dir)`; `native` leaks `opendir: Permission denied` on `0111` dirs; `dir_contents_by_id` buckets by mutable `mtime` (breaking `(dev, ino)` dedup whenever a directory is modified); `wasm` still stack-overflows at dep depth 500 when `ulimit -H -s 8192`.

---

## 1. Test Suite & Stress Benchmark Verification

### MoonBit Unit Tests
- `moon test --target wasm`: **59 / 59 passed** (0 failed)
- `moon test --target native`: **59 / 59 passed** (0 failed)

### Full GNU Make 4.4.90 Perl Suite
| Command | Passed / Total | Scripts | Duration | Failures |
| --- | ---: | --- | ---: | --- |
| `scripts/run-gnu-tests.sh wasm` | **3,877 / 3,886 (99.77%)** | 135 ok, 1 failed, 6 N/A | 12m04s | `features/archives` (7/16; macOS `/usr/bin/ar` + `ranlib`) |
| `scripts/run-gnu-tests.sh native` | **3,877 / 3,886 (99.77%)** | 135 ok, 1 failed, 6 N/A | 3m19s | `features/archives` (7/16; macOS `/usr/bin/ar` + `ranlib`) |

### Stress & Performance Suites (`tests/stress/*.sh`)
All 6 runs exited `0` (PASS) on an idle host:

| Script | `scripts/wasm/make` | `scripts/native/make` |
| --- | --- | --- |
| `tests/stress/deep_chain.sh` (depth 10,000) | **PASS** | **PASS** |
| `tests/stress/deep_call.sh` (depth 3,000) | **PASS** | **PASS** |
| `tests/stress/perf.sh` — 5,000-target no-op rebuild | **1.020s** (runs: 1.035s, 1.020s; ≤ 1.20s) | **0.335s** (runs: 0.336s, 0.335s; ≤ 1.00s) |
| `tests/stress/perf.sh` — 5,000-target `-B -n` dry-run | **1.215s** | **0.501s** |
| `perf.sh` `V15` (4,000 targets on 1 rule) | 0.174s | 0.030s |
| `perf.sh` `S7` (5,000 separate dep lines) | 0.301s | 0.060s |
| `perf.sh` `V14` (4,000×4,000 `$(filter-out)`) | 0.158s | 0.026s |
| `perf.sh` `V16` (`--shuffle=1` 4,000 goals) | 0.249s | 0.060s |
| `perf.sh` `S6` (2,000 pattern-specific vars) | 0.185s | 0.031s |
| `perf.sh` `fnmatch` (`*a*a*a*a*a*a*a*a*b` on 36 `a`s+`c`) | 0.157s | 0.027s |

---

## 2. Verification of Every `FIXED` Item in `REVIEW.md`

Every item marked `FIXED` in `REVIEW.md` was re-tested on both `scripts/wasm/make` and `scripts/native/make`:

| Item | Claimed Status | Verified Status | Evidence (`wasm` & `native`) |
| --- | --- | --- | --- |
| **P0-1** | FIXED | **PARTIAL / REGRESSED** | `deep_chain.sh` (10k) and `deep_call.sh` (3k) pass on macOS, **but** async `$(call)` now has $O(D^2)$/$O(D^3)$ blowup & `EXP_COUNT_MAX` hang (**P0-2** below), and `wasm` still crashes at chain depth 500 under `ulimit -H -s 8192` (**P1-5** below). |
| **P0-2** | FIXED | **NOT FIXED / REGRESSED** | `$(info)` and `$(file >)` round-trip raw bytes, **but** rerunning `REVIEW.md`'s exact repro (`@echo $(B)`) still crashes `wasm` (`rc=1`, `argv_array_add_entry/unix failed: Inval`), `native` drops `@printf '%s\n' '$(X)'` to `""`, `export` crashes `wasm` (`env_add_entry failed: Inval`), and `$(wildcard $(B))` crashes `wasm` (`make_statx_job failed: Inval`) AND **`SIGABRT`s `native`** (`rc=-6`, `invalid surrogate pair`) (**P0-1** below). |
| **P0-3** | FIXED | **VERIFIED FIXED** | `TMPDIR=reltmp ... -C sub -f -` exits `0`, outputs `ok_p03`, leaves zero temp files in `reltmp/` or `sub/reltmp/` on both targets. |
| **P0-4** | FIXED | **VERIFIED FIXED** | `HOME := .../fakehome` + `$(wildcard ~/hello.txt)` and `$(wildcard lib.a(*.o))` expand properly on both targets. |
| **P0-5** | FIXED | **VERIFIED FIXED** | `$(shell ! false)` → `BS=0`, `$(shell unset FOO)` → `CS=0`, `$(shell ./noshebang)` (`ENOEXEC`) → `ES=0 E=[from_enoexec]`, `SHELL := /bin/sh -e` → `D=[hi]` on both targets. |
| **P1-1** | FIXED | **VERIFIED FIXED** | Symlinked `/tmp/.../gmake -v` prints `GNU Make 4.4.90`; `--bogus-opt` prefixes invoked symlink path; relative `./scripts/*/make` resolves `$(MAKE)` cleanly on both targets. |
| **P1-2** | FIXED | **VERIFIED FIXED** | `-include $(lastword $(MAKEFILE_LIST))` immediately exits `2` with `Makefile:1: *** Too many open files.  Stop.` even when a recipe target exists, on both targets. |
| **P1-3** | FIXED | **VERIFIED FIXED** | `.DEFAULT_GOAL := *.t` matches `foo.t` and runs `matched_glob` on both targets. |
| **P1-4** | FIXED | **VERIFIED FIXED** | `.ONESHELL:` + `sh s.sh` echoes `sh s.sh\nfrom_script\n` on both targets. |
| **P1-5** | FIXED | **VERIFIED FIXED** | `-L` on circular symlink emits `make: stat: loop_a: Too many levels of symbolic links` and runs `loop_a` rule on both targets. |
| **P1-6** | FIXED | **VERIFIED FIXED** | Unwritable `TMPDIR` emits warning exactly once; `all: ; @echo hi; sleep 2 &` with `-O -j2` completes in 0.168s (`wasm`) / 0.033s (`native`); `2>&1` preserves `out1\nerr1\nout2\n` interleaving. |
| **P1-7** | FIXED | **VERIFIED FIXED** | `SIGINT` (both direct and process-group) exits `-2`, prints `Interrupt`, and deletes `target.out`; `SIGTERM` exits `-15`, prints `Terminated`, and deletes `target.out` on both targets. |
| **P1-8** | FIXED | **VERIFIED FIXED** | `.DELETE_ON_ERROR` leaves `tgt.out` intact when recipe line 2 fails to spawn (`pid < 0`) on both targets. |
| **P1-9** | FIXED | **VERIFIED FIXED*** | `-j ""` rejected; `-j 3000000000` & `-j 4294967295` preserved unsigned; `--bogus=123` prints full arg; `--jobserver-style=bogus -j2`, `--sync-mutex=bogus`, `--jobserver-auth=bogus` validated; `-l 1e2` → `-l100`, `-l 5e-1` → `-l0.5`. (*Minor caveat: `--jobserver-style=bogus` without `-j` also fatals; see **P2-3**.) |
| **P1-10** | FIXED | **VERIFIED FIXED*** | `make -p -n` prints local calendar timestamps (`TZ=UTC`, `TZ=America/New_York`), `SIMPLE := a$$b`, `WS := $(subst ,,   )`, `private`, `(from '...', line N)`, `define ML...endef`, `# Directories`, `# Implicit Rules` with `(%.1f%)`, `# Files` with status/vars/hash stats, `# VPATH`, `# No strcache buffers` in exact GNU section order. (*Minor caveat: POSIX `TZ=EST5` falls back to UTC; see **P2-3**.) |
| **P1-11** | FIXED | **PARTIAL (`native` stderr leak)** | `os_resolve_path("")` and `0111` chdir succeed (`rc=0`, `ok_0111`) on both targets, **but** `native` prints spurious `opendir: Permission denied` to `stderr` on `0111` dirs (**P1-3** below). |
| **P1-12** | FIXED | **VERIFIED FIXED** | `$(wildcard \.hid*)` matches `.hidden`; UTF-8 archive member `café.o` round-trips cleanly on both targets. |
| **P1-13** | FIXED | **VERIFIED FIXED** | `SIGBUS` → `Bus error`, `SIGUSR1` → `User defined signal 1`, `.LIBPATTERNS` → `lib%.dylib lib%.a`, `MAKE_TERMOUT`/`MAKE_TERMERR` → `/dev/ttys...` (`default`) in a PTY, lowercase `archive member '...' may be bogus; not deleted`, and `format_skew_seconds` `1e+02` verified on both targets. |
| **P1-14** | FIXED | **VERIFIED FIXED** | 5,000-target no-op rebuild: 1.020s (`wasm`) / 0.335s (`native`). |
| **P1-15** | FIXED | **VERIFIED FIXED** | All 6 super-linear stress cases run in 0.157s–0.301s (`wasm`) and 0.026s–0.060s (`native`). |
| **P2-1** | FIXED | **PARTIAL / REGRESSED** | Static alias dedup works, **but** bucketing `dir_contents_by_id` by `mtime` breaks deduplication whenever a recipe or `$(shell)` modifies the directory (**P1-4** below). |
| **P2-2** | FIXED | **VERIFIED FIXED** | Ignored spawn failure on line 1 + line 2 under `-j2 -O --trace` passes with synced `--trace` output and accurate job-slot accounting; `ENOEXEC` checks raw errno `8`. |
| **P2-3** | FIXED | **VERIFIED FIXED** | `--debug=b,v,j` diagnostic lines match GNU Make on both targets. |
| **P2-4** | FIXED | **PARTIAL / REGRESSED** | `output_set`, unmatched parens, `parse_numeric` overflow-first, POSIX `[[:alpha:]]` classes, macOS `.LIBPATTERNS`, `vpath_search(need_mtime=false)`, and `0600` temp file mode pass. **However**, `$(file <adir)` leaks `moonbitlang/core/async/io.ReaderError.TransportError` (**P1-2** below), and `ar_glob` still misses `FNM_PERIOD` after `/` (**P2-2** below). |
| **P2-5** | FIXED | **PARTIAL / REGRESSED** | `reset_variable_globals(init_defaults~)` and unit test suite expansion (59 tests) are clean, **but** the new `run_main()` catch-all regressed `SIGPIPE` (`make -n \| head -n 1` now prints `WriterError.TransportError` and exits `2`; **P1-2** below). |

---

## 3. New Bugs, Regressions, and Remaining Fidelity Gaps

### P0 — Crashes, Aborts, and Hangs

#### P0-1 `[wasm]` `[native]` `[regression]` — **FIXED** (`cf09b52`, `f40bf20`; `engine/review2_test.mbt`) — PEP 383 surrogateescape (`U+DC80..U+DCFF`) crashes `wasm` (`Inval`) on `argv`/`env`/FS calls, `SIGABRT`s `native` (`invalid surrogate pair`) on FS calls, and silently empties `argv` on `native`
- **Locations:** `engine/os.mbt:85-179` (`os_bytes_to_string_slice`), `engine/os.mbt:376-464` (`os_path_exists`/`os_file_kind`/`os_stat_mtime`/`os_read_dir`), `engine/os.mbt:913-1190` (`os_run_process_*`/`os_spawn_job_process`), `engine/function.mbt:572-582` (`bytes_to_make_string`) — C ref: `.repos/make/src/function.c:1574-1600`
- **Evidence / Repro:**
  Commit `7384f37` replaced the broken UTF-8 decoder with PEP 383 lone low surrogates (`0xDC80..0xDCFF`) inside MoonBit `String`s. While controlled `os_string_to_bytes()` paths (`$(info)`, `$(file >)`) decode/encode losslessly, MoonBit's stdlib (`@process`, `@xfs`, `@afs`) strictly requires valid UTF-16 `String`s with no lone surrogates. Consequently, **every** invalid byte from `$(shell)` or a makefile that touches a recipe, exported env var, or filesystem lookup now crashes or corrupts output — including `REVIEW.md`'s original P0-2 repros:
  ```sh
  # 1. Exact REVIEW.md P0-2 repro #1 (recipe argv):
  printf "B := \$(shell printf '\\\\364\\\\220\\\\200\\\\200xyz')\nall:\n\t@echo \$(B)\n" > /tmp/M1
  scripts/wasm/make -f /tmp/M1
  # exit 1, stderr: Error: moonbitlang/async.process/argv_array_add_entry/unix failed: Inval

  # 2. Exact REVIEW.md P0-2 repro #2 (native silently drops entire argument, including 'abc'):
  printf "X := \$(shell printf '\\\\377\\\\376abc')\nall:\n\t@printf '%%s\\\\n' '\$(X)'\n" > /tmp/M2
  scripts/native/make -f /tmp/M2 | od -tx1
  # outputs 0a (empty line — 'abc' is lost!)

  # 3. Exported variable with raw bytes breaks ALL subsequent recipes on wasm:
  printf "export X := \$(shell printf '\\\\377\\\\376abc')\nall:\n\t@echo hello\n" > /tmp/M3
  scripts/wasm/make -f /tmp/M3
  # exit 1, stderr: Error: moonbitlang/async.process/env_add_entry failed: Inval

  # 4. Filesystem lookup ($(wildcard) / $(realpath) / $(file)) crashes wasm AND SIGABRTs native:
  printf "B := \$(shell printf '\\\\377\\\\376xyz')\nW := \$(wildcard \$(B))\nall:\n\t@echo W=[\$(W)]\n" > /tmp/M4
  scripts/wasm/make -f /tmp/M4
  # exit 1, stderr: Error: moonbitlang/async.thread_pool/make_statx_job failed: Inval
  scripts/native/make -f /tmp/M4
  # exit -6 (SIGABRT!), stderr: invalid surrogate pair
  ```
- **Suggested Fix:**
  Add a helper `os_sanitize_utf16_for_host(s : String) -> String` in `engine/os.mbt` (replacing lone surrogates `U+D800..U+DFFF` with `U+FFFD` or stripping/escaping only at stdlib `String`-only boundaries, with a fast scan that returns `s` unchanged when no lone surrogates are present) and apply it at **every** `@process` (`prog`, `args`, `env`, `cwd`), `@xfs`, and `@afs` call in `engine/os.mbt` so lone surrogates can never trigger `Inval` or `SIGABRT`. Alternatively, if MoonBit exposes a `Bytes`-based `argv`/`env`/path API in future stdlib versions, pass `os_string_to_bytes(s)` directly; until then, sanitizing at the stdlib boundary guarantees zero VM crashes/aborts while keeping `$(info)`/`$(file >)`/in-memory Make operations lossless.

#### P0-2 `[wasm]` `[native]` `[perf]` `[regression]` — **FIXED** (`cf09b52`, `f40bf20`; `engine/review2_test.mbt`) — `expand_string_into` re-enters `try_expand_string_sync` at every async recursion level ($O(D^2)$/$O(D^3)$ blowup & `EXP_COUNT_MAX` hang), and sync path breaks `v.exp_count`/`v.expanding` semantics
- **Locations:** `engine/expand.mbt:276-324` (`try_recursively_expand_sync`), `engine/expand.mbt:507-519` (`expand_string_into`), `engine/function.mbt:1490-1510` (`func_call_sync`) — C ref: `.repos/make/src/expand.c:192-251`, `.repos/make/src/function.c:2682-2691`
- **Evidence / Repro:**
  1. **`expand_string_into` unconditionally calls `try_expand_string_sync` even when already inside `expand_string_into_async`:**
     When a recursive `$(call)` invokes an async builtin (`$(wildcard)`, `$(shell)`, `$(info)`, `$(eval)`, `$(file)`) at the leaf or hits `EXP_COUNT_MAX`, depth 0 runs the entire recursion synchronously and fails; it falls back to async depth 1, which calls `expand_string_into` and runs the remaining $D-1$ levels synchronously again, then depth 2 runs $D-2$ levels synchronously again, etc.
     - With $O(1)$ per step (`rec = $(if $(1),$(call rec,$(patsubst a%,%,$(1))),$(wildcard Makefile))`):
       - `wasm`: `D=50`: 0.200s → `D=150`: 0.328s → `D=300`: 0.941s → `D=600`: **4.961s** ($O(D^2)$)
       - `native`: `D=50`: 0.033s → `D=150`: 0.082s → `D=300`: 0.316s → `D=600`: **2.862s** ($O(D^2)$)
     - With `wordlist` ($O(D)$ per step, same shape as `tests/stress/deep_call.sh` with `$(wildcard Makefile)` at base case): `D=1000` **times out > 15s** ($O(D^3)$).
     - **2-line hang on `EXP_COUNT_MAX` exhaustion (both `wasm` and `native`):**
       ```sh
       printf 'f = $(if $(1),$(f))\nall:\n\t@echo [$(call f,x)]\n' > /tmp/M_hang
       scripts/wasm/make -f /tmp/M_hang     # hangs > 10s (~537M sync expansions!)
       scripts/native/make -f /tmp/M_hang   # hangs > 3s
       # Expected (GNU Make 4.4.90): immediately fatals with
       # /tmp/M_hang:1: *** recursive variable 'f' references itself (eventually).  Stop.
       ```
  2. **Broken `v.exp_count` / `v.expanding` restoration in sync path:**
     `try_recursively_expand_sync` (`expand.mbt:305-314`) saves and restores both `v.expanding` and `v.exp_count`, and `func_call_sync` (`function.mbt:1492,1508`) restores `v.exp_count = saved_exp_count` instead of C's `v->exp_count = 0` (`function.c:2689`). As a result, a variable expanded $2^{16} = 65{,}536$ times via `$(let)` (max depth 16, exceeding `EXP_COUNT_MAX = 32767`) silently succeeds instead of fatalling like GNU Make 4.4.90:
     ```sh
     python3 -c 'print("f = $(if $(N),$(let N,$(wordlist 2,999,$(N)),$(f) $(f)),x)\nN := " + " ".join(["a"]*16) + "\nall:\n\t@echo $(words $(call f))")' > /tmp/M_let
     scripts/wasm/make -f /tmp/M_let
     # outputs 65536 (GNU Make 4.4.90 fatals after 32767 expansions)
     ```
- **Suggested Fix:**
  1. Add a boolean flag (e.g. `in_async_expand_fallback : Ref[Bool]`) or split `expand_string_into_async` so recursive calls inside the async fallback path (`allocated_expand_string_async`, `expand_argument_async`, `recursively_expand_async`) stay on `expand_string_into_async` instead of re-entering `try_expand_string_sync`. Better yet, only invoke `try_expand_string_sync` at top-level `expand_string_into` calls when not already inside a failed sync fallback.
  2. For `v.exp_count` / `v.expanding`, only roll back state when `try_expand_string_sync` returns `false` (aborting to async fallback); on success, match C semantics (`v.expanding = false` in `try_recursively_expand_sync`, `v.exp_count = 0` in `func_call_sync`, and do not restore decremented `v.exp_count`).

---

### P1 — Functional, CLI, Portability, and Cache Bugs

#### P1-1 `[fidelity]` `[behavior]` — **FIXED** (`96ce1d0`, `f40bf20`; `engine/review2_wbtest.mbt`) — `build_reexec_args()` corrupts any short option with an attached argument containing `'f'` (e.g., `-C/tmp/from_dir`, `-I/tmp/foo`, `-Wfoo`, `-ofoo`) during makefile re-exec
- **Location:** `engine/main.mbt:1794-1855` (specifically line `1831`) — C ref: `.repos/make/src/main.c:2573-2684`
- **Evidence / Repro:**
  `build_reexec_args` scans every short-option token `a` with `str_index_char(a, 1, 'f'.to_int())` without parsing which short flags take arguments (`-C`, `-I`, `-E`, `-O`, `-W`, `-o`, `-j`, `-l`). When a makefile triggers re-exec and any earlier short option has an attached value containing the letter `'f'`, `build_reexec_args` rewrites that option's argument into `-<prefix>f<makefile>` and advances `mfidx`:
  ```sh
  mkdir -p /tmp/from_dir
  printf "include gen.mk\ngen.mk:\n\t@echo 'X := ok' > \$@\nall:\n\t@echo X=\$(X)\n" > /tmp/from_dir/Makefile
  scripts/wasm/make -C/tmp/from_dir -f Makefile --no-print-directory
  # exit 2, stderr: make: *** /tmp/fMakefile: No such file or directory.  Stop.
  scripts/native/make -C/tmp/from_dir -f Makefile --no-print-directory
  # exit 2, stderr: make: *** /tmp/fMakefile: No such file or directory.  Stop.
  ```
- **Suggested Fix:**
  Walk the short-option cluster character by character using `short_map` (`build_short_opt_map`): stop scanning as soon as a flag with `ReqArg` or `OptArg` other than `'f'` is encountered (skipping its separate `argv[i+1]` if `ReqArg` was at the end of the cluster), and stop scanning options entirely at `"--"`.

#### P1-2 `[wasm]` `[native]` `[regression]` — **FIXED** (`96ce1d0`, `f40bf20`; `engine/review2_test.mbt`, `engine/review2_wbtest.mbt`) — Unwrapped `@io.ReaderError`/`WriterError.TransportError` breaks `SIGPIPE` (`make -n | head -n 1`) and leaks internal error strings in `$(file <dir)`
- **Locations:** `engine/os.mbt:310-324` (`os_error_message`), `engine/os.mbt:752-754` (`os_file_read_text`), `engine/main.mbt:2713-2719` (`run_main`) — C ref: `.repos/make/src/function.c:2365-2395`, `.repos/make/src/output.c`
- **Evidence / Repro:**
  1. **Regressed `SIGPIPE` handling** (commit `91ffc2f` added the `run_main()` catch-all): piping `make` into `head -n 1` now prints an internal MoonBit error to `stderr` and exits `2` on both `wasm` and `native`:
     ```sh
     python3 -c 'print("all:\n" + ("\t@echo " + "x"*200 + "\n")*500)' > /tmp/M_sp
     scripts/wasm/make -f /tmp/M_sp -n 2>/tmp/sp.err | head -n 1 >/dev/null
     cat /tmp/sp.err
     # make: *** moonbitlang/core/async/io.WriterError.TransportError.  Stop.
     # (make exits 2 on both wasm and native instead of terminating cleanly on SIGPIPE/EPIPE)
     ```
  2. **`$(file <dir)` leaks internal `ReaderError.TransportError` instead of `Is a directory`:**
     ```sh
     mkdir -p /tmp/adir
     printf 'X := $(file </tmp/adir)\nall:\n\t@true\n' > /tmp/M_fdir
     scripts/wasm/make -f /tmp/M_fdir
     # exit 2, stderr: /tmp/M_fdir:1: *** read: /tmp/adir: moonbitlang/core/async/io.ReaderError.TransportError.  Stop.
     # Expected:       /tmp/M_fdir:1: *** read: /tmp/adir: Is a directory.  Stop.
     ```
- **Suggested Fix:**
  1. Inspect/unwrap `@io.ReaderError.TransportError(inner)` and `@io.WriterError.TransportError(inner)` inside `os_error_message()` (`engine/os.mbt:310`) so the underlying `@os_error.OsError` strerror (`Is a directory`, `Broken pipe`, etc.) is extracted.
  2. In `os_write_stdout` / `os_write_stdout_bytes` (or `run_main`), detect `EPIPE` (`BrokenPipe` / raw errno 32) on stdout and exit cleanly without printing `make: *** ...  Stop.` to stderr (matching POSIX `SIGPIPE` default termination).

#### P1-3 `[native]` `[fidelity]` — **FIXED** (`96ce1d0`, `f40bf20`; `engine/review2_test.mbt`) — `scripts/native/make` leaks spurious `opendir: Permission denied` to `stderr` on execute-only (`0111`) directories
- **Locations:** `engine/os.mbt:450-464` (`os_read_dir`), `engine/dir.mbt:53-55` (`populate_directory_contents`)
- **Evidence / Repro:**
  On `native`, calling `@xfs.read_dir(...)` on an unreadable directory (mode `0111` or `0000`) prints `opendir: Permission denied` directly to `stderr` from `moonbitlang/x/fs`'s native C runtime even though the MoonBit `IOError` is caught and ignored. This affects both `-C exec_only` (P1-11) and `$(wildcard ...)`:
  ```sh
  mkdir -p /tmp/u0111
  printf 'all:\n\t@echo ok_0111\n' > /tmp/u0111/Makefile
  chmod 0111 /tmp/u0111
  scripts/native/make -C /tmp/u0111 -f Makefile --no-print-directory
  # stdout: ok_0111
  # stderr: opendir: Permission denied   (wasm and GNU Make produce empty stderr!)

  printf 'W := $(wildcard /tmp/u0111/*)\nall:\n\t@echo W=[$(W)]\n' > /tmp/M_u
  scripts/native/make -f /tmp/M_u
  # stderr: opendir: Permission denied
  chmod 0755 /tmp/u0111
  ```
- **Suggested Fix:**
  Check readability before invoking `@xfs.read_dir(resolved)` (e.g., via `@xfs.can_read` if available, or by switching `os_read_dir` / directory population to `@afs.opendir` which raises a quiet `OsError` without calling C `perror("opendir")`).

#### P1-4 `[fidelity]` `[regression]` — **FIXED** (`96ce1d0`, `f40bf20`; `engine/review2_test.mbt`) — `dir_contents_by_id` buckets by mutable directory `mtime`, breaking `(dev, ino)` deduplication whenever a directory is modified
- **Location:** `engine/dir.mbt:29-32, 69-106` (`load_directory_contents`) — C ref: `.repos/make/src/dir.c:543-600`
- **Evidence / Repro:**
  To avoid hashing `@xfs.FileIdentity` (which only implements `Eq`), `dir_contents_by_id` is keyed by `os_stat_mtime(dir_name)`. Whenever a recipe or `$(shell)` creates/deletes a file inside a directory, the directory's `mtime` changes; subsequent lookups via an alias (e.g., symlink `link_sub -> sub`, or `sub/.`) miss the old `mtime` bucket and allocate a brand-new `DirectoryContents` with a distinct synthetic inode ID, splitting the cache and leaving stale entries in the old bucket:
  ```sh
  mkdir -p /tmp/pdc/sub && ln -s sub /tmp/pdc/link_sub
  touch /tmp/pdc/sub/old.txt && touch -t 202311140000 /tmp/pdc/sub
  cat <<'EOF' > /tmp/pdc/Makefile
  A := $(wildcard sub/*.txt)
  B := $(shell touch sub/new.txt)
  C := $(wildcard link_sub/*.txt)
  all: ; @echo A=[$(A)] C=[$(C)]
  EOF
  scripts/wasm/make -C /tmp/pdc -p -n --no-print-directory | grep 'sub ('
  # Output:
  # # sub (device 0, inode 2): 3 files, no impossibilities.
  # # link_sub (device 0, inode 3): 4 files, no impossibilities.
  # (Same directory receives two distinct inodes and diverged DirectoryContents!)
  ```
- **Suggested Fix:**
  Store `dir_contents_by_id` as an `Array[(@xfs.FileIdentity, DirectoryContents)]` (since `load_directory_contents` is only called on directory cache misses/invalidations and builds typically touch dozens to a few hundred distinct directories), scanning by `existing_fid == fid` regardless of `mtime`.

#### P1-5 `[wasm]` `[portability]` — **FIXED** (`2ad2b94`, `f40bf20`; `engine/review2_test.mbt`) — `update_file` ↔ `update_file_1` remains recursive; `scripts/wasm/make` still stack-overflows at depth 500 under `ulimit -H -s 8192`
- **Locations:** `engine/remake.mbt:427-443, 950-1099`, `scripts/wasm/make:31-65`
- **Evidence / Repro:**
  Commit `6467ba2` shrunk stack frames and raised `ulimit -S -s` up to 65,520 KB (passing `--stack-size $((soft - 4096))` to `moonrun`). On macOS (where the hard stack limit is 65,520 KB), depth 10,000 passes; however, in environments with an 8 MB hard stack limit (`ulimit -H -s 8192`, common in locked-down Linux containers/CI), `scripts/wasm/make` sets `--stack-size 4096` and still crashes between depth 450 and 500 (`native` passes depth 2,000 cleanly):
  ```sh
  python3 -c '
  print("all: t0")
  for i in range(500): print(f"t{i}: t{i+1}\n\t@true")
  print("t500:\n\t@echo base")
  ' > /tmp/M_500
  sh -c 'ulimit -S -s 8192; ulimit -H -s 8192; scripts/wasm/make -f /tmp/M_500 -n >/dev/null'
  # exit 1, stderr: Error: RangeError: Maximum call stack size exceeded
  # (depth 450 exits 0; depth 500 crashes; scripts/native/make passes depth 2000)
  ```
- **Suggested Fix:**
  Convert `update_file` ↔ `update_file_1` ↔ `check_dep` to an explicit heap-allocated frame stack (`Array[UpdateFrame]`) with an iterative driver loop so wasm depth is bounded by heap memory rather than `ulimit -H -s`.

---

### P2 — Minor Edge Cases & Diagnostics

#### P2-1 `[fidelity]` — **FIXED** (`ff1360d`, `f40bf20`; `engine/review2_test.mbt`) — Duplicate `--temp-stdin` guard off-by-one (`> 0` instead of `>= 0`) leaks the first temporary file
- **Location:** `engine/main.mbt:1452-1460` — C ref: `.repos/make/src/main.c:3256-3260`
- **Evidence / Repro:**
  `stdin_offset` initializes to `-1`, and the first `--temp-stdin` sets `stdin_offset.val = 0` (`arr.length() == 0`). Line 1453 checks `if stdin_offset.val > 0`, so a second `--temp-stdin` bypasses the fatal check, overwrites `stdin_offset` to `1`, executes both makefiles, and leaks the first temporary file:
  ```sh
  printf 'all:\n\t@echo ts1\n' > /tmp/ts1.mk
  printf 'all:\n\t@echo ts2\n' > /tmp/ts2.mk
  scripts/wasm/make --temp-stdin=/tmp/ts1.mk --temp-stdin=/tmp/ts2.mk
  # exit 0, stdout: ts2, /tmp/ts1.mk still exists (leaked)!
  # Expected: fatal "INTERNAL: multiple --temp-stdin options provided!"
  ```
- **Suggested Fix:** Change `if stdin_offset.val > 0` to `if stdin_offset.val >= 0` at `engine/main.mbt:1453`.

#### P2-2 `[fidelity]` — **FIXED** (`ff1360d`, `f40bf20`; `engine/review2_test.mbt`) — `fnmatch_component(..., pathname=true)` does not enforce `FNM_PERIOD` after `/`
- **Location:** `engine/dir.mbt:325-435` (`fnmatch_component`, `fnmatch_iter`), called by `engine/ar.mbt:153` (`ar_glob`) — C ref: GNU `fnmatch(..., FNM_PATHNAME | FNM_PERIOD)`
- **Evidence / Repro:**
  `fnmatch_component` only checks leading `'.'` at index `0` (`name[0] == '.'`), not after `'/'` when `pathname=true`. An archive member `dir/.hidden` is erroneously matched by `$(wildcard lib.a(dir/*))`:
  ```sh
  python3 -c '
  nm = b"dir/.hidden\x00"
  hdr = f"#1/{len(nm)}".encode().ljust(16) + b"1700000000  0     0     100644  " + str(len(nm)+2).encode().ljust(10) + b"`\n"
  open("/tmp/lib_p.a", "wb").write(b"!<arch>\n" + hdr + nm + b"hi")
  '
  printf '$(info M1=[$(wildcard /tmp/lib_p.a(dir/*))])\nall:\n\t@true\n' > /tmp/M_arper
  scripts/wasm/make -f /tmp/M_arper
  # Output:   M1=[/tmp/lib_p.a(dir/.hidden)]
  # Expected: M1=[/tmp/lib_p.a(dir/*)]  (wildcard '*' must not match '.' after '/')
  ```
- **Suggested Fix:** In `fnmatch_iter`, when `pathname && name[ni] == '.' && ni > 0 && name[ni - 1] == '/'`, disallow `*`, `?`, `[...]` (and `*` backtracking over it) from matching `name[ni]`, requiring an explicit `.` or `\.` in `pat`.

#### P2-3 `[fidelity]` — **FIXED** (`ff1360d`, `f40bf20`; `engine/review2_test.mbt`) — `--jobserver-style=bogus` rejected without `-j`, and POSIX `TZ` strings ignored in `make -p`
- **Locations:** `engine/main.mbt:2329-2336`, `engine/os.mbt:1486-1506` — C ref: `.repos/make/src/main.c:2191`, `.repos/make/src/file.c` (`localtime`)
- **Evidence / Repro:**
  1. `scripts/wasm/make --jobserver-style=bogus` (without `-j`) exits `2` with `unknown jobserver auth style 'bogus'`; GNU Make `main.c:2191` only validates `jobserver_style` when `job_slots > 1`.
  2. `TZ=EST5 scripts/wasm/make -p -n` prints UTC time (`10:23:22` instead of `05:23:22`) because `resolve_local_zone()` only loads IANA TZif files and falls back to `@time.utc_zone` on POSIX `STDoffset[DST]` strings.
- **Suggested Fix:** Guard the `jobserver_style` check with `if job_slots.val != 1U` (or `job_slots.val > 1U`) at `engine/main.mbt:2330`; optionally parse simple POSIX `STD[+-]HH[:MM]` offsets in `resolve_local_zone()`.

#### P2-4 `[fidelity]` `[reliability]` — **FIXED** (`ff1360d`, `f40bf20`; `engine/review2_test.mbt`) — PID-less PRNG seed for `GmXXXXXX` temp files and non-atomic 0-byte `os_touch_file`
- **Locations:** `engine/os.mbt:862-899, 1255-1271, 1300-1378`
- **Evidence:**
  1. `os_create_output_tmpfile()` / `os_check_tmpdir_writable()` / `os_create_temp_stdin_file()` generate `GmXXXXXX` names using `make_rand()`, which is not mixed with a PID or per-process entropy. Concurrent sub-makes started in the same tick will collide on the same initial sequence (tolerated up to 64 attempts by `CreateNew`, failing under heavy `-O -jN` sub-make bursts).
  2. `os_touch_file()` (`engine/os.mbt:1267-1270`) updates an empty file by closing it, writing `" "` via `CreateOrTruncate`, then re-opening with `CreateOrTruncate` (non-atomic and always reported as `"touch: open: "` at `engine/remake.mbt:1366` even on read/write failure).
- **Suggested Fix:** Seed or mix `make_rand()` with `@env.now()` nanoseconds/counter + a per-call salt; in `os_touch_file`, perform the 1-byte write and truncate on the already-open handle (or return `(phase, msg)` like `os_file_write_text`).
