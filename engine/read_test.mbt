// Comprehensive makefile parser, directives, conditionals, $(eval), and database dump tests (WP2).

///|
fn dep_names(head : @engine.Dep?) -> Array[String] {
  let out : Array[String] = []
  let mut cur = head
  while cur is Some(d) {
    out.push(@engine.dep_name(d))
    cur = d.next
  }
  out
}

///|
async test "read: conditionals (ifeq/ifneq/ifdef/ifndef/else if/nested/in-recipe)" {
  @engine.reset_globals()
  // Examples adapted from tests/gnu/scripts/features/conditionals
  @engine.eval_buffer(
    (
      #|arg1 = first
      #|arg2 = second
      #|arg3 = third
      #|arg4 = cc
      #|arg5 = second
      #|
      #|all:
      #|ifeq ($(arg1),$(arg2))
      #|	@echo arg1 equals arg2
      #|else
      #|	@echo arg1 NOT equal arg2
      #|endif
      #|ifeq '$(arg2)' "$(arg5)"
      #|	@echo arg2 equals arg5
      #|else
      #|	@echo arg2 NOT equal arg5
      #|endif
      #|ifneq '$(arg3)' '$(arg4)'
      #|	@echo arg3 NOT equal arg4
      #|endif
      #|ifndef undefined_var
      #|	@echo variable is undefined
      #|endif
      #|ifdef arg4
      #|	@echo arg4 is defined
      #|endif
      #|
      #|foo = 1
      #|FOO = foo
      #|F = f
      #|DEF = no
      #|DEF2 = no
      #|ifdef $(FOO)
      #|  DEF = yes
      #|endif
      #|ifdef $(F)oo
      #|  DEF2 = yes
      #|endif
      #|
      #|result =
      #|ifeq ($(arg1),$(arg2))
      #|  result += bad1
      #|else ifeq '$(arg2)' "nope"
      #|  result += bad2
      #|else ifneq '$(arg3)' '$(arg3)'
      #|  result += bad3
      #|else ifndef arg5
      #|  result += bad4
      #|else ifdef undefined_var
      #|  result += bad5
      #|else
      #|  result += success
      #|endif
      #|
      #|# Short-circuit: else ifeq after true branch must not expand $(error ...)
      #|ifeq (1,1)
      #|  SC = ok
      #|else ifeq ($(error should_not_trigger),x)
      #|  SC = bad
      #|endif
      #|
    ),
    Some(@engine.Floc::new(Some("Makefile"), 1UL)),
  )

  let f_all = @engine.lookup_file("all").unwrap()
  assert_eq(
    f_all.cmds.unwrap().commands,
    "@echo arg1 NOT equal arg2\n@echo arg2 equals arg5\n@echo arg3 NOT equal arg4\n@echo variable is undefined\n@echo arg4 is defined\n",
  )
  assert_eq(@engine.allocated_expand_variable("DEF"), "yes")
  assert_eq(@engine.allocated_expand_variable("DEF2"), "yes")
  assert_eq(@engine.allocated_expand_variable("result"), "success")
  assert_eq(@engine.allocated_expand_variable("SC"), "ok")
  assert_eq(@engine.allocated_expand_variable(".DEFAULT_GOAL"), "all")
}

