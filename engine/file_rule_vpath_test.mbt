// Unit tests for dep, file, commands, rule, vpath, default, and load modules (WP2).

///|
fn collect_dep_names(head : @engine.Dep?) -> Array[String] {
  let out : Array[String] = []
  let mut cur = head
  while cur is Some(d) {
    out.push(@engine.dep_name(d))
    cur = d.next
  }
  out
}

///|
async test "dep: parse_file_seq escaping, ./ stripping, .WAIT, archive groups, globbing" {
  @engine.reset_globals()
  let tmp = "_build/wp2_dep_test"
  @engine.os_remove_recursive(tmp)
  @engine.os_create_dir(tmp)
  defer @engine.os_remove_recursive(tmp)
  @engine.os_write_file_text("\{tmp}/a.txt", "a")
  @engine.os_write_file_text("\{tmp}/b.txt", "b")

  // ./ stripping, escaped space, stopmap
  let (d1, pos1) = @engine.parse_file_seq_deps(
    "./foo .//bar ./ ././baz foo\\ sp | order",
    0,
    @engine.MAP_PIPE,
    None,
    @engine.PARSEFS_NOGLOB,
  )
  assert_eq(collect_dep_names(d1), ["foo", "bar", "./", "baz", "foo sp"])
  assert_eq(pos1, 32)

  // PARSEFS_NOSTRIP
  let (d2, _) = @engine.parse_file_seq_deps(
    "./foo ./bar",
    0,
    @engine.MAP_NUL,
    None,
    @engine.PARSEFS_NOGLOB | @engine.PARSEFS_NOSTRIP,
  )
  assert_eq(collect_dep_names(d2), ["./foo", "./bar"])

  // PARSEFS_WAIT
  let (d3, _) = @engine.parse_file_seq_deps(
    "a .WAIT b c .WAIT d",
    0,
    @engine.MAP_NUL,
    None,
    @engine.PARSEFS_NOGLOB | @engine.PARSEFS_WAIT,
  )
  assert_eq(collect_dep_names(d3), ["a", "b", "c", "d"])
  let n0 = d3.unwrap()
  let n1 = n0.next.unwrap()
  let n2 = n1.next.unwrap()
  let n3 = n2.next.unwrap()
  assert_false(n0.wait_here)
  assert_true(n1.wait_here)
  assert_false(n2.wait_here)
  assert_true(n3.wait_here)

  // Archive group expansion: lib.a(a.o b.o c.o)
  let (d4, _) = @engine.parse_file_seq_deps(
    "lib.a(a.o b.o c.o) lib2.a( x.o y.o )",
    0,
    @engine.MAP_NUL,
    None,
    @engine.PARSEFS_NOGLOB,
  )
  assert_eq(collect_dep_names(d4), [
    "lib.a(a.o)", "lib.a(b.o)", "lib.a(c.o)", "lib2.a(x.o)", "lib2.a(y.o)",
  ])

  // Globbing + PARSEFS_EXISTS
  let (d5, _) = @engine.parse_file_seq_deps(
    "\{tmp}/*.txt \{tmp}/*.nope",
    0,
    @engine.MAP_NUL,
    None,
    @engine.PARSEFS_NONE,
  )
  assert_eq(collect_dep_names(d5), [
    "\{tmp}/a.txt",
    "\{tmp}/b.txt",
    "\{tmp}/*.nope",
  ])

  let (d6, _) = @engine.parse_file_seq_deps(
    "\{tmp}/*.txt \{tmp}/*.nope",
    0,
    @engine.MAP_NUL,
    None,
    @engine.PARSEFS_EXISTS,
  )
  assert_eq(collect_dep_names(d6), ["\{tmp}/a.txt", "\{tmp}/b.txt"])

  // copy_dep_chain & multi_glob
  let copied = @engine.copy_dep_chain(d3)
  assert_eq(collect_dep_names(copied), ["a", "b", "c", "d"])
  assert_true(copied.unwrap().next.unwrap().wait_here)

  let (mg_in, _) = @engine.parse_file_seq_deps(
    "\{tmp}/*.txt",
    0,
    @engine.MAP_NUL,
    None,
    @engine.PARSEFS_NOGLOB,
  )
  let mg_out = @engine.multi_glob(mg_in)
  assert_eq(collect_dep_names(mg_out), ["\{tmp}/a.txt", "\{tmp}/b.txt"])

  // ar_name checks & unsupported lib((entry)) fatal
  assert_true(@engine.ar_name("libfoo.a(bar.o)"))
  assert_false(@engine.ar_name("(bar.o)"))
  assert_false(@engine.ar_name("libfoo.a()"))
  @engine.start_output_capture()
  let mut caught = false
  try {
    let _ = @engine.ar_name("libfoo.a((entry))")
  } catch {
    @engine.MakeExit(code) => {
      assert_eq(code, @engine.MAKE_FAILURE)
      caught = true
    }
    err => raise err
  }
  let (_, err_out) = @engine.stop_output_capture()
  assert_true(caught)
  assert_eq(
    err_out, "make: *** attempt to use unsupported feature: 'libfoo.a((entry))'.  Stop.\n",
  )
}

