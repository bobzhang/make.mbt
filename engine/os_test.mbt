///|
test "os: surrogateescape decode and encode lossless round-trip" {
  // 1. Valid ASCII + 2/3/4-byte UTF-8 (including emoji U+1F680)
  let valid = Bytes::from_array(
    [
      b'h', b'i', b' ', b'\xC3', b'\xA9', b' ', b'\xE4', b'\xB8', b'\xAD', b' ',
      b'\xF0', b'\x9F', b'\x9A', b'\x80',
    ][:],
  )
  let s_valid = @engine.os_bytes_to_string(valid)
  assert_eq(s_valid, "hi é 中 🚀")
  assert_eq(@engine.os_string_to_bytes(s_valid), valid)

  // 2. Out-of-range 4-byte UTF-8 (\xF4\x90\x80\x80 = 0x110000) must not trap
  let oor = Bytes::from_array(
    [b'\xF4', b'\x90', b'\x80', b'\x80', b'x', b'y', b'z'][:],
  )
  let s_oor = @engine.os_bytes_to_string(oor)
  assert_eq(s_oor.length(), 7)
  assert_eq(s_oor[0].to_int(), 0xDCF4)
  assert_eq(s_oor[1].to_int(), 0xDC90)
  assert_eq(s_oor[2].to_int(), 0xDC80)
  assert_eq(s_oor[3].to_int(), 0xDC80)
  assert_eq(@engine.os_string_to_bytes(s_oor), oor)

  // 3. Overlong 2-byte NUL (\xC0\x80) and 3-byte overlong (\xE0\x80\x80)
  let overlong = Bytes::from_array(
    [
      b'\xC0', b'\x80', b'\xE0', b'\x80', b'\x80', b'\xF0', b'\x80', b'\x80', b'\x80',
    ][:],
  )
  let s_ov = @engine.os_bytes_to_string(overlong)
  assert_eq(s_ov.length(), 9)
  assert_eq(s_ov[0].to_int(), 0xDCC0)
  assert_eq(s_ov[1].to_int(), 0xDC80)
  assert_eq(@engine.os_string_to_bytes(s_ov), overlong)

  // 4. UTF-8 encoded surrogate (\xED\xA0\x80 = U+D800, \xED\xBF\xBF = U+DFFF)
  let surr = Bytes::from_array(
    [b'\xED', b'\xA0', b'\x80', b'\xED', b'\xBF', b'\xBF'][:],
  )
  let s_surr = @engine.os_bytes_to_string(surr)
  assert_eq(s_surr.length(), 6)
  assert_eq(@engine.os_string_to_bytes(s_surr), surr)

  // 5. Raw invalid bytes (\xFF\xFE), truncated sequences, mixed with 4-byte emoji
  let mixed = Bytes::from_array(
    [
      b'\xFF', b'\xFE', b'\xF0', b'\x9F', b'\x9A', b'\x80', b'\xFF', b'\xE2', b'\x82',
      b'a', b'\xC2',
    ][:],
  )
  let s_mixed = @engine.os_bytes_to_string(mixed)
  assert_eq(@engine.os_string_to_bytes(s_mixed), mixed)

  // 6. All 256 single bytes round-trip losslessly
  for b = 0; b < 256; b = b + 1 {
    let single = Bytes::from_array([b.to_byte()][:])
    let dec = @engine.os_bytes_to_string(single)
    assert_eq(dec.length(), 1)
    if b < 0x80 {
      assert_eq(dec[0].to_int(), b)
    } else {
      assert_eq(dec[0].to_int(), 0xDC00 + b)
    }
    assert_eq(@engine.os_string_to_bytes(dec), single)
  }

  // 7. Surrogateescaped string survives fold_newlines and collapse_continuations
  let raw_nl = Bytes::from_array(
    [b'\xFF', b'\xFE', b'a', b'\n', b'b', b'\n'][:],
  )
  let s_nl = @engine.os_bytes_to_string(raw_nl)
  let folded = @engine.fold_newlines(s_nl, true)
  assert_eq(
    @engine.os_string_to_bytes(folded),
    Bytes::from_array([b'\xFF', b'\xFE', b'a', b' ', b'b'][:]),
  )
  let cont = @engine.collapse_continuations(s_nl)
  assert_eq(@engine.os_string_to_bytes(cont), raw_nl)
}

