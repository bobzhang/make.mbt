# Test Status

## MoonBit Unit Tests & Builds

- `moon check --target wasm`: OK (0 warnings, 0 errors)
- `moon check --target native`: OK (0 warnings, 0 errors)
- `moon test --target wasm`: **69 / 69 passed** (0 failed)
- `moon test --target native`: **69 / 69 passed** (0 failed)
- `moon build --release --target wasm cmd/make`: OK
- `moon build --release --target native cmd/make`: OK

Unit test suites:
- `engine/misc_output_warning_test.mbt` (6 tests)
- `engine/variable_test.mbt` (6 tests)
- `engine/expand_test.mbt` (4 tests)
- `engine/function_test.mbt` (9 tests)
- `engine/file_rule_vpath_test.mbt` (6 tests)
- `engine/read_test.mbt` (9 tests)
- `engine/ar_test.mbt` (1 test covering Unix/SysV, GNU `//`, BSD `#1/LEN` archives, UTF-8 member names, `ar_glob`, `string_glob`, `ar_touch`, `ar_name_equal`)
- `engine/os_test.mbt` (11 tests covering surrogateescape codec, empty/0111 paths, relative `TMPDIR`, `$(wildcard)` Make `HOME` & `\.`, `$(shell)` fast/slow/`ENOEXEC`, `.ONESHELL` echo, `format_printf_g`/`format_skew_seconds`/load average/`signame`, `-L` `ELOOP` stat error, `-include` `EMFILE` fatal, `-O` temp files, `.DEFAULT_GOAL` glob, `.DELETE_ON_ERROR` `pid<0`, CLI validation, symlinked wrapper)
- `engine/p1_p2_test.mbt` (7 tests covering P1-10 `file_timestamp_sprintf` & `make -p` database sections/escaping/define/stats/order, P1-14 `jhash_string` ASCII fast path / lazy `find_map_unquote_token` / positional `ar_scan`, P1-15 iterative `fnmatch` + `FNM_PATHNAME` + POSIX character classes, P2-1 `(dev, ino)` directory cache deduplication, P2-2..P2-5 `output_set` / unmatched parens / `parse_numeric` overflow-first / `--debug=b,v` lines / `reset_variable_globals(init_defaults~)`)
- `engine/review2_test.mbt` (8 tests covering `REVIEW2.md` P0-1 surrogateescape host boundary sanitization & lossless `$(file >)`, P0-2 async expansion fallback / `EXP_COUNT_MAX` immediate fatal / `$(let)` $2^{16}$ fatal, P1-2 `$(file <dir)` `Is a directory`, P1-3 quiet `0111` `os_read_dir`, P1-4 mtime-independent `dir_contents_by_id` alias dedup, P1-5 iterative `update_file` 600-deep chain, P2-1..P2-4 `--temp-stdin` guard / `FNM_PERIOD` after `/` / `--jobserver-style` guard / POSIX `TZ` / `os_touch_file`)
- `engine/review2_wbtest.mbt` (2 whitebox tests covering P1-1 `build_reexec_args` short-option clusters / `ReqArg` / `OptArg` / long options / `--`, and P1-2 `TransportError` unwrapping & `os_is_broken_pipe`)

## Stress & Performance Regression Tests (`wasm` & `native`)

- `tests/stress/deep_chain.sh scripts/wasm/make`: **PASS** (10,000-deep dependency chain — passes both normally and under `ulimit -S -s 8192; ulimit -H -s 8192`)
- `tests/stress/deep_call.sh scripts/wasm/make`: **PASS** (3,000-deep recursive `$(call)` — passes both normally and under `ulimit -S -s 8192; ulimit -H -s 8192`)
- `tests/stress/perf.sh scripts/wasm/make 1.2`: **PASS** (5,000-target no-op rebuild **1.014s ≤ 1.20s**)
- `tests/stress/deep_chain.sh scripts/native/make`: **PASS** (10,000-deep dependency chain)
- `tests/stress/deep_call.sh scripts/native/make`: **PASS** (3,000-deep recursive `$(call)`)
- `tests/stress/perf.sh scripts/native/make 1.0`: **PASS** (5,000-target no-op rebuild **0.323s ≤ 1.00s**)

### Performance Benchmarks (Before vs After P1-14 / P1-15 / REVIEW2)