///|
async test "read: define/endef flavors, nested define, modifiers, undefine, RECIPEPREFIX" {
  @engine.reset_globals()
  @engine.eval_buffer(
    (
      #|X = before
      #|define REC_VAR
      #|line1 $(X)
      #|line2
      #|endef
      #|define SIMP_VAR :=
      #|simple $(X)
      #|endef
      #|define NESTED
      #|outer
      #|define INNER
      #|inner
      #|endef
      #|after
      #|endef
      #|X = after
      #|
      #|export EXP_V = exported
      #|unexport NOEXP_V = hidden
      #|override OVR_V = forced
      #|private PRIV_V = local
      #|TO_DEL = bye
      #|undefine TO_DEL
      #|
      #|.RECIPEPREFIX = >
      #|custom:
      #|> echo custom prefix
      #|.RECIPEPREFIX =
      #|normal:
      #|	echo tab prefix
      #|
    ),
    Some(@engine.Floc::new(Some("Makefile"), 1UL)),
  )

  assert_eq(@engine.allocated_expand_variable("REC_VAR"), "line1 after\nline2")
  assert_eq(@engine.allocated_expand_variable("SIMP_VAR"), "simple before")
  assert_eq(
    @engine.allocated_expand_variable("NESTED"),
    "outer\ndefine INNER\ninner\nendef\nafter",
  )
  assert_eq(
    @engine.lookup_variable("EXP_V").unwrap().export_mode,
    @engine.VExport,
  )
  assert_eq(
    @engine.lookup_variable("NOEXP_V").unwrap().export_mode,
    @engine.VNoExport,
  )
  assert_eq(@engine.lookup_variable("OVR_V").unwrap().origin, @engine.OOverride)
  assert_true(@engine.lookup_variable("PRIV_V").unwrap().private_var)
  assert_true(@engine.lookup_variable("TO_DEL") is None)

  let f_custom = @engine.lookup_file("custom").unwrap()
  assert_eq(f_custom.cmds.unwrap().recipe_prefix, '>'.to_int())
  assert_eq(f_custom.cmds.unwrap().commands, " echo custom prefix\n")
  let f_normal = @engine.lookup_file("normal").unwrap()
  assert_eq(f_normal.cmds.unwrap().recipe_prefix, '\t'.to_int())
  assert_eq(f_normal.cmds.unwrap().commands, "echo tab prefix\n")
}

///|
async test "read: grouped targets (&:, &::), double-colon, order-only, static pattern, pattern rules" {
  @engine.reset_globals()
  // Adapted from tests/gnu/scripts/features/grouped_targets
  @engine.eval_buffer(
    (
      #|foo&:;@echo foo
      #|g1 g2 g3 &: dep1 | ood1 ood2
      #|	@echo grouped $@
      #|
      #|dc:: d1
      #|	@echo dc1
      #|dc:: d2
      #|	@echo dc2
      #|
      #|OBJS = a.o b.o
      #|$(OBJS): %.o: %.c common.h | objdir
      #|	$(CC) -c $< -o $@
      #|
      #|%.c %.h: %.y
      #|	yacc $<
      #|
    ),
    Some(@engine.Floc::new(Some("Makefile"), 1UL)),
  )

  // foo&: without whitespace
  let f_foo = @engine.lookup_file("foo").unwrap()
  assert_true(f_foo.is_target)
  assert_eq(f_foo.cmds.unwrap().commands, "@echo foo\n")

  // Grouped targets g1 g2 g3
  let g1 = @engine.lookup_file("g1").unwrap()
  let g2 = @engine.lookup_file("g2").unwrap()
  let g3 = @engine.lookup_file("g3").unwrap()
  assert_eq(dep_names(g1.deps), ["dep1", "ood1", "ood2"])
  assert_false(g1.deps.unwrap().ignore_mtime)
  assert_true(g1.deps.unwrap().next.unwrap().ignore_mtime)
  assert_true(g1.deps.unwrap().next.unwrap().next.unwrap().ignore_mtime)
  // Each grouped target's also_make contains the other two
  let g1_am = dep_names(g1.also_make)
  assert_eq(g1_am.length(), 2)
  assert_true(g1_am.contains("g2") && g1_am.contains("g3"))
  assert_false(g1_am.contains("g1"))
  let g2_am = dep_names(g2.also_make)
  assert_true(g2_am.contains("g1") && g2_am.contains("g3"))
  let g3_am = dep_names(g3.also_make)
  assert_true(g3_am.contains("g1") && g3_am.contains("g2"))

  // Double-colon target dc has two chained entries via prev
  let dc1 = @engine.lookup_file("dc").unwrap()
  assert_true(dc1.double_colon is Some(_))
  assert_eq(dep_names(dc1.deps), ["d1"])
  assert_eq(dc1.cmds.unwrap().commands, "@echo dc1\n")
  let dc2 = dc1.prev.unwrap()
  assert_eq(dep_names(dc2.deps), ["d2"])
  assert_eq(dc2.cmds.unwrap().commands, "@echo dc2\n")

  // Static pattern rule
  let ao = @engine.lookup_file("a.o").unwrap()
  assert_eq(ao.stem, Some("a"))
  assert_eq(dep_names(ao.deps), ["a.c", "common.h", "objdir"])
  assert_true(ao.deps.unwrap().next.unwrap().next.unwrap().ignore_mtime)
  let bo = @engine.lookup_file("b.o").unwrap()
  assert_eq(bo.stem, Some("b"))
  assert_eq(dep_names(bo.deps), ["b.c", "common.h", "objdir"])

  // Multi-target pattern rule %.c %.h: %.y
  let pr = @engine.pattern_rules.val.unwrap()
  assert_eq(pr.num, 2)
  assert_eq(@engine.get_rule_defn(pr), "%.c %.h: %.y")
  assert_eq(pr.cmds.unwrap().commands, "yacc $<\n")
}

