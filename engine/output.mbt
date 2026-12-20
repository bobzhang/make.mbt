// Diagnostic formatting and output (port of output.c / output.h).

///|
/// Exit status constants matching makeint.h.
pub const MAKE_SUCCESS : Int32 = 0

///|
pub const MAKE_TROUBLE : Int32 = 1

///|
pub const MAKE_FAILURE : Int32 = 2

///|
pub const OUTPUT_SYNC_NONE : Int32 = 0

///|
pub const OUTPUT_SYNC_LINE : Int32 = 1

///|
pub const OUTPUT_SYNC_TARGET : Int32 = 2

///|
pub const OUTPUT_SYNC_RECURSE : Int32 = 3

///|
/// Debug level bit flags (debug.h).
pub const DB_NONE : Int32 = 0x000

///|
pub const DB_BASIC : Int32 = 0x001

///|
pub const DB_VERBOSE : Int32 = 0x002

///|
pub const DB_JOBS : Int32 = 0x004

///|
pub const DB_IMPLICIT : Int32 = 0x008

///|
pub const DB_PRINT : Int32 = 0x010

///|
pub const DB_WHY : Int32 = 0x020

///|
pub const DB_MAKEFILES : Int32 = 0x100

///|
pub const DB_ALL : Int32 = 0xfff

///|
pub let db_level : Ref[Int32] = { val: DB_NONE, }

///|
pub fn isdb(l : Int32) -> Bool {
  (l & db_level.val) != 0
}

///|
pub async fn db_print(l : Int32, msg : String) -> Unit {
  if (l & db_level.val) != 0 {
    os_write_stdout(msg)
  }
}

///|
pub async fn dbs_print(l : Int32, depth : UInt32, msg : String) -> Unit {
  if (l & db_level.val) != 0 {
    if depth > 0U {
      let sb = StringBuilder(capacity=depth.reinterpret_as_int() + msg.length())
      let n = depth.reinterpret_as_int()
      for i = 0; i < n; i = i + 1 {
        sb.write_char(' ')
      }
      sb.write_string(msg)
      os_write_stdout(sb.to_string())
    } else {
      os_write_stdout(msg)
    }
  }
}

///|
/// Exception raised by fatal() / die() so unit tests can catch exits cleanly
/// while run_main() converts it into os_exit(code).
pub suberror MakeExit {
  MakeExit(Int32)
}

///|
/// File location for diagnostics (floc in makeint.h).
pub(all) struct Floc {
  filenm : String?
  mut lineno : UInt64
  mut offset : UInt64
}

///|
pub fn Floc::Floc(
  filenm : String?,
  lineno : UInt64,
  offset~ : UInt64 = 0UL,
) -> Floc {
  { filenm, lineno, offset, }
}

///|
pub fn Floc::copy(self : Floc) -> Floc {
  { filenm: self.filenm, lineno: self.lineno, offset: self.offset, }
}

///|
/// Core global flags and state (makeint.h / main.c / output.c).
pub let program : Ref[String] = { val: "make", }

///|
pub let makelevel : Ref[UInt32] = { val: 0U, }

///|
pub let starting_directory : Ref[String?] = { val: None, }

///|
pub let reading_file : Ref[Floc?] = { val: None, }

///|
/// Mirrors C `const floc **expanding_var = &reading_file;`.
pub let expanding_var : Ref[Ref[Floc?]] = { val: reading_file, }

///|
pub let stdio_traced : Ref[Bool] = { val: false, }

///|
pub let print_data_base_flag : Ref[Bool] = { val: false, }

///|
pub let print_directory_flag : Ref[Int32] = { val: -1, } // -1 = default, 0 = no, 1 = yes

///|
pub let has_chdir_directories : Ref[Bool] = { val: false, }

///|
pub let output_sync : Ref[Int32] = { val: OUTPUT_SYNC_NONE, }

///|
pub let posix_pedantic : Ref[Bool] = { val: false, }

///|
pub let env_overrides : Ref[Bool] = { val: false, }

///|
pub let just_print_flag : Ref[Bool] = { val: false, }

