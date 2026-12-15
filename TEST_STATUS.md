# Test Status

## MoonBit Unit Tests (WP1)

- `moon test --target wasm`: **25 / 25 passed** (0 failed)
- `moon test --target native`: **25 / 25 passed** (0 failed)
- `moon build --release --target wasm cmd/make`: OK
- `moon build --release --target native cmd/make`: OK

Test suites:
- `engine/misc_output_warning_test.mbt` (6 tests): token helpers, `collapse_continuations` (GNU & POSIX), `find_percent`, `output` formatting (`make:`/`make[N]:`/`file:line:`/Entering/Leaving/`Stop.`), `warning` (`--warn`, `.WARNINGS`), logical cwd & path resolution.
- `engine/variable_test.mbt` (6 tests): all flavors (`=`, `:=`, `::=`, `:::=`, `?=`, `+=`, `!=`), origins & `-e` & `undefine`, `parse_variable_definition` edge cases, target/private/appending/pattern-specific variables, `.VARIABLES`/`.RECIPEPREFIX`/`target_environment`, `merge_variable_set_lists` & `double_colon`.
- `engine/expand_test.mbt` (4 tests): basic/braces/single-char/escaping/computed names, substitution references, recursion & unterminated reference errors, undefined variable warnings.
- `engine/function_test.mbt` (9 tests): string functions, `word`/`wordlist` diagnostics, filename functions & `abspath`, conditionals (`if`, `or`, `and`, `intcmp` incl. arbitrary precision), `foreach`/`let`/`call`/`value`/`eval`/`origin`/`flavor`/`guile`, `info`/`warning`/`error` & syntax errors, `shell`/`.SHELLSTATUS`/SV 10593, `file`/`wildcard`/`realpath`/dir cache invalidation, `intcmp`/`file`/`shell` error edge cases.

## GNU Make Perl Test Suite

Not run yet (awaits WP2 makefile parser & CLI driver).
