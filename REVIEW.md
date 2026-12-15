# Code Review: `make.mbt` (GNU Make 4.4.90 → MoonBit Port)

**Reviewed commit:** `af9b338` (`main`)
**Reference C source:** `.repos/make/src` (GNU Make 4.4.90, commit `c63a5bc6`)
**Targets evaluated:** `scripts/wasm/make` (`moonrun`, primary) and `scripts/native/make`

---

## Executive Summary

`make.mbt` is an impressively faithful port of GNU Make 4.4.90 across ~22,100 lines of MoonBit, passing **3,877 / 3,886 (99.77%)** GNU Perl tests identically on `wasm` and `native` (with the only 9 failures attributable to macOS `/usr/bin/ar` + `ranlib` stripping empty stub `.o` files in `features/archives`). Module-to-C file alignment is clean, global state resets are thorough (modulo one duplication in `main.mbt`), and there are no unintended `TODO`/`FIXME` stubs.

However, auditing every `engine/*.mbt` module side-by-side against `.repos/make/src/*.c`, probing behavior outside the GNU suite, testing wasm runtime edge cases, and running 500–5,000 target benchmarks revealed **5 P0 issues**, **15 P1 issues**, and **5 P2 issue groups**:

- **Biggest wasm blocker (P0-1):** `scripts/wasm/make` crashes with `Error: RangeError: Maximum call stack size exceeded` at **dependency chain depth ≥ 42** or **recursive `$(call)` depth ≥ 40** (`native` succeeds at depth 5,000).
- **Hard wasm trap (P0-2):** Invalid 4-byte UTF-8 sequences in `$(shell ...)` output (e.g., `\xf4\x90\x80\x80`) cause `bytes_to_make_string()` to trap the wasm VM with `invalid code point / RuntimeError: unreachable`.
- **High-impact fidelity gaps (P0-3..P0-5):** Relative `TMPDIR` + `-C` + `-f -` fails and leaks temp files; `$(wildcard)` bypasses `parse_file_seq` (breaking Makefile `HOME` `~` expansion and archive member globbing); `$(shell)` duplicates a buggy subset of `construct_command_argv` (breaking `$(shell ! false)`, `$(shell unset ...)`, `SHELL := /bin/sh -e`, and `ENOEXEC`).
- **Performance (P1-14, P1-15):** A 5,000-target no-op rebuild takes **2.72s on wasm** (0.86s native vs 0.17s C `make` — ~16× slower), dominated by eager `dbs_print` string interpolation / `get_rule_defn()` even with debugging off, per-rule `str_slice` in `pattern_search`, and per-lookup `Bytes` allocation in `jhash_string`. Six super-linear algorithms ($O(K^2)$ target-list parsing, $O(N^2)$ dep-list appending, $O(M \times N)$ `$(filter)`/`$(filter-out)`, $O(N^2)$ `--shuffle` goal copy, $O(N^2)$ `create_pattern_var`, and $O(2^k)$ recursive `fnmatch`) were also confirmed.

---

## Prioritized Findings

### P0 — Crashes, Wasm Traps, and Core Semantic Breakage

#### P0-1 `[wasm]` `[perf]` **FIXED** (commits `7384f37`, `6467ba2`; tests: `tests/stress/deep_chain.sh`, `tests/stress/deep_call.sh`) — Wasm call-stack overflow at dependency depth ≥ 42 and `$(call)` depth ≥ 40
- **Locations:** `engine/remake.mbt:355-422` (`update_file`), `engine/remake.mbt:469-929` (`update_file_1`), `engine/remake.mbt:932-1170` (`check_dep`); `engine/expand.mbt:182-354` (`expand_string_internal`), `engine/function.mbt:1032-1104` (`func_call`)
- **Evidence / Repro:**
  Because every target-evaluation and variable-expansion step is `async`, MoonBit's wasm lowering creates large coroutine/JS call frames on `moonrun`. A simple linear chain of 42 targets or 40 recursive `$(call)` invocations crashes `scripts/wasm/make` while `scripts/native/make` handles depth 5,000:
  ```sh
  # Dependency chain depth 42:
  python3 -c '
  print("all: t0")
  for i in range(42): print(f"t{i}: t{i+1}\n\t@echo $$@")
  print("t42:\n\t@echo base")
  ' > /tmp/Makefile
  scripts/wasm/make -f /tmp/Makefile -n
  # exit 1, stderr: Error: RangeError: Maximum call stack size exceeded
  # (depth 41 exits 0; depth 42+ crashes; native passes depth 5000 in 1.63s)

  # Recursive $(call) depth 40:
  printf 'rec = $(if $(1),$(call rec,$(wordlist 2,999,$(1))),done)\nLIST := %s\nall:\n\t@echo $(call rec,$(LIST))\n' \
    "$(python3 -c 'print(" ".join(["a"]*40))')" > /tmp/Makefile
  scripts/wasm/make -f /tmp/Makefile -n
  # exit 1, stderr: Error: RangeError: Maximum call stack size exceeded
  ```
- **Suggested Fix:**
  1. Convert the `update_file` ↔ `update_file_1` ↔ `check_dep` mutual recursion in `engine/remake.mbt` to an explicit heap-allocated frame stack (`Array[UpdateFrame]`) with an iterative driver loop.
  2. Split out a synchronous fast path for `expand_string` / `expand_builtin_function` when no `$(shell)` is invoked (or use an explicit expansion stack / trampoline for `$(call)`), which simultaneously shrinks frame size and eliminates async overhead across the entire evaluator.
  3. Investigate hoisting large local blocks out of `update_file_1` (461 lines) and `pattern_search` (772 lines) to reduce wasm frame pressure.

#### P0-2 `[wasm]` `[fidelity]` **FIXED** (commit `7384f37`; test: `engine/os_test.mbt` `"os: surrogateescape decode and encode lossless round-trip"`) — Hard wasm trap (`RuntimeError: unreachable`) and binary corruption in `bytes_to_make_string()`
- **Resolution note:** Lossless PEP 383 surrogateescape codec (`os_bytes_to_string_slice`/`os_bytes_to_string`/`os_string_to_bytes`) applied to all controlled bytes↔String paths without `unsafe_to_char`. External MoonBit stdlib APIs that only accept/return `String` (process `argv`/`env`) remain `WONTFIX(stdlib String-only boundary, documented in PORTING_STATUS.md)`.
- **Location:** `engine/function.mbt:496-549` (`bytes_to_make_string`) — C ref: `.repos/make/src/function.c:1574-1600`
- **Evidence / Repro:**
  1. `bytes_to_make_string` decodes multi-byte UTF-8 sequences and calls `cp.unsafe_to_char()` without validating canonical UTF-8 bounds (`cp <= 0x10FFFF`, non-surrogate, non-overlong). A 4-byte sequence like `\xf4\x90\x80\x80` decodes to `0x110000` and traps the wasm VM; overlong `\xc0\x80` decodes to `U+0000`, bypassing the NUL warning scan at `engine/function.mbt:496-501`.
  2. Invalid single bytes (`\xff\xfe`) are widened as Latin-1 (`U+00FF U+00FE`), which later re-encodes as UTF-8 `\xc3\xbf\xc3\xbe`, corrupting raw bytes round-tripped through `$(shell)`.
  ```sh
  printf "B := \$(shell printf '\\\\364\\\\220\\\\200\\\\200xyz')\nall:\n\t@echo \$(B)\n" > /tmp/Makefile
  scripts/wasm/make -f /tmp/Makefile
  # exit 1, stderr:
  # invalid code point
  # RuntimeError: unreachable

  printf "X := \$(shell printf '\\\\377\\\\376abc')\nall:\n\t@printf '%%s\\\\n' '\$(X)'\n" > /tmp/Makefile
  scripts/wasm/make -f /tmp/Makefile | od -tx1
  # outputs c3 bf c3 be 61 62 63 0a (GNU make outputs ff fe 61 62 63 0a)
  ```
- **Suggested Fix:** Validate canonical ranges before `unsafe_to_char()` (`cp >= 0x80` for 2-byte, `cp >= 0x800 && !(0xD800..=0xDFFF)` for 3-byte, `0x10000..=0x10FFFF` for 4-byte) and fall back cleanly (e.g., byte-wise or U+FFFD) on invalid sequences so `unsafe_to_char()` can never trap. If exact raw-byte passthrough is needed across UTF-16 `String`s, adopt a consistent raw-byte encoding scheme or document the UTF-8 boundary.

