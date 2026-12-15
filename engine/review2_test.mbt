// Regression tests covering all REVIEW2.md findings (P0-1, P0-2, P1-1..P1-5, P2-1..P2-4).

///|
test "review2 p0-1: os_sanitize_utf16_for_host replaces lone surrogates and keeps valid UTF-16" {
  // Fast path: valid ASCII, BMP, and surrogate pairs returned unchanged
  let valid = "hello café 😀 world"
  assert_eq(@engine.os_sanitize_utf16_for_host(valid), valid)

  // PEP 383 lone low surrogates from raw invalid UTF-8 bytes
  let raw1 = @engine.os_bytes_to_string(b"\xff\xfeabc")
  assert_eq(@engine.os_sanitize_utf16_for_host(raw1), "\u{FFFD}\u{FFFD}abc")
  // Inverse encoder remains lossless for $(info) / $(file >)
  assert_eq(@engine.os_string_to_bytes(raw1), b"\xff\xfeabc")

  let raw2 = @engine.os_bytes_to_string(b"\xf4\x90\x80\x80xyz")
  assert_eq(
    @engine.os_sanitize_utf16_for_host(raw2),
    "\u{FFFD}\u{FFFD}\u{FFFD}\u{FFFD}xyz",
  )
  assert_eq(@engine.os_string_to_bytes(raw2), b"\xf4\x90\x80\x80xyz")
}

///|
async test "review2 p0-1: raw non-UTF-8 bytes in recipe argv, export env, wildcard, and file >" {
  let tmp = "/tmp/make_mbt_rev2_p0_1"
  ignore(@engine.os_create_dir(tmp) catch { _ => () })
  defer @engine.os_remove_recursive(tmp)

  // All 4 P0-1 repros + lossless $(file >)
  let mf = "\{tmp}/Makefile"
  let out_bin = "\{tmp}/out.bin"
  @engine.os_write_file_text(
    mf,
    "B := $(shell printf '\\364\\220\\200\\200xyz')\n" +
    "export X := $(shell printf '\\377\\376abc')\n" +
    "W := $(wildcard $(B))\n" +
    "$(file >\{out_bin},$(X))\n" +
    "all:\n" +
    "\t@echo B=$(B)\n" +
    "\t@printf 'X=%s\\n' '$(X)'\n" +
    "\t@echo W=[$(W)]\n",
  )
  @engine.start_output_capture()
  let mut code = -1
  @engine.run_make_main("make", ["-f", mf]) catch {
    @engine.MakeExit(c) => code = c
    err => raise err
  }
  let (out, err_s) = @engine.stop_output_capture()
  assert_eq(code, 0)
  assert_eq(err_s, "")
  assert_true(out.contains("xyz\n"))
  assert_true(out.contains("abc\n"))
  assert_true(out.contains("W=[]\n"))
  // Verify $(file >) remained byte-lossless (0xFF 0xFE 'a' 'b' 'c' '\n')
  let file_bytes = @engine.os_read_file_bytes(out_bin)
  assert_eq(file_bytes, b"\xff\xfeabc\n")
}