///|
async test "file: enter_file, lookup_file, rename_file, special targets, snap_deps" {
  @engine.reset_globals()
  let f1 = @engine.enter_file("foo.o")
  f1.is_target = true
  assert_true(@engine.lookup_file("./foo.o") is Some(_))
  assert_true(@engine.lookup_file(".//foo.o") is Some(_))
  assert_true(@engine.build_target_list().contains("foo.o"))

  // Rename merges into existing file
  let f2 = @engine.enter_file("dir/foo.o")
  f2.precious = true
  @engine.file_set_cmds(
    f1,
    Some(
      @engine.Commands::new(
        @engine.Floc::new(Some("Makefile"), 5UL),
        "echo hi\n",
      ),
    ),
  )
  @engine.rename_file(f1, "dir/foo.o")
  let merged = @engine.check_renamed(f1)
  assert_eq(merged.name, "dir/foo.o")
  assert_true(merged.precious)
  assert_true(merged.is_target)
  assert_true(merged.cmds is Some(_))

  // set_command_state propagates to also_make without downgrading
  let g1 = @engine.enter_file("g1")
  let g2 = @engine.enter_file("g2")
  let am = @engine.Dep::new(name="g2")
  am.file = Some(g2)
  g1.also_make = Some(am)
  g2.command_state = @engine.CsRunning
  @engine.set_command_state(g1, @engine.CsDepsRunning)
  assert_eq(g1.command_state, @engine.CsDepsRunning)
  assert_eq(g2.command_state, @engine.CsRunning) // not downgraded
  @engine.set_command_state(g1, @engine.CsFinished)
  assert_eq(g2.command_state, @engine.CsFinished)

  // Special targets & snap_deps
  @engine.reset_globals()
  @engine.eval_buffer(
    (
      #|.PHONY: clean
      #|.PRECIOUS: keep.o
      #|.INTERMEDIATE: mid.o
      #|.SECONDARY: sec.o
      #|.NOTINTERMEDIATE: noint.o
      #|.LOW_RESOLUTION_TIME: low.o
      #|.SILENT: quiet
      #|.IGNORE: ign
      #|.EXPORT_ALL_VARIABLES:
      #|.NOTPARALLEL: seqtgt
      #|.EXTRA_PREREQS = global_extra
      #|seqtgt: p1 p2 p3
      #|clean: ; @rm -f *.o
      #|keep.o mid.o sec.o noint.o low.o quiet ign:
      #|
    ),
    Some(@engine.Floc::new(Some("Makefile"), 1UL)),
  )
  @engine.snap_deps()

  let f_clean = @engine.lookup_file("clean").unwrap()
  assert_true(f_clean.phony)
  assert_eq(f_clean.last_mtime, @engine.NONEXISTENT_MTIME)
  assert_true(@engine.lookup_file("keep.o").unwrap().precious)
  assert_true(@engine.lookup_file("mid.o").unwrap().intermediate)
  let f_sec = @engine.lookup_file("sec.o").unwrap()
  assert_true(f_sec.intermediate && f_sec.secondary)
  assert_true(@engine.lookup_file("noint.o").unwrap().notintermediate)
  assert_true(@engine.lookup_file("low.o").unwrap().low_resolution_time)
  assert_true(
    (
      @engine.lookup_file("quiet").unwrap().command_flags &
      @engine.COMMANDS_SILENT
    ) !=
    0,
  )
  assert_true(
    (
      @engine.lookup_file("ign").unwrap().command_flags &
      @engine.COMMANDS_NOERROR
    ) !=
    0,
  )
  assert_true(@engine.export_all_variables.val)
  assert_false(@engine.not_parallel.val) // had deps, so per-target wait points

  // .NOTPARALLEL: seqtgt sets wait_here on p2, p3 (and global_extra added later)
  let seq = @engine.lookup_file("seqtgt").unwrap()
  let seq_deps = collect_dep_names(seq.deps)
  assert_eq(seq_deps, ["p1", "p2", "p3", "global_extra"])
  let d_p1 = seq.deps.unwrap()
  let d_p2 = d_p1.next.unwrap()
  let d_p3 = d_p2.next.unwrap()
  let d_extra = d_p3.next.unwrap()
  assert_false(d_p1.wait_here)
  assert_true(d_p2.wait_here)
  assert_true(d_p3.wait_here)
  assert_true(d_extra.ignore_automatic_vars)

  // Conflict: .NOTINTERMEDIATE and .INTERMEDIATE
  @engine.reset_globals()
  @engine.eval_buffer(".NOTINTERMEDIATE: x\n.INTERMEDIATE: x\n", None)
  @engine.start_output_capture()
  let mut caught = false
  @engine.snap_deps() catch {
    @engine.MakeExit(_) => caught = true
    err => raise err
  }
  let (_, err_out) = @engine.stop_output_capture()
  assert_true(caught)
  assert_eq(
    err_out, "make: *** x cannot be both .NOTINTERMEDIATE and .INTERMEDIATE.  Stop.\n",
  )

  // Conflict: global .NOTINTERMEDIATE and global .SECONDARY
  @engine.reset_globals()
  @engine.eval_buffer(".NOTINTERMEDIATE:\n.SECONDARY:\n", None)
  @engine.start_output_capture()
  let mut caught2 = false
  @engine.snap_deps() catch {
    @engine.MakeExit(_) => caught2 = true
    err => raise err
  }
  let (_, err_out2) = @engine.stop_output_capture()
  assert_true(caught2)
  assert_eq(
    err_out2, "make: *** .NOTINTERMEDIATE and .SECONDARY are mutually exclusive.  Stop.\n",
  )
}