///|
async test "os: empty path guards and execute-only chdir (P1-11)" {
  @engine.reset_globals()
  assert_eq(@engine.os_resolve_path(""), "")
  assert_false(@engine.os_path_exists(""))
  assert_false(@engine.os_is_dir(""))
  assert_false(@engine.os_is_file(""))
  assert_true(@engine.os_stat_mtime("") is None)
  assert_true(@engine.os_read_dir("") is None)
  assert_false(@engine.os_can_execute(""))
  // Execute-only (0111) directory allows logical chdir
  let tmp = "/tmp/mbt_make_test_p1_11_chdir"
  @engine.os_remove_recursive(tmp)
  @engine.os_create_dir(tmp)
  @engine.os_write_file_text(tmp + "/Makefile", "all:\n\t@echo ok\n")
  let (code_chmod, _) = @engine.os_run_process_collect(
    "/bin/chmod",
    ["0111", tmp],
    @engine.os_get_env_vars(),
  )
  assert_eq(code_chmod, 0)
  let chdir_ok = try {
    @engine.os_chdir_logical(tmp)
    true
  } catch {
    _ => false
  }
  let _ = @engine.os_run_process_collect(
    "/bin/chmod",
    ["0755", tmp],
    @engine.os_get_env_vars(),
  )
  @engine.os_remove_recursive(tmp)
  assert_true(chdir_ok)
}

///|
async test "os: relative TMPDIR temp stdin file returns absolute path (P0-3)" {
  @engine.reset_globals()
  let base = "/tmp/mbt_make_test_p0_3"
  @engine.os_remove_recursive(base)
  @engine.os_create_dir(base)
  @engine.os_create_dir(base + "/reltmp")
  @engine.os_create_dir(base + "/sub")
  @engine.os_chdir_logical(base)
  let old_tmpdir = @engine.os_get_env_var("TMPDIR")
  @env.set_env_var("TMPDIR", "reltmp")
  let tmpfile = @engine.os_create_temp_stdin_file(
    @engine.os_string_to_bytes("all:\n\t@echo hi\n"),
  )
  match old_tmpdir {
    Some(v) => @env.set_env_var("TMPDIR", v)
    None => @env.unset_env_var("TMPDIR")
  }
  // Returned path must be absolute, so changing logical cwd does not break reading/unlinking it.
  assert_true(tmpfile.has_prefix("/"))
  @engine.os_chdir_logical(base + "/sub")
  let txt = @engine.os_read_file_text(tmpfile)
  assert_eq(txt, "all:\n\t@echo hi\n")
  @engine.os_remove_file(tmpfile)
  @engine.os_remove_recursive(base)
}

///|
async test "wildcard: Makefile HOME tilde expansion and escaped leading dot (P0-4, P1-12)" {
  @engine.reset_globals()
  let base = "/tmp/mbt_make_test_p0_4_p1_12"
  @engine.os_remove_recursive(base)
  @engine.os_create_dir(base)
  @engine.os_create_dir(base + "/fakehome")
  @engine.os_write_file_text(base + "/fakehome/hello.txt", "hi\n")
  @engine.os_write_file_text(base + "/.hidden", "secret\n")
  @engine.os_chdir_logical(base)
  let _ = @engine.define_variable(
    "HOME",
    base + "/fakehome",
    @engine.OFile,
    false,
  )
  assert_eq(@engine.string_glob("~/hello.txt"), base + "/fakehome/hello.txt")
  assert_true(@engine.fnmatch_component("\\.hid*", ".hidden"))
  assert_false(@engine.fnmatch_component("*hid*", ".hidden"))
  assert_eq(@engine.string_glob("\\.hid*"), ".hidden")
  @engine.os_remove_recursive(base)
}

