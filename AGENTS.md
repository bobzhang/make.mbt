# Project Agents.md Guide

This is a [MoonBit](https://docs.moonbitlang.com) project.

You can browse and install extra skills here:
<https://github.com/moonbitlang/skills>

## Project Structure

- MoonBit packages are organized per directory; each directory contains a
  `moon.pkg` file listing its dependencies. Each package has its files and
  blackbox test files (ending in `_test.mbt`) and whitebox test files (ending in
  `_wbtest.mbt`).

- In the toplevel directory, there is a `moon.mod` file listing module
  metadata.

## Coding convention

- MoonBit code is organized in block style, each block is separated by `///|`,
  the order of each block is irrelevant. In some refactorings, you can process
  block by block independently.

- Try to keep deprecated blocks in file called `deprecated.mbt` in each
  directory.

## Tooling

- `moon fmt` is used to format your code properly.

- `moon ide` provides project navigation helpers like `peek-def`, `outline`, and
  `find-references`. See $moonbit-agent-guide for details.

- `moon info` is used to update the generated interface of the package, each
  package has a generated interface file `.mbti`, it is a brief formal
  description of the package. If nothing in `.mbti` changes, this means your
  change does not bring the visible changes to the external package users, it is
  typically a safe refactoring.

- In the last step, run `moon info && moon fmt` to update the interface and
  format the code. Check the diffs of `.mbti` file to see if the changes are
  expected.

- Run `moon test` to check tests pass. MoonBit supports snapshot testing; when
  changes affect outputs, run `moon test --update` to refresh snapshots.

- Prefer `assert_eq` or `assert_true(pattern is Pattern(...))` for results that
  are stable or very unlikely to change. For snapshot tests that record
  structured debugging output, derive `Debug` and use `debug_inspect`, rather
  than deriving `Show` for debugging. For solid, well-defined results (e.g.
  scientific computations), prefer assertion tests. You can use
  `moon coverage analyze > uncovered.log` to see which parts of your code are
  not covered by tests.

## Project rules (GNU make → MoonBit port)
- Goal: faithful port of GNU Make 4.4.90 (reference C source: .repos/make/src, read-only; reference tests: tests/gnu). Largest possible subset. Behaviour and every message must match GNU make byte-for-byte (the Perl suite diffs output).
- One package `engine/` holds the port. One .mbt file per C file (read.c → engine/read.mbt, etc.); keep C function names in snake_case and reference the C function in a comment. Global C state → top-level MoonBit globals (structs with `mut` fields / Ref / Map); provide `reset_globals()` for unit tests.
- Targets: `wasm` (primary, run via moonrun) and `native` must both build and pass. wasm-gc/js are not supported.
- ALL OS access goes through engine/os.mbt: files via moonbitlang/x/fs, processes via moonbitlang/core/async/process (/bin/sh -c, or direct exec on GNU's fast path), env via @env/@sys, exit via @sys.exit. Never use println for program output: write via @stdio.stdout/@stdio.stderr (.text.write_string) so ordering with child processes is correct on native.
- There is no chdir: `-C dir` and CURDIR use a logical cwd held in os.mbt; every relative path is resolved against it and children are spawned with cwd=.
- argv0: the wrappers pass `--mbt-argv0=<path>` as the first argument; strip it; it is argv[0] for $(MAKE) and for the program name in messages (basename). Re-exec after remaking makefiles = spawn argv0 again with the same args (+MAKE_RESTARTS) and exit with its status.
- Anything that can expand variables is `async` (because $(shell)). Do not call async fns inside non-async closures; use loops.
- Out of scope: VMS/W32/DOS/OS2/zOS code paths, Guile ($(guile) and `load` behave as in a GNU make built without them), remote/customs, cross-process jobserver. Internal -j parallelism via async tasks is in scope (later work package).
- Build/test: `moon check --target wasm`, `moon test --target wasm` (also `--target native` before committing big changes), `scripts/run-gnu-tests.sh wasm [category/test ...]` (release build + GNU Perl suite; failures in _build/gnu-tests-wasm/work/<cat>/<test>/*.diff).
- Keep PORTING_STATUS.md (per C file status + known gaps) and TEST_STATUS.md (latest GNU suite per-script results + totals) up to date.
- Commit regularly: after every working milestone run `moon fmt`, make sure `moon check --target wasm` passes, then `git add -A && git commit -m "<what>"`. Never commit a non-building tree; never rewrite history; never touch .repos/.