///|
async test "review2 p0-2: async fallback linear depth, EXP_COUNT_MAX fatal, and $(let) 2^16 fatal" {
  let tmp = "/tmp/make_mbt_rev2_p0_2"
  ignore(@engine.os_create_dir(tmp) catch { _ => () })
  defer @engine.os_remove_recursive(tmp)

  // 1. Recursive $(call) hitting async $(wildcard) at leaf stays fast (linear, not O(D^2))
  let mf1 = "\{tmp}/M_async"
  let sb_a = StringBuilder(capacity=32)
  for _i = 0; _i < 20; _i = _i + 1 {
    sb_a.write_char('a')
  }
  @engine.os_write_file_text(
    mf1,
    "rec = $(if $(1),$(call rec,$(patsubst a%,%,$(1))),$(wildcard \{mf1}))\n" +
    "S := \{sb_a.to_string()}\n" +
    "all:\n\t@echo [$(call rec,$(S))]\n",
  )
  @engine.start_output_capture()
  let mut code1 = -1
  @engine.run_make_main("make", ["-f", mf1]) catch {
    @engine.MakeExit(c) => code1 = c
    err => raise err
  }
  let (out1, _) = @engine.stop_output_capture()
  assert_eq(code1, 0)
  assert_eq(out1, "[\{mf1}]\n")

  // 2. EXP_COUNT_MAX exhaustion immediately fatals (no ~537M-step hang)
  let mf2 = "\{tmp}/M_hang"
  @engine.os_write_file_text(
    mf2, "f = $(if $(1),$(f))\nall:\n\t@echo [$(call f,x)]\n",
  )
  @engine.start_output_capture()
  let mut code2 = -1
  @engine.run_make_main("make", ["-f", mf2]) catch {
    @engine.MakeExit(c) => code2 = c
    err => raise err
  }
  let (_, err2) = @engine.stop_output_capture()
  assert_eq(code2, 2)
  assert_true(err2.contains("recursive variable 'f' references itself"))

  // 3. $(let) 2^16 expansion fatals after 32767 expansions (matching C expand.c:199,251)
  let mf3 = "\{tmp}/M_let"
  @engine.os_write_file_text(
    mf3,
    "f = $(if $(N),$(let N,$(wordlist 2,999,$(N)),$(f) $(f)),x)\n" +
    "N := a a a a a a a a a a a a a a a a\n" +
    "all:\n\t@echo $(words $(call f))\n",
  )
  @engine.start_output_capture()
  let mut code3 = -1
  @engine.run_make_main("make", ["-f", mf3]) catch {
    @engine.MakeExit(c) => code3 = c
    err => raise err
  }
  let (_, err3) = @engine.stop_output_capture()
  assert_eq(code3, 2)
  assert_true(err3.contains("recursive variable 'f' references itself"))
}

///|
async test "review2 p1-2: $(file <dir) reports POSIX Is a directory without TransportError leak" {
  let tmp = "/tmp/make_mbt_rev2_p1_2"
  ignore(@engine.os_create_dir(tmp) catch { _ => () })
  defer @engine.os_remove_recursive(tmp)
  let adir = "\{tmp}/adir"
  ignore(@engine.os_create_dir(adir) catch { _ => () })
  let mf = "\{tmp}/Makefile"
  @engine.os_write_file_text(mf, "X := $(file <\{adir})\nall:\n\t@true\n")
  @engine.start_output_capture()
  let mut code = -1
  @engine.run_make_main("make", ["-f", mf]) catch {
    @engine.MakeExit(c) => code = c
    err => raise err
  }
  let (_, err_s) = @engine.stop_output_capture()
  assert_eq(code, 2)
  assert_true(err_s.contains("read: \{adir}: Is a directory"))
  assert_false(err_s.contains("TransportError"))
}

///|
async test "review2 p1-3: 0111 unreadable directory returns None quietly with zero stderr" {
  let tmp = "/tmp/make_mbt_rev2_p1_3"
  ignore(@engine.os_create_dir(tmp) catch { _ => () })
  let udir = "\{tmp}/u0111"
  ignore(@engine.os_create_dir(udir) catch { _ => () })
  @engine.os_write_file_text("\{udir}/Makefile", "all:\n\t@echo ok_0111\n")
  @afs.chmod(udir, 0o111)
  defer @async.protect_from_cancel(async fn() {
    @afs.chmod(udir, 0o755) catch {
      _ => ()
    }
    @engine.os_remove_recursive(tmp)
  })
  assert_true(@engine.os_read_dir(udir) is None)
  @engine.start_output_capture()
  let mut code = -1
  @engine.run_make_main("make", [
    "-C", udir, "-f", "Makefile", "--no-print-directory",
  ]) catch {
    @engine.MakeExit(c) => code = c
    err => raise err
  }
  let (out, err_s) = @engine.stop_output_capture()
  assert_eq(code, 0)
  assert_eq(out, "ok_0111\n")
  assert_eq(err_s, "")
}