///|
async test "shell: ! negation, POSIX builtins, SHELL with flags, and .ONESHELL fast-path echo (P0-5, P1-4)" {
  @engine.reset_globals()
  let _ = @engine.func_shell_base("! false", true)
  assert_eq(@engine.allocated_expand_variable(".SHELLSTATUS"), "0")
  let _ = @engine.func_shell_base("unset FOO", true)
  assert_eq(@engine.allocated_expand_variable(".SHELLSTATUS"), "0")
  let _ = @engine.define_variable("SHELL", "/bin/sh -e", @engine.OFile, false)
  let out = @engine.func_shell_base("echo hi; false; echo never", true)
  assert_eq(out, "hi")
  // P1-4: .ONESHELL fast-path should NOT set stripped_line
  let _ = @engine.define_variable("SHELL", "/bin/sh", @engine.OFile, false)
  @engine.one_shell.val = true
  let (argv_fast, _, stripped_fast) = @engine.construct_command_argv(
    "sh s.sh",
    true,
    None,
    0,
  )
  assert_eq(argv_fast, Some(["sh", "s.sh"]))
  assert_eq(stripped_fast, None)
  let (argv_slow, _, stripped_slow) = @engine.construct_command_argv(
    "echo a\n@echo b",
    true,
    None,
    0,
  )
  assert_true(argv_slow is Some(_))
  assert_eq(stripped_slow, Some("echo a\necho b"))
  @engine.one_shell.val = false
}

///|
test "parity: format_printf_g, format_skew_seconds, parse/format_load_double, signame (P1-9, P1-13)" {
  // P1-13 format_skew_seconds (%.2g below 100, %lu at/above 100)
  assert_eq(@engine.format_skew_seconds(0.0045), "0.0045")
  assert_eq(@engine.format_skew_seconds(0.056), "0.056")
  assert_eq(@engine.format_skew_seconds(99.6), "1e+02")
  assert_eq(@engine.format_skew_seconds(1.5), "1.5")
  assert_eq(@engine.format_skew_seconds(12.3), "12")
  assert_eq(@engine.format_skew_seconds(123.4), "123")
  assert_eq(@engine.format_printf_g(0.000045, 2), "4.5e-05")
  // P1-9 load average scientific notation + %g formatting
  assert_eq(@engine.parse_load_double("1e2"), 100.0)
  assert_eq(@engine.parse_load_double("5e-1"), 0.5)
  assert_eq(@engine.parse_load_double("2.5E+1"), 25.0)
  assert_eq(@engine.format_load_double(100.0), "100")
  assert_eq(@engine.format_load_double(0.5), "0.5")
  assert_eq(@engine.format_load_double(1.5), "1.5")
  assert_eq(@engine.format_load_double(1000000.0), "1e+06")
  // P1-13 Darwin vs Linux signal tables
  assert_eq(@engine.strsignal_name_darwin(7), "EMT trap")
  assert_eq(@engine.strsignal_name_darwin(10), "Bus error")
  assert_eq(@engine.strsignal_name_darwin(30), "User defined signal 1")
  assert_eq(@engine.strsignal_name_linux(7), "Bus error")
  assert_eq(@engine.strsignal_name_linux(10), "User defined signal 1")
  assert_eq(@engine.strsignal_name_linux(12), "User defined signal 2")
  assert_eq(@engine.strsignal_name_linux(17), "Child exited")
  assert_eq(@engine.strsignal_name_linux(31), "Bad system call")
}

///|
async test "remake: name_mtime reports ELOOP stat error on -L circular symlink (P1-5)" {
  @engine.reset_globals()
  let base = "/tmp/mbt_make_test_p1_5_eloop"
  @engine.os_remove_recursive(base)
  @engine.os_create_dir(base)
  defer @engine.os_remove_recursive(base)
  @afs.symlink(target="loop_b", base + "/loop_a")
  @afs.symlink(target="loop_a", base + "/loop_b")
  @engine.os_chdir_logical(base)
  @engine.check_symlink_flag.val = true
  @engine.start_output_capture()
  let mt = @engine.name_mtime("loop_a")
  let (_, err_out) = @engine.stop_output_capture()
  assert_eq(mt, @engine.NONEXISTENT_MTIME)
  assert_true(err_out.contains("stat: loop_a:"))
}