| Benchmark (`tests/stress/perf.sh`) | `wasm` Before | `wasm` After | Speedup (`wasm`) | `native` Before | `native` After | Speedup (`native`) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| **5,000-target no-op rebuild** | 2.932s (2.718s in review) | **1.014s** | **2.9×** | 1.052s (0.855s in review) | **0.323s** | **3.3×** |
| **5,000-target `-B -n` dry-run** | 3.104s (2.948s in review) | **1.222s** | **2.5×** | 1.178s (0.978s in review) | **0.448s** | **2.6×** |
| `V15` (4,000 targets on 1 rule) | 0.484s | **0.173s** | **2.8×** | — | **0.030s** | — |
| `S7` (5,000 separate dep lines) | 0.516s | **0.294s** | **1.8×** | 0.213s | **0.059s** | **3.6×** |
| `V14` (4,000×4,000 `$(filter-out)`) | 0.193s | **0.160s** | **1.2×** | — | **0.025s** | — |
| `V16` (`--shuffle=1` 4,000 goals) | 0.433s | **0.249s** | **1.7×** | 0.116s | **0.056s** | **2.1×** |
| `S6` (2,000 pattern-specific vars) | — | **0.188s** | — | — | **0.030s** | — |
| `fnmatch` (`*a*a*a*a*a*a*a*a*b` on 36 `a`s+`c`) | 0.959s | **0.155s** | **6.2×** | — | **0.027s** | — |

## GNU Make Perl Test Suite (`wasm` & `native`)

Both targets produce **identical** results on macOS Darwin:

- **`scripts/run-gnu-tests.sh wasm`**: **3,877 / 3,886 passed (99.77%)** — 142 scripts total: **135 ok, 1 failed, 6 N/A**
- **`scripts/run-gnu-tests.sh native`**: **3,877 / 3,886 passed (99.77%)** — 142 scripts total: **135 ok, 1 failed, 6 N/A**

### Failure Breakdown (9 failed cases, all in 1 script)
- **`features/archives` (7/16 passed, 9 failed)**: Host macOS `/usr/bin/ar -rv` invokes Apple `ranlib`, which strips empty non-mach-o stub files (`a1.o`, `a2.o`, `a3.o`) from `.a` archives leaving only `__.SYMDEF SORTED`, and causes `$create2`/`$add2` probe output (from stub `.o` files) to differ from real compiled `.o` files in SV 61436. Every other active test script in the entire GNU Make 4.4.90 suite passes 100% (3,870 / 3,870 across the other 135 active scripts).

### Per-Script Results (identical on `wasm` and `native`)