///|
async test "commands: automatic variables ($@, $<, $%, $*, $?, $^, $+, $|, D/F) and chop_commands" {
  @engine.reset_globals()
  @engine.set_default_suffixes()
  @engine.eval_buffer(
    (
      #|dir/app.o: src/a.c src/b.c src/a.c | build_dir src/b.c
      #|	@echo build
      #|	+$(MAKE) -C sub
      #|	-rm -f tmp \
      #|	  tmp2
      #|
    ),
    Some(@engine.Floc::new(Some("Makefile"), 1UL)),
  )
  let f = @engine.lookup_file("dir/app.o").unwrap()
  // Mark src/b.c as changed for $?
  let mut cur = f.deps
  while cur is Some(d) {
    if @engine.dep_name(d) == "src/b.c" {
      d.changed = true
    }
    cur = d.next
  }
  @engine.initialize_file_variables(f.vars, false)
  @engine.set_file_variables(f, None)

  assert_eq(
    @engine.allocated_expand_variable_for_file("@", Some(f.vars)),
    "dir/app.o",
  )
  assert_eq(
    @engine.allocated_expand_variable_for_file("@D", Some(f.vars)),
    "dir",
  )
  assert_eq(
    @engine.allocated_expand_variable_for_file("@F", Some(f.vars)),
    "app.o",
  )
  assert_eq(
    @engine.allocated_expand_variable_for_file("*", Some(f.vars)),
    "dir/app",
  )
  assert_eq(
    @engine.allocated_expand_variable_for_file("*D", Some(f.vars)),
    "dir",
  )
  assert_eq(
    @engine.allocated_expand_variable_for_file("*F", Some(f.vars)),
    "app",
  )
  assert_eq(
    @engine.allocated_expand_variable_for_file("<", Some(f.vars)),
    "src/a.c",
  )
  assert_eq(
    @engine.allocated_expand_variable_for_file("<D", Some(f.vars)),
    "src",
  )
  assert_eq(
    @engine.allocated_expand_variable_for_file("<F", Some(f.vars)),
    "a.c",
  )
  assert_eq(@engine.allocated_expand_variable_for_file("%", Some(f.vars)), "")
  assert_eq(
    @engine.allocated_expand_variable_for_file("+", Some(f.vars)),
    "src/a.c src/b.c src/a.c",
  )
  // src/b.c appeared both normal and order-only -> upgraded to normal, deduplicated in $^
  assert_eq(
    @engine.allocated_expand_variable_for_file("^", Some(f.vars)),
    "src/a.c src/b.c",
  )
  assert_eq(
    @engine.allocated_expand_variable_for_file("?", Some(f.vars)),
    "src/b.c",
  )
  assert_eq(
    @engine.allocated_expand_variable_for_file("|", Some(f.vars)),
    "build_dir",
  )

  // Archive member target: libfoo.a(bar.o)
  let fa = @engine.enter_file("libfoo.a(bar.o)")
  @engine.initialize_file_variables(fa.vars, false)
  @engine.set_file_variables(fa, None)
  assert_eq(
    @engine.allocated_expand_variable_for_file("@", Some(fa.vars)),
    "libfoo.a",
  )
  assert_eq(
    @engine.allocated_expand_variable_for_file("%", Some(fa.vars)),
    "bar.o",
  )
  assert_eq(
    @engine.allocated_expand_variable_for_file("*", Some(fa.vars)),
    "bar",
  )

  // chop_commands: normal multi-line with continuation
  @engine.chop_commands(f.cmds)
  let cmds = f.cmds.unwrap()
  assert_eq(cmds.ncommand_lines, 3)
  let lines = cmds.command_lines.unwrap()
  let flags = cmds.lines_flags.unwrap()
  assert_eq(lines[0], "@echo build")
  assert_eq(lines[1], "+$(MAKE) -C sub")
  assert_eq(lines[2], "-rm -f tmp \\\n\t  tmp2")
  assert_eq(flags[0], @engine.COMMANDS_SILENT)
  assert_eq(flags[1], @engine.COMMANDS_RECURSE)
  assert_eq(flags[2], @engine.COMMANDS_NOERROR)
  assert_true(cmds.any_recurse)

  // chop_commands with .ONESHELL
  @engine.one_shell.val = true
  let os_cmds = @engine.Commands::new(
    @engine.Floc::new(Some("Makefile"), 10UL),
    "@echo line1\necho line2\n",
  )
  @engine.chop_commands(Some(os_cmds))
  assert_eq(os_cmds.ncommand_lines, 1)
  assert_eq(os_cmds.command_lines.unwrap()[0], "@echo line1\necho line2")
  assert_eq(os_cmds.lines_flags.unwrap()[0], @engine.COMMANDS_SILENT)
}