///|
pub let run_silent : Ref[Bool] = { val: false, }

///|
pub let ignore_errors_flag : Ref[Bool] = { val: false, }

///|
pub let keep_going_flag : Ref[Bool] = { val: false, }

///|
pub let question_flag : Ref[Bool] = { val: false, }

///|
pub let touch_flag : Ref[Bool] = { val: false, }

///|
pub let always_make_flag : Ref[Bool] = { val: false, }

///|
pub let no_builtin_rules_flag : Ref[Bool] = { val: false, }

///|
pub let no_builtin_variables_flag : Ref[Bool] = { val: false, }

///|
pub let check_symlink_flag : Ref[Bool] = { val: false, }

///|
pub let not_parallel : Ref[Bool] = { val: false, }

///|
pub let second_expansion : Ref[Bool] = { val: false, }

///|
pub let rebuilding_makefiles : Ref[Bool] = { val: false, }

///|
pub let one_shell : Ref[Bool] = { val: false, }

///|
pub let export_all_variables : Ref[Bool] = { val: false, }

///|
pub let command_count : Ref[UInt64] = { val: 1UL, }

///|
pub let cmd_prefix : Ref[Int32] = { val: '\t'.to_int(), }

///|
pub let default_shell : Ref[String] = { val: "/bin/sh", }

///|
/// C: should_print_dir() in main.c
pub fn should_print_dir() -> Bool {
  if print_directory_flag.val >= 0 {
    return print_directory_flag.val != 0
  }
  !silent_flag.val && (makelevel.val > 0U || has_chdir_directories.val)
}

///|
/// Buffered chunk in an Output sync context.
priv enum OutputChunk {
  Str(Bool, String) // (is_err, text)
  Bin(Bool, Bytes) // (is_err, raw bytes)
}

///|
/// C: struct output in output.h (output-sync temp files + test-mode buffer).
pub struct Output {
  mut syncout : Bool
  mut initialized : Bool
  mut out_path : String?
  mut err_path : String?
  mut combined : Bool
  priv chunks : Array[OutputChunk]
}

///|
pub fn Output::Output() -> Output {
  {
    syncout: output_sync.val != OUTPUT_SYNC_NONE,
    initialized: false,
    out_path: None,
    err_path: None,
    combined: false,
    chunks: [],
  }
}

///|
/// C: output_init() in output.c
pub fn output_init(out : Output) -> Unit {
  out.chunks.clear()
  out.out_path = None
  out.err_path = None
  out.combined = false
  out.initialized = false
  out.syncout = output_sync.val != OUTPUT_SYNC_NONE
}

///|
/// C: output_context global in output.c
pub let output_context : Ref[Output?] = { val: None, }

///|
/// C: make_sync global in main.c
pub let make_sync : Output = {
  syncout: false,
  initialized: false,
  out_path: None,
  err_path: None,
  combined: false,
  chunks: [],
}

///|
let in_setup_tmpfile : Ref[Bool] = { val: false, }

///|
pub fn output_set(out : Output) -> Unit {
  output_context.val = if out.syncout { Some(out) } else { None }
}

///|
pub fn output_unset() -> Unit {
  output_context.val = None
}

///|
pub async fn output_append_bytes(
  out : Output,
  is_err : Bool,
  b : Bytes,
) -> Unit {
  if b.length() == 0 {
    return
  }
  let target_path = if is_err { out.err_path } else { out.out_path }
  match target_path {
    Some(p) =>
      os_append_file_bytes(p, b) catch {
        _ => out.chunks.push(Bin(is_err, b))
      }
    None => out.chunks.push(Bin(is_err, b))
  }
}

///|
pub async fn output_append_string(
  out : Output,
  is_err : Bool,
  s : String,
) -> Unit {
  if s.length() == 0 {
    return
  }
  let target_path = if is_err { out.err_path } else { out.out_path }
  match target_path {
    Some(p) => {
      let b = os_string_to_bytes(s)
      os_append_file_bytes(p, b) catch {
        _ => out.chunks.push(Str(is_err, s))
      }
    }
    None => out.chunks.push(Str(is_err, s))
  }
}

