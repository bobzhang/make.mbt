// Whitebox regression tests for REVIEW2.md internals (P1-1 build_reexec_args, P1-2 TransportError).

///|
async test "review2 p1-1: build_reexec_args short clusters, ReqArg, OptArg, long opts, and --" {
  reset_globals()
  makefiles_opt.val = Some(["Makefile"])
  stdin_offset.val = -1

  // Attached value containing 'f' (-C/tmp/from_dir) must NOT be corrupted
  let r1 = build_reexec_args(["-C/tmp/from_dir", "-f", "Makefile"])
  assert_eq(r1, ["-C/tmp/from_dir", "-f", "Makefile"])

  // Separate ReqArg whose value is literally "-f" must be skipped verbatim
  let r2 = build_reexec_args(["-C", "-f", "-f", "Makefile"])
  assert_eq(r2, ["-C", "-f", "-f", "Makefile"])

  // Short cluster with NoArg flag followed by -f and attached filename
  makefiles_opt.val = Some(["New.mk"])
  let r3 = build_reexec_args(["-sfOld.mk"])
  assert_eq(r3, ["-sfNew.mk"])

  // Stop parsing options at "--"
  makefiles_opt.val = Some(["First.mk", "Second.mk"])
  let r4 = build_reexec_args(["-f", "orig.mk", "--", "-f", "operand.mk"])
  assert_eq(r4, ["-f", "First.mk", "--", "-f", "operand.mk"])

  // Long option taking separate required arg followed by --file
  makefiles_opt.val = Some(["Remade.mk"])
  let r5 = build_reexec_args(["--directory", "-f", "--file", "orig.mk"])
  assert_eq(r5, ["--directory", "-f", "-fRemade.mk"])

  // OptArg with attached arg containing 'f' (-Ofoo) must NOT be treated as -f
  let r6 = build_reexec_args(["-Ofoo", "-f", "orig.mk"])
  assert_eq(r6, ["-Ofoo", "-f", "Remade.mk"])

  // Temp stdin rewriting with -C/tmp/from_dir
  makefiles_opt.val = Some(["/tmp/Gm123456"])
  stdin_offset.val = 0
  let r7 = build_reexec_args(["-C/tmp/from_dir", "-f", "-"])
  assert_eq(r7, ["-C/tmp/from_dir", "--temp-stdin=/tmp/Gm123456"])
}

///|
test "review2 p1-2: os_error_message and os_is_broken_pipe unwrap TransportError" {
  let epipe_os = @os_error.OsError::from_errno(32, context="write")
  let wrapped_w : Error = @io.WriterError::TransportError(
    epipe_os,
    context="stdout",
  )
  let wrapped_r : Error = @io.ReaderError::TransportError(
    epipe_os,
    context="stdin",
  )
  assert_true(os_is_broken_pipe(wrapped_w))
  assert_true(os_is_broken_pipe(wrapped_r))
  assert_false(
    os_is_broken_pipe(@os_error.OsError::from_errno(2, context="open")),
  )
  assert_eq(os_error_message(wrapped_w), os_error_message(epipe_os))
  assert_eq(os_error_message(wrapped_r), os_error_message(epipe_os))
}
