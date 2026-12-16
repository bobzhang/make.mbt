# make.mbt

A MoonBit port of [GNU Make](https://www.gnu.org/software/make/) (4.4.90, reference commit `c63a5bc6`), targeting `wasm` (primary, via `moonrun`) and `native`.

## Building

```sh
moon build --release --target wasm cmd/make
moon build --release --target native cmd/make
```

## Running

Run directly from mooncakes.io via `moonx` (no local clone needed):

```sh
moonx bobzhang/make -v
moonx bobzhang/make -C <dir> <target>
```

Or run locally using the wrapper scripts:

```sh
scripts/wasm/make -C <dir> <target>
scripts/native/make -C <dir> <target>
```

Both wrapper scripts resolve symlinks on `$0`, raise the soft stack limit (`ulimit -S -s`) up to the hard limit (capped at 65,520 KB), and `scripts/wasm/make` passes `--stack-size $((soft - 4096))` to `moonrun` when `soft >= 8192`. Core recursive paths (`remake.mbt` target traversal and pure variable/call expansion) also run iteratively in O(1) call stack, so deep dependency chains (10,000+) and recursive `$(call)` (3,000+) run even under `ulimit -H -s 8192`.

## Testing & Results

- **MoonBit unit tests** (`moon test --target wasm` and `moon test --target native`): **69 / 69 passed** (0 failed).
- **GNU Make 4.4.90 Perl test suite**:
  - `scripts/run-gnu-tests.sh wasm`: **3,877 / 3,886 passed (99.77%)** — 135 ok, 1 failed (`features/archives` 7/16), 6 N/A
  - `scripts/run-gnu-tests.sh native`: **3,877 / 3,886 passed (99.77%)** — 135 ok, 1 failed (`features/archives` 7/16), 6 N/A
- **Stress & performance regression scripts**:
  ```sh
  tests/stress/deep_chain.sh scripts/wasm/make   # 10,000-deep dependency chain: PASS
  tests/stress/deep_call.sh  scripts/wasm/make   # 3,000-deep recursive $(call): PASS
  tests/stress/perf.sh       scripts/wasm/make   # 5,000-target no-op rebuild: ~1.04s wasm / ~0.35s native
  ```

## Supported / Unsupported Features

- **Supported targets**: `wasm` (primary, via `moonrun`) and `native`. (`wasm-gc` and `js` are unsupported because they lack file mtime / process spawning.)
- **Supported Make features**: Full makefile parser (`read.mbt`), variable flavors/scopes/targets/patterns (`variable.mbt`), expansion & all 38 built-in functions (`expand.mbt`, `function.mbt`), directory caching & globbing (`dir.mbt`), pattern rules & intermediate chaining (`rule.mbt`, `implicit.mbt`), `VPATH`/`vpath` (`vpath.mbt`), Unix defaults (`default.mbt`), automatic variables (`commands.mbt`), serial and parallel `-j`/`-l`/`.WAIT`/`.NOTPARALLEL` execution (`job.mbt`), `--output-sync`/`-O` (`output.mbt`), `--shuffle` (`shuffle.mbt`), archive members (`ar.mbt`, `arscan.mbt`), `-p` database dump, makefile remaking & re-exec, and full GNU CLI/`MAKEFLAGS` (`main.mbt`).
- **Out of scope**: VMS/Windows/DOS/OS2/zOS platform paths, Guile (`$(guile)`), dynamic C `load` extensions, remote/customs execution, cross-process jobserver, and cross-process `--output-sync` file locks (`osync_*`).

## Known Limitations

- **`features/archives` on macOS (9 / 3,886 GNU suite failures)**: Apple macOS `/usr/bin/ar -rv` implicitly invokes Apple `ranlib`, which strips 0-byte non-mach-o stub `.o` files created by the test script (`utouch`) leaving only `__.SYMDEF SORTED`. Standard Unix, GNU `//`, and BSD `#1/LEN` archive parsing/touching/globbing pass unit tests (`engine/ar_test.mbt`) and `features/se_explicit`.
- **Host/stdlib boundaries**:
  - Process `argv` / `env` and filesystem paths passed to MoonBit `@process` / `@xfs` / `@afs` must be valid UTF-16 strings; invalid raw bytes (decoded via PEP 383 surrogateescape for lossless in-memory Make variables, `$(info)`, and `$(file >)`) are sanitized to `U+FFFD` at host OS boundaries.
  - `~user` tilde expansion, macOS `getloadavg(3)` (`-l` falls back to live-job count + weighted counter), `WCOREDUMP` (`" (core dumped)"`), raw numeric `(dev, ino)` in `# Directories` (`-p` prints sequential IDs for deduplicated `FileIdentity` entries), and killing shell-spawned background grandchildren in a separate process group on fatal signals are not exposed by the MoonBit runtime/stdlib.

See [PORTING_STATUS.md](PORTING_STATUS.md) and [TEST_STATUS.md](TEST_STATUS.md) for module-by-module details and full per-script results.

## License

GPL-3.0-or-later (derivative port of GNU Make).