///|
/// Format Entering/Leaving directory line without writing it yet.
fn format_working_directory(entering : Bool) -> String {
  let sb = StringBuilder()
  if print_data_base_flag.val {
    sb.write_string("# ")
  }
  let prog = program.val
  let lvl = makelevel.val
  let verb = if entering { "Entering" } else { "Leaving" }
  match starting_directory.val {
    None =>
      if lvl == 0U {
        sb.write_string("\{prog}: \{verb} an unknown directory\n")
      } else {
        sb.write_string("\{prog}[\{lvl}]: \{verb} an unknown directory\n")
      }
    Some(dir) =>
      if lvl == 0U {
        sb.write_string("\{prog}: \{verb} directory '\{dir}'\n")
      } else {
        sb.write_string("\{prog}[\{lvl}]: \{verb} directory '\{dir}'\n")
      }
  }
  sb.to_string()
}

///|
/// C: log_working_directory() in output.c
pub async fn log_working_directory(entering : Bool) -> Bool {
  os_write_stdout(format_working_directory(entering))
  true
}

///|
/// C: setup_tmpfile() in output.c
/// Allocates temp file(s) in TMPDIR (sharing one file when stdout & stderr are the same stream).
/// On failure, emits GNU's warning once and disables output-sync before closing `out`.
async fn setup_tmpfile(out : Output) -> Unit {
  if in_setup_tmpfile.val {
    return
  }
  in_setup_tmpfile.val = true
  if stdout_capture.val is Some(_) {
    out.initialized = true
    in_setup_tmpfile.val = false
    return
  }
  match os_create_output_tmpfile() {
    Some(op) => {
      let combined = os_stdout_stderr_same()
      if combined {
        out.out_path = Some(op)
        out.err_path = Some(op)
        out.combined = true
        out.initialized = true
        in_setup_tmpfile.val = false
        return
      }
      match os_create_output_tmpfile() {
        Some(ep) => {
          out.out_path = Some(op)
          out.err_path = Some(ep)
          out.combined = false
          out.initialized = true
          in_setup_tmpfile.val = false
          return
        }
        None => os_remove_file(op) catch { _ => () }
      }
    }
    None => ()
  }
  error(None, "cannot open output-sync lock file: suppressing output-sync")
  output_sync.val = OUTPUT_SYNC_NONE
  output_close(out)
  in_setup_tmpfile.val = false
}

