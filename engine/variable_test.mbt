// Unit tests for variable.mbt (flavors, origins, scopes, target/pattern vars, export, env).

///|
async test "variable: all flavors (=, :=, ::=, :::=, ?=, +=, !=)" {
  @engine.reset_globals()
  // Recursive (=)
  let _ = @engine.try_variable_definition(
    None,
    "A = $(B)",
    @engine.OFile,
    @engine.SGlobal,
  )
  let _ = @engine.try_variable_definition(
    None,
    "B = hello",
    @engine.OFile,
    @engine.SGlobal,
  )
  assert_eq(@engine.expand_string("$(A)"), "hello")
  assert_eq(@engine.expand_string("$(flavor A)"), "recursive")

  // Simple (:= and ::=)
  let _ = @engine.try_variable_definition(
    None,
    "S1 := $(B)",
    @engine.OFile,
    @engine.SGlobal,
  )
  let _ = @engine.try_variable_definition(
    None,
    "S2 ::= $(B)",
    @engine.OFile,
    @engine.SGlobal,
  )
  let _ = @engine.try_variable_definition(
    None,
    "B = world",
    @engine.OFile,
    @engine.SGlobal,
  )
  assert_eq(@engine.expand_string("$(A)"), "world")
  assert_eq(@engine.expand_string("$(S1)"), "hello")
  assert_eq(@engine.expand_string("$(S2)"), "hello")
  assert_eq(@engine.expand_string("$(flavor S1)"), "simple")
  assert_eq(@engine.expand_string("$(flavor S2)"), "simple")

  // POSIX immediate-with-escape (:::=)
  let _ = @engine.try_variable_definition(
    None,
    "D = $$B",
    @engine.OFile,
    @engine.SGlobal,
  )
  let _ = @engine.try_variable_definition(
    None,
    "E :::= $(D)",
    @engine.OFile,
    @engine.SGlobal,
  )
  // Expanding $(D) gives "$B"; :::= escapes '$' -> "$$B" and marks recursive!
  assert_eq(@engine.expand_string("$(flavor E)"), "recursive")
  assert_eq(@engine.expand_string("$(value E)"), "$$B")
  assert_eq(@engine.expand_string("$(E)"), "$B")

  // Conditional (?=)
  let _ = @engine.try_variable_definition(
    None,
    "B ?= ignored",
    @engine.OFile,
    @engine.SGlobal,
  )
  assert_eq(@engine.expand_string("$(B)"), "world")
  let _ = @engine.try_variable_definition(
    None,
    "NEWVAR ?= set",
    @engine.OFile,
    @engine.SGlobal,
  )
  assert_eq(@engine.expand_string("$(NEWVAR)"), "set")

  // Append (+=) on undefined -> recursive
  let _ = @engine.try_variable_definition(
    None,
    "APP += $(B)",
    @engine.OFile,
    @engine.SGlobal,
  )
  assert_eq(@engine.expand_string("$(flavor APP)"), "recursive")
  assert_eq(@engine.expand_string("$(APP)"), "world")
  // Append (+=) on recursive -> stays recursive, unexpanded
  let _ = @engine.try_variable_definition(
    None,
    "APP += end",
    @engine.OFile,
    @engine.SGlobal,
  )
  let _ = @engine.try_variable_definition(
    None,
    "B = next",
    @engine.OFile,
    @engine.SGlobal,
  )
  assert_eq(@engine.expand_string("$(APP)"), "next end")
  // Append (+=) on simple -> stays simple, expands RHS immediately
  let _ = @engine.try_variable_definition(
    None,
    "S1 += $(B)",
    @engine.OFile,
    @engine.SGlobal,
  )
  let _ = @engine.try_variable_definition(
    None,
    "B = later",
    @engine.OFile,
    @engine.SGlobal,
  )
  assert_eq(@engine.expand_string("$(flavor S1)"), "simple")
  assert_eq(@engine.expand_string("$(S1)"), "hello next")

  // Shell (!=) strips at most ONE trailing newline, converts internal newlines to spaces, becomes recursive.
  let _ = @engine.try_variable_definition(
    None,
    "SH != printf 'a\\nb\\n\\n'",
    @engine.OFile,
    @engine.SGlobal,
  )
  assert_eq(@engine.expand_string("$(flavor SH)"), "recursive")
  assert_eq(@engine.expand_string("$(SH)"), "a b ")
}

