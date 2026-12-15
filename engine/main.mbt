// Entry point and global state management (port of main.c).

///|
fn extract_basename(path : String) -> String {
  let mut last_slash = -1
  for i = 0; i < path.length(); i = i + 1 {
    if path[i] == '/' {
      last_slash = i
    }
  }
  if last_slash >= 0 && last_slash + 1 < path.length() {
    path[last_slash + 1:].to_owned()
  } else {
    path
  }
}

///|
/// Reset all global engine state (for unit tests and clean startup).
pub async fn reset_globals() -> Unit {
  reset_os_globals()
  reset_misc_globals()
  reset_output_globals()
  warn_init()
  reset_dir_globals()
  reset_function_globals()
  reset_variable_globals()
}

///|
pub async fn run_main() -> Unit {
  try {
    reset_globals()
    let raw_args = os_args()
    let mut argv0 = if raw_args.length() > 0 { raw_args[0] } else { "make" }
    let args : Array[String] = []
    if raw_args.length() > 1 && raw_args[1].has_prefix("--mbt-argv0=") {
      argv0 = raw_args[1][12:].to_owned()
      for i = 2; i < raw_args.length(); i = i + 1 {
        args.push(raw_args[i])
      }
    } else {
      for i = 1; i < raw_args.length(); i = i + 1 {
        args.push(raw_args[i])
      }
    }
    program.val = extract_basename(argv0)
    for arg in args {
      if arg == "-v" || arg == "--version" {
        os_write_stdout("GNU Make \{MAKE_VERSION_STRING}\n")
        return
      }
    }
    fatal(None, "No targets")
  } catch {
    MakeExit(code) => os_exit(code)
    err => {
      os_write_stderr("\{program.val}: *** \{err}.  Stop.\n")
      os_exit(MAKE_FAILURE)
    }
  }
}