///|
async test "read: -include self-recursion immediately fatals with Too many open files (P1-2)" {
  @engine.reset_globals()
  let base = "/tmp/mbt_make_test_p1_2_inc"
  @engine.os_remove_recursive(base)
  @engine.os_create_dir(base)
  defer @engine.os_remove_recursive(base)
  @engine.os_write_file_text(
    base + "/Makefile",
    "-include $(lastword $(MAKEFILE_LIST))\nX := 1\n",
  )
  @engine.os_chdir_logical(base)
  @engine.start_output_capture()
  let mut fatal_code : Int32? = None
  let _ = @engine.eval_makefile("Makefile", 0) catch {
    @engine.MakeExit(c) => {
      fatal_code = Some(c)
      @engine.GoalDep::new()
    }
    err => raise err
  }
  let (_, err_out) = @engine.stop_output_capture()
  assert_eq(fatal_code, Some(2))
  assert_true(err_out.contains("*** Too many open files.  Stop."))
}

///|
async test "output-sync: temp file dump, cleanup, and single TMPDIR warning (P1-6)" {
  @engine.reset_globals()
  let base = "/tmp/mbt_make_test_p1_6"
  @engine.os_remove_recursive(base)
  @engine.os_create_dir(base)
  defer @engine.os_remove_recursive(base)
  let old_tmpdir = @engine.os_get_env_var("TMPDIR")
  // Unwritable/nonexistent TMPDIR emits warning exactly once and disables output-sync.
  @env.set_env_var("TMPDIR", base + "/does_not_exist")
  assert_true(@engine.os_create_output_tmpfile() is None)
  // Valid TMPDIR creates a unique temp file that can be written and removed.
  @env.set_env_var("TMPDIR", base)
  match @engine.os_create_output_tmpfile() {
    Some(p) => {
      assert_true(p.has_prefix(base + "/Gm"))
      @engine.os_append_file_bytes(p, @engine.os_string_to_bytes("hello\n"))
      assert_eq(@engine.os_read_file_text(p), "hello\n")
      @engine.os_remove_file(p)
    }
    None => fail("expected temp file in valid TMPDIR")
  }
  match old_tmpdir {
    Some(v) => @env.set_env_var("TMPDIR", v)
    None => @env.unset_env_var("TMPDIR")
  }
}