#### P0-3 `[wasm]` `[behavior]` **FIXED** (commit `7384f37`; test: `engine/os_test.mbt` `"os: relative TMPDIR temp stdin file returns absolute path (P0-3)"`) — Relative `TMPDIR` + `-C` + `-f -` fails and leaks temporary files
- **Location:** `engine/os.mbt:775-808` (`os_create_temp_stdin_file`) vs `engine/os.mbt:731-736` (`os_check_tmpdir_writable`) — C ref: `.repos/make/src/main.c:1762-1814, 1938`
- **Evidence / Repro:**
  `os_create_temp_stdin_file` sets `let tmpdir = normalize_cwd_path(tmpdir_raw)` **without** calling `os_resolve_path(tmpdir_raw)` (unlike `os_check_tmpdir_writable` on line 736). Because logical `-C` does not `chdir(2)`, `@afs.write_binary` creates `reltmp/GmXXXXXX` relative to the *host* CWD, returns the relative path `"reltmp/GmXXXXXX"`, and then `eval_makefile` and `temp_stdin_unlink` resolve that relative path against `logical_cwd` (`sub/reltmp/GmXXXXXX`), failing to open the makefile and failing to unlink the leaked file:
  ```sh
  mkdir -p /tmp/w5/reltmp /tmp/w5/sub/reltmp
  printf 'all:\n\t@echo ok\n' | (cd /tmp/w5 && TMPDIR=reltmp scripts/wasm/make -C sub -f -)
  # exit 2:
  # make: reltmp/Gmcc7a31: No such file or directory
  # make: *** No targets specified and no makefile found.  Stop.
  # Leaked file remains in /tmp/w5/reltmp/Gmcc7a31
  ```
- **Suggested Fix:** Change `engine/os.mbt:780` to `let tmpdir = normalize_cwd_path(os_resolve_path(tmpdir_raw))` so the returned path is absolute and consistent across logical `-C` and cleanup.

#### P0-4 `[fidelity]` `[behavior]` **FIXED** (commit `1bb21c0`; tests: `engine/os_test.mbt` `"wildcard: Makefile HOME tilde expansion and escaped leading dot (P0-4, P1-12)"`, `engine/ar_test.mbt`) — `$(wildcard ...)` bypasses `parse_file_seq`, breaking Makefile `HOME` `~` expansion and archive member globbing
- **Locations:** `engine/dir.mbt:395-413` (`tilde_expand`), `engine/dir.mbt:422-425`, `engine/dir.mbt:562-589` (`string_glob`), `engine/function.mbt:1365` — C ref: `.repos/make/src/function.c:354-365`, `.repos/make/src/read.c:2981-3048, 3078-3434`
- **Evidence / Repro:**
  C's `string_glob` calls `PARSE_FILE_SEQ(..., MAP_NUL, NULL, PARSEFS_NOSTRIP|PARSEFS_NOCACHE|PARSEFS_EXISTS)`. `engine/dir.mbt:562-589` instead tokenizes manually and calls synchronous `dir.mbt:395` `tilde_expand()`, which reads host `os_get_env_var("HOME")` (ignoring Makefile `HOME`) and never parses archive member patterns (`lib.a(*.o)`):
  ```sh
  mkdir -p /tmp/v1/fakehome && touch /tmp/v1/fakehome/hello.txt
  printf 'HOME := /tmp/v1/fakehome\nall:\n\t@echo W=[$(wildcard ~/hello.txt)]\n' > /tmp/v1/Makefile
  scripts/wasm/make -C /tmp/v1
  # Output:   W=[]
  # Expected: W=[/tmp/v1/fakehome/hello.txt]
  ```
- **Suggested Fix:** Make `string_glob` `async` and implement it via `parse_file_seq_ns(line, 0, MAP_NUL, None, PARSEFS_NOSTRIP | PARSEFS_NOCACHE | PARSEFS_EXISTS)` in `dep.mbt`, removing the duplicate synchronous `tilde_expand` in `dir.mbt`.

#### P0-5 `[fidelity]` `[behavior]` **FIXED** (commit `1bb21c0`; test: `engine/os_test.mbt` `"shell: ! negation, POSIX builtins, SHELL with flags, and .ONESHELL fast-path echo (P0-5, P1-4)"`) — `$(shell)` / `!=` duplicates a buggy subset of `construct_command_argv`
- **Location:** `engine/function.mbt:564-711` (`try_direct_exec_argv`, `split_shellflags`, `func_shell_base`) — C ref: `.repos/make/src/function.c:1850-1915`, `.repos/make/src/job.c:2808-2816`
- **Evidence / Repro:**
  Instead of calling `job.mbt::construct_command_argv` as C does, `function.mbt` maintains a private 95-line copy with four bugs:
  1. `sh_meta_chars` (`function.mbt:566`) omits `'!'`, so `$(shell ! false)` tries to direct-exec a binary named `!`.
  2. `sh_builtins` (`function.mbt:569-573`) omits 12 POSIX builtins (`unset`, `ulimit`, `alias`, `bg`, `fc`, `fg`, `getopts`, `hash`, `jobs`, `return`, `unalias`, `until`).
  3. `SHELL` containing arguments (e.g., `SHELL := /bin/sh -e`) is passed verbatim as `prog` (`function.mbt:697`) instead of splitting executable + flags.
  4. Missing `ENOEXEC` `/bin/sh` fallback on extensionless scripts without `#!` (`function.mbt:700-711`).
  ```sh
  cat <<'EOF' > /tmp/Makefile
  B := $(shell ! false)
  BS := $(.SHELLSTATUS)
  C := $(shell unset FOO)
  CS := $(.SHELLSTATUS)
  SHELL := /bin/sh -e
  D := $(shell echo hi; false; echo never)
  all: ; @echo BS=$(BS) CS=$(CS) D=[$(D)]
  EOF
  scripts/wasm/make -f /tmp/Makefile
  # stderr:
  # make: !: No such file or directory
  # make: unset: No such file or directory
  # make: /bin/sh -e: No such file or directory
  # stdout: BS=127 CS=127 D=[]   (Expected: BS=0 CS=0 D=[hi])
  ```
- **Suggested Fix:** Remove `try_direct_exec_argv`/`split_shellflags`/`sh_meta_chars`/`sh_builtins` from `function.mbt` and delegate to `job.mbt::construct_command_argv(cmd, false, None, 0)` and the shared `ENOEXEC` fallback.

---

### P1 — Functional, CLI, Wasm, and Performance Bugs

#### P1-1 `[wasm]` `[wrapper]` **FIXED** (commit `7384f37`; test: `engine/os_test.mbt` `"wrapper: symlinked scripts/wasm/make resolves repo root and keeps argv0 (P1-1)"`) — Symlinked wrapper script fails to locate `make.wasm` / `make.exe`
- **Locations:** `scripts/wasm/make:2-13`, `scripts/native/make:2-13`
- **Evidence / Repro:**
  `here=$(cd "$(dirname "$0")" && pwd)` uses the symlink's directory rather than the symlink target's directory, so symlinking `scripts/wasm/make` into `/usr/local/bin/make` or `/tmp/gmake` fails immediately:
  ```sh
  ln -s /Users/dii/git/make.mbt/scripts/wasm/make /tmp/gmake
  /tmp/gmake -v
  # exit 1, stderr: Error: no such file
  ```
- **Suggested Fix:** Resolve symlinks on `$0` (e.g., `self="$0"; while [ -L "$self" ]; do ...; done` or `readlink -f` fallback) before computing `root`, while keeping the invoked `$0` path/basename for `--mbt-argv0` so `$(MAKE)` and error message prefixes reflect the invoked name.

