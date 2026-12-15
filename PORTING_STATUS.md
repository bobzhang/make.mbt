# Porting Status (GNU Make 4.4.90 → MoonBit)

Reference C source: `.repos/make/src` (commit `c63a5bc6`).

| C File | Target `.mbt` File | Status | Notes |
| --- | --- | --- | --- |
| `ar.c` | `engine/ar.mbt` | todo | Archive member support (`ar` format) |
| `arscan.c` | `engine/arscan.mbt` | todo | Archive member scanning |
| `commands.c` | `engine/commands.mbt` | todo | Automatic variables, `chop_commands` |
| `default.c` | `engine/default.mbt` | todo | Default suffixes, rules, variables |
| `dir.c` | `engine/dir.mbt` | todo | Directory cache and globbing |
| `expand.c` | `engine/expand.mbt` | todo | Variable expansion |
| `file.c` | `engine/file.mbt` | todo | File database and special targets |
| `function.c` | `engine/function.mbt` | todo | Built-in Make functions |
| `getopt.c` | `engine/main.mbt` | todo | Option parsing (integrated in `main.mbt`) |
| `getopt1.c` | `engine/main.mbt` | todo | Long option parsing (integrated in `main.mbt`) |
| `guile.c` | `engine/function.mbt` | todo | Stubbed as GNU Make built without Guile |
| `hash.c` | `engine/hash.mbt` | todo | Hash utilities (or MoonBit Map wrappers) |
| `implicit.c` | `engine/implicit.mbt` | todo | Implicit pattern rule search |
| `job.c` | `engine/job.mbt` | todo | Recipe execution and job management |
| `load.c` | `engine/load.mbt` | todo | Stubbed as GNU Make built without `load` |
| `loadapi.c` | `engine/loadapi.mbt` | todo | Out of scope (dynamic C plugin loading) |
| `main.c` | `engine/main.mbt` | todo | CLI stub only |
| `misc.c` | `engine/misc.mbt` | todo | String, token, and utility helpers |
| `output.c` | `engine/output.mbt` | todo | Diagnostic formatting and output |
| `posixos.c` | `engine/os.mbt` | todo | OS abstraction via `@fs`/`@process`/`@stdio`/`@env`/`@sys` |
| `read.c` | `engine/read.mbt` | todo | Makefile parser and `$(eval)` |
| `remake.c` | `engine/remake.mbt` | todo | Goal evaluation and target remaking |
| `remote-cstms.c` | — | out of scope | Remote execution (customs) |
| `remote-stub.c` | — | out of scope | Remote execution stub |
| `rule.c` | `engine/rule.mbt` | todo | Pattern rules and terminal rules |
| `shuffle.c` | `engine/shuffle.mbt` | todo | `--shuffle` support |
| `signame.c` | `engine/signame.mbt` | todo | Signal name mapping |
| `strcache.c` | `engine/strcache.mbt` | todo | String interning/cache |
| `variable.c` | `engine/variable.mbt` | todo | Variable database, scopes, flavors |
| `version.c` | `engine/version.mbt` | todo | Version metadata (`4.4.90`) |
| `vpath.c` | `engine/vpath.mbt` | todo | `VPATH` and `vpath` directive search |
| `warning.c` | `engine/warning.mbt` | todo | Warning flags and `.WARNINGS` |