///|
async test "review2 p1-4: dir_contents_by_id preserves alias deduplication after directory mtime changes" {
  let tmp = "/tmp/make_mbt_rev2_p1_4"
  @engine.os_remove_recursive(tmp)
  ignore(@engine.os_create_dir(tmp) catch { _ => () })
  defer @engine.os_remove_recursive(tmp)
  let sub = "\{tmp}/sub"
  ignore(@engine.os_create_dir(sub) catch { _ => () })
  @afs.symlink(target="sub", "\{tmp}/link_sub")
  @engine.os_write_file_text("\{sub}/old.txt", "1\n")
  let mf = "\{tmp}/Makefile"
  @engine.os_write_file_text(
    mf,
    "A := $(wildcard sub/*.txt)\n" +
    "B := $(shell touch sub/new.txt)\n" +
    "C := $(wildcard link_sub/*.txt)\n" +
    "all:\n\t@echo A=[$(A)] C=[$(C)]\n",
  )
  @engine.start_output_capture()
  let mut code = -1
  @engine.run_make_main("make", ["-C", tmp, "-p", "-n", "--no-print-directory"]) catch {
    @engine.MakeExit(c) => code = c
    err => raise err
  }
  let (out, _) = @engine.stop_output_capture()
  assert_eq(code, 0)
  // Both sub and link_sub must share the exact same synthetic inode ID and 4 files
  let sub_line_idx = out.find("# sub (device 0, inode ").unwrap()
  let link_line_idx = out.find("# link_sub (device 0, inode ").unwrap()
  let sub_end = match out[sub_line_idx:].find("\n") {
    Some(o) => sub_line_idx + o
    None => out.length()
  }
  let link_end = match out[link_line_idx:].find("\n") {
    Some(o) => link_line_idx + o
    None => out.length()
  }
  let sub_line = out[sub_line_idx:sub_end].to_owned()
  let link_line = out[link_line_idx:link_end].to_owned()
  let sub_suffix = sub_line[sub_line.find("(device").unwrap():].to_owned()
  let link_suffix = link_line[link_line.find("(device").unwrap():].to_owned()
  assert_eq(sub_suffix, link_suffix)
  assert_true(sub_suffix.contains(": 4 files,"))
}

///|
async test "review2 p1-5: iterative update_file handles 600-deep dependency chain" {
  let tmp = "/tmp/make_mbt_rev2_p1_5"
  ignore(@engine.os_create_dir(tmp) catch { _ => () })
  defer @engine.os_remove_recursive(tmp)
  let mf = "\{tmp}/Makefile"
  let sb = StringBuilder(capacity=16384)
  sb.write_string("all: t0\n")
  for i = 0; i < 600; i = i + 1 {
    sb.write_string("t\{i}: t\{i + 1}\n\t@true\n")
  }
  sb.write_string("t600:\n\t@echo base600\n")
  @engine.os_write_file_text(mf, sb.to_string())
  @engine.start_output_capture()
  let mut code = -1
  @engine.run_make_main("make", ["-f", mf, "-n"]) catch {
    @engine.MakeExit(c) => code = c
    err => raise err
  }
  let (out, err_s) = @engine.stop_output_capture()
  assert_eq(code, 0)
  assert_eq(err_s, "")
  assert_true(out.has_prefix("echo base600\n"))
}