///|
async test "rule & default: built-in defaults, suffix rule conversion, terminal rules" {
  @engine.reset_globals()
  @engine.init_default_database()
  assert_eq(@engine.allocated_expand_variable("CC"), "cc")
  assert_eq(@engine.allocated_expand_variable("ARFLAGS"), "-rv")
  assert_true(@engine.allocated_expand_variable("SUFFIXES").contains(".c"))

  // Custom suffix rule + custom pattern rule + terminal pattern rule
  @engine.eval_buffer(
    (
      #|.SUFFIXES: .foo .bar
      #|.foo.bar:
      #|	cp $< $@
      #|%.gen: %.in
      #|	gen $< > $@
      #|%.term:: %.src
      #|	term $< > $@
      #|
    ),
    Some(@engine.Floc::new(Some("Makefile"), 1UL)),
  )
  @engine.finalize_database()

  assert_true(@engine.num_pattern_rules.val > 10)
  // Check our custom pattern rules and converted suffix rule exist
  let mut found_gen = false
  let mut found_term = false
  let mut found_bar = false
  let mut found_c_o = false
  let mut cur = @engine.pattern_rules.val
  while cur is Some(r) {
    let defn = @engine.get_rule_defn(r)
    if defn == "%.gen: %.in" {
      found_gen = true
      assert_false(r.terminal)
    } else if defn == "%.term:: %.src" {
      found_term = true
      assert_true(r.terminal)
    } else if defn == "%.bar: %.foo" {
      found_bar = true
    } else if defn == "%.o: %.c" {
      found_c_o = true
    }
    cur = r.next
  }
  assert_true(found_gen)
  assert_true(found_term)
  assert_true(found_bar)
  assert_true(found_c_o)

  // Clearing .SUFFIXES with no prereqs removes default suffixes
  @engine.reset_globals()
  @engine.init_default_database()
  @engine.eval_buffer(".SUFFIXES:\n", None)
  assert_true(@engine.suffix_file.val.unwrap().deps is None)
}