///|
async test "read: target-specific and pattern-specific variables (GNU targetvars cases)" {
  @engine.reset_globals()
  // Adapted from tests/gnu/scripts/features/targetvars
  @engine.eval_buffer(
    (
      #|export FOO = foo
      #|export BAR = bar
      #|one: override FOO = one
      #|one two: ; @echo $(FOO) $(BAR)
      #|two: BAR = two
      #|three: ; BAR=1000
      #|four:FOO=x
      #|four:VAR$(FOO)=ok
      #|five:FOO=x
      #|five six : VAR$(FOO)=good
      #|seven: eight
      #|seven: BAR = seven
      #|seven: FOO = seven
      #|eight: BAR = eight
      #|nine: VAR = a ; b
      #|%.q: QVAR += pat_q
      #|foo.q: QVAR += targ_q
      #|QVAR = global_q
      #|
    ),
    Some(@engine.Floc::new(Some("Makefile"), 1UL)),
  )

  // Target one & two
  let f_one = @engine.lookup_file("one").unwrap()
  @engine.initialize_file_variables(f_one.vars, false)
  assert_eq(
    @engine.expand_string_for_file("$(FOO) $(BAR)", Some(f_one.vars)),
    "one bar",
  )

  let f_two = @engine.lookup_file("two").unwrap()
  @engine.initialize_file_variables(f_two.vars, false)
  assert_eq(
    @engine.expand_string_for_file("$(FOO) $(BAR)", Some(f_two.vars)),
    "foo two",
  )

  // three: ; BAR=1000 is a recipe, NOT a target-specific variable!
  let f_three = @engine.lookup_file("three").unwrap()
  assert_eq(f_three.cmds.unwrap().commands, " BAR=1000\n")
  assert_true(f_three.vars.variables is None)

  // four: VAR$(FOO)=ok expands FOO=x in target four's scope -> VARx=ok
  let f_four = @engine.lookup_file("four").unwrap()
  @engine.initialize_file_variables(f_four.vars, false)
  assert_eq(
    @engine.expand_string_for_file(
      "$(FOO) $(VAR$(FOO)) $(VARx)",
      Some(f_four.vars),
    ),
    "x ok ok",
  )

  // five gets VARx=good, six gets VARfoo=good
  let f_five = @engine.lookup_file("five").unwrap()
  @engine.initialize_file_variables(f_five.vars, false)
  assert_eq(
    @engine.allocated_expand_variable_for_file("VARx", Some(f_five.vars)),
    "good",
  )
  let f_six = @engine.lookup_file("six").unwrap()
  @engine.initialize_file_variables(f_six.vars, false)
  assert_eq(
    @engine.allocated_expand_variable_for_file("VARfoo", Some(f_six.vars)),
    "good",
  )

  // Inheritance: eight as prerequisite of seven inherits FOO=seven, keeps BAR=eight
  let f_seven = @engine.lookup_file("seven").unwrap()
  let f_eight = @engine.lookup_file("eight").unwrap()
  @engine.file_set_parent(f_eight, Some(f_seven))
  @engine.initialize_file_variables(f_eight.vars, false)
  assert_eq(
    @engine.expand_string_for_file("$(FOO) $(BAR)", Some(f_eight.vars)),
    "seven eight",
  )

  // Semicolon inside target-specific variable value
  let f_nine = @engine.lookup_file("nine").unwrap()
  @engine.initialize_file_variables(f_nine.vars, false)
  assert_eq(
    @engine.allocated_expand_variable_for_file("VAR", Some(f_nine.vars)),
    "a ; b",
  )

  // Pattern + target-specific appending variable
  let f_fooq = @engine.lookup_file("foo.q").unwrap()
  @engine.initialize_file_variables(f_fooq.vars, false)
  assert_eq(
    @engine.allocated_expand_variable_for_file("QVAR", Some(f_fooq.vars)),
    "global_q pat_q targ_q",
  )
}