///|
async test "review2 p2-1..p2-4: --temp-stdin guard, FNM_PERIOD after /, jobserver_style, POSIX TZ, os_touch_file" {
  let tmp = "/tmp/make_mbt_rev2_p2"
  ignore(@engine.os_create_dir(tmp) catch { _ => () })
  defer @engine.os_remove_recursive(tmp)

  // P2-1: duplicate --temp-stdin fatals even when first stdin_offset == 0
  let ts1 = "\{tmp}/ts1.mk"
  let ts2 = "\{tmp}/ts2.mk"
  @engine.os_write_file_text(ts1, "all:\n\t@echo ts1\n")
  @engine.os_write_file_text(ts2, "all:\n\t@echo ts2\n")
  @engine.start_output_capture()
  let mut c_ts = -1
  @engine.run_make_main("make", ["--temp-stdin=" + ts1, "--temp-stdin=" + ts2]) catch {
    @engine.MakeExit(c) => c_ts = c
    err => raise err
  }
  let (_, err_ts) = @engine.stop_output_capture()
  assert_eq(c_ts, 2)
  assert_true(err_ts.contains("multiple --temp-stdin options provided"))

  // P2-2: FNM_PERIOD after '/' when pathname=true
  assert_false(@engine.fnmatch_component("dir/*", "dir/.hidden", pathname=true))
  assert_false(
    @engine.fnmatch_component("dir/?hidden", "dir/.hidden", pathname=true),
  )
  assert_false(
    @engine.fnmatch_component("dir/[.]hidden", "dir/.hidden", pathname=true),
  )
  assert_false(
    @engine.fnmatch_component("dir/*.hidden", "dir/.hidden", pathname=true),
  )
  assert_false(
    @engine.fnmatch_component("dir/*/*", "dir/sub/.hidden", pathname=true),
  )
  assert_true(@engine.fnmatch_component("dir/.*", "dir/.hidden", pathname=true))
  assert_true(
    @engine.fnmatch_component("dir/\\.*", "dir/.hidden", pathname=true),
  )
  assert_true(
    @engine.fnmatch_component("dir/*/.hidden", "dir/sub/.hidden", pathname=true),
  )
  assert_true(@engine.fnmatch_component("dir/a*b", "dir/a.b", pathname=true))

  // P2-3a: --jobserver-style=bogus ignored when job_slots == 1, fatal when -j2
  let mf_js = "\{tmp}/M_js"
  @engine.os_write_file_text(mf_js, "all:\n\t@echo ok_js\n")
  @engine.start_output_capture()
  let mut c_js1 = -1
  @engine.run_make_main("make", ["-f", mf_js, "--jobserver-style=bogus"]) catch {
    @engine.MakeExit(c) => c_js1 = c
    err => raise err
  }
  let (out_js1, _) = @engine.stop_output_capture()
  assert_eq(c_js1, 0)
  assert_eq(out_js1, "ok_js\n")

  @engine.start_output_capture()
  let mut c_js2 = -1
  @engine.run_make_main("make", ["-f", mf_js, "--jobserver-style=bogus", "-j2"]) catch {
    @engine.MakeExit(c) => c_js2 = c
    err => raise err
  }
  let (_, err_js2) = @engine.stop_output_capture()
  assert_eq(c_js2, 2)
  assert_true(err_js2.contains("unknown jobserver auth style 'bogus'"))

  // P2-3b: POSIX TZ string parsing (EST5 = UTC-5, IST-5:30 = UTC+5:30)
  let saved_tz = @engine.os_get_env_var("TZ")
  defer {
    match saved_tz {
      Some(v) => @env.set_env_var("TZ", v)
      None => @env.unset_env_var("TZ")
    }
    @engine.reset_os_globals()
  }
  // 1700000000 = 2023-11-14 22:13:20 UTC
  @env.set_env_var("TZ", "EST5")
  @engine.reset_os_globals()
  assert_eq(
    @engine.os_format_epoch_local(1700000000L),
    Some("2023-11-14 17:13:20"),
  )
  @env.set_env_var("TZ", "IST-5:30")
  @engine.reset_os_globals()
  assert_eq(
    @engine.os_format_epoch_local(1700000000L),
    Some("2023-11-15 03:43:20"),
  )

  // P2-4: os_touch_file preserves 0-byte file and reports phase on open error
  let empty_f = "\{tmp}/empty.txt"
  @engine.os_write_file_text(empty_f, "")
  assert_true(@engine.os_touch_file(empty_f) is Ok(_))
  assert_eq(@engine.os_read_file_bytes(empty_f).length(), 0)
  let bad_touch = @engine.os_touch_file("\{tmp}/no_such_dir/file.txt")
  assert_true(bad_touch is Err(("open", _)))
}