| Script | Result |
| --- | --- |
| `features/archives` | FAILED (7/16 passed) — macOS `/usr/bin/ar` + `ranlib` |
| `features/comments` | ok (1 passed) |
| `features/conditionals` | ok (14 passed) |
| `features/default_names` | ok (2 passed) |
| `features/dircache` | ok (2 passed) |
| `features/double_colon` | ok (18 passed) |
| `features/echoing` | ok (4 passed) |
| `features/errors` | ok (10 passed) |
| `features/escape` | ok (10 passed) |
| `features/exec` | ok (16 passed) |
| `features/expand` | ok (3 passed) |
| `features/export` | ok (14 passed) |
| `features/grouped_targets` | ok (19 passed) |
| `features/implicit_search` | ok (89 passed) |
| `features/include` | ok (38 passed) |
| `features/jobserver` | N/A |
| `features/load` | N/A |
| `features/loadapi` | N/A |
| `features/mult_rules` | ok (3 passed) |
| `features/mult_targets` | ok (2 passed) |
| `features/order_only` | ok (10 passed) |
| `features/output-sync` | ok (18 passed) |
| `features/override` | ok (4 passed) |
| `features/parallelism` | ok (13 passed) |
| `features/patspecific_vars` | ok (10 passed) |
| `features/patternrules` | ok (72 passed) |
| `features/quoting` | ok (1 passed) |
| `features/recursion` | ok (3 passed) |
| `features/reinvoke` | ok (12 passed) |
| `features/rule_glob` | ok (3 passed) |
| `features/se_explicit` | ok (31 passed) |
| `features/se_implicit` | ok (30 passed) |
| `features/se_statpat` | ok (12 passed) |
| `features/shell_assignment` | ok (4 passed) |
| `features/statipattrules` | ok (68 passed) |
| `features/suffixrules` | ok (19 passed) |
| `features/targetvars` | ok (47 passed) |
| `features/temp_stdin` | ok (8 passed) |
| `features/utf8` | ok (1 passed) |
| `features/varnesting` | ok (2 passed) |
| `features/vpath` | ok (5 passed) |
| `features/vpathgpath` | ok (1 passed) |
| `features/vpathplus` | ok (4 passed) |
| `functions/abspath` | ok (1 passed) |
| `functions/addprefix` | ok (1 passed) |
| `functions/addsuffix` | ok (2 passed) |
| `functions/andor` | ok (2 passed) |
| `functions/basename` | ok (1 passed) |
| `functions/call` | ok (3 passed) |
| `functions/dir` | ok (1 passed) |
| `functions/error` | ok (5 passed) |
| `functions/eval` | ok (9 passed) |
| `functions/file` | ok (22 passed) |
| `functions/filter-out` | ok (6 passed) |
| `functions/findstring` | ok (1 passed) |
| `functions/flavor` | ok (1 passed) |
| `functions/foreach` | ok (6 passed) |
| `functions/guile` | N/A |
| `functions/if` | ok (1 passed) |
| `functions/intcmp` | ok (5 passed) |
| `functions/join` | ok (1 passed) |
| `functions/let` | ok (7 passed) |
| `functions/notdir` | ok (1 passed) |
| `functions/origin` | ok (1 passed) |
| `functions/realpath` | ok (3 passed) |
| `functions/shell` | ok (20 passed) |
| `functions/sort` | ok (2 passed) |
| `functions/strip` | ok (2 passed) |
| `functions/substitution` | ok (3 passed) |
| `functions/suffix` | ok (1 passed) |
| `functions/value` | ok (1 passed) |
| `functions/warning` | ok (5 passed) |
| `functions/wildcard` | ok (8 passed) |
| `functions/word` | ok (18 passed) |
| `misc/bs-nl` | ok (28 passed) |
| `misc/close_stdout` | N/A |
| `misc/failure` | ok (9 passed) |
| `misc/fopen-fail` | ok (1 passed) |
| `misc/general1` | ok (1 passed) |
| `misc/general2` | ok (1 passed) |
| `misc/general3` | ok (14 passed) |
| `misc/general4` | ok (10 passed) |
| `misc/utf8` | ok (1 passed) |
| `options/dash-B` | ok (8 passed) |
| `options/dash-C` | ok (4 passed) |
| `options/dash-I` | ok (9 passed) |
| `options/dash-W` | ok (10 passed) |
| `options/dash-d` | ok (1 passed) |
| `options/dash-e` | ok (10 passed) |
| `options/dash-f` | ok (32 passed) |
| `options/dash-k` | ok (3 passed) |
| `options/dash-l` | ok (1 passed) |
| `options/dash-n` | ok (8 passed) |
| `options/dash-q` | ok (11 passed) |
| `options/dash-r` | ok (21 passed) |
| `options/dash-s` | ok (11 passed) |
| `options/dash-t` | ok (2 passed) |
| `options/eval` | ok (5 passed) |
| `options/general` | ok (2 passed) |
| `options/print-directory` | ok (12 passed) |
| `options/print-targets` | ok (1 passed) |
| `options/shuffle` | ok (12 passed) |
| `options/symlinks` | ok (10 passed) |
| `options/warn` | ok (37 passed) |
| `targets/DEFAULT` | ok (1 passed) |
| `targets/DELETE_ON_ERROR` | ok (2 passed) |
| `targets/FORCE` | ok (1 passed) |
| `targets/IGNORE` | ok (3 passed) |
| `targets/INTERMEDIATE` | ok (10 passed) |
| `targets/NOTINTERMEDIATE` | ok (12 passed) |
| `targets/ONESHELL` | ok (11 passed) |
| `targets/PHONY` | ok (1 passed) |
| `targets/POSIX` | ok (12 passed) |
| `targets/SECONDARY` | ok (12 passed) |
| `targets/SILENT` | ok (3 passed) |
| `targets/WAIT` | ok (36 passed) |
| `targets/clean` | ok (2 passed) |
| `variables/CURDIR` | ok (1 passed) |
| `variables/DEFAULT_GOAL` | ok (5 passed) |
| `variables/EXTRA_PREREQS` | ok (16 passed) |
| `variables/GNUMAKEFLAGS` | ok (5 passed) |
| `variables/INCLUDE_DIRS` | ok (5 passed) |
| `variables/LIBPATTERNS` | ok (2 passed) |
| `variables/MAKE` | ok (1 passed) |
| `variables/MAKECMDGOALS` | ok (3 passed) |
| `variables/MAKEFILES` | ok (2 passed) |
| `variables/MAKEFLAGS` | ok (227 passed) |
| `variables/MAKELEVEL` | ok (1 passed) |
| `variables/MAKE_RESTARTS` | ok (3 passed) |
| `variables/MFILE_LIST` | ok (2 passed) |
| `variables/SHELL` | ok (8 passed) |
| `variables/WARNINGS` | ok (25 passed) |
| `variables/append` | ok (2337 passed) |
| `variables/automatic` | ok (9 passed) |
| `variables/conditional` | ok (10 passed) |
| `variables/define` | ok (17 passed) |
| `variables/flavors` | ok (16 passed) |
| `variables/negative` | ok (7 passed) |
| `variables/private` | ok (16 passed) |
| `variables/special` | ok (3 passed) |
| `variables/undefine` | ok (5 passed) |
| `vms/library` | N/A |
