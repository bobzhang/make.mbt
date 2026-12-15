# Porting Status (GNU Make 4.4.90 → MoonBit)

Reference C source: `.repos/make/src` (commit `c63a5bc6`).

| C File | Target `.mbt` File | Status | Notes |
| --- | --- | --- | --- |
| `ar.c` | `engine/ar.mbt` | todo | Archive member support (`ar` format) |
| `arscan.c` | `engine/arscan.mbt` | todo | Archive member scanning |
| `commands.c` | `engine/commands.mbt` | todo | Automatic variables, `chop_commands` |
| `default.c` | `engine/default.mbt` | todo | Default suffixes, rules, variables |
| `dir.c` | `engine/dir.mbt` | done | Directory cache (`command_count` invalidation, `file_exists_p`, `file_impossible*`) and GNU glob/fnmatch (`*`, `?`, `[...]`, `[!...]`, trailing `/`, `FNM_PERIOD`, sorted results, tilde expansion). Archive member globbing deferred to `ar.c`. |
| `expand.c` | `engine/expand.mbt` | done | Full variable expansion, computed names, substitution references (`$(V:a=b)`, `$(V:a%b=c%d)`), recursive cycle detection, `env_recursion` (SV 10593), appending target/pattern vars, `--warn=undefined-var` hook. |
| `file.c` | `engine/file.mbt` | todo | File database and special targets |
| `function.c` | `engine/function.mbt` | done | All 38 GNU Make 4.4.90 built-in functions (`subst`, `patsubst`, `strip`, `findstring`, `filter`, `filter-out`, `sort`, `word`, `wordlist`, `words`, `firstword`, `lastword`, `dir`, `notdir`, `suffix`, `basename`, `addsuffix`, `addprefix`, `join`, `wildcard`, `realpath`, `abspath`, `if`, `or`, `and`, `foreach`, `let`, `call`, `value`, `eval`, `origin`, `flavor`, `shell`, `error`, `warning`, `info`, `file`, `intcmp`). `eval` dispatches via `eval_buffer_hook` (wired in WP2). |
| `getopt.c` | `engine/main.mbt` | todo | Option parsing (integrated in `main.mbt`) |
| `getopt1.c` | `engine/main.mbt` | todo | Long option parsing (integrated in `main.mbt`) |
| `guile.c` | `engine/function.mbt` | done | Stubbed as GNU Make built without Guile (`guile_gmake_setup` no-op; `$(guile ...)` treated as variable reference). |
| `hash.c` | `engine/hash.mbt` | done (via Map) | MoonBit `Map` used directly for variable sets, directory cache, and function table. |
| `implicit.c` | `engine/implicit.mbt` | todo | Implicit pattern rule search |
| `job.c` | `engine/job.mbt` | todo | Recipe execution and job management (fast-path + shell execution helper in `function.mbt` for `$(shell)`). |
| `load.c` | `engine/load.mbt` | todo | Stubbed as GNU Make built without `load` |
| `loadapi.c` | `engine/loadapi.mbt` | out of scope | Out of scope (dynamic C plugin loading) |
| `main.c` | `engine/main.mbt` | partial | `reset_globals()` and CLI `--version` / `MakeExit` handling; full CLI/driver in WP2+. |
| `misc.c` | `engine/misc.mbt` | done | `stopchar_map`, token helpers (`find_next_token`, `next_token`, `end_of_token`, `strip_whitespace_bounds`), `lindex`, `skip_reference`, `collapse_continuations` (GNU & POSIX modes), `find_percent` / `find_char_unquote` / `find_map_unquote_token`, `alpha_compare`, `make_rand`, `make_toui`. |
| `output.c` | `engine/output.mbt` | done | `Floc`, `message`, `error`, `fatal`, `perror_with_name`, `pfatal_with_name`, `outputs`, `log_working_directory` with exact `make:` / `make[N]:` / `file:line:` / `*** ...  Stop.` formats. `--output-sync` temp files deferred to parallel `-j` WP. |
| `posixos.c` | `engine/os.mbt` | done | OS abstraction over `moonbitlang/x/fs`, `moonbitlang/core/async/fs` (for `realpath` and `OsError` strerror fidelity), `moonbitlang/core/async/process`, `moonbitlang/core/async/stdio`, `moonbitlang/core/env`. Logical cwd (`-C`/`CURDIR`) and test output capture hooks included. |
| `read.c` | `engine/read.mbt` | todo | Makefile parser and `$(eval)` |
| `remake.c` | `engine/remake.mbt` | todo | Goal evaluation and target remaking |
| `remote-cstms.c` | — | out of scope | Remote execution (customs) |
| `remote-stub.c` | — | out of scope | Remote execution stub |
| `rule.c` | `engine/rule.mbt` | todo | Pattern rules and terminal rules |
| `shuffle.c` | `engine/shuffle.mbt` | todo | `--shuffle` support |
| `signame.c` | `engine/signame.mbt` | todo | Signal name mapping |
| `strcache.c` | `engine/strcache.mbt` | done (via String) | MoonBit immutable `String` values replace C's string interning buffer. |
| `variable.c` | `engine/variable.mbt` | done | Full variable sets/set lists, origins & precedence, all flavors (`=`, `:=`, `::=`, `:::=`, `?=`, `+=`, `!=`), `parse`/`assign`/`try`/`do_variable_definition`, target & pattern-specific variables (`TargetVars`), `private`, `merge_variable_set_lists`, export/unexport & `target_environment`, special vars (`.VARIABLES`, `.RECIPEPREFIX`, `.WARNINGS`, `MAKEFLAGS` hook), automatic D/F vars. `print_variable_data_base` (`-p`) deferred to WP2/3. |
| `version.c` | `engine/variable.mbt` | done | `MAKE_VERSION_STRING = "4.4.90"`, `MAKE_HOST_STRING = "moonbit"`. |
| `vpath.c` | `engine/vpath.mbt` | todo | `VPATH` and `vpath` directive search |
| `warning.c` | `engine/warning.mbt` | done | Full `--warn` and `.WARNINGS` decoding/encoding and `emit_warning` (`circular-dep`, `invalid-ref`, `invalid-var`, `undefined-var`). |