///|
async test "read: .SECONDEXPANSION with automatic vars, target/pattern vars, and static patterns" {
  @engine.reset_globals()
  // Adapted from tests/gnu/scripts/features/se_explicit
  @engine.eval_buffer(
    (
      #|.SECONDEXPANSION:
      #|foo: bar baz
      #|foo: biz | buz
      #|foo: $$@.1 \
      #|     $$<.2 \
      #|     $$(addsuffix .3,$$^) \
      #|     $$|.5
      #|
      #|foo.x: $$a $$b
      #|foo.x: a := alpha
      #|%.x: b := beta
      #|
      #|t1.o t2.o: %.o: %.c $$(addsuffix .h,%)
      #|
    ),
    Some(@engine.Floc::new(Some("Makefile"), 1UL)),
  )
  assert_true(@engine.second_expansion.val)
  @engine.snap_deps()

  let f_foo = @engine.lookup_file("foo").unwrap()
  @engine.expand_deps(f_foo)
  assert_eq(dep_names(f_foo.deps), [
    "bar", "baz", "biz", "buz", "foo.1", "bar.2", "bar.3", "baz.3", "biz.3", "buz.5",
  ])

  let f_foox = @engine.lookup_file("foo.x").unwrap()
  @engine.expand_deps(f_foox)
  assert_eq(dep_names(f_foox.deps), ["alpha", "beta"])

  let f_t1 = @engine.lookup_file("t1.o").unwrap()
  @engine.expand_deps(f_t1)
  assert_eq(dep_names(f_t1.deps), ["t1.c", "t1.h"])
  let f_t2 = @engine.lookup_file("t2.o").unwrap()
  @engine.expand_deps(f_t2)
  assert_eq(dep_names(f_t2.deps), ["t2.c", "t2.h"])
}

///|
async test "read: $(eval) wired via eval_buffer_hook, include/-I, read_all_makefiles" {
  @engine.reset_globals()
  let tmp = "_build/wp2_read_test"
  @engine.os_remove_recursive(tmp)
  @engine.os_create_dir(tmp)
  @engine.os_create_dir("\{tmp}/incdir")
  defer @engine.os_remove_recursive(tmp)

  @engine.os_write_file_text(
    "\{tmp}/incdir/common.mk",
    (
      #|COMMON_VAR = from_include
      #|inc_target: inc_dep
      #|	echo from include
      #|
    ),
  )
  @engine.os_write_file_text(
    "\{tmp}/Makefile",
    (
      #|PROGRAMS = server client
      #|define PROGRAM_template =
      #|$(1): $(1).o
      #|	$$(CC) -o $$@ $$^
      #|endef
      #|$(foreach prog,$(PROGRAMS),$(eval $(call PROGRAM_template,$(prog))))
      #|
      #|include common.mk
      #|-include nonexistent_optional.mk
      #|sinclude also_missing.mk
      #|
    ),
  )

  @engine.construct_include_path(["\{tmp}/incdir", "-"])
  // Note: "-" disables earlier dirs! Put "-" first to disable system dirs, then incdir:
  @engine.construct_include_path(["-", "\{tmp}/incdir"])
  assert_eq(@engine.allocated_expand_variable(".INCLUDE_DIRS"), "\{tmp}/incdir")

  let goals = @engine.read_all_makefiles(["\{tmp}/Makefile"])
  assert_true(goals is Some(_))

  // Verify $(eval) generated rules for server and client
  let f_srv = @engine.lookup_file("server").unwrap()
  assert_true(f_srv.is_target)
  assert_eq(dep_names(f_srv.deps), ["server.o"])
  assert_eq(f_srv.cmds.unwrap().commands, "$(CC) -o $@ $^\n")

  let f_cli = @engine.lookup_file("client").unwrap()
  assert_true(f_cli.is_target)
  assert_eq(dep_names(f_cli.deps), ["client.o"])

  // Verify included makefile & MAKEFILE_LIST
  assert_eq(@engine.allocated_expand_variable("COMMON_VAR"), "from_include")
  let f_inc = @engine.lookup_file("inc_target").unwrap()
  assert_eq(dep_names(f_inc.deps), ["inc_dep"])
  let mf_list = @engine.allocated_expand_variable("MAKEFILE_LIST")
  assert_true(mf_list.contains("\{tmp}/Makefile"))
  assert_true(mf_list.contains("\{tmp}/incdir/common.mk"))

  // Verify dump_database() contains targets, variables, rules, vpath sections
  let dump = @engine.dump_database()
  assert_true(dump.contains("# Variables"))
  assert_true(dump.contains("# Files"))
  assert_true(dump.contains("server: server.o"))
  assert_true(dump.contains("# Implicit Rules"))
  assert_true(dump.contains("# VPATH Search Paths"))
}

