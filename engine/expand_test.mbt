// Unit tests for expand.mbt (variable expansion, substitution refs, computed names, warnings).

///|
async test "expand: basic, braces, single-char, escaping, computed names" {
  @engine.reset_globals()
  let _ = @engine.try_variable_definition(
    None,
    "FOO = bar",
    @engine.OFile,
    @engine.SGlobal,
  )
  let _ = @engine.try_variable_definition(
    None,
    "x = 99",
    @engine.OFile,
    @engine.SGlobal,
  )
  let _ = @engine.try_variable_definition(
    None,
    "NAME = FOO",
    @engine.OFile,
    @engine.SGlobal,
  )
  let _ = @engine.try_variable_definition(
    None,
    "A_bar_B = ok",
    @engine.OFile,
    @engine.SGlobal,
  )

  assert_eq(@engine.expand_string("$(FOO)-${FOO}-$x"), "bar-bar-99")
  assert_eq(@engine.expand_string("$$ $$FOO end$"), "$ $FOO end$")
  // Computed variable names
  assert_eq(@engine.expand_string("$($(NAME))"), "bar")
  assert_eq(@engine.expand_string("$(A_$(FOO)_B)"), "ok")
  // Unmatched inner paren falls back to literal variable name
  let _ = @engine.define_variable_global(
    "$(a",
    "weird",
    @engine.OFile,
    false,
    None,
  )
  assert_eq(@engine.expand_string("$($(a)"), "weird")
}

///|
async test "expand: substitution references" {
  @engine.reset_globals()
  let _ = @engine.try_variable_definition(
    None,
    "SRCS = a.c b.c c.h d.c",
    @engine.OFile,
    @engine.SGlobal,
  )
  // Suffix substitution (no '%')
  assert_eq(@engine.expand_string("$(SRCS:.c=.o)"), "a.o b.o c.h d.o")
  // Pattern substitution (with '%')
  assert_eq(
    @engine.expand_string("$(SRCS:%.c=obj/%.o)"),
    "obj/a.o obj/b.o c.h obj/d.o",
  )
  // Computed substitution reference
  let _ = @engine.try_variable_definition(
    None,
    "EXT = .c",
    @engine.OFile,
    @engine.SGlobal,
  )
  assert_eq(@engine.expand_string("$(SRCS:$(EXT)=.o)"), "a.o b.o c.h d.o")
  // Colon without '=' is a literal variable name
  let _ = @engine.define_variable_global(
    "foo:bar",
    "colonval",
    @engine.OFile,
    false,
    None,
  )
  assert_eq(@engine.expand_string("$(foo:bar)"), "colonval")
  // Escaped '%' in substitution reference
  let _ = @engine.try_variable_definition(
    None,
    "PCT = a% b%",
    @engine.OFile,
    @engine.SGlobal,
  )
  assert_eq(@engine.expand_string("$(PCT:\\%=X)"), "aX bX")
}

///|
async test "expand: recursion detection and unterminated reference" {
  @engine.reset_globals()
  let _ = @engine.try_variable_definition(
    None,
    "A = $(B)",
    @engine.OFile,
    @engine.SGlobal,
  )
  let _ = @engine.try_variable_definition(
    None,
    "B = $(A)",
    @engine.OFile,
    @engine.SGlobal,
  )
  let mut caught_rec = false
  @engine.start_output_capture()
  try {
    let _ = @engine.expand_string("$(A)")
  } catch {
    @engine.MakeExit(2) => caught_rec = true
    err => raise err
  }
  let (_, err_rec) = @engine.stop_output_capture()
  assert_true(caught_rec)
  assert_true(
    err_rec.contains("recursive variable 'A' references itself (eventually)"),
  )

  let mut caught_unterm = false
  @engine.start_output_capture()
  try {
    let _ = @engine.expand_string("$(UNTERM")
  } catch {
    @engine.MakeExit(2) => caught_unterm = true
    err => raise err
  }
  let (_, err_unterm) = @engine.stop_output_capture()
  assert_true(caught_unterm)
  assert_true(err_unterm.contains("unterminated variable reference"))
}

///|
async test "expand: undefined variable warnings" {
  @engine.reset_globals()
  @engine.decode_warn_actions("undefined-var:warn", None)
  @engine.reading_file.val = Some(@engine.Floc::new(Some("Test.mk"), 7UL))
  @engine.start_output_capture()
  let res = @engine.expand_string("$(NO_SUCH_VAR)-$(MAKECMDGOALS)-$(VPATH)")
  let (_, err_out) = @engine.stop_output_capture()
  assert_eq(res, "--")
  // Only NO_SUCH_VAR warns; MAKECMDGOALS and VPATH are internal defined vars.
  assert_eq(
    err_out, "Test.mk:7: warning: reference to undefined variable 'NO_SUCH_VAR'\n",
  )
}