## Design Decisions (WP1)
- **Fatal exits (`MakeExit`)**: `fatal()` and `die()` raise `pub suberror MakeExit(Int)` after writing the exact GNU Make diagnostic to stderr and closing stdio directory logging. `run_main()` catches `MakeExit(code)` and calls `os_exit(code)`, while unit tests can catch `MakeExit` cleanly without terminating the test runner.
- **Async stdio & OS layer**: Because `@stdio.stdout.text.write_string` / `@stdio.stderr.text.write_string` and `@process.run` are `async`, diagnostic emission (`outputs`/`error`/`fatal`), warning checks, variable lookups/definitions, expansion, and functions are `async fn`, while pure string/token/pattern/glob helpers remain synchronous. Both `moonbitlang/x/fs` (sync directory/stat ops) and `moonbitlang/core/async/fs` (`realpath`, exact POSIX `OsError` `strerror` messages for `$(file)`) are wrapped inside `engine/os.mbt`.
- **Target variable container (`TargetVars`)**: `variable.mbt` and `expand.mbt` operate on `TargetVars` (holding target `variables`, `pat_variables`, `parent`, `double_colon`, `cmds_fileinfo`) so target- and pattern-specific variable inheritance can be tested in WP1 and embedded directly by `File` in WP2.
- **Hooks for WP2**: `eval_buffer_hook` (for `$(eval)`) and `reset_makeflags_hook` (for `MAKEFLAGS`) are exposed as `Ref` hooks wired when `read.mbt` and `main.mbt` CLI parsing are ported in WP2.
- **Sequential global-state tests**: `engine/moon.pkg` sets `max_concurrent_tests = 1` so `async test` blocks sharing C-style engine globals (`reset_globals()`) execute deterministically on both `wasm` and `native`.