///|
async test "read: exact GNU Make error messages and diagnostics" {
  // 1. missing separator
  @engine.reset_globals()
  @engine.start_output_capture()
  let mut caught = false
  @engine.eval_buffer(
    "just some random text\n",
    Some(@engine.Floc::new(Some("Makefile"), 3UL)),
  ) catch {
    @engine.MakeExit(code) => {
      assert_eq(code, @engine.MAKE_FAILURE)
      caught = true
    }
    err => raise err
  }
  let (_, err1) = @engine.stop_output_capture()
  assert_true(caught)
  assert_eq(err1, "Makefile:3: *** missing separator.  Stop.\n")

  // 2. 8 spaces hint
  @engine.reset_globals()
  @engine.start_output_capture()
  caught = false
  @engine.eval_buffer(
    "        echo hi\n",
    Some(@engine.Floc::new(Some("Makefile"), 4UL)),
  ) catch {
    @engine.MakeExit(_) => caught = true
    err => raise err
  }
  let (_, err2) = @engine.stop_output_capture()
  assert_true(caught)
  assert_eq(
    err2, "Makefile:4: *** missing separator (did you mean TAB instead of 8 spaces?).  Stop.\n",
  )

  // 3. ifeq without whitespace
  @engine.reset_globals()
  @engine.start_output_capture()
  caught = false
  @engine.eval_buffer(
    "ifeq(a,a)\n",
    Some(@engine.Floc::new(Some("Makefile"), 2UL)),
  ) catch {
    @engine.MakeExit(_) => caught = true
    err => raise err
  }
  let (_, err3) = @engine.stop_output_capture()
  assert_true(caught)
  assert_eq(
    err3, "Makefile:2: *** missing separator (ifeq/ifneq must be followed by whitespace).  Stop.\n",
  )

  // 4. recipe commences before first target
  @engine.reset_globals()
  @engine.start_output_capture()
  caught = false
  @engine.eval_buffer(
    "\techo orphan\n",
    Some(@engine.Floc::new(Some("Makefile"), 1UL)),
  ) catch {
    @engine.MakeExit(_) => caught = true
    err => raise err
  }
  let (_, err4) = @engine.stop_output_capture()
  assert_true(caught)
  assert_eq(
    err4, "Makefile:1: *** recipe commences before first target.  Stop.\n",
  )

  // 5. mixed implicit and static pattern rules
  @engine.reset_globals()
  @engine.start_output_capture()
  caught = false
  @engine.eval_buffer(
    "%.o: %.o: %.c\n",
    Some(@engine.Floc::new(Some("Makefile"), 5UL)),
  ) catch {
    @engine.MakeExit(_) => caught = true
    err => raise err
  }
  let (_, err5) = @engine.stop_output_capture()
  assert_true(caught)
  assert_eq(
    err5, "Makefile:5: *** mixed implicit and static pattern rules.  Stop.\n",
  )

  // 6. grouped targets must provide a recipe
  @engine.reset_globals()
  @engine.start_output_capture()
  caught = false
  @engine.eval_buffer(
    "a b &:\n",
    Some(@engine.Floc::new(Some("Makefile"), 6UL)),
  ) catch {
    @engine.MakeExit(_) => caught = true
    err => raise err
  }
  let (_, err6) = @engine.stop_output_capture()
  assert_true(caught)
  assert_eq(
    err6, "Makefile:6: *** grouped targets must provide a recipe.  Stop.\n",
  )

  // 7. missing 'endif'
  @engine.reset_globals()
  @engine.start_output_capture()
  caught = false
  @engine.eval_buffer(
    "ifeq (1,1)\nX = 1\n",
    Some(@engine.Floc::new(Some("Makefile"), 1UL)),
  ) catch {
    @engine.MakeExit(_) => caught = true
    err => raise err
  }
  let (_, err7) = @engine.stop_output_capture()
  assert_true(caught)
  assert_eq(err7, "Makefile:1: *** missing 'endif'.  Stop.\n")

  // 8. prerequisites cannot be defined in recipes (eval after snap_deps)
  @engine.reset_globals()
  @engine.snap_deps()
  @engine.start_output_capture()
  caught = false
  @engine.eval_buffer(
    "late: dep\n",
    Some(@engine.Floc::new(Some("Makefile"), 9UL)),
  ) catch {
    @engine.MakeExit(_) => caught = true
    err => raise err
  }
  let (_, err8) = @engine.stop_output_capture()
  assert_true(caught)
  assert_eq(
    err8, "Makefile:9: *** prerequisites cannot be defined in recipes.  Stop.\n",
  )

  // 9. mixed : and :: entries
  @engine.reset_globals()
  @engine.start_output_capture()
  caught = false
  @engine.eval_buffer(
    "dup: a\ndup:: b\n",
    Some(@engine.Floc::new(Some("Makefile"), 1UL)),
  ) catch {
    @engine.MakeExit(_) => caught = true
    err => raise err
  }
  let (_, err9) = @engine.stop_output_capture()
  assert_true(caught)
  assert_eq(
    err9, "Makefile:1: *** target file 'dup' has both : and :: entries.  Stop.\n",
  )
}