///|
async test "variable: origins, -e override, and undefine" {
  @engine.reset_globals()
  let _ = @engine.define_variable_global(
    "V",
    "def",
    @engine.ODefault,
    false,
    None,
  )
  assert_eq(@engine.expand_string("$(V)"), "def")
  assert_eq(@engine.expand_string("$(origin V)"), "default")

  let _ = @engine.define_variable_global("V", "env", @engine.OEnv, true, None)
  assert_eq(@engine.expand_string("$(V)"), "env")
  assert_eq(@engine.expand_string("$(origin V)"), "environment")

  let _ = @engine.define_variable_global(
    "V",
    "file",
    @engine.OFile,
    false,
    None,
  )
  assert_eq(@engine.expand_string("$(V)"), "file")
  assert_eq(@engine.expand_string("$(origin V)"), "file")

  // Command line beats file; file cannot overwrite command line.
  let _ = @engine.define_variable_global(
    "V",
    "cmd",
    @engine.OCommand,
    false,
    None,
  )
  assert_eq(@engine.expand_string("$(V)"), "cmd")
  let _ = @engine.define_variable_global(
    "V",
    "file2",
    @engine.OFile,
    false,
    None,
  )
  assert_eq(@engine.expand_string("$(V)"), "cmd")

  // Override beats command line.
  let _ = @engine.define_variable_global(
    "V",
    "ovr",
    @engine.OOverride,
    false,
    None,
  )
  assert_eq(@engine.expand_string("$(V)"), "ovr")
  assert_eq(@engine.expand_string("$(origin V)"), "override")

  // Undefine respects origin precedence.
  @engine.undefine_variable_global(None, "V", @engine.OFile)
  assert_eq(@engine.expand_string("$(V)"), "ovr")
  @engine.undefine_variable_global(None, "V", @engine.OOverride)
  assert_eq(@engine.expand_string("$(origin V)"), "undefined")

  // Environment override (-e)
  let _ = @engine.define_variable_global(
    "EV",
    "from_env",
    @engine.OEnv,
    true,
    None,
  )
  @engine.env_overrides.val = true
  @engine.reset_env_override()
  assert_eq(@engine.expand_string("$(origin EV)"), "environment override")
  let _ = @engine.define_variable_global(
    "EV",
    "from_file",
    @engine.OFile,
    false,
    None,
  )
  assert_eq(@engine.expand_string("$(EV)"), "from_env")
}

///|
async test "variable: parse_variable_definition edge cases" {
  @engine.reset_globals()
  assert_true(@engine.parse_variable_definition("target: dep") is None)
  assert_true(@engine.parse_variable_definition("# comment = 1") is None)
  assert_true(@engine.parse_variable_definition("two words = 1") is None)
  assert_true(@engine.parse_variable_definition("  foo := bar  ") is Some(_))
  // Computed variable name
  let _ = @engine.try_variable_definition(
    None,
    "PRE = MY",
    @engine.OFile,
    @engine.SGlobal,
  )
  let _ = @engine.try_variable_definition(
    None,
    "$(PRE)_VAR = 42",
    @engine.OFile,
    @engine.SGlobal,
  )
  assert_eq(@engine.expand_string("$(MY_VAR)"), "42")
  // Empty variable name -> fatal
  let mut caught = false
  @engine.start_output_capture()
  try {
    let _ = @engine.try_variable_definition(
      None,
      "$(EMPTY) = 1",
      @engine.OFile,
      @engine.SGlobal,
    )
  } catch {
    @engine.MakeExit(2) => caught = true
    err => raise err
  }
  let (_, err_out) = @engine.stop_output_capture()
  assert_true(caught)
  assert_true(err_out.contains("empty variable name"))
}