#### P1-2 `[fidelity]` **FIXED** (commit `d24115a`; test: `engine/os_test.mbt` `"read: -include self-recursion immediately fatals with Too many open files (P1-2)"`) — `-include` self-recursion unwinds 512 frames instead of immediately fatalling on `EMFILE` / depth limit
- **Location:** `engine/read.mbt:1758-1769, 1811-1816` — C ref: `.repos/make/src/read.c:339-353`
- **Evidence / Repro:**
  C immediately calls `OS(fatal, reading_file, "%s", err)` on `EMFILE`/`ENFILE`/`ENOMEM` regardless of `RM_DONTCARE`. `read.mbt:1758-1760` returns `err_msg = Some("Too many open files")` without calling `fatal()`. On `-include $(lastword $(MAKEFILE_LIST))`, Make silently unwinds all 512 frames and either reports `make: *** No rule to make target 'Makefile'.  Stop.` (when no targets exist) or succeeds with exit 0 (when a target exists in a self-including `-include inc.mk`).
  ```sh
  printf -- '-include $(lastword $(MAKEFILE_LIST))\nX := 1\n' > /tmp/Makefile
  scripts/wasm/make -f /tmp/Makefile
  # stderr: make: *** No rule to make target 'Makefile'.  Stop.
  # Expected: Makefile:1: *** Too many open files.  Stop.
  ```
- **Suggested Fix:** Call `fatal(reading_file.val, "Too many open files")` immediately when `eval_makefile_depth.val >= MAX_MAKEFILE_DEPTH` and on `EMFILE`/`ENFILE`/`ENOMEM` errors from `os_open_and_read_text`.

#### P1-3 `[fidelity]` **FIXED** (commit `d24115a`; test: `engine/os_test.mbt` `"cli: DEFAULT_GOAL globbing, DELETE_ON_ERROR pid<0, and CLI validation (P1-3, P1-8, P1-9)"`) — `.DEFAULT_GOAL` parsing passes inverted `PARSEFS_*` flags
- **Location:** `engine/main.mbt:2510-2516` — C ref: `.repos/make/src/main.c:2839`, `.repos/make/src/dep.h:88-89`
- **Evidence / Repro:**
  C's `PARSE_SIMPLE_SEQ` passes `PARSEFS_NONE` (`0`). `main.mbt:2515` passes `PARSEFS_NOSTRIP | PARSEFS_NOAR | PARSEFS_NOGLOB`, breaking wildcard expansion and archive groups in `.DEFAULT_GOAL`:
  ```sh
  touch /tmp/foo.t
  printf '.DEFAULT_GOAL := *.t\nfoo.t:\n\t@echo matched_glob\n' > /tmp/Makefile
  scripts/wasm/make -C /tmp -B
  # exit 2, stderr: make: *** No rule to make target '*.t'.  Stop.
  # Expected: matched_glob
  ```
- **Suggested Fix:** Pass `PARSEFS_NONE` (`0`) at `engine/main.mbt:2515`.

#### P1-4 `[fidelity]` **FIXED** (commit `1bb21c0`; test: `engine/os_test.mbt` `"shell: ! negation, POSIX builtins, SHELL with flags, and .ONESHELL fast-path echo (P0-5, P1-4)"`) — `.ONESHELL` command echoing corrupts fast-path Bourne shell recipes
- **Location:** `engine/job.mbt:1034-1042` — C ref: `.repos/make/src/job.c:1336-1338, 3226-3281`
- **Evidence / Repro:**
  When `one_shell.val` is true, `start_job_command` unconditionally sets `line_to_print = a[a.length() - 1]` whenever `is_bourne_compatible_shell(a[0])`, assuming the slow path wrapped the recipe. If a single-line `.ONESHELL` recipe invokes `sh s.sh` on the fast path, Make echoes only `s.sh`:
  ```sh
  printf 'echo from_script\n' > /tmp/s.sh
  printf '.ONESHELL:\nall:\n\tsh s.sh\n' > /tmp/Makefile
  scripts/wasm/make -C /tmp
  # stdout: s.sh\nfrom_script\n   (Expected: sh s.sh\nfrom_script\n)
  ```
- **Suggested Fix:** Return an explicit `stripped_line : String?` from `construct_command_argv` only when the `.ONESHELL` Bourne slow path actually stripped prefixes, and use it for `line_to_print`.

#### P1-5 `[fidelity]` **FIXED** (commit `d24115a`; test: `engine/os_test.mbt` `"remake: name_mtime reports ELOOP stat error on -L circular symlink (P1-5)"`) — `name_mtime` swallows `stat`/`lstat`/`readlink` errors, mishandles `-L` circular symlinks (`ELOOP`), and hardcodes `/usr/bin/readlink`
- **Locations:** `engine/remake.mbt:1381-1424`, `engine/os.mbt:213-223, 271-293` — C ref: `.repos/make/src/remake.c:1662-1740`
- **Evidence / Repro:**
  `os_stat_mtime` collapses all errors to `None`, so non-`ENOENT`/`ENOTDIR` errors (`EACCES`, `ELOOP`, `ENAMETOOLONG`) never emit `perror_with_name("stat: ", name)` and fall through into the `-L` symlink loop. On a circular symlink (`ELOOP`) with `-L`, `name_mtime` returns the symlink's mtime and treats the broken link as an existing up-to-date file:
  ```sh
  ln -s loop_b /tmp/loop_a && ln -s loop_a /tmp/loop_b
  printf 'all: loop_a\n\t@echo built_all\nloop_a:\n\t@echo rule_loop_a\n' > /tmp/Makefile
  scripts/wasm/make -C /tmp -L
  # stdout: built_all (silently skips rule_loop_a and omits stat: loop_a: Too many levels of symbolic links)
  ```
  Additionally, `os_readlink` (`engine/os.mbt:274`) hardcodes `"/usr/bin/readlink"` without `--`, breaking `-L` on non-usr-merged Linux/NixOS systems where `readlink` is `/bin/readlink` or elsewhere in `PATH`, and failing on non-UTF-8 symlink targets.
- **Suggested Fix:** Return a typed `Result[(Int64, Int32)?, Error]` from `os_stat_mtime` so `ENOENT`/`ENOTDIR` returns `Ok(None)` while other errors emit `perror_with_name` and return `NONEXISTENT_MTIME` before the `-L` loop. Resolve `readlink` via `PATH` (passing `["--", resolved]`) or native/WASI syscall binding.

#### P1-6 `[wasm]` `[fidelity]` **FIXED** (commit `42019b8`; test: `engine/os_test.mbt` `"output-sync: temp file dump, cleanup, and single TMPDIR warning (P1-6)"`, GNU `features/output-sync` 18/18) — `--output-sync` (`-O`) pipe deadlock on backgrounded grandchildren, double TMPDIR warning, missing cross-process lock, and lost stdout/stderr interleaving
- **Resolution note:** Switched `-O` capture to `TMPDIR` temp files (sharing one file via `DuplicateStdout` when `fstat(1)==fstat(2)`) and fixed the double warning (`output_sync.val = OUTPUT_SYNC_NONE` before `output_close(out)`). Cross-process lock (`osync_*`) is `WONTFIX(out of scope, documented in PORTING_STATUS.md)`.
- **Locations:** `engine/os.mbt:538, 550-602`, `engine/job.mbt:854-866, 1297-1310`, `engine/output.mbt:328-331, 376-439` — C ref: `.repos/make/src/output.c:191-337`, `.repos/make/src/posixos.c:641-760`
- **Evidence / Repro:**
  1. **Double warning on unwritable `TMPDIR`:** `output.mbt:328-331` calls `output_close(out)` (which re-runs `output_init` while `output_sync.val` is still non-none, leaving `out.syncout = true`) *before* setting `output_sync.val = OUTPUT_SYNC_NONE`:
     ```sh
     printf '$(info line1)\n$(info line2)\nall:\n\t@echo done\n' > /tmp/Makefile
     TMPDIR=/tmp/no_such_dir scripts/wasm/make -f /tmp/Makefile -O
     # stderr prints TWICE:
     # make: cannot open output-sync lock file: suppressing output-sync
     # make: cannot open output-sync lock file: suppressing output-sync
     ```
  2. **Pipe hang on backgrounded grandchild:** `os_spawn_job_process` uses `Collect` pipes and `with_task_group` blocks until both `proc.wait()` AND `read_all()` hit EOF. Running `all: ; @echo hi; sleep 2 &` with `scripts/wasm/make -O -j2` hangs for 2.14s until `sleep 2` exits (C uses temp files so `waitpid()` completes immediately).
  3. **Lost interleaving:** `os_spawn_job_process` supports `combine_stderr=true`, but `job.mbt:857, 875` never passes it; `reap_children` (`job.mbt:1297-1310`) flushes all stdout then all stderr even when combined.
  4. **No cross-process lock (`osync_*`) or `O_APPEND`:** Recursive sub-makes under `-O -jN` share no lock, so dumps exceeding `PIPE_BUF` or mixed stdout/stderr chunks (`output.mbt:422-437`) can interleave.
