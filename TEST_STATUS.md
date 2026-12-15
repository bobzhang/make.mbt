# Test Status

## MoonBit Unit Tests & Builds

- `moon check --target wasm`: OK (0 warnings, 0 errors)
- `moon check --target native`: OK (0 warnings, 0 errors)
- `moon test --target wasm`: **40 / 40 passed** (0 failed)
- `moon test --target native`: **40 / 40 passed** (0 failed)
- `moon build --release --target wasm cmd/make`: OK
- `moon build --release --target native cmd/make`: OK

Unit test suites:
- `engine/misc_output_warning_test.mbt` (6 tests)
- `engine/variable_test.mbt` (6 tests)
- `engine/expand_test.mbt` (4 tests)
- `engine/function_test.mbt` (9 tests)
- `engine/file_rule_vpath_test.mbt` (6 tests)
- `engine/read_test.mbt` (9 tests)

## GNU Make Perl Test Suite (`wasm` via `scripts/run-gnu-tests.sh wasm`)

- **Total test cases passed: 3,818 / 3,852 (99.12%)**
- **Scripts: 142 total — 123 ok, 11 failed, 8 N/A** (completed end-to-end without hanging)

### Failure Breakdown (34 failed cases across 11 scripts)
- **Parallel `-j` execution (25 cases)**: `features/double_colon` (1), `features/parallelism` (10), `targets/WAIT` (14) — deferred to parallel `-j` WP.
- **Hash-table iteration order (4 cases)**: `features/patternrules` (1: `rm` order), `features/vpathplus` (1: `rm` order), `targets/SECONDARY` (1: `rm` order), `options/print-targets` (1: target listing order).
- **Signal / wrapper / OS limits (3 cases)**: `features/temp_stdin` (2: `SIGTERM` temp-file cleanup & copied wrapper script), `misc/fopen-fail` (1: fd limit test).
- **Other (2 cases)**: `features/se_explicit` (1: `ar_name` vs `archives` excluded from `.FEATURES`), `options/symlinks` (1: 2-hop chained symlink `readlink`).

### Per-Script Results

| Script | Result |
| --- | --- |
| `features/archives` | N/A |
| `features/comments` | ok (1 passed) |
| `features/conditionals` | ok (14 passed) |
| `features/default_names` | ok (2 passed) |
| `features/dircache` | ok (2 passed) |
| `features/double_colon` | FAILED (17/18 passed) |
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
| `features/output-sync` | N/A |
| `features/override` | ok (4 passed) |
| `features/parallelism` | FAILED (3/13 passed) |
| `features/patspecific_vars` | ok (10 passed) |
| `features/patternrules` | FAILED (71/72 passed) |
| `features/quoting` | ok (1 passed) |
| `features/recursion` | ok (3 passed) |
| `features/reinvoke` | ok (12 passed) |
| `features/rule_glob` | ok (3 passed) |
| `features/se_explicit` | FAILED (30/31 passed) |
| `features/se_implicit` | ok (30 passed) |
| `features/se_statpat` | ok (12 passed) |
| `features/shell_assignment` | ok (4 passed) |
| `features/statipattrules` | ok (68 passed) |
| `features/suffixrules` | ok (19 passed) |
| `features/targetvars` | ok (47 passed) |
| `features/temp_stdin` | FAILED (6/8 passed) |
| `features/utf8` | ok (1 passed) |
| `features/varnesting` | ok (2 passed) |
| `features/vpath` | ok (5 passed) |
| `features/vpathgpath` | ok (1 passed) |
| `features/vpathplus` | FAILED (3/4 passed) |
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
| `misc/fopen-fail` | FAILED (0/1 passed) |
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
| `options/print-targets` | FAILED (0/1 passed) |
| `options/shuffle` | ok (12 passed) |
| `options/symlinks` | FAILED (9/10 passed) |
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
| `targets/SECONDARY` | FAILED (11/12 passed) |
| `targets/SILENT` | ok (3 passed) |
| `targets/WAIT` | FAILED (22/36 passed) |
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