///|
/// C: output_dump() in output.c
pub async fn output_dump(out : Output) -> Unit {
  match out.out_path {
    Some(op) => {
      let out_bytes = os_read_file_bytes(op) catch {
        _ => Bytes::make(0, b'\x00')
      }
      let err_bytes = if !out.combined {
        match out.err_path {
          Some(ep) =>
            os_read_file_bytes(ep) catch {
              _ => Bytes::make(0, b'\x00')
            }
          None => Bytes::make(0, b'\x00')
        }
      } else {
        Bytes::make(0, b'\x00')
      }
      if out_bytes.length() > 0 || err_bytes.length() > 0 {
        let traced = output_sync.val != OUTPUT_SYNC_RECURSE &&
          should_print_dir()
        if err_bytes.length() == 0 {
          let buf : Array[Byte] = Array(capacity=out_bytes.length() + 128)
          if traced {
            let eb = os_string_to_bytes(format_working_directory(true))
            for k = 0; k < eb.length(); k = k + 1 {
              buf.push(eb[k])
            }
          }
          for k = 0; k < out_bytes.length(); k = k + 1 {
            buf.push(out_bytes[k])
          }
          if traced {
            let lb = os_string_to_bytes(format_working_directory(false))
            for k = 0; k < lb.length(); k = k + 1 {
              buf.push(lb[k])
            }
          }
          os_write_stdout_bytes(Bytes::from_array(buf[:]))
        } else {
          if traced {
            let _ = log_working_directory(true)
          }
          if out_bytes.length() > 0 {
            os_write_stdout_bytes(out_bytes)
          }
          if err_bytes.length() > 0 {
            os_write_stderr_bytes(err_bytes)
          }
          if traced {
            let _ = log_working_directory(false)
          }
        }
        // Truncate temp files back to 0 so `out` can be reused (e.g. -Oline / make_sync).
        os_open_write_empty(op, append=false) catch {
          _ => ()
        }
        if !out.combined {
          match out.err_path {
            Some(ep) => os_open_write_empty(ep, append=false) catch { _ => () }
            None => ()
          }
        }
      }
      if out.chunks.length() == 0 {
        return
      }
    }
    None => ()
  }
  if out.chunks.length() == 0 {
    return
  }
  let traced = output_sync.val != OUTPUT_SYNC_RECURSE && should_print_dir()
  // Fast path: if all chunks are stdout (Str or Bin), coalesce into a single
  // atomic write so concurrent sub-makes never interleave Entering/body/Leaving.
  let mut all_stdout = true
  for ch in out.chunks {
    match ch {
      Str(false, _) | Bin(false, _) => ()
      _ => {
        all_stdout = false
        break
      }
    }
  }
  if all_stdout {
    let buf : Array[Byte] = []
    if traced {
      let eb = os_string_to_bytes(format_working_directory(true))
      for k = 0; k < eb.length(); k = k + 1 {
        buf.push(eb[k])
      }
    }
    for ch in out.chunks {
      match ch {
        Str(_, s) => {
          let sb = os_string_to_bytes(s)
          for k = 0; k < sb.length(); k = k + 1 {
            buf.push(sb[k])
          }
        }
        Bin(_, b) =>
          for k = 0; k < b.length(); k = k + 1 {
            buf.push(b[k])
          }
      }
    }
    if traced {
      let lb = os_string_to_bytes(format_working_directory(false))
      for k = 0; k < lb.length(); k = k + 1 {
        buf.push(lb[k])
      }
    }
    os_write_stdout_bytes(Bytes::from_array(buf[:]))
  } else {
    if traced {
      let _ = log_working_directory(true)
    }
    for ch in out.chunks {
      match ch {
        Str(false, s) => os_write_stdout(s)
        Str(true, s) => os_write_stderr(s)
        Bin(false, b) => os_write_stdout_bytes(b)
        Bin(true, b) => os_write_stderr_bytes(b)
      }
    }
    if traced {
      let _ = log_working_directory(false)
    }
  }
  out.chunks.clear()
}

///|
/// C: output_close(out) in output.c
pub async fn output_close(out : Output) -> Unit {
  output_dump(out)
  match out.out_path {
    Some(op) => os_remove_file(op) catch { _ => () }
    None => ()
  }
  if !out.combined {
    match out.err_path {
      Some(ep) => os_remove_file(ep) catch { _ => () }
      None => ()
    }
  }
  output_init(out)
}

///|
/// C: output_start() in output.c
pub async fn output_start() -> Unit {
  match output_context.val {
    Some(ctx) => if ctx.syncout && !ctx.initialized { setup_tmpfile(ctx) }
    None => ()
  }
  if output_sync.val == OUTPUT_SYNC_NONE ||
    output_sync.val == OUTPUT_SYNC_RECURSE {
    if !stdio_traced.val && should_print_dir() {
      stdio_traced.val = log_working_directory(true)
    }
  }
}

///|
/// C: outputs() in output.c
pub async fn outputs(is_err : Bool, msg : String) -> Unit {
  if msg.length() == 0 {
    return
  }
  output_start()
  match output_context.val {
    Some(ctx) =>
      if ctx.syncout && ctx.initialized {
        output_append_string(ctx, is_err, msg)
        return
      }
    None => ()
  }
  if is_err {
    os_write_stderr(msg)
  } else {
    os_write_stdout(msg)
  }
}

///|
/// C: output_close(NULL) in output.c
pub async fn output_close_stdio() -> Unit {
  if stdio_traced.val {
    let _ = log_working_directory(false)
    stdio_traced.val = false
  }
}

