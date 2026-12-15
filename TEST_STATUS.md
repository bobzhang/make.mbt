# Test Status

## MoonBit Unit Tests (WP1 + WP2)

- `moon test --target wasm`: **40 / 40 passed** (0 failed)
- `moon test --target native`: **40 / 40 passed** (0 failed)
- `moon check --target wasm`: OK (0 warnings, 0 errors)
- `moon check --target native`: OK (0 warnings, 0 errors)
- `moon build --release --target wasm cmd/make`: OK
- `moon build --release --target native cmd/make`: OK

Test suites:
- `engine/misc_output_warning_test.mbt` (6 tests): token helpers, `collapse_continuations` (GNU & POSIX), `find_percent`, `output` formatting (`make:`/`make[N]:`/`file:line:`/Entering/Leaving/`Stop.`), `warning` (`--warn`, `.WARNINGS`), logical cwd & path resolution.
- `engine/variable_test.mbt` (6 tests): all flavors (`=`, `:=`, `::=`, `:::=`, `?=`, `+=`, `!=`), origins & `-e` & `undefine`, `parse_variable_definition` edge cases, target/private/appending/pattern-specific variables, `.VARIABLES`/`.RECIPEPREFIX`/`target_environment`, `merge_variable_set_lists` & `double_colon`.
- `engine/expand_test.mbt` (4 tests): basic/braces/single-char/escaping/computed names, substitution references, recursion & unterminated reference errors, undefined variable warnings.
- `engine/function_test.mbt` (9 tests): string functions, `word`/`wordlist` diagnostics, filename functions & `abspath`, conditionals (`if`, `or`, `and`, `intcmp` incl. arbitrary precision), `foreach`/`let`/`call`/`value`/`eval`/`origin`/`flavor`/`guile`, `info`/`warning`/`error` & syntax errors, `shell`/`.SHELLSTATUS`/SV 10593, `file`/`wildcard`/`realpath`/dir cache invalidation, `intcmp`/`file`/`shell` error edge cases.
- `engine/file_rule_vpath_test.mbt` (6 tests): `parse_file_seq` (escaping, `./` stripping, `.WAIT`, archive groups, globbing, `multi_glob`, `ar_name`), `file` database (`enter_file`, `lookup_file`, `rename_file`, `set_command_state`, `build_target_list`, `snap_deps` & all special targets + conflict diagnostics), `commands` (`set_file_variables` automatic vars & D/F variants, `chop_commands` incl. `.ONESHELL`), `rule` & `default` (built-in defaults, suffix rule conversion, terminal rules), `vpath` (`vpath`, `VPATH`, `GPATH`, directory search), `load` / `-load` stub behavior.
- `engine/read_test.mbt` (9 tests): GNU Make `conditionals` (`ifeq`/`ifneq`/`ifdef`/`ifndef`/`else if...`/nesting/in-recipe/short-circuit), `define`/`endef` flavors & nesting + modifiers + `undefine` + `.RECIPEPREFIX`, grouped targets (`&:`/`&::`) + double-colon + order-only + static pattern + multi-target pattern rules, `targetvars` (target/pattern-specific vars, inheritance, semicolons, `+=`), `.SECONDEXPANSION` (`se_explicit` + static pattern `%`), `$(eval)` via `eval_buffer_hook` + `include`/`-I`/`.INCLUDE_DIRS`/`MAKEFILE_LIST`/`dump_database`, exact GNU Make fatal errors & warnings, escaping (`\%`/`\:`/`\=`) + `.POSIX` + UTF-8 BOM + `.DEFAULT`, default makefile discovery (`GNUmakefile`/`Makefile`) + CRLF + `remove_intermediates` + `delete_target`.

## GNU Make Perl Test Suite

Not run yet (awaits WP3 implicit rule search, job execution, goal remaking, and CLI driver).
