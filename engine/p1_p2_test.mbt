// Regression tests for P1-10 (-p database output), P1-14/P1-15 (perf/algorithms),
// and P2-1..P2-5 (dircache dedup, job-slot/output_context, --debug lines, semantic parity).

///|
async test "p1-10: file_timestamp_sprintf calendar format and nanosecond trimming" {
  @engine.reset_globals()
  let ts0 = @engine.file_timestamp_cons(None, 0L, 0)
  let s0 = @engine.file_timestamp_sprintf(ts0)
  // Must be YYYY-MM-DD HH:MM:SS (19 chars, no raw epoch seconds)
  assert_eq(s0.length(), 19)
  assert_eq(s0[4], '-')
  assert_eq(s0[7], '-')
  assert_eq(s0[10], ' ')
  assert_eq(s0[13], ':')
  assert_eq(s0[16], ':')

  // Fractional nanoseconds with trailing zeros trimmed
  let ts1 = @engine.file_timestamp_cons(None, 1700000000L, 123400000)
  let s1 = @engine.file_timestamp_sprintf(ts1)
  assert_true(s1.has_suffix(".1234"))
  let ts2 = @engine.file_timestamp_cons(None, 1700000000L, 500)
  let s2 = @engine.file_timestamp_sprintf(ts2)
  assert_true(s2.has_suffix(".0000005"))
}

///|
async test "p1-10: make -p database sections, escaping, define/endef, stats, and order" {
  let tmp = "/tmp/make_mbt_p1_10_test"
  ignore(@engine.os_create_dir(tmp) catch { _ => () })
  let mf = "\{tmp}/Makefile"
  @engine.os_write_file_text(
    mf, "E :=\nSIMPLE := a$$b\nWS := $(E)   \nprivate PRIV := secret\nAPP = one\nAPP += two\ndefine ML\nline1\nline2\nendef\n%.o: PV += val\nall: TV := tval\nall: APP += three\nall:\n\t@echo ok\n",
  )
  @engine.start_output_capture()
  let mut exit_code = -1
  @engine.run_make_main("make", ["-f", mf, "-p", "-n"]) catch {
    @engine.MakeExit(c) => exit_code = c
    err => raise err
  }
  let (out, _err) = @engine.stop_output_capture()
  assert_eq(exit_code, 0)

  // Verify calendar timestamp in header/footer
  assert_true(out.contains("# Make data base, printed on 20"))
  assert_true(out.contains("# Finished Make data base on 20"))

  // Verify variable printing details
  assert_true(out.contains("SIMPLE := a$$b\n"))
  assert_true(out.contains("WS := $(subst ,,   )\n"))
  assert_true(out.contains("# makefile private (from '\{mf}', line 4)\n"))
  assert_true(out.contains("PRIV := secret\n"))
  assert_true(out.contains("define ML\nline1\nline2\nendef\n"))
  assert_true(out.contains("# variable set hash-table stats:\n# Load="))
  assert_true(
    out.contains("%.o :\n# makefile (from '\{mf}', line 11)\n# PV := val\n"),
  )
  assert_true(out.contains("all: APP += three\n"))
  assert_true(out.contains("# 1 pattern-specific variable values"))
  assert_true(out.contains("# files hash-table stats:\n# Load="))
  assert_true(out.contains("#  Successfully updated.\n"))
  assert_true(out.contains("terminal."))
  assert_true(out.contains("# No strcache buffers\n"))

  // Verify exact GNU section order: Variables -> Pattern-specific -> Directories -> Implicit Rules -> Files -> VPATH -> strcache
  let idx_var = out.find("# Variables").unwrap()
  let idx_pat = out.find("# Pattern-specific Variable Values").unwrap()
  let idx_dir = out.find("# Directories").unwrap()
  let idx_rul = out.find("# Implicit Rules").unwrap()
  let idx_fil = out.find("# Files").unwrap()
  let idx_vpa = out.find("# VPATH Search Paths").unwrap()
  let idx_str = out.find("# No strcache buffers").unwrap()
  assert_true(idx_var < idx_pat)
  assert_true(idx_pat < idx_dir)
  assert_true(idx_dir < idx_rul)
  assert_true(idx_rul < idx_fil)
  assert_true(idx_fil < idx_vpa)
  assert_true(idx_vpa < idx_str)
  ignore(@engine.os_remove_file(mf) catch { _ => () })
}