///|
/// C: message() in output.c
pub async fn message(prefix : Bool, msg : String) -> Unit {
  let sb = StringBuilder()
  if prefix {
    if makelevel.val == 0U {
      sb.write_string("\{program.val}: ")
    } else {
      sb.write_string("\{program.val}[\{makelevel.val}]: ")
    }
  }
  sb.write_string(msg)
  sb.write_char('\n')
  outputs(false, sb.to_string())
}

///|
/// C: error() in output.c
pub async fn error(flocp : Floc?, msg : String) -> Unit {
  let sb = StringBuilder()
  match flocp {
    Some(f) =>
      match f.filenm {
        Some(nm) => {
          let ln = f.lineno + f.offset
          sb.write_string("\{nm}:\{ln}: ")
        }
        None =>
          if makelevel.val == 0U {
            sb.write_string("\{program.val}: ")
          } else {
            sb.write_string("\{program.val}[\{makelevel.val}]: ")
          }
      }
    None =>
      if makelevel.val == 0U {
        sb.write_string("\{program.val}: ")
      } else {
        sb.write_string("\{program.val}[\{makelevel.val}]: ")
      }
  }
  sb.write_string(msg)
  sb.write_char('\n')
  outputs(true, sb.to_string())
}

///|
/// C: die() in main.c (raises MakeExit so tests can catch it; run_main exits).
pub async fn die(status : Int32) -> Unit {
  main_die_cleanup(status)
  raise MakeExit(status)
}

///|
/// C: fatal() in output.c
pub async fn fatal(flocp : Floc?, msg : String) -> Unit {
  let sb = StringBuilder()
  match flocp {
    Some(f) =>
      match f.filenm {
        Some(nm) => {
          let ln = f.lineno + f.offset
          sb.write_string("\{nm}:\{ln}: *** ")
        }
        None =>
          if makelevel.val == 0U {
            sb.write_string("\{program.val}: *** ")
          } else {
            sb.write_string("\{program.val}[\{makelevel.val}]: *** ")
          }
      }
    None =>
      if makelevel.val == 0U {
        sb.write_string("\{program.val}: *** ")
      } else {
        sb.write_string("\{program.val}[\{makelevel.val}]: *** ")
      }
  }
  sb.write_string(msg)
  sb.write_string(".  Stop.\n")
  outputs(true, sb.to_string())
  die(MAKE_FAILURE)
}

///|
/// C: perror_with_name() in output.c
pub async fn perror_with_name(
  str : String,
  name : String,
  err_msg : String,
) -> Unit {
  error(None, "\{str}\{name}: \{err_msg}")
}

///|
/// C: pfatal_with_name() in output.c
pub async fn pfatal_with_name(name : String, err_msg : String) -> Unit {
  fatal(None, "\{name}: \{err_msg}")
}

///|
/// Reset output/global state (called by reset_globals).
pub fn reset_output_globals() -> Unit {
  program.val = "make"
  makelevel.val = 0U
  starting_directory.val = Some(os_get_cwd())
  reading_file.val = None
  expanding_var.val = reading_file
  stdio_traced.val = false
  print_data_base_flag.val = false
  print_directory_flag.val = -1
  has_chdir_directories.val = false
  output_sync.val = OUTPUT_SYNC_NONE
  output_context.val = None
  output_init(make_sync)
  in_setup_tmpfile.val = false
  posix_pedantic.val = false
  env_overrides.val = false
  just_print_flag.val = false
  run_silent.val = false
  ignore_errors_flag.val = false
  keep_going_flag.val = false
  question_flag.val = false
  touch_flag.val = false
  always_make_flag.val = false
  no_builtin_rules_flag.val = false
  no_builtin_variables_flag.val = false
  check_symlink_flag.val = false
  not_parallel.val = false
  second_expansion.val = false
  rebuilding_makefiles.val = false
  one_shell.val = false
  export_all_variables.val = false
  command_count.val = 1UL
  cmd_prefix.val = '\t'.to_int()
  default_shell.val = "/bin/sh"
  db_level.val = DB_NONE
}
