# make.mbt

A MoonBit port of [GNU Make](https://www.gnu.org/software/make/) (4.4.90, reference commit `c63a5bc6`), targeting `wasm` (via `moonrun`) and `native`.

## Building

```sh
moon build --release --target wasm cmd/make
moon build --release --target native cmd/make
```

## Running

```sh
scripts/wasm/make -C <dir> <target>
scripts/native/make -C <dir> <target>
```

## Testing

Unit tests:

```sh
moon test --target wasm
moon test --target native
```

GNU Make Perl test suite:

```sh
scripts/run-gnu-tests.sh wasm [category/test ...]
```

Stress regression tests (10,000-deep dependency chain and 3,000-deep recursive `$(call)`):

```sh
tests/stress/deep_chain.sh [scripts/wasm/make|scripts/native/make]
tests/stress/deep_call.sh [scripts/wasm/make|scripts/native/make]
```

## Supported / Unsupported Features

- **Supported targets**: `wasm` (primary, via `moonrun`) and `native`. (`wasm-gc` and `js` are unsupported due to missing mtime / process spawning.)
- **Out of scope**: VMS/Windows/DOS/OS2/zOS platform paths, Guile (`$(guile)`), dynamic C `load` extensions, remote/customs execution, cross-process jobserver.

## License

GPL-3.0-or-later (derivative port of GNU Make).