///|
async test "vpath: selective vpath, VPATH, GPATH, clearing, and real directory search" {
  @engine.reset_globals()
  let tmp = "_build/wp2_vpath_test"
  @engine.os_remove_recursive(tmp)
  @engine.os_create_dir(tmp)
  @engine.os_create_dir("\{tmp}/src")
  @engine.os_create_dir("\{tmp}/inc")
  @engine.os_create_dir("\{tmp}/gen")
  defer @engine.os_remove_recursive(tmp)
  @engine.os_write_file_text("\{tmp}/src/main.c", "int main(){}\n")
  @engine.os_write_file_text("\{tmp}/inc/defs.h", "#define X 1\n")
  @engine.os_write_file_text("\{tmp}/gen/other.txt", "hi\n")

  @engine.eval_buffer(
    (
      $|vpath %.c \{tmp}/src
      $|vpath %.h \{tmp}/inc/
      $|vpath %.tmp \{tmp}/src
      $|vpath %.tmp
      $|VPATH = \{tmp}/gen:\{tmp}/src
      $|GPATH = \{tmp}/gen
      $|
    ),
    Some(@engine.Floc::new(Some("Makefile"), 1UL)),
  )
  @engine.build_vpath_lists()

  // %.c finds in src
  match @engine.vpath_search("main.c") {
    Some((path, mtime, vidx, pidx)) => {
      assert_eq(path, "\{tmp}/src/main.c")
      assert_true(@engine.is_ordinary_mtime(mtime))
      assert_eq(vidx, 0)
      assert_eq(pidx, 0)
    }
    None => fail("expected main.c via vpath %.c")
  }

  // %.h finds in inc (trailing slash stripped)
  match @engine.vpath_search("defs.h") {
    Some((path, _, _, _)) => assert_eq(path, "\{tmp}/inc/defs.h")
    None => fail("expected defs.h via vpath %.h")
  }

  // General VPATH finds other.txt
  match @engine.vpath_search("other.txt") {
    Some((path, _, _, _)) => assert_eq(path, "\{tmp}/gen/other.txt")
    None => fail("expected other.txt via VPATH")
  }

  // Missing file returns None
  assert_true(@engine.vpath_search("missing.c") is None)

  // GPATH check
  let gp_dir = "\{tmp}/gen"
  assert_true(@engine.gpath_search(gp_dir, gp_dir.length()))
  let non_gp = "\{tmp}/src"
  assert_false(@engine.gpath_search(non_gp, non_gp.length()))
}

///|
async test "load: stubbed load and -load behavior" {
  @engine.reset_globals()
  // -load should not fail
  @engine.eval_buffer(
    "-load myplugin.so\nload: dep\n\techo target named load\n",
    Some(@engine.Floc::new(Some("Makefile"), 1UL)),
  )
  assert_true(@engine.lookup_file("myplugin.so").unwrap().loaded)
  // Target named "load" is still allowed
  let f_load = @engine.lookup_file("load").unwrap()
  assert_true(f_load.is_target)
  assert_eq(collect_dep_names(f_load.deps), ["dep"])

  // Plain load raises fatal error matching GNU Make built without load
  @engine.start_output_capture()
  let mut caught = false
  @engine.eval_buffer(
    "load myplugin.so\n",
    Some(@engine.Floc::new(Some("Makefile"), 7UL)),
  ) catch {
    @engine.MakeExit(code) => {
      assert_eq(code, @engine.MAKE_FAILURE)
      caught = true
    }
    err => raise err
  }
  let (_, err_out) = @engine.stop_output_capture()
  assert_true(caught)
  assert_eq(
    err_out, "Makefile:7: *** 'load' is not supported on this platform.  Stop.\n",
  )
}