///|
async test "read: escaping, .POSIX continuations, BOM/CRLF, no-target rules, .DEFAULT, warnings" {
  // 1. Escaped %, :, =, no-target rule, .DEFAULT clearing & $< == $@
  @engine.reset_globals()
  @engine.eval_buffer(
    "\u{FEFF}" +
    (
      #|# leading BOM + comment
      #|: ignored_dep
      #|	echo ignored recipe
      #|foo\%bar: dep\:1 bar a\=b
      #|	echo ok
      #|foo\:colon: plain
      #|.DEFAULT:
      #|	echo default_cmd
      #|
    ),
    Some(@engine.Floc::new(Some("Makefile"), 1UL)),
  )
  let f_pct = @engine.lookup_file("foo%bar").unwrap()
  assert_true(f_pct.is_target)
  assert_eq(dep_names(f_pct.deps), ["dep:1", "bar", "a=b"])
  let f_col = @engine.lookup_file("foo:colon").unwrap()
  assert_eq(dep_names(f_col.deps), ["plain"])
  // .DEFAULT recipe sets $< == $@ when assigned to a file
  let df = @engine.default_file.val.unwrap()
  assert_true(df.cmds is Some(_))
  let orphan = @engine.enter_file("orphan_tgt")
  @engine.file_set_cmds(orphan, df.cmds)
  @engine.set_file_variables(orphan, None)
  assert_eq(
    @engine.allocated_expand_variable_for_file("<", Some(orphan.vars)),
    "orphan_tgt",
  )
  // Clearing .DEFAULT with empty rule removes its commands
  @engine.eval_buffer(".DEFAULT:\n", None)
  assert_true(@engine.default_file.val.unwrap().cmds is None)

  // 2. .POSIX mode sets POSIX default vars and preserves whitespace before continuation
  @engine.reset_globals()
  @engine.eval_buffer(
    (
      #|.POSIX:
      #|POS_V = a   \
      #|   b
      #|
    ),
    Some(@engine.Floc::new(Some("Makefile"), 1UL)),
  )
  assert_true(@engine.posix_pedantic.val)
  assert_eq(@engine.allocated_expand_variable("CC"), "c99")
  assert_eq(@engine.allocated_expand_variable(".SHELLFLAGS"), "-ec")
  assert_eq(@engine.allocated_expand_variable("POS_V"), "a    b")

  // 3. Warnings: recipe override, duplicate target in same rule, static pattern mismatch, .WAIT
  @engine.reset_globals()
  @engine.start_output_capture()
  @engine.eval_buffer(
    (
      #|t1: ; echo first
      #|t1: ; echo second
      #|t2 t2: ; echo dup
      #|bad.x: %.o: %.c
      #|.WAIT: baddep
      #|	echo badcmd
      #|
    ),
    Some(@engine.Floc::new(Some("Makefile"), 1UL)),
  )
  let (_, warns) = @engine.stop_output_capture()
  assert_true(warns.contains("warning: overriding recipe for target 't1'"))
  assert_true(warns.contains("warning: ignoring old recipe for target 't1'"))
  assert_true(
    warns.contains("target 't2' given more than once in the same rule"),
  )
  assert_true(warns.contains("target 'bad.x' doesn't match the target pattern"))
  assert_true(warns.contains(".WAIT should not have prerequisites"))
  assert_true(warns.contains(".WAIT should not have commands"))

  // 4. Conditional & define & static pattern fatal errors
  let error_cases : Array[(String, String)] = [
    ("else\n", "Makefile:1: *** extraneous 'else'.  Stop.\n"),
    ("endif\n", "Makefile:1: *** extraneous 'endif'.  Stop.\n"),
    (
      "ifeq (1,1)\nelse\nelse\nendif\n", "Makefile:1: *** only one 'else' per conditional.  Stop.\n",
    ),
    (
      "ifeq bad\nendif\n", "Makefile:1: *** invalid syntax in conditional.  Stop.\n",
    ),
    (
      "define UNTERM\nhello\n", "Makefile:1: *** missing 'endef', unterminated 'define'.  Stop.\n",
    ),
    ("a.o: : a.c\n", "Makefile:1: *** missing target pattern.  Stop.\n"),
    (
      "a.o: %.o %.x: %.c\n", "Makefile:1: *** multiple target patterns.  Stop.\n",
    ),
    (
      "a.o: foo.o: %.c\n", "Makefile:1: *** target pattern contains no '%'.  Stop.\n",
    ),
    (
      "%.o normal: %.c\n", "Makefile:1: *** mixed implicit and normal rules.  Stop.\n",
    ),
  ]
  for pair in error_cases {
    let (src, expected_err) = pair
    @engine.reset_globals()
    @engine.start_output_capture()
    let mut caught = false
    @engine.eval_buffer(src, Some(@engine.Floc::new(Some("Makefile"), 1UL))) catch {
      @engine.MakeExit(code) => {
        assert_eq(code, @engine.MAKE_FAILURE)
        caught = true
      }
      err => raise err
    }
    let (_, got_err) = @engine.stop_output_capture()
    assert_true(caught)
    assert_eq(got_err, expected_err)
  }
}