///|
test "p1-14: jhash_string ASCII fast path and find_map_unquote_token lazy StringBuilder" {
  // Verify jhash_string across lengths 0..20 and non-ASCII strings
  let samples = [
    "", "a", "ab", "abc", "abcd", "abcde", "abcdef", "abcdefg", "abcdefgh", "abcdefghi",
    "abcdefghij", "abcdefghijk", "abcdefghijkl", "abcdefghijklm", "Makefile", "obj/f4999.o",
    "café.c",
  ]
  for s in samples {
    let h1 = @engine.jhash_string(s)
    let h2 = @engine.jhash_string(s)
    assert_eq(h1, h2)
  }
  assert_true(
    @engine.jhash_string("obj/f1.o") != @engine.jhash_string("obj/f2.o"),
  )

  // Lazy StringBuilder fast path (no backslash) vs unquoting (with backslashes)
  let (t1, p1) = @engine.find_map_unquote_token("foo bar", 0, @engine.MAP_BLANK)
  assert_eq(t1, "foo")
  assert_eq(p1, 3)
  let (t2, p2) = @engine.find_map_unquote_token(
    "foo\\ bar baz",
    0,
    @engine.MAP_BLANK,
  )
  assert_eq(t2, "foo bar")
  assert_eq(p2, 8)
  let (t3, p3) = @engine.find_map_unquote_token(
    "foo\\\\ bar",
    0,
    @engine.MAP_BLANK,
  )
  assert_eq(t3, "foo\\")
  assert_eq(p3, 5)
}

///|
async test "p1-14: ar_scan positional read_at skips large member body" {
  @engine.reset_globals()
  let tmp = "/tmp/make_mbt_ar_readat.a"
  // Build a valid archive with a 64KB first member followed by a small second member.
  let body1 = Bytes::make(65536, b'A')
  let body2 = Bytes::make(4, b'B')
  let hdr1 = "big.o/          1700000100  0     0     100644  65536     `\n"
  let hdr2 = "small.o/        1700000200  0     0     100644  4         `\n"
  let out : Array[Byte] = []
  for b in @engine.os_string_to_bytes("!<arch>\n") {
    out.push(b)
  }
  for b in @engine.os_string_to_bytes(hdr1) {
    out.push(b)
  }
  for b in body1 {
    out.push(b)
  }
  for b in @engine.os_string_to_bytes(hdr2) {
    out.push(b)
  }
  for b in body2 {
    out.push(b)
  }
  @engine.os_write_file_text(
    tmp,
    @engine.os_bytes_to_string(Bytes::from_array(out[:])),
  )
  assert_eq(@engine.ar_member_date("\{tmp}(big.o)"), 1700000100L)
  assert_eq(@engine.ar_member_date("\{tmp}(small.o)"), 1700000200L)
  assert_eq(@engine.ar_member_date("\{tmp}(missing.o)"), -1L)
  ignore(@engine.os_remove_file(tmp) catch { _ => () })
}

///|
test "p1-15 & p2-4: iterative fnmatch, FNM_PATHNAME, and POSIX character classes" {
  // Exponential backtracking trap (would hang under naive recursion)
  let long_a = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaac"
  assert_false(@engine.fnmatch_component("*a*a*a*a*a*a*a*a*a*a*b", long_a))
  assert_true(@engine.fnmatch_component("*a*a*a*a*a*a*a*a*c", long_a))

  // FNM_PATHNAME semantics
  assert_true(@engine.fnmatch_component("*.o", "a/b.o", pathname=false))
  assert_false(@engine.fnmatch_component("*.o", "a/b.o", pathname=true))
  assert_true(@engine.fnmatch_component("*/*.o", "a/b.o", pathname=true))
  assert_false(@engine.fnmatch_component("a?b", "a/b", pathname=true))

  // POSIX character classes
  assert_true(@engine.fnmatch_component("[[:alpha:]][[:digit:]].c", "a5.c"))
  assert_false(@engine.fnmatch_component("[[:alpha:]][[:digit:]].c", "5a.c"))
  assert_true(@engine.fnmatch_component("[[:xdigit:]][[:xdigit:]]", "af"))
  assert_false(@engine.fnmatch_component("[[:xdigit:]][[:xdigit:]]", "ag"))
  assert_true(@engine.fnmatch_component("[![:digit:]]", "x"))
  assert_false(@engine.fnmatch_component("[![:digit:]]", "7"))
}