///|
async test "variable: target-specific, private, appending, and pattern-specific vars" {
  @engine.reset_globals()
  let _ = @engine.try_variable_definition(
    None,
    "CFLAGS = -O1",
    @engine.OFile,
    @engine.SGlobal,
  )
  let _ = @engine.try_variable_definition(
    None,
    "PRIV = global",
    @engine.OFile,
    @engine.SGlobal,
  )

  // Parent target with appending CFLAGS and private PRIV
  let parent = @engine.TargetVars::new("all")
  @engine.initialize_file_variables(parent, true)
  let (sv1, _) = @engine.install_file_context(parent, false)
  let _ = @engine.try_variable_definition(
    None,
    "CFLAGS += -Wall",
    @engine.OFile,
    @engine.STarget,
  )
  let pv = @engine.try_variable_definition(
    None,
    "PRIV = parent_only",
    @engine.OFile,
    @engine.STarget,
  )
  pv.unwrap().private_var = true
  @engine.restore_file_context(sv1, None, false)

  // Child target inheriting from parent, also appending CFLAGS
  let child = @engine.TargetVars::new("foobar.o")
  child.parent = Some(parent)
  @engine.initialize_file_variables(child, true)
  let (sv2, _) = @engine.install_file_context(child, false)
  let _ = @engine.try_variable_definition(
    None,
    "CFLAGS += -g",
    @engine.OFile,
    @engine.STarget,
  )
  @engine.restore_file_context(sv2, None, false)

  // Pattern-specific variable on %.o and more specific foo%.o (longest pattern wins!)
  let p1 = @engine.create_pattern_var("%.o", 0)
  p1.variable.name = "PAT"
  p1.variable.value = "generic"
  p1.variable.flavor = @engine.FRecursive
  p1.variable.origin = @engine.OFile
  p1.variable.per_target = true

  let p2 = @engine.create_pattern_var("foo%.o", 3)
  p2.variable.name = "PAT"
  p2.variable.value = "specific"
  p2.variable.flavor = @engine.FRecursive
  p2.variable.origin = @engine.OFile
  p2.variable.per_target = true

  // Re-initialize child with reading=false so pattern vars are attached.
  @engine.initialize_file_variables(child, false)

  // Also test "foo.o": in GNU Make '%' requires non-empty stem, so foo%.o does NOT match foo.o!
  let short_child = @engine.TargetVars::new("foo.o")
  @engine.initialize_file_variables(short_child, false)

  assert_eq(
    @engine.expand_string_for_file("$(CFLAGS)", Some(parent)),
    "-O1 -Wall",
  )
  assert_eq(
    @engine.expand_string_for_file("$(CFLAGS)", Some(child)),
    "-O1 -Wall -g",
  )
  // Private variable visible on parent, NOT inherited by child (falls through to global)!
  assert_eq(
    @engine.expand_string_for_file("$(PRIV)", Some(parent)),
    "parent_only",
  )
  assert_eq(@engine.expand_string_for_file("$(PRIV)", Some(child)), "global")
  // Pattern-specific variable: foo%.o overrides %.o (shortest stem) for foobar.o,
  // while foo.o only matches %.o (since '%' must match >= 1 char).
  assert_eq(@engine.expand_string_for_file("$(PAT)", Some(child)), "specific")
  assert_eq(
    @engine.expand_string_for_file("$(PAT)", Some(short_child)),
    "generic",
  )
}