///|
async test "read & file: default makefile discovery, CRLF, remove_intermediates, delete_target" {
  @engine.reset_globals()
  let tmp = "_build/wp2_fs_test"
  @engine.os_remove_recursive(tmp)
  @engine.os_create_dir(tmp)
  defer @engine.os_remove_recursive(tmp)

  // Write GNUmakefile with CRLF and continuation
  @engine.os_write_file_text(
    "\{tmp}/GNUmakefile",
    "CRLF_VAR = hello \\\r\n  world\r\nmygoal: inter.tmp\r\n\techo built\r\n.INTERMEDIATE: inter.tmp\r\n",
  )
  @engine.os_write_file_text("\{tmp}/Makefile", "CRLF_VAR = wrong\n")

  let orig_cwd = @engine.os_get_cwd()
  @engine.os_set_cwd(tmp)
  defer @engine.os_set_cwd(orig_cwd)

  let goals = @engine.read_all_makefiles([])
  assert_true(goals is Some(_))
  // GNUmakefile takes precedence over Makefile
  assert_eq(@engine.allocated_expand_variable("CRLF_VAR"), "hello world")
  assert_eq(@engine.allocated_expand_variable(".DEFAULT_GOAL"), "mygoal")

  @engine.snap_deps()
  // Create inter.tmp and mark as updated so remove_intermediates deletes it
  @engine.os_write_file_text("inter.tmp", "temp")
  let f_inter = @engine.lookup_file("inter.tmp").unwrap()
  assert_true(f_inter.intermediate)
  f_inter.update_status = @engine.UsSuccess
  @engine.start_output_capture()
  @engine.remove_intermediates(0)
  let (rm_out, _) = @engine.stop_output_capture()
  assert_eq(rm_out, "rm inter.tmp\n")
  assert_false(@engine.os_path_exists("inter.tmp"))

  // Test delete_target deletes changed non-precious regular file
  @engine.os_write_file_text("out.bin", "data")
  let f_out = @engine.enter_file("out.bin")
  f_out.last_mtime = @engine.NONEXISTENT_MTIME
  @engine.start_output_capture()
  @engine.delete_target(f_out, None)
  let (_, del_err) = @engine.stop_output_capture()
  assert_eq(del_err, "make: *** deleting file 'out.bin'\n")
  assert_false(@engine.os_path_exists("out.bin"))
}