///|
async test "p2-1: directory cache deduplicates aliases by (dev, ino)" {
  @engine.reset_globals()
  let tmp = "/tmp/make_mbt_p2_1_dircache"
  ignore(@engine.os_create_dir(tmp) catch { _ => () })
  @engine.os_write_file_text("\{tmp}/real.txt", "hi\n")
  // Warm cache under tmp and tmp/.
  assert_true(@engine.dir_file_exists_p(tmp, "real.txt"))
  assert_true(@engine.dir_file_exists_p("\{tmp}/.", "real.txt"))
  // Mark a file impossible via one alias; must be visible via the other alias!
  @engine.file_impossible("\{tmp}/./ghost.txt")
  assert_true(@engine.file_impossible_p("\{tmp}/ghost.txt"))
  ignore(@engine.os_remove_file("\{tmp}/real.txt") catch { _ => () })
}

///|
async test "p2-2, p2-3, p2-4, p2-5: output_set, --debug lines, parse_numeric, expand, reset" {
  // P2-4: output_set sets output_context to None when !syncout
  @engine.reset_globals()
  let out_nosync = @engine.Output::new()
  @engine.output_sync.val = @engine.OUTPUT_SYNC_NONE
  @engine.output_init(out_nosync)
  @engine.output_set(out_nosync)
  assert_true(@engine.output_context.val is None)
  @engine.output_sync.val = @engine.OUTPUT_SYNC_TARGET
  @engine.output_init(out_nosync)
  @engine.output_set(out_nosync)
  assert_true(@engine.output_context.val is Some(_))
  @engine.output_unset()
  @engine.output_sync.val = @engine.OUTPUT_SYNC_NONE

  // P2-4: unmatched nested parens "$($(a)foo" stops at end without expanding trailing "foo"
  let _ = @engine.define_variable("a", "X", @engine.OFile, false)
  let _ = @engine.define_variable("$(a", "HIT", @engine.OFile, false)
  let res_unmatched = @engine.expand_string("$($(a)foo")
  assert_eq(res_unmatched, "HIT")

  // P2-4: parse_numeric reports overflow before trailing non-digits
  @engine.start_output_capture()
  let mut err_caught = false
  let _ = @engine.expand_string("$(word 999999999999999999999abc, a b)") catch {
    @engine.MakeExit(_) => {
      err_caught = true
      ""
    }
    err => raise err
  }
  let (_, err_out) = @engine.stop_output_capture()
  assert_true(err_caught)
  assert_true(err_out.contains("out of range"))

  // P2-3: --debug=b/v diagnostics (Reading makefiles, Reading makefile, BOM skip, file: Failed to open)
  let tmp = "/tmp/make_mbt_p2_3_dbg"
  ignore(@engine.os_create_dir(tmp) catch { _ => () })
  let mf = "\{tmp}/Makefile"
  let bom_mf = "\u{FEFF}X := $(file <\{tmp}/does_not_exist)\nall:\n\t@true\n"
  @engine.os_write_file_text(mf, bom_mf)
  @engine.start_output_capture()
  let mut code = -1
  @engine.run_make_main("make", ["-f", mf, "--debug=b,v"]) catch {
    @engine.MakeExit(c) => code = c
    err => raise err
  }
  let (dbg_out, _) = @engine.stop_output_capture()
  assert_eq(code, 0)
  assert_true(dbg_out.contains("Reading makefiles...\n"))
  assert_true(dbg_out.contains("Reading makefile '\{mf}'...\n"))
  assert_true(dbg_out.contains("Skipping UTF-8 BOM in makefile '\{mf}'\n"))
  assert_true(dbg_out.contains("file: Failed to open '\{tmp}/does_not_exist'"))
  ignore(@engine.os_remove_file(mf) catch { _ => () })

  // P2-5: reset_variable_globals(init_defaults=false) clears pattern vars cleanly
  @engine.reset_variable_globals(init_defaults=false)
  assert_true(@engine.lookup_variable(".SHELLFLAGS") is None)
  @engine.reset_variable_globals(init_defaults=true)
  assert_true(@engine.lookup_variable(".SHELLFLAGS") is Some(_))
}