///|
async test "variable: special vars (.VARIABLES, .RECIPEPREFIX) and target_environment" {
  @engine.reset_globals()
  let _ = @engine.try_variable_definition(
    None,
    "MY_SPECIAL_TEST_VAR = 1",
    @engine.OFile,
    @engine.SGlobal,
  )
  let vars_list = @engine.expand_string("$(.VARIABLES)")
  assert_true(vars_list.contains("MY_SPECIAL_TEST_VAR"))
  assert_true(vars_list.contains("MAKE_VERSION"))

  // .RECIPEPREFIX changes cmd_prefix immediately
  assert_eq(@engine.cmd_prefix.val, '\t'.to_int())
  let _ = @engine.try_variable_definition(
    None,
    ".RECIPEPREFIX = >",
    @engine.OFile,
    @engine.SGlobal,
  )
  assert_eq(@engine.cmd_prefix.val, '>'.to_int())
  let _ = @engine.try_variable_definition(
    None,
    ".RECIPEPREFIX =",
    @engine.OFile,
    @engine.SGlobal,
  )
  assert_eq(@engine.cmd_prefix.val, '\t'.to_int())

  // Export / target_environment
  let v_exp = @engine.define_variable_global(
    "EXP_VAR",
    "val1",
    @engine.OFile,
    false,
    None,
  )
  v_exp.export_mode = @engine.VExport
  let v_no = @engine.define_variable_global(
    "NO_EXP_VAR",
    "val2",
    @engine.OCommand,
    false,
    None,
  )
  v_no.export_mode = @engine.VNoExport
  let v_bad = @engine.define_variable_global(
    "BAD-NAME",
    "val3",
    @engine.OCommand,
    false,
    None,
  )
  v_bad.export_mode = @engine.VDefault
  @engine.makelevel.val = 3U
  let env = @engine.target_environment(None, false)
  assert_eq(env.get("EXP_VAR"), Some("val1"))
  assert_eq(env.get("NO_EXP_VAR"), None)
  assert_eq(env.get("BAD-NAME"), None)
  assert_eq(env.get("MAKELEVEL"), Some("4"))
}

///|
async test "variable: merge_variable_set_lists, double_colon, and target_environment for target" {
  @engine.reset_globals()
  let t1 = @engine.TargetVars::new("dc")
  @engine.initialize_file_variables(t1, true)
  let (sv1, _) = @engine.install_file_context(t1, false)
  let _ = @engine.try_variable_definition(
    None,
    "A = from_root",
    @engine.OFile,
    @engine.STarget,
  )
  let v_texp = @engine.try_variable_definition(
    None,
    "TEXP = target_val",
    @engine.OFile,
    @engine.STarget,
  )
  v_texp.unwrap().export_mode = @engine.VExport
  @engine.restore_file_context(sv1, None, false)

  // Second double-colon entry inherits from root double-colon target.
  let t2 = @engine.TargetVars::new("dc")
  t2.double_colon = Some(t1)
  @engine.initialize_file_variables(t2, true)
  assert_eq(@engine.expand_string_for_file("$(A)", Some(t2)), "from_root")

  // Target environment includes target-specific exported variable.
  let tenv = @engine.target_environment(Some(t1), false)
  assert_eq(tenv.get("TEXP"), Some("target_val"))

  // merge_variable_set_lists merges non-conflicting variables from from_list into to_list.
  let sl1 = @engine.create_new_variable_set()
  let _ = @engine.define_variable_in_set(
    "M1",
    "one",
    @engine.OFile,
    false,
    Some(sl1.set),
    None,
  )
  let sl2 = @engine.create_new_variable_set()
  let _ = @engine.define_variable_in_set(
    "M1",
    "two",
    @engine.OFile,
    false,
    Some(sl2.set),
    None,
  )
  let _ = @engine.define_variable_in_set(
    "M2",
    "two",
    @engine.OFile,
    false,
    Some(sl2.set),
    None,
  )
  let target_ref : Ref[@engine.VariableSetList?] = { val: Some(sl1), }
  @engine.merge_variable_set_lists(target_ref, Some(sl2))
  assert_eq(sl1.set.table.get("M1").unwrap().value, "one")
  assert_eq(sl1.set.table.get("M2").unwrap().value, "two")
}