- **Suggested Fix:** Set `output_sync.val = OUTPUT_SYNC_NONE` *before* `output_close(out)` in `output.mbt:328`; pass `combine_stderr` when stdout/stderr share a stream (or switch `-O` capture to temp files with file-lock `osync_*` synchronization).

#### P1-7 `[wasm]` `[fidelity]` **FIXED** (commit `42019b8`; GNU `features/temp_stdin`, `features/output-sync`) — Fatal-signal / cancellation cleanup hardcodes `Terminated`, leaves grandchildren running, and swallows cancellation in `proc.wait()`
- **Resolution note:** Re-raises cancellation in `proc.wait()`, removes dead `fatal_error_signal` stub, and inspects child exit status via `try_exit_status()` so real signals (`Interrupt`, `Terminated`, `Hangup`) are reported when available (falling back to `SIGTERM` if unavailable since MoonBit's runtime does not expose the cancelling signal). Killing orphaned grandchildren is `WONTFIX(best-effort under @process.spawn, documented in PORTING_STATUS.md)`.
- **Locations:** `engine/main.mbt:1883-1901`, `engine/job.mbt:1424-1436`, `engine/os.mbt:598-601`, `engine/commands.mbt:460-464` — C ref: `.repos/make/src/commands.c:532-571`
- **Evidence / Repro:**
  1. Sending `SIGINT` (signal 2) to `scripts/wasm/make` or `scripts/native/make` prints `Terminated` (signal 15) instead of `Interrupt` because `main.mbt:1887` hardcodes `fatal_signal_cleanup_children(15)`:
     ```sh
     # Recipe: target.out: ; @touch $@; echo started; exec sleep 10
     # Send SIGINT after "started":
     # stderr: make: *** [Makefile:2: target.out] Terminated   (Expected: Interrupt)
     ```
  2. Without `exec` (`sh -c "touch target.out; echo started; sleep 10"`), cancellation kills `sh` but orphans `sleep 10` holding stdout/stderr pipes open for the full 10s.
  3. `os.mbt:598, 601` (`code = proc.wait() catch { _ => 127 }`) swallows async cancellation inside the waiter task and enqueues a bogus `exit_code = 127` result.
  4. `fatal_error_signal` (`commands.mbt:460-464`) is an unused 4-line stub.
- **Suggested Fix:** Re-raise on `@async.is_being_cancelled()` in `os.mbt:598, 601`; pass actual signal number if exposed by runtime (or avoid fabricating `Terminated` on non-SIGTERM signals); unify cleanup with `delete_child_targets` and remove the dead stub in `commands.mbt:460`.

#### P1-8 `[fidelity]` **FIXED** (commit `d24115a`; test: `engine/os_test.mbt` `"cli: DEFAULT_GOAL globbing, DELETE_ON_ERROR pid<0, and CLI validation (P1-3, P1-8, P1-9)"`) — Incomplete `delete_child_targets` port (missing `Child.deleted` and `pid < 0` check)
- **Locations:** `engine/job.mbt:69-84, 1363-1386, 1431`, `engine/commands.mbt:407-418` — C ref: `.repos/make/src/commands.c:653-668`, `.repos/make/src/job.c:977-978, 1023-1025, 1399`
- **Evidence:** `commands.mbt:407` still has the comment `file-based helper for WP2; Job/Child integrated in WP3`. `Child` lacks a `mut deleted : Bool` field, and callers invoke `delete_file_targets(c.file)` directly without C's `if (child->deleted || child->pid < 0) return;` guard. If line 1 creates a target and line 2 fails to spawn (`c.pid = -1`), `.DELETE_ON_ERROR` deletes the target (C does not); on fatal signals, already-deleted targets can be deleted a second time.
- **Suggested Fix:** Add `mut deleted : Bool` to `Child`, reset it in `start_job_command`, and route all deletions through a `delete_child_targets(child)` helper checking `child.deleted || child.pid < 0`.

#### P1-9 `[fidelity]` `[cli]` **FIXED** (commit `d24115a`; test: `engine/os_test.mbt` `"cli: DEFAULT_GOAL globbing, DELETE_ON_ERROR pid<0, and CLI validation (P1-3, P1-8, P1-9)"`, `"parity: format_printf_g, format_skew_seconds, parse/format_load_double, signame (P1-9, P1-13)"`) — Multiple CLI flag parsing, validation, and integer-overflow bugs
- **Locations:** `engine/main.mbt:5, 116, 501-509, 809-870, 1081-1087, 1203-1205, 1408-1433, 1618-1626, 2070-2084` — C ref: `.repos/make/src/main.c:899-900, 1827-1851, 2191-2231, 3283-3330, 3590-3606`, `.repos/make/src/getopt.c:739-740`
- **Evidence / Repro:**
  1. `-j ""` is silently accepted as unlimited `-j` (`main.mbt:1410` checks `next_s.length() > 0`):
     `scripts/wasm/make -j ""` → `MF=[ -j]` (Expected: `the '-j' option requires a positive integer argument`).
  2. `arg_job_slots` stores `UInt32` in a signed `Int32` (`-1` = `INVALID_JOB_SLOTS`):
     `scripts/wasm/make -j 3000000000` → `MAKEFLAGS=[ -j-1294967296]` and prints a bogus error on re-parse; `-j 4294967295` silently disables `-j`.
  3. `--jobserver-style=bogus` (`main.mbt:505`), `--sync-mutex=bogus` (`main.mbt:501`), and malformed `--jobserver-auth=bogus` (`main.mbt:2070-2084`) are accepted silently without C's validation errors (`unknown jobserver auth style`, `invalid --sync-mutex string`, `invalid --jobserver-auth string`).
  4. Unrecognized long option strips `=value` (`main.mbt:1204`):
     `scripts/wasm/make --bogus=123` → `unrecognized option '--bogus'` (Expected: `'--bogus=123'`).
  5. `parse_load_double` / `format_load_double` (`main.mbt:829-870`) ignore scientific notation (`-l 1e2` parses as `1.0`, `-l 5e-1` as `5.0`) and diverge from C `%g`.
- **Suggested Fix:** Change `arg_job_slots` to `Ref[UInt32?]` formatted with `UInt32::to_string()`; set `all_digits = true` at `main.mbt:1410`; validate `jobserver_style`, `sync_mutex`, and `jobserver_auth` formats; print `arg` in `main.mbt:1204`; add `[eE][+-]?[0-9]+` parsing and `%g` formatting for `-l`.

#### P1-10 `[fidelity]` **FIXED** (commit `9a06972`; tests: `engine/p1_p2_test.mbt` `"p1-10: file_timestamp_sprintf..."`, `"p1-10: make -p database sections..."`) — `make -p` (`print_data_base`) diverges broadly from GNU Make
- **Resolution note:** Ported `file_timestamp_sprintf` using local timezone via `moonbitlang/x/time` (`TZ` / `@time.local_zone()` / `/etc/localtime` TZif, falling back to UTC), `format_variable` (`define`/`endef`, `$$` escaping, `$(subst ,,...)` for whitespace-only values, `private`, `(from '...', line N)`, recursive `+=`), `format_variable_set` + `format_file_variables` + `format_target_variables`, `format_dir_data_base`, `StringHashTable::format_stats`, `format_strcache_stats`, rule terminal percentage `(%.1f%)`, `# Files` `command_state`/`update_status` + hash-table iteration order, and exact C section order (`Variables -> Directories -> Implicit Rules -> Files -> VPATH -> strcache`). Because `@xfs.FileIdentity` does not expose numeric `(dev, ino)`, `# Directories` prints deterministic synthetic inode IDs sharing the same ID across deduplicated aliases (documented in `PORTING_STATUS.md`).
- **Locations:** `engine/file.mbt:1121-1141, 1321-1346`, `engine/variable.mbt:1339-1385`, `engine/main.mbt:647-660, 1840-1847`, `engine/rule.mbt:503`, `engine/dir.mbt` — C ref: `.repos/make/src/{file,variable,main,rule,dir}.c`
- **Evidence / Repro:**
  Running `scripts/wasm/make -p -n` on a Makefile with `SIMPLE := a$$b` and multiline `define ML` reveals:
  - `# Make data base, printed on 1797323418.798` and `#  Last modified 1797323418.678295948` (raw Unix epoch seconds instead of `YYYY-MM-DD HH:MM:SS[.frac]`, from `file_timestamp_sprintf` at `file.mbt:1121-1141`).
  - `SIMPLE := a$b` (missing `$$` escaping for simple variables); `ML = line1` (missing `define ML\n...\nendef`); missing `private` and `(from '...', line N)` origin annotations; recursive `+=` printed as `=`; all-whitespace values not wrapped in `$(subst ,,...)`; missing pattern-specific empty header.
  - Sections printed in order `Variables -> Files -> Rules -> VPATH` instead of C's `Variables -> Directories -> Rules -> Files -> VPATH -> strcache` (`print_dir_data_base` and `strcache_print_stats` are missing).
  - `# Files` omits `update_status`/`command_state` lines, `print_file_variables`, and `# files hash-table stats:` (and sorts alphabetically instead of hash order).
  - `# 92 implicit rules, 5 terminal.` omits the percentage `(5.4%)` (`rule.mbt:503`).
- **Suggested Fix:** Implement calendar date formatting in `file_timestamp_sprintf()`, port `print_variable()` / `print_file_variables()` / `print_dir_data_base()` / `hash_print_stats()`, fix section order in `dump_database()`, and add terminal percentage formatting in `rule.mbt:503`.

#### P1-11 `[fidelity]` `[wasm]` **FIXED** (commit `7384f37`; test: `engine/os_test.mbt` `"os: empty path guards and execute-only chdir (P1-11)"`) — `os_resolve_path("")` maps `""` to CWD, and `os_chdir_logical` rejects execute-only (`0111`) directories
- **Locations:** `engine/os.mbt:57-60`, `engine/os.mbt:720-726` — C ref: `.repos/make/src/main.c:1778`
- **Evidence / Repro:**
  1. `os_resolve_path("")` returns `os_get_cwd()`, so `os_path_exists("")`, `os_is_dir("")`, `os_stat_mtime("")`, and `os_read_dir("")` all succeed on CWD instead of failing with `ENOENT`.
  2. `os_chdir_logical` opens the directory with `@afs.opendir(resolved)`, which requires read (`+r`) permission; POSIX `chdir(2)` only requires search (`+x`). Running `scripts/wasm/make -C exec_only -f Makefile` on a mode `0111` directory fails with `make: *** exec_only: Permission denied.  Stop.` whereas POSIX `chdir` succeeds.
- **Suggested Fix:** Return `""` unchanged in `os_resolve_path("")` (and guard helpers for empty paths); verify directory existence and searchability via `@afs.kind(resolved) == Directory` + `@afs.can_execute(resolved)` (or statting `resolved + "/."`) instead of `@afs.opendir`.

#### P1-12 `[fidelity]` **FIXED** (commits `7384f37`, `1bb21c0`; tests: `engine/os_test.mbt` `"wildcard: Makefile HOME tilde expansion and escaped leading dot (P0-4, P1-12)"`, `engine/ar_test.mbt`) — Backslash-escaped leading dot rejected in `fnmatch_component`, and UTF-8 archive member names corrupted in `arscan.mbt`
- **Locations:** `engine/dir.mbt:239-249`, `engine/arscan.mbt:51-77` — C ref: GNU `fnmatch(..., FNM_PERIOD)`, `.repos/make/src/arscan.c:672-736`
- **Evidence / Repro:**
  1. `dir.mbt:243-246` rejects `pattern[0] != '.'` when `name[0] == '.'`, breaking `\.` escapes:
     ```sh
     touch /tmp/.hidden
     printf 'all:\n\t@echo W=[$(wildcard \\.hid*)]\n' > /tmp/Makefile
     scripts/wasm/make -C /tmp
     # Output: W=[]   (GNU make: W=[.hidden])
     ```
  2. `arscan.mbt:60, 73` converts each raw header byte via `b.unsafe_to_char()` (Latin-1 widening), corrupting non-ASCII UTF-8 archive member names and breaking `ar_name_equal` / `ar_glob`.
- **Suggested Fix:** Allow `pattern[0] == '.' || (plen >= 2 && pattern[0] == '\\' && pattern[1] == '.')` in `dir.mbt:244`; decode archive member names as UTF-8 bytes in `arscan.mbt`.

#### P1-13 `[fidelity]` **FIXED** (commit `d24115a`; test: `engine/os_test.mbt` `"parity: format_printf_g, format_skew_seconds, parse/format_load_double, signame (P1-9, P1-13)"`) — Platform & message parity issues (`signame.mbt`, `MAKE_TERMOUT`/`MAKE_TERMERR`, `delete_target`, `format_skew_seconds`)
- **Locations:** `engine/signame.mbt:5-40`, `engine/main.mbt:1999`, `engine/commands.mbt:370, 375`, `engine/remake.mbt:1212-1244`
- **Evidence:**
  1. `signame.mbt` hardcodes Darwin/macOS signal numbers (`7 => "EMT trap"`, `10 => "Bus error"`, `12 => "Bad system call"`, `30 => "User defined signal 1"`). On Linux x86_64/arm64, 7 is `SIGBUS`, 10 is `SIGUSR1`, 12 is `SIGUSR2`, 17 is `SIGCHLD`, etc., so killed recipes on Linux print wrong signal names.
  2. `MAKE_TERMOUT` and `MAKE_TERMERR` (`.repos/make/src/main.c:1656-1671`) are never defined (despite `variable.mbt:1288` referencing them).
  3. `commands.mbt:370, 375` prints uppercase `Archive member '...' may be bogus; not deleted` instead of C's lowercase `archive member` (`commands.c:621, 625`).
  4. `format_skew_seconds` (`remake.mbt:1212-1244`) rounds `< 1.0` to fixed hundredths (`0.0045` → `"0"`, `0.056` → `"0.06"`, `99.6` → `"100"`) instead of C's `%.2g` (`"0.0045"`, `"0.056"`, `"1e+02"`).
- **Suggested Fix:** Make `signame.mbt` OS-aware (or bind `strsignal`); add TTY detection for `MAKE_TERMOUT`/`MAKE_TERMERR`; lowercase `archive` in `commands.mbt:370, 375`; implement true 2-sig-fig `%g` formatting in `format_skew_seconds`.

#### P1-14 `[perf]` **FIXED** (commits `9a06972`, `8650efd`; tests: `engine/p1_p2_test.mbt`, `tests/stress/perf.sh`) — Hot-loop allocations make 5,000-target builds ~16× slower than C on wasm
- **Resolution note:** Guarded all `dbs_print`/`db_print` calls with `if isdb(...)`, made `pattern_search_collect_rules` synchronous with zero-allocation suffix-first/prefix matching + cached `Rule.has_slash` + deferred non-terminal `%` rules, added sync fast paths for plain pattern prerequisites (`dir_lookup_status`, `file_exists_p_nonar`, `ar_name_quick`, `os_stat_mtime_result` via `@xfs.mtime`), added ASCII fast path in `jhash_string`, deferred `StringBuilder` allocation in `find_map_unquote_token`, and switched `ar_scan` to positional `read_exact_at` via `OsRandFile`. 5,000-target no-op rebuild dropped from 2.932s → **1.012s** on wasm (2.9× faster, ≤ 1.2s target) and 1.052s → **0.325s** on native (3.2× faster).
- **Locations:**
  - `engine/implicit.mbt:60-82, 138-142, 211-215, 261, 288-300, 494-704, 853-857` & `engine/remake.mbt:475-520` & `engine/output.mbt:69-83`
  - `engine/implicit.mbt:174-187`
  - `engine/hash.mbt:110-112`
  - `engine/misc.mbt:493-547`
  - `engine/arscan.mbt:88`
- **Evidence:**
  1. `dbs_print()` is a strict `async fn` (not a short-circuiting C macro). Every call interpolates strings and calls `get_rule_defn(rule)` even when `db_level.val == 0` — hundreds of thousands of wasted heap allocations + async state transitions across 5,000 targets × ~90 built-in pattern rules.
  2. `pattern_search()` (`implicit.mbt:174-187`) allocates up to three `str_slice` substrings per `(target, pattern_rule)` pair before knowing whether the prefix/suffix matches (~450k+ allocations on 5,000 targets).
  3. `jhash_string()` (`hash.mbt:110-112`) calls `string_to_utf8_bytes(s)` on every `lookup_file` / `enter_file` / `rehash_file`.
  4. `find_map_unquote_token()` (`misc.mbt:500, 537-540`) allocates a `StringBuilder` + intermediate `str_slice` on every prerequisite even when there are no backslashes.
  5. `ar_scan()` (`arscan.mbt:88`) reads the entire archive file into memory via `os_read_file_bytes` on every `ar_member_date` / `file_exists_p` call instead of seeking 60-byte headers with `read_at`.
- **Suggested Fix:** Guard every `dbs_print` with `if isdb(...)` (or take a lazy `() -> String` and make it sync when possible); add zero-allocation `str_eq_at` / first-char check in `pattern_search`; ASCII fast-path `jhash_string` directly over UTF-16 code units; defer `StringBuilder` allocation in `find_map_unquote_token` until a backslash is seen; switch `ar_scan` to positional `read_at`.

#### P1-15 `[perf]` **FIXED** (commit `8650efd`; tests: `engine/p1_p2_test.mbt`, `tests/stress/perf.sh`) — Six super-linear algorithmic traps (`read.mbt`, `function.mbt`, `remake.mbt`, `variable.mbt`, `dir.mbt`)
- **Resolution note:** Replaced all 6 super-linear algorithms: `StringBuilder` target accumulation in `read.mbt` (`V15`: 0.484s → **0.170s** wasm), `File.deps_tail` $O(1)$ append (`S7`: 0.516s → **0.292s** wasm), `Map[String, Unit]` literal hash map in `$(filter)`/`$(filter-out)` (`V14`: 0.193s → **0.155s** wasm), `GoalDep.shuf_idx` $O(N)$ remapping (`V16`: 0.433s → **0.244s** wasm), `last_pattern_vars[256]` index in `create_pattern_var` (`S6`: **0.183s** wasm for 2,000 pat-vars), and iterative two-pointer $O(n \cdot m)$ `fnmatch_iter` (`fnmatch`: 0.959s → **0.156s** total wasm process time, < 1ms matching).
- **Locations & Complexity:**
  1. `engine/read.mbt:1508-1546` — **$O(K^2)$ target-list parsing**: Re-copies accumulated `buf` up to 4× per target on rules with $K$ targets. Measured (`wasm`, minus ~115ms startup): $K=500$: 15ms → $K=1000$: 32ms → $K=2000$: 99ms → $K=4000$: **369ms** (C `make`: flat 11ms).
  2. `engine/read.mbt:1110-1127` — **$O(N^2)$ dep-list tail walk**: Appending `all: d0` ... `all: dN` walks the entire `f.deps` linked list on every line. Measured (`native`): $N=500$: 20ms → $N=1000$: 29ms → $N=2000$: 54ms → $N=5000$: **213ms** (`wasm`: 516ms).
  3. `engine/function.mbt:917-955` — **$O(M \times N)$ `$(filter)` / `$(filter-out)`**: Missing C's literal-pattern hash table (`function.c:1070-1105`). Measured (`wasm`, minus ~115ms startup, $M$ non-matching literals × $M$ words): $M=1000$: 14ms → $M=2000$: 29ms → $M=4000$: **78ms** (C `make`: flat 9ms).
  4. `engine/remake.mbt:131-140` — **$O(N^2)$ `--shuffle` goal remapping**: `copy_goaldep_to_dep_chain` linearly scans `orig` for every goal `i` to remap `shuf`. Measured (`native`): $N=500$: 24ms → $N=4000$: 116ms.
  5. `engine/variable.mbt:302-340` — **$O(N^2)$ `create_pattern_var`**: Missing C's `last_pattern_vars[256]` index (`variable.c:47, 64-99`).
  6. `engine/dir.mbt:252-278` — **$O(2^k)$ recursive `fnmatch_rec`**: Naive backtracking on `*`; `*a*a*a*a*a*a*a*a*b` against 36 `a`s + `c` takes **0.96s** for a single filename!
- **Suggested Fix:** Accumulate rule target prefixes in a `StringBuilder` (`read.mbt:1508`); cache `deps_tail : Dep?` on `File` (`file.mbt` / `read.mbt:1110`); hash literal patterns in `Map[String, Unit]` in `func_filter_filterout`; remap `shuf` via index array in `copy_goaldep_to_dep_chain`; add `last_pattern_vars : FixedArray[PatternVar?]` in `variable.mbt`; replace recursive `fnmatch_rec` with standard iterative two-pointer `*` backtracking ($O(n \cdot m)$).

---

### P2 — Minor Edge Cases, Diagnostics, Code Quality & Maintainability

#### P2-1 `[fidelity]` `[perf]` **FIXED** (commit `91ffc2f`; test: `engine/p1_p2_test.mbt` `"p2-1: directory cache deduplicates aliases by (dev, ino)"`) — Directory cache lacks `(dev, ino)` deduplication and copies `dirfiles` on every glob
- **Resolution note:** Deduplicated `DirectoryContents` across aliases (`.`, `./`, `dir/`, symlinks) using `os_stat_identity` (`@xfs.FileIdentity` equality bucketed by mtime for $O(1)$ lookup) with in-place refresh on `command_count` invalidation, and iterated `dc.dirfiles` directly in `glob_pattern` (removing `dir_get_entries`).
- **Locations:** `engine/dir.mbt:23, 59-83, 136-197, 513-528` (unused `engine/os.mbt:227` `os_stat_identity`) — C ref: `.repos/make/src/dir.c:382, 543-600`
- **Evidence:** `directories_cache` is keyed only by raw path string, so `.`, `./`, `dir/`, and symlink aliases do not share `DirectoryContents` or `file_impossible` markers. Furthermore, `dir_get_entries` allocates a fresh `Array[String]` copying every entry in the directory on every wildcard segment.
- **Suggested Fix:** Share `DirectoryContents` via `Map[@xfs.FileIdentity, DirectoryContents]` keyed by `os_stat_identity(name)`, and iterate `dc.dirfiles` directly inside `glob_pattern`.

#### P2-2 `[fidelity]` **FIXED** (commits `1bb21c0`, `91ffc2f`; test: `engine/os_test.mbt`, `engine/p1_p2_test.mbt`) — Job-slot accounting, `output_context` clobber, string-based `ENOEXEC`, and `-l` load fallback
- **Resolution note:** Fixed `job_slots_used`/`c.jobslot` accounting when launching recipe line 2 after an ignored spawn failure, restored `output_set(child.output)` after the slot-wait loop in `new_job`, and matched `@os_error.OsError` raw code `8` (`ENOEXEC`) in `os_is_exec_format_error`. macOS `getloadavg(3)` and `WCOREDUMP` (`" (core dumped)"`) are `WONTFIX(not exposed by MoonBit stdlib; documented in PORTING_STATUS.md)`.
- **Locations:** `engine/job.mbt:812-832, 869, 911, 1165-1176, 1228, 1379-1382, 1474-1557`
- **Evidence:**
  - Ignored spawn failure (`-`/`-i`) on recipe line 1 followed by successful line 2 leaves `c.jobslot = false` and undercounts `job_slots_used` (`job.mbt:1167, 1379`).
  - `new_job` sets `output_set(child.output)` at line 1474, then calls `reap_children(true, false)` at line 1487 which can call `output_unset()`, causing `--trace`/`DB_WHY` messages at lines 1512–1544 to bypass `child.output`.
  - `ENOEXEC` fallback checks `emsg == "Exec format error"` by English string (`job.mbt:869, 911`) instead of OS error code.
  - `load_too_high()` (`job.mbt:814`) falls back to `job_slots_used` on macOS instead of `getloadavg(3)` or emitting C's unsupported-OS warning.
  - `coredump` is hardcoded `false` (`job.mbt:1228`), so `" (core dumped)"` is never printed.
- **Suggested Fix:** Increment `job_slots_used` / set `c.jobslot = true` on line-2 launch in `reap_children`; restore `output_set(child.output)` after the slot-wait loop in `new_job`; match `OsError` raw code for `ENOEXEC`.

#### P2-3 `[fidelity]` **FIXED** (commit `91ffc2f`; test: `engine/p1_p2_test.mbt` `"p2-2, p2-3, p2-4, p2-5: ..."`) — Missing `--debug` (`DB_BASIC`/`DB_VERBOSE`/`DB_JOBS`) diagnostic lines
- **Resolution note:** Added GNU-exact debug diagnostics under `if isdb(...)`: `"Reading makefiles...\n"`, `"Reading makefile '...'..."` (with modifier flags), `"Skipping UTF-8 BOM..."`, `"Removing intermediate files...\n"`, `"not recursively expanding %s to export to shell function"`, `"file: Failed to open..."`, and unconditional `"Live child ..."` in non-blocking `reap_children`. Synchronous `find_directory` cache-invalidation log is `WONTFIX(find_directory is sync in hot path; stdout writes are async)`.
- **Locations:** `engine/read.mbt:1256-1260, 1739, 1853`; `engine/file.mbt:517-527`; `engine/dir.mbt:66-70`; `engine/expand.mbt:56-61`; `engine/function.mbt:769-771`; `engine/job.mbt:1262-1278`
- **Evidence:** Omitted GNU debug lines include `"Reading makefiles...\n"`, `"Reading makefile '<f>'...\n"`, `"Skipping UTF-8 BOM..."`, `"Removing intermediate files...\n"`, `"Directory %s cache invalidated..."`, `"not recursively expanding %s to export to shell function"`, `"file: Failed to open..."`, and unconditional `"Live child ..."` in non-blocking `reap_children`.
- **Suggested Fix:** Emit these under `if isdb(...)` matching C format strings so `-d` / `--debug=a` traces align byte-for-byte.

#### P2-4 `[fidelity]` **FIXED** (commit `91ffc2f`; test: `engine/p1_p2_test.mbt`) — Minor semantic and edge-case discrepancies
- **Resolution note:** Fixed `output_set` (`None` when `!out.syncout`), `ar_glob` `FNM_PATHNAME` (`pathname=true`), `$(file)` `open:`/`write:`/`read:` error prefixes, `expand.mbt` unmatched nested parens + substitution ref empty check (`v.value.length() > 0`), `parse_numeric` overflow-before-trailing-chars, POSIX character classes (`[[:alpha:]]` etc.) in `match_bracket`, platform-aware `.LIBPATTERNS` (`lib%.dylib lib%.a` on macOS), `vpath_search(need_mtime=false)` in `implicit.mbt`, and `permission=0o600` on all temp files. `~user` tilde expansion (`WONTFIX(no getpwnam in stdlib)`) and `a//*.c` double-slash preservation (`WONTFIX(minor edge case)`) are noted in `PORTING_STATUS.md`.
- **Locations & Evidence:**
  - `engine/function.mbt:749-774` & `engine/remake.mbt:1174-1179`: `$(file)` and `touch_file` always use `"open:"` / `"touch: open: "` rather than distinguishing `read:`/`write:`/`close:`/`fstat:`/`lseek:`.
  - `engine/expand.mbt:258-262, 284`: Unmatched nested parens `"$($(a)foo"` continue expanding `"foo"` (C breaks at `'\0'`); substitution ref on empty appending target-specific var checks `|| v.append` (C checks `*v->value != '\0'`).
  - `engine/function.mbt:392-409`: `parse_numeric` rejects trailing non-digits before overflow (`999999999999999999999abc` vs C `ERANGE` first).
  - `engine/ar.mbt:143`: `ar_glob` omits `FNM_PATHNAME` semantics.
  - `engine/dir.mbt:335-382, 429-467`: `match_bracket` lacks POSIX classes (`[[:alpha:]]`); `glob_pattern` collapses `a//*.c` to `a/foo.c`.
  - `engine/default.mbt:155`: `.LIBPATTERNS` hardcoded to `"lib%.so lib%.a"` even on macOS (C uses `"lib%.dylib lib%.a"`).
  - `engine/dep.mbt:219-242`: `tilde_expand_async` does not support `~user` (documented stdlib limitation).
  - `engine/output.mbt:259-261`: `output_set` sets `output_context.val = Some(out)` even when `!out.syncout` (C sets `NULL`).
  - `engine/os.mbt:142-156, 739-809`: `@xfs.IOError(msg)` leaks raw error formatting; temp files lack explicit `0600` mode and use a PID-less `make_rand()` seed.
  - `engine/vpath.mbt:232-238`: `vpath_search` computes `file_timestamp_cons` even when caller (`implicit.mbt:597`) discards mtime.
- **Suggested Fix:** Address selectively where byte-parity matters (especially `output_set`, `ar_glob` `FNM_PATHNAME`, and `$(file)`/`touch_file` error prefixes).

#### P2-5 `[quality]` **FIXED** (commits `1bb21c0`, `6467ba2`, `91ffc2f`; tests: `engine/os_test.mbt`, `engine/p1_p2_test.mbt`) — Code quality, duplication, and test coverage gaps
- **Resolution note:** Parameterized `reset_variable_globals(init_defaults~ : Bool = true)` to remove duplication in `main.mbt`, invoked `main_die_cleanup(MAKE_FAILURE)` in `run_main()` catch-all, removed duplicated shell argv logic from `function.mbt` (P0-5), split hot recursive functions (P0-1b), and expanded unit test coverage with `engine/os_test.mbt` and `engine/p1_p2_test.mbt` (59 tests). Remaining stylistic refactors (splitting large non-recursive functions, hoisting CLI switch tables, replacing legacy ASCII `unsafe_to_char` calls) are `WONTFIX(non-behavioral stylistic refactors deferred)`.
- **Locations:**
  - **Monolithic functions:** `implicit.mbt:88` `pattern_search` (772 lines), `main.mbt:1906` `run_make_main_inner` (667 lines), `read.mbt:1200` `eval_ebuffer` (510 lines), `remake.mbt:469` `update_file_1` (461 lines), `main.mbt:1132` `decode_switches` (380 lines).
  - **Duplicated logic:** `main.mbt:1859-1872` manually duplicates `variable.mbt:1389-1404` `reset_variable_globals()`; `function.mbt:564-662` duplicates `job.mbt` command-argv parsing; `main.mbt:269-567` rebuilds immutable switch tables/maps on every `decode_switches` / `define_makeflags` call; `output.mbt:394-421` allocates intermediate `Bytes` per chunk in `output_dump`.
  - **Unclean fatal catch-all:** `main.mbt:2591-2594` exits on unexpected errors without running `main_die_cleanup` (leaking temp stdin / skipping `Leaving directory`).
  - **Pervasive UTF-16 `unsafe_to_char()` idiom:** 40 calls across 10 files (`job.mbt`, `main.mbt`, `misc.mbt`, `read.mbt`, `variable.mbt`, `dir.mbt`, `function.mbt`, `arscan.mbt`, etc.) pass UTF-16 code units (`UInt16.to_int().unsafe_to_char()`) to `StringBuilder::write_char`. While surrogate pairs currently round-trip in `StringBuilder` (verified with `🚀`), this relies on unspecified behavior for surrogate code units (`0xD800..0xDFFF`) and is the root cause of P0-2.
  - **Unit test coverage:** Only 7 test files cover 25 implementation modules; core modules `remake.mbt`, `job.mbt`, `commands.mbt`, `implicit.mbt`, `main.mbt`, `os.mbt`, and `dir.mbt` rely solely on the external GNU Perl suite.
- **Suggested Fix:** Parameterize `reset_variable_globals(init_defaults~ : Bool = true)`; hoist switch tables to module constants; invoke `main_die_cleanup` in `run_main()` catch-all; replace raw `s[i].to_int().unsafe_to_char()` copies with substring appends (`sb.write_substring` / `str_slice`); add targeted MoonBit unit tests for `os.mbt`, `dir.mbt`, `remake.mbt`, `job.mbt`, and `implicit.mbt`.

---

## Out-of-Suite Behavioral Matrix (Area b)

All scenarios were executed with throwaway Makefiles in `/tmp` comparing `scripts/wasm/make` (and `scripts/native/make`) against `.repos/make/src` (GNU Make 4.4.90) expectations (and `/usr/bin/make` 3.81 where semantics match):

| Scenario | Result (`wasm`) | Notes |
| --- | --- | --- |
| Recursive `$(MAKE) -C sub` + `MAKELEVEL` + CLI override + `export` | **PASS** | `MAKELEVEL=1`, `FOO=bar baz`, `TOP_VAR` exported, `Entering`/`Leaving directory` exact |
| `include` remaking + re-exec with `-C` & `MAKE_RESTARTS` | **PASS** | `MAKE_RESTARTS=1`, re-exec cwd preserved |
| 3-hop pattern-rule chain (`%.b: %.a`, `%.c: %.b`, `%.d: %.c`) + intermediate cleanup | **PASS** | Chained & removed intermediates cleanly (`rm foo.c foo.b`) |
| `$(shell)` with `export`, `unexport`, empty var, non-exported var | **PASS** | Exact match between `$(shell)` and recipes |
| `-n` / `-q` / `-t` with `+` prefix, empty file, directory, `0444` file | **PASS*** | Matches GNU 4.4.90 `remake.c:1305` (`open(O_RDWR\|O_CREAT)` fails `EISDIR`/`EACCES`, unlike Apple's patched 3.81); minor prefix gap (P2-4) |
| `$(wildcard ~/...)` with Makefile `HOME` | **FAIL** | **P0-4** (returns empty) |
| `$(shell ! false)`, `$(shell unset FOO)`, `SHELL := /bin/sh -e` | **FAIL** | **P0-5** (all fail with exit 127) |
| `-include $(lastword $(MAKEFILE_LIST))` | **FAIL** | **P1-2** (unwinds 512 frames instead of `Too many open files`) |
| `.DEFAULT_GOAL := *.t` | **FAIL** | **P1-3** (`No rule to make target '*.t'`) |
| `.ONESHELL` + `sh s.sh` fast-path echoing | **FAIL** | **P1-4** (echoes `s.sh` instead of `sh s.sh`) |
| `-L` on circular symlink (`ELOOP`) | **FAIL** | **P1-5** (treats broken symlink as up-to-date file) |
| Relative `TMPDIR` + `-C` + `-f -` | **FAIL** | **P0-3** (fails `ENOENT` and leaks temp file) |
| `-O` with unwritable `TMPDIR` | **FAIL** | **P1-6** (prints warning twice) |
| `-j ""`, `-j 3000000000`, `--bogus=123`, `--jobserver-style=bogus`, `--sync-mutex=bogus` | **FAIL** | **P1-9** |
| `make -p` database output | **FAIL** | **P1-10** (epoch timestamps, unescaped `$$`, missing sections) |

---

## Wasm-Specific Risk Assessment (Area c)

| Area | Status | Findings |
| --- | --- | --- |
| **`moonrun` call stack** | **CRITICAL (P0-1)** | Crashes (`RangeError: Maximum call stack size exceeded`) at dep depth ≥ 42 and `$(call)` depth ≥ 40. |
| **Wasm trap on bad UTF-8** | **CRITICAL (P0-2)** | `\xf4\x90\x80\x80` in `$(shell)` traps VM (`RuntimeError: unreachable`). |
| **Wrapper script** | **HIGH (P1-1)** | `scripts/wasm/make` fails (`Error: no such file`) when invoked through a symlink. |
| **Logical CWD (`-C`)** | **MEDIUM (P0-3, P1-11)** | Works for relative `./tool` fast-path and `CURDIR`; breaks with relative `TMPDIR` + `-f -` (P0-3), empty `""` path (P1-11), and `0111` dirs (P1-11). |
| **Process spawning & `-O`** | **MEDIUM (P1-6, P1-7)** | Pipe-based `-O` hangs on backgrounded grandchildren; `SIGTERM`/`SIGINT` kill direct child (`exec sleep`) cleanly (`rc=-15`/`-2`) and delete partial target, but print `Terminated` for `SIGINT` and orphan grandchildren of `sh -c`. |
| **Environment** | **OK** | Empty env values (`EMPTY=`, `$(origin EMPTY)=environment`), `=` in values (`a=b=c`), and `export`/`unexport` all work cleanly on wasm. |
| **Stdout/stderr ordering** | **OK (no `-O`) / MEDIUM (`-O`)** | Serial merged stdout/stderr ordering matches GNU Make (`echo line1; echo err1 >&2; echo line2`); `-O` splits stdout before stderr even when combined (P1-6). |
| **Stdin** | **OK** | Both serial and `-j2` forward stdin cleanly to recipes (`cat`), and `SIGPIPE` (`make -n \| head -n 1`) exits cleanly. |
| **Exit codes** | **OK** | 0/1/2, child `SIGKILL` (`rc=2`, `Killed`), and `SIGTERM`/`SIGINT` (`-15`/`-2`) propagate accurately via `moonrun`. |

---

## Performance Benchmark Results (Area d)

### 1. Large Project Scaling (`N` targets + `N` extra prereqs + 16 pattern rules)

Generated in `/tmp` with `app: $(OBJS)` (`N` objects), 15 non-matching pattern rules (`obj/%.o: altK/%.x`), 1 matching rule (`obj/%.o: src/%.c src/%.h`), and `N` per-target header deps (`obj/f{i}.o: src/f{(i+1)%N}.h`):

| `N` | Mode | `scripts/wasm/make` | `scripts/native/make` | `/usr/bin/make` (C 3.81) | wasm / C |
| ---: | --- | ---: | ---: | ---: | ---: |
| 500 | no-op rebuild | 0.419s | 0.097s | 0.025s | 16.8× |
| 1,000 | no-op rebuild | 0.667s | 0.180s | 0.042s | 15.9× |
| 2,500 | no-op rebuild | 1.381s | 0.439s | 0.089s | 15.5× |
| **5,000** | **no-op rebuild** | **2.718s** | **0.855s** | **0.171s** | **15.9×** |
| 500 | `-B -n` (dry-run) | 0.482s | 0.112s | 0.029s | 16.6× |
| 1,000 | `-B -n` (dry-run) | 0.713s | 0.204s | 0.050s | 14.3× |
| 2,500 | `-B -n` (dry-run) | 1.523s | 0.531s | 0.111s | 13.7× |
| **5,000** | **`-B -n` (dry-run)** | **2.948s** | **0.978s** | **0.212s** | **13.9×** |

This workload scales **linearly** with `N` (~0.5ms/target on wasm, ~0.17ms/target on native), but has a high constant factor (~15× vs C) driven by **P1-14** (`dbs_print` eager allocation, `pattern_search` `str_slice`, `jhash_string` `Bytes` allocation).

### 2. Targeted Super-Linear Stress Tests

| Benchmark | Scaling (500 → 5,000 or 500 → 4,000) | Complexity | Finding |
| --- | --- | --- | --- |
| `S1_auto_dedup` (`$^`/`$?` on 5,000 prereqs) | wasm 0.140s → 0.197s; native 0.015s → 0.028s | **Linear $O(N)$** | Clean |
| `S2_simple_append` (5,000 `+=` appends) | wasm 0.133s → 0.171s; native 0.014s → 0.032s | **Linear $O(N)$** | Clean |
| `S5_wildcard_pattern` (5,000 files in 1 dir) | wasm 0.428s → 2.348s; native 0.104s → 1.273s | **Near-linear** | High constant (P1-14, P2-1) |
| `S6_patvars` (200 pat-vars × 5,000 targets) | wasm 0.290s → 0.821s; native 0.041s → 0.300s | **Linear in targets** | `create_pattern_var` is $O(P^2)$ (P1-15) |
| `S4_deep_chain` (depth 500 → 5,000) | **wasm CRASH at depth 42**; native 0.042s → 1.630s | **Crash (wasm) / $O(N^2)$ (native)** | **P0-1** |
| `V15` ($K$ targets on one rule, 500 → 4,000) | wasm 0.130s → 0.484s (15ms → 369ms net); C 0.011s | **Quadratic $O(K^2)$** | **P1-15 (`read.mbt:1508`)** |
| `S7_many_dep_lines` (`all: d{i}`, 500 → 5,000) | wasm 0.166s → 0.516s; native 0.020s → 0.213s | **Quadratic $O(N^2)$** | **P1-15 (`read.mbt:1110`)** |
| `V14` (`$(filter-out)` non-matching literals, 1k → 4k) | wasm 0.129s → 0.193s (14ms → 78ms net); C 0.009s | **Quadratic $O(M \cdot N)$** | **P1-15 (`function.mbt:917`)** |
| `V16` (`--shuffle=1` on 500 → 4,000 goals) | wasm 0.178s → 0.433s; native 0.024s → 0.116s | **Quadratic $O(N^2)$** | **P1-15 (`remake.mbt:131`)** |
| `fnmatch` (`*a*a*a*a*a*a*a*a*b` on 36 `a`s + `c`) | wasm 0.959s on **1 filename** | **Exponential $O(2^k)$** | **P1-15 (`dir.mbt:252`)** |