///|
async test "cli: DEFAULT_GOAL globbing, DELETE_ON_ERROR pid<0, and CLI validation (P1-3, P1-8, P1-9)" {
  let base = "/tmp/mbt_make_test_p1_3_8_9"
  @engine.os_remove_recursive(base)
  @engine.os_create_dir(base)
  defer @engine.os_remove_recursive(base)

  // P1-3: .DEFAULT_GOAL expands glob patterns (PARSEFS_NONE)
  @engine.os_write_file_text(base + "/foo.t", "")
  @engine.os_write_file_text(
    base + "/M_dg",
    ".DEFAULT_GOAL := *.t\nfoo.t:\n\t@echo matched_glob\n",
  )
  @engine.start_output_capture()
  let mut rc_dg = 0
  @engine.run_make_main("make", ["-C", base, "-f", "M_dg", "-B"]) catch {
    @engine.MakeExit(c) => rc_dg = c
    err => raise err
  }
  let (out_dg, _) = @engine.stop_output_capture()
  assert_eq(rc_dg, 0)
  assert_true(out_dg.contains("matched_glob"))

  // P1-8: .DELETE_ON_ERROR must NOT delete target when line 2 fails to spawn (pid < 0)
  @engine.os_write_file_text(
    base + "/M_del",
    ".DELETE_ON_ERROR:\ntgt.out:\n\t@touch $@\n\t/nonexistent_cmd_xyz_p1_8\n",
  )
  @engine.start_output_capture()
  let mut rc_del = 0
  @engine.run_make_main("make", ["-C", base, "-f", "M_del"]) catch {
    @engine.MakeExit(c) => rc_del = c
    err => raise err
  }
  let _ = @engine.stop_output_capture()
  assert_eq(rc_del, 2)
  assert_true(@engine.os_path_exists(base + "/tgt.out"))

  // P1-9: -j "" rejected, -j 3000000000 preserved unsigned, --bogus=123 full arg,
  // --jobserver-style=bogus fatal, --sync-mutex=bogus error, --jobserver-auth=bogus error
  @engine.os_write_file_text(
    base + "/M_cli",
    "all:\n\t@echo MF=[$(MAKEFLAGS)]\n",
  )

  @engine.start_output_capture()
  let mut rc_jempty = 0
  @engine.run_make_main("make", ["-C", base, "-f", "M_cli", "-j", ""]) catch {
    @engine.MakeExit(c) => rc_jempty = c
    err => raise err
  }
  let (_, err_jempty) = @engine.stop_output_capture()
  assert_eq(rc_jempty, 2)
  assert_true(
    err_jempty.contains("the '-j' option requires a positive integer argument"),
  )

  @engine.start_output_capture()
  let mut rc_jbig = 0
  @engine.run_make_main("make", ["-C", base, "-f", "M_cli", "-j", "3000000000"]) catch {
    @engine.MakeExit(c) => rc_jbig = c
    err => raise err
  }
  let (out_jbig, _) = @engine.stop_output_capture()
  assert_eq(rc_jbig, 0)
  assert_true(out_jbig.contains("MF=[ -j3000000000]"))

  @engine.start_output_capture()
  let mut rc_bogus = 0
  @engine.run_make_main("make", ["-C", base, "-f", "M_cli", "--bogus=123"]) catch {
    @engine.MakeExit(c) => rc_bogus = c
    err => raise err
  }
  let (_, err_bogus) = @engine.stop_output_capture()
  assert_eq(rc_bogus, 2)
  assert_true(err_bogus.contains("unrecognized option '--bogus=123'"))

  @engine.start_output_capture()
  let mut rc_style = 0
  @engine.run_make_main("make", [
    "-C", base, "-f", "M_cli", "--jobserver-style=bogus", "-j2",
  ]) catch {
    @engine.MakeExit(c) => rc_style = c
    err => raise err
  }
  let (_, err_style) = @engine.stop_output_capture()
  assert_eq(rc_style, 2)
  assert_true(err_style.contains("unknown jobserver auth style 'bogus'"))

  @engine.start_output_capture()
  let mut rc_sm = 0
  @engine.run_make_main("make", [
    "-C", base, "-f", "M_cli", "--sync-mutex=bogus",
  ]) catch {
    @engine.MakeExit(c) => rc_sm = c
    err => raise err
  }
  let (_, err_sm) = @engine.stop_output_capture()
  assert_eq(rc_sm, 0)
  assert_true(err_sm.contains("invalid --sync-mutex string 'bogus'"))

  @engine.start_output_capture()
  let mut rc_ja = 0
  @engine.run_make_main("make", [
    "-C", base, "-f", "M_cli", "--jobserver-auth=bogus",
  ]) catch {
    @engine.MakeExit(c) => rc_ja = c
    err => raise err
  }
  let (_, err_ja) = @engine.stop_output_capture()
  assert_eq(rc_ja, 0)
  assert_true(err_ja.contains("invalid --jobserver-auth string 'bogus'"))
}

///|
async test "wrapper: symlinked scripts/wasm/make resolves repo root and keeps argv0 (P1-1)" {
  let base = "/tmp/mbt_make_test_p1_1_sym"
  @engine.os_remove_recursive(base)
  @engine.os_create_dir(base)
  defer @engine.os_remove_recursive(base)
  let repo = @engine.os_get_cwd()
  // Only run when invoked from repo root after release build exists
  if @engine.os_path_exists(repo + "/scripts/wasm/make") &&
    @engine.os_path_exists(
      repo + "/_build/wasm/release/build/cmd/make/make.wasm",
    ) {
    @afs.symlink(target=repo + "/scripts/wasm/make", base + "/gmake")
    let (rc, out_b) = @engine.os_run_process_collect(
      base + "/gmake",
      ["-v"],
      @engine.os_get_env_vars(),
    )
    assert_eq(rc, 0)
    assert_true(@engine.os_bytes_to_string(out_b).contains("GNU Make 4.4.90"))
  }
}
