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
pub async fn run_main() -> Unit {
  let raw_args = @env.args()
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
  let prog = extract_basename(argv0)
  for arg in args {
    if arg == "-v" || arg == "--version" {
      @stdio.stdout.text.write_string("GNU Make 4.4.90\n")
      return
    }
  }
  @stdio.stderr.text.write_string("\{prog}: *** No targets.  Stop.\n")
  @env.exit(2)
}
