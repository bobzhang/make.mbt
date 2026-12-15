// Unit tests for misc, output, warning, and os modules.

///|
async test "misc: token and string helpers" {
  @engine.reset_globals()
  assert_eq(@engine.next_token("  \t\n hello world"), "hello world")
  assert_eq(@engine.end_of_token("hello world"), " world")
  let tokens : Array[String] = []
  let s = "  one\ttwo\n  three  "
  let mut pos = 0
  while @engine.find_next_token(s, pos) is Some((st, en)) {
    tokens.push(@engine.str_slice(s, st, en))
    pos = en
  }
  assert_eq(tokens, ["one", "two", "three"])
  assert_eq(@engine.lindex("abcdef", 1, 5, 'd'.to_int()), 3)
  assert_eq(@engine.lindex("abcdef", 1, 3, 'd'.to_int()), -1)
  assert_eq(@engine.skip_reference("$(foo(bar))x", 1), 11)
  assert_eq(@engine.skip_reference("${a{b}c}d", 1), 8)
  assert_eq(@engine.skip_reference("$ax", 1), 2)
  assert_eq(@engine.alpha_compare("abc", "abd") < 0, true)
  assert_eq(@engine.alpha_compare("abc", "abc"), 0)
  assert_eq(@engine.alpha_compare("b", "a") > 0, true)
}

///|
async test "misc: collapse_continuations GNU and POSIX modes" {
  @engine.reset_globals()
  // Single backslash-newline collapses surrounding blanks to single space in GNU mode.
  assert_eq(@engine.collapse_continuations("foo   \\\n   bar"), "foo bar")
  // Double backslash-newline keeps one backslash and preserves newline.
  assert_eq(@engine.collapse_continuations("foo\\\\\nbar"), "foo\\\nbar")
  // Triple backslash-newline keeps one backslash and collapses continuation.
  assert_eq(@engine.collapse_continuations("foo\\\\\\\n  bar"), "foo\\ bar")
  // Special case: $\ + newline -> empty string.
  assert_eq(@engine.collapse_continuations("a$\\\n  b"), "ab")
  // Even number of $: $$\ + newline -> $$ + space.
  assert_eq(@engine.collapse_continuations("a$$\\\n  b"), "a$$ b")
  // POSIX mode preserves trailing blanks before backslash-newline.
  @engine.posix_pedantic.val = true
  assert_eq(@engine.collapse_continuations("foo  \\\n  bar"), "foo   bar")
}

///|
async test "misc: find_percent escaping" {
  @engine.reset_globals()
  let (s1, p1) = @engine.find_percent("foo%.c")
  assert_eq(s1, "foo%.c")
  assert_eq(p1, 3)
  let (s2, p2) = @engine.find_percent("foo\\%.c")
  assert_eq(s2, "foo%.c")
  assert_eq(p2, -1)
  let (s3, p3) = @engine.find_percent("foo\\\\%.c")
  assert_eq(s3, "foo\\%.c")
  assert_eq(p3, 4)
  let (s4, p4) = @engine.find_percent("a\\%b%c")
  assert_eq(s4, "a%b%c")
  assert_eq(p4, 3)
}

///|
async test "output: message, error, fatal, and makelevel formatting" {
  @engine.reset_globals()
  @engine.program.val = "gmake"
  @engine.start_output_capture()
  @engine.message(true, "hello")
  @engine.message(false, "raw")
  @engine.error(None, "oops")
  @engine.makelevel.val = 2U
  @engine.error(None, "nested")
  @engine.error(
    Some(@engine.Floc::new(Some("Makefile"), 10UL, offset=2UL)),
    "bad line",
  )
  let mut exit_code = -1
  @engine.fatal(Some(@engine.Floc::new(Some("Makefile"), 5UL)), "kaboom") catch {
    @engine.MakeExit(code) => exit_code = code
    err => raise err
  }
  let (out, err_out) = @engine.stop_output_capture()
  assert_eq(exit_code, 2)
  let cwd = @engine.os_get_cwd()
  assert_eq(
    out,
    "gmake: hello\nraw\ngmake[2]: Entering directory '\{cwd}'\ngmake[2]: Leaving directory '\{cwd}'\n",
  )
  assert_eq(
    err_out, "gmake: oops\ngmake[2]: nested\nMakefile:12: bad line\nMakefile:5: *** kaboom.  Stop.\n",
  )

  // Verify --no-print-directory suppresses Entering/Leaving messages.
  @engine.reset_globals()
  @engine.makelevel.val = 1U
  @engine.print_directory_flag.val = 0
  @engine.start_output_capture()
  @engine.message(true, "quiet dir")
  let (out2, _) = @engine.stop_output_capture()
  assert_eq(out2, "make[1]: quiet dir\n")
}

///|
async test "warning: decode_warn_actions, encode_warn_flag, and .WARNINGS" {
  @engine.reset_globals()
  // Default: undefined-var is ignored, others are warn.
  assert_true(@engine.warn_ignored(@engine.WtUndefinedVar))
  assert_true(@engine.warn_warned(@engine.WtInvalidRef))
  assert_eq(@engine.encode_warn_flag(), "")

  // Set via command-line flag (flocp = None).
  @engine.decode_warn_actions("undefined-var:error,invalid-ref:ignore", None)
  assert_true(@engine.warn_error(@engine.WtUndefinedVar))
  assert_true(@engine.warn_ignored(@engine.WtInvalidRef))
  assert_eq(
    @engine.encode_warn_flag(),
    " --warn=invalid-ref:ignore,undefined-var:error",
  )

  // Reset and test via .WARNINGS variable (flocp = Some).
  @engine.reset_globals()
  let floc = Some(@engine.Floc::new(Some("Makefile"), 3UL))
  let _ = @engine.do_variable_definition(
    floc,
    ".WARNINGS",
    "undefined-var",
    @engine.OFile,
    @engine.FSimple,
    false,
    @engine.SGlobal,
  )
  assert_true(@engine.warn_warned(@engine.WtUndefinedVar))
  // Unknown warning in .WARNINGS emits error and is ignored (non-fatal).
  @engine.start_output_capture()
  @engine.decode_warn_actions("bogus-warn", floc)
  let (_, err_out) = @engine.stop_output_capture()
  assert_eq(err_out, "Makefile:3: unknown warning 'bogus-warn': ignored\n")
  // Empty .WARNINGS resets variable warnings.
  let _ = @engine.do_variable_definition(
    floc,
    ".WARNINGS",
    "",
    @engine.OFile,
    @engine.FSimple,
    false,
    @engine.SGlobal,
  )
  assert_true(@engine.warn_ignored(@engine.WtUndefinedVar))
}

///|
async test "os: logical cwd and path resolution" {
  @engine.reset_globals()
  let orig = @engine.os_get_cwd()
  assert_true(orig.has_prefix("/"))
  assert_eq(@engine.os_resolve_path("/abs/path"), "/abs/path")
  assert_eq(@engine.os_resolve_path("."), orig)
  assert_eq(@engine.os_resolve_path("sub/file"), orig + "/sub/file")
  @engine.os_set_cwd("/tmp")
  assert_eq(@engine.os_get_cwd(), "/tmp")
  assert_eq(@engine.os_resolve_path("foo"), "/tmp/foo")
}
