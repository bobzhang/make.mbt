// Entry point, CLI option parsing, MAKEFLAGS, makefile remaking & re-exec
// (port of main.c / getopt.c / getopt1.c).

///|
const OPT_DEBUG : Int32 = 128

///|
const OPT_JOBSERVER_AUTH : Int32 = 129

///|
const OPT_TRACE : Int32 = 130

///|
const OPT_NO_PRINT_DIR : Int32 = 131

///|
const OPT_WARN_UNDEF : Int32 = 132

///|
const OPT_SYNC_MUTEX : Int32 = 134

///|
const OPT_NO_SILENT : Int32 = 135

///|
const OPT_JOBSERVER_FDS : Int32 = 136

///|
const OPT_TEMP_STDIN : Int32 = 137

///|
const OPT_SHUFFLE : Int32 = 138

///|
const OPT_JOBSERVER_STYLE : Int32 = 139

///|
const OPT_WARN : Int32 = 140

///|
const OPT_PRINT_TARGETS : Int32 = 141

///|
priv enum SwitchType {
  SwFlag
  SwFlagOff
  SwString
  SwStrList
  SwFilename
  SwPosInt
  SwFloat
  SwIgnore
}

///|
priv struct CommandSwitch {
  c : Int32
  sw_type : SwitchType
  env : Bool
  toenv : Bool
  no_makefile : Bool
  has_noarg : Bool
  noarg_str : String
  long_name : String?
}

///|
priv enum OptArgSpec {
  NoArg
  ReqArg
  OptArg
}

///|
priv struct LongOpt {
  name : String
  has_arg : OptArgSpec
  val : Int32
}

///|
/// Main CLI state globals (mirrors static/global vars in main.c).
let always_make_set : Ref[Bool] = { val: false, }

///|
let debug_flag : Ref[Bool] = { val: false, }

///|
let trace_flag : Ref[Bool] = { val: false, }

///|
let print_usage_flag : Ref[Bool] = { val: false, }

///|
let print_version_flag : Ref[Bool] = { val: false, }

///|
let print_targets_flag : Ref[Bool] = { val: false, }

///|
let silent_flag : Ref[Bool] = { val: false, }

///|
let silent_origin : Ref[VariableOrigin] = { val: ODefault, }

///|
let keep_going_origin : Ref[VariableOrigin] = { val: ODefault, }

///|
let print_directory_origin : Ref[VariableOrigin] = { val: ODefault, }

///|
let arg_job_slots : Ref[UInt32?] = { val: None, }

///|
let max_load_average : Ref[Double] = { val: -1.0, }

///|
let output_sync_option : Ref[String?] = { val: None, }

///|
let sync_mutex : Ref[String?] = { val: None, }

///|
let jobserver_auth : Ref[String?] = { val: None, }

///|
let jobserver_style : Ref[String?] = { val: None, }

///|
let shuffle_mode_opt : Ref[String?] = { val: None, }

///|
let warn_undefined_variables_flag : Ref[Bool] = { val: false, }

///|
let directories : Ref[Array[String]?] = { val: None, }

///|
let makefiles_opt : Ref[Array[String]?] = { val: None, }

///|
let include_dirs_opt : Ref[Array[String]?] = { val: None, }

///|
let old_files : Ref[Array[String]?] = { val: None, }

///|
let new_files : Ref[Array[String]?] = { val: None, }

///|
let eval_strings : Ref[Array[String]?] = { val: None, }

///|
let db_flags : Ref[Array[String]?] = { val: None, }

///|
let warn_flags : Ref[Array[String]?] = { val: None, }

///|
let goals_head : Ref[GoalDep?] = { val: None, }

///|
let goals_tail : Ref[GoalDep?] = { val: None, }

///|
let command_variables : Ref[Array[Variable]] = { val: [], }

///|
let directory_before_chdir : Ref[String?] = { val: None, }

///|
let stdin_offset : Ref[Int32] = { val: -1, }

///|
let old_builtin_rules_flag : Ref[Bool] = { val: false, }

///|
let old_builtin_variables_flag : Ref[Bool] = { val: false, }

///|
let printed_version : Ref[Bool] = { val: false, }

///|
let dying : Ref[Bool] = { val: false, }

///|
let switch_specified : Map[Int32, Bool] = Map([])

///|
fn reset_main_globals() -> Unit {
  always_make_set.val = false
  debug_flag.val = false
  trace_flag.val = false
  print_usage_flag.val = false
  print_version_flag.val = false
  print_targets_flag.val = false
  silent_flag.val = false
  silent_origin.val = ODefault
  keep_going_origin.val = ODefault
  print_directory_origin.val = ODefault
  arg_job_slots.val = None
  max_load_average.val = -1.0
  output_sync_option.val = None
  sync_mutex.val = None
  jobserver_auth.val = None
  jobserver_style.val = None
  shuffle_mode_opt.val = None
  warn_undefined_variables_flag.val = false
  directories.val = None
  makefiles_opt.val = None
  include_dirs_opt.val = None
  old_files.val = None
  new_files.val = None
  eval_strings.val = None
  db_flags.val = None
  warn_flags.val = None
  goals_head.val = None
  goals_tail.val = None
  command_variables.val = []
  directory_before_chdir.val = None
  stdin_offset.val = -1
  old_builtin_rules_flag.val = false
  old_builtin_variables_flag.val = false
  printed_version.val = false
  dying.val = false
  switch_specified.clear()
}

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
fn is_short_option(c : Int32) -> Bool {
  c > 0 && c < 128
}

///|
fn sw(
  c : Int32,
  sw_type : SwitchType,
  env : Bool,
  toenv : Bool,
  no_makefile : Bool,
  has_noarg : Bool,
  noarg_str : String,
  long_name : String?,
) -> CommandSwitch {
  { c, sw_type, env, toenv, no_makefile, has_noarg, noarg_str, long_name, }
}

///|
/// Full GNU Make 4.4.90 switch table (exact order of main.c switches[]).
fn get_switches() -> Array[CommandSwitch] {
  [
    sw('b'.to_int(), SwIgnore, false, false, false, false, "", None),
    sw('B'.to_int(), SwFlag, true, true, false, false, "", Some("always-make")),
    sw('d'.to_int(), SwFlag, true, true, false, false, "", None),
    sw(
      'e'.to_int(),
      SwFlag,
      true,
      true,
      false,
      false,
      "",
      Some("environment-overrides"),
    ),
    sw('E'.to_int(), SwStrList, true, false, false, false, "", Some("eval")),
    sw('h'.to_int(), SwFlag, false, false, false, false, "", Some("help")),
    sw(
      'i'.to_int(),
      SwFlag,
      true,
      true,
      false,
      false,
      "",
      Some("ignore-errors"),
    ),
    sw('k'.to_int(), SwFlag, true, true, false, false, "", Some("keep-going")),
    sw(
      'L'.to_int(),
      SwFlag,
      true,
      true,
      false,
      false,
      "",
      Some("check-symlink-times"),
    ),
    sw('m'.to_int(), SwIgnore, false, false, false, false, "", None),
    sw('n'.to_int(), SwFlag, true, true, true, false, "", Some("just-print")),
    sw(
      'p'.to_int(),
      SwFlag,
      true,
      true,
      false,
      false,
      "",
      Some("print-data-base"),
    ),
    sw('q'.to_int(), SwFlag, true, true, true, false, "", Some("question")),
    sw(
      'r'.to_int(),
      SwFlag,
      true,
      true,
      false,
      false,
      "",
      Some("no-builtin-rules"),
    ),
    sw(
      'R'.to_int(),
      SwFlag,
      true,
      true,
      false,
      false,
      "",
      Some("no-builtin-variables"),
    ),
    sw('s'.to_int(), SwFlag, true, true, false, false, "", Some("silent")),
    sw(
      'S'.to_int(),
      SwFlagOff,
      true,
      true,
      false,
      false,
      "",
      Some("no-keep-going"),
    ),
    sw('t'.to_int(), SwFlag, true, true, true, false, "", Some("touch")),
    sw('v'.to_int(), SwFlag, true, false, false, false, "", Some("version")),
    sw(
      'w'.to_int(),
      SwFlag,
      true,
      true,
      false,
      false,
      "",
      Some("print-directory"),
    ),
    // Options taking arguments
    sw(
      'C'.to_int(),
      SwFilename,
      false,
      false,
      false,
      false,
      "",
      Some("directory"),
    ),
    sw('f'.to_int(), SwFilename, false, false, false, false, "", Some("file")),
    sw(
      'I'.to_int(),
      SwFilename,
      true,
      true,
      false,
      false,
      "",
      Some("include-dir"),
    ),
    sw('j'.to_int(), SwPosInt, true, true, false, true, "", Some("jobs")),
    sw('l'.to_int(), SwFloat, true, true, false, true, "", Some("load-average")),
    sw(
      'o'.to_int(),
      SwFilename,
      false,
      false,
      false,
      false,
      "",
      Some("old-file"),
    ),
    sw(
      'O'.to_int(),
      SwString,
      true,
      true,
      false,
      true,
      "target",
      Some("output-sync"),
    ),
    sw(
      'W'.to_int(),
      SwFilename,
      false,
      false,
      false,
      false,
      "",
      Some("what-if"),
    ),
    // Long-only options
    sw(OPT_DEBUG, SwStrList, true, true, false, true, "basic", Some("debug")),
    sw(
      OPT_JOBSERVER_AUTH,
      SwString,
      true,
      true,
      false,
      false,
      "",
      Some("jobserver-auth"),
    ),
    sw(OPT_TRACE, SwFlag, true, true, false, false, "", Some("trace")),
    sw(
      OPT_NO_PRINT_DIR,
      SwFlagOff,
      true,
      true,
      false,
      false,
      "",
      Some("no-print-directory"),
    ),
    sw(
      OPT_WARN_UNDEF,
      SwFlag,
      true,
      true,
      false,
      false,
      "",
      Some("warn-undefined-variables"),
    ),
    sw(
      OPT_SYNC_MUTEX,
      SwString,
      true,
      true,
      false,
      false,
      "",
      Some("sync-mutex"),
    ),
    sw(
      OPT_NO_SILENT,
      SwFlagOff,
      true,
      true,
      false,
      false,
      "",
      Some("no-silent"),
    ),
    sw(
      OPT_JOBSERVER_FDS,
      SwString,
      true,
      false,
      false,
      false,
      "",
      Some("jobserver-fds"),
    ),
    sw(
      OPT_TEMP_STDIN,
      SwFilename,
      false,
      false,
      false,
      false,
      "",
      Some("temp-stdin"),
    ),
    sw(
      OPT_SHUFFLE,
      SwString,
      true,
      true,
      false,
      true,
      "random",
      Some("shuffle"),
    ),
    sw(
      OPT_JOBSERVER_STYLE,
      SwString,
      true,
      false,
      false,
      false,
      "",
      Some("jobserver-style"),
    ),
    sw(OPT_WARN, SwStrList, true, true, false, true, "warn", Some("warn")),
    sw(
      OPT_PRINT_TARGETS,
      SwFlag,
      true,
      true,
      false,
      false,
      "",
      Some("print-targets"),
    ),
  ]
}

///|
fn build_long_options(switches : Array[CommandSwitch]) -> Array[LongOpt] {
  let opts : Array[LongOpt] = []
  for s in switches {
    match s.long_name {
      Some(nm) => {
        let has_arg : OptArgSpec = match s.sw_type {
          SwFlag | SwFlagOff | SwIgnore => NoArg
          _ => if s.has_noarg { OptArg } else { ReqArg }
        }
        opts.push({ name: nm, has_arg, val: s.c, })
      }
      None => ()
    }
  }
  // Long option aliases (main.c lines 523-534).
  opts.push({ name: "quiet", has_arg: NoArg, val: 's'.to_int(), })
  opts.push({ name: "stop", has_arg: NoArg, val: 'S'.to_int(), })
  opts.push({ name: "new-file", has_arg: ReqArg, val: 'W'.to_int(), })
  opts.push({ name: "assume-new", has_arg: ReqArg, val: 'W'.to_int(), })
  opts.push({ name: "assume-old", has_arg: ReqArg, val: 'o'.to_int(), })
  opts.push({ name: "max-load", has_arg: OptArg, val: 'l'.to_int(), })
  opts.push({ name: "dry-run", has_arg: NoArg, val: 'n'.to_int(), })
  opts.push({ name: "recon", has_arg: NoArg, val: 'n'.to_int(), })
  opts.push({ name: "makefile", has_arg: ReqArg, val: 'f'.to_int(), })
  opts
}

///|
fn build_short_opt_map(
  switches : Array[CommandSwitch],
) -> Map[Int32, OptArgSpec] {
  let m : Map[Int32, OptArgSpec] = Map([])
  for s in switches {
    if is_short_option(s.c) {
      let spec : OptArgSpec = match s.sw_type {
        SwFlag | SwFlagOff | SwIgnore => NoArg
        _ => if s.has_noarg { OptArg } else { ReqArg }
      }
      m[s.c] = spec
    }
  }
  m
}

///|
/// Usage text matching main.c usage[] lines 329-412.
let usage_lines : FixedArray[String] = [
  "Options:\n", "  -b, -m                      Ignored for compatibility.\n", "  -B, --always-make           Unconditionally make all targets.\n",
  "  -C DIRECTORY, --directory=DIRECTORY\n                              Change to DIRECTORY before doing anything.\n",
  "  -d                          Print lots of debugging information.\n", "  --debug[=FLAGS]             Print various types of debugging information.\n",
  "  -e, --environment-overrides\n                              Environment variables override makefiles.\n",
  "  -E STRING, --eval=STRING    Evaluate STRING as a makefile statement.\n", "  -f FILE, --file=FILE, --makefile=FILE\n                              Read FILE as a makefile.\n",
  "  -h, --help                  Print this message and exit.\n", "  -i, --ignore-errors         Ignore errors from recipes.\n",
  "  -I DIRECTORY, --include-dir=DIRECTORY\n                              Search DIRECTORY for included makefiles.\n",
  "  -j [N], --jobs[=N]          Allow N jobs at once; infinite jobs with no arg.\n",
  "  --jobserver-style=STYLE     Select the style of jobserver to use.\n", "  -k, --keep-going            Keep going when some targets can't be made.\n",
  "  -l [N], --load-average[=N], --max-load[=N]\n                              Don't start multiple jobs unless load is below N.\n",
  "  -L, --check-symlink-times   Use the latest mtime between symlinks and target.\n",
  "  -n, --just-print, --dry-run, --recon\n                              Don't actually run any recipe; just print them.\n",
  "  -o FILE, --old-file=FILE, --assume-old=FILE\n                              Consider FILE to be very old and don't remake it.\n",
  "  -O[TYPE], --output-sync[=TYPE]\n                              Synchronize output of parallel jobs by TYPE.\n",
  "  -p, --print-data-base       Print make's internal database.\n", "  -q, --question              Run no recipe; exit status says if up to date.\n",
  "  -r, --no-builtin-rules      Disable the built-in implicit rules.\n", "  -R, --no-builtin-variables  Disable the built-in variable settings.\n",
  "  --shuffle[={SEED|random|reverse|none}]\n                              Perform shuffle of prerequisites and goals.\n",
  "  -s, --silent, --quiet       Don't echo recipes.\n", "  --no-silent                 Echo recipes (disable --silent mode).\n",
  "  -S, --no-keep-going, --stop\n                              Turns off -k.\n",
  "  -t, --touch                 Touch targets instead of remaking them.\n", "  --trace                     Print tracing information.\n",
  "  -v, --version               Print the version number of make and exit.\n", "  -w, --print-directory       Print the current directory.\n",
  "  --no-print-directory        Turn off -w, even if it was turned on implicitly.\n",
  "  -W FILE, --what-if=FILE, --new-file=FILE, --assume-new=FILE\n                              Consider FILE to be infinitely new.\n",
  "  --warn[=CONTROL]            Control warnings for makefile issues.\n",
]

///|
/// C: print_version() in main.c
pub async fn print_version() -> Unit {
  if printed_version.val {
    return
  }
  let p = if print_data_base_flag.val { "# " } else { "" }
  let sb = StringBuilder()
  sb.write_string("\{p}GNU Make \{MAKE_VERSION_STRING}\n")
  sb.write_string("\{p}Built for \{MAKE_HOST_STRING}\n")
  sb.write_string(
    "\{p}Copyright (C) 1988-2024 Free Software Foundation, Inc.\n",
  )
  sb.write_string(
    "\{p}License GPLv3+: GNU GPL version 3 or later <https://gnu.org/licenses/gpl.html>\n",
  )
  sb.write_string(
    "\{p}This is free software: you are free to change and redistribute it.\n",
  )
  sb.write_string("\{p}There is NO WARRANTY, to the extent permitted by law.\n")
  os_write_stdout(sb.to_string())
  printed_version.val = true
}

///|
/// C: print_usage() in main.c
async fn print_usage(bad : Bool) -> Unit {
  if print_version_flag.val {
    print_version()
    os_write_stdout("\n")
  }
  let sb = StringBuilder()
  sb.write_string("Usage: \{program.val} [options] [target] ...\n")
  for line in usage_lines {
    sb.write_string(line)
  }
  sb.write_string("\nThis program built for \{MAKE_HOST_STRING}\n")
  sb.write_string("Report bugs to <bug-make@gnu.org>\n")
  if bad {
    os_write_stderr(sb.to_string())
    die(MAKE_FAILURE)
  } else {
    os_write_stdout(sb.to_string())
    die(MAKE_SUCCESS)
  }
}

///|
/// C: print_data_base() in main.c
pub async fn print_data_base() -> Unit {
  let (now1, _) = file_timestamp_now()
  print_version()
  let sb = StringBuilder()
  sb.write_string(
    "\n# Make data base, printed on \{file_timestamp_sprintf(now1)}\n",
  )
  sb.write_string(dump_database())
  let (now2, _) = file_timestamp_now()
  sb.write_string(
    "\n# Finished Make data base on \{file_timestamp_sprintf(now2)}\n\n",
  )
  os_write_stdout(sb.to_string())
}

///|
/// C: temp_stdin_unlink() in main.c
async fn temp_stdin_unlink() -> Unit {
  if stdin_offset.val >= 0 {
    let idx = stdin_offset.val
    stdin_offset.val = -1
    match makefiles_opt.val {
      Some(mfs) =>
        if idx < mfs.length() {
          let nm = mfs[idx]
          os_remove_file(nm) catch {
            err =>
              if !os_is_not_found(err) && !handling_fatal_signal.val {
                perror_with_name(
                  "unlink (temporary file): ",
                  nm,
                  os_error_message(err),
                )
              }
          }
        }
      None => ()
    }
  }
}

///|
/// C: die() cleanup body in main.c (called by output.mbt::die).
pub async fn main_die_cleanup(status : Int32) -> Unit {
  if !dying.val {
    dying.val = true
    if print_version_flag.val {
      print_version()
    }
    temp_stdin_unlink()
    // Wait for running children to finish before removing intermediates / exiting.
    let err = status != 0
    while job_slots_used.val > 0U {
      reap_children(true, err)
    }
    remove_intermediates(0)
    if print_data_base_flag.val {
      print_data_base()
    }
    match output_context.val {
      Some(ctx) => {
        output_close(ctx)
        if !physical_equal(ctx, make_sync) {
          output_close(make_sync)
        }
        output_unset()
      }
      None => ()
    }
    output_close_stdio()
  }
}

///|
/// C: expand_command_line_file() in main.c
async fn expand_command_line_file(name_in : String) -> String {
  if name_in.length() == 0 {
    fatal(None, "empty string invalid as file name")
  }
  let mut name = name_in
  if name[0] == '~' {
    match tilde_expand_async(name) {
      Some(exp) => if exp.length() > 0 { name = exp }
      None => ()
    }
  }
  let mut p = 0
  let len = name.length()
  while p + 1 < len && name[p] == '.' && name[p + 1] == '/' {
    p += 2
    while p < len && name[p] == '/' {
      p += 1
    }
  }
  if p >= len {
    "./"
  } else if p > 0 {
    str_slice(name, p, len)
  } else {
    name
  }
}

///|
/// C: decode_debug_flags() in main.c
async fn decode_debug_flags() -> Unit {
  if debug_flag.val {
    db_level.val = DB_ALL
  }
  if trace_flag.val {
    db_level.val = db_level.val | DB_PRINT | DB_WHY
  }
  match db_flags.val {
    Some(list) =>
      for spec in list {
        let len = spec.length()
        let mut p = 0
        while p < len {
          let ch = to_lower_ascii(spec[p].to_int())
          if ch == 'a'.to_int() {
            db_level.val = db_level.val | DB_ALL
          } else if ch == 'b'.to_int() {
            db_level.val = db_level.val | DB_BASIC
          } else if ch == 'i'.to_int() {
            db_level.val = db_level.val | DB_BASIC | DB_IMPLICIT
          } else if ch == 'j'.to_int() {
            db_level.val = db_level.val | DB_JOBS
          } else if ch == 'm'.to_int() {
            db_level.val = db_level.val | DB_BASIC | DB_MAKEFILES
          } else if ch == 'n'.to_int() {
            db_level.val = DB_NONE
          } else if ch == 'p'.to_int() {
            db_level.val = db_level.val | DB_PRINT
          } else if ch == 'v'.to_int() {
            db_level.val = db_level.val | DB_BASIC | DB_VERBOSE
          } else if ch == 'w'.to_int() {
            db_level.val = db_level.val | DB_WHY
          } else {
            fatal(
              None,
              "unknown debug level specification '\{str_slice(spec, p, len)}'",
            )
          }
          p += 1
          while p < len {
            if spec[p] == ',' || spec[p] == ' ' {
              p += 1
              break
            }
            p += 1
          }
        }
      }
    None => ()
  }
  if db_level.val == DB_NONE {
    debug_flag.val = false
  }
}

///|
/// C: decode_output_sync_flags() in main.c
async fn decode_output_sync_flags() -> Unit {
  match output_sync_option.val {
    Some(opt) =>
      if opt == "none" {
        output_sync.val = OUTPUT_SYNC_NONE
      } else if opt == "line" {
        output_sync.val = OUTPUT_SYNC_LINE
      } else if opt == "target" {
        output_sync.val = OUTPUT_SYNC_TARGET
      } else if opt == "recurse" {
        output_sync.val = OUTPUT_SYNC_RECURSE
      } else {
        fatal(None, "unknown output-sync type '\{opt}'")
      }
    None => ()
  }
}

///|
/// C: atof() for `-l` load-average option (supports optional sign, decimal, and [eE][+-]?digits).
pub fn parse_load_double(s : String) -> Double {
  let len = s.length()
  let mut i = 0
  while i < len && is_space(s[i].to_int()) {
    i += 1
  }
  let mut neg = false
  if i < len && (s[i] == '-' || s[i] == '+') {
    neg = s[i] == '-'
    i += 1
  }
  let mut val = 0.0
  let mut has_digits = false
  while i < len && is_digit(s[i].to_int()) {
    has_digits = true
    val = val * 10.0 + (s[i].to_int() - '0'.to_int()).to_double()
    i += 1
  }
  if i < len && s[i] == '.' {
    i += 1
    let mut factor = 0.1
    while i < len && is_digit(s[i].to_int()) {
      has_digits = true
      val += (s[i].to_int() - '0'.to_int()).to_double() * factor
      factor *= 0.1
      i += 1
    }
  }
  if has_digits && i < len && (s[i] == 'e' || s[i] == 'E') {
    let mut j = i + 1
    let mut exp_neg = false
    if j < len && (s[j] == '-' || s[j] == '+') {
      exp_neg = s[j] == '-'
      j += 1
    }
    let mut exp_digits = false
    let mut exp_val = 0
    while j < len && is_digit(s[j].to_int()) {
      exp_digits = true
      if exp_val < 10000 {
        exp_val = exp_val * 10 + (s[j].to_int() - '0'.to_int())
      }
      j += 1
    }
    if exp_digits {
      let mut p10 = 1.0
      let mut base = 10.0
      let mut e = exp_val
      while e > 0 {
        if (e & 1) != 0 {
          p10 *= base
        }
        base *= base
        e = e >> 1
      }
      if exp_neg {
        val /= p10
      } else {
        val *= p10
      }
    }
  }
  if neg {
    -val
  } else {
    val
  }
}

///|
/// Format Double compactly like printf("%g") for MAKEFLAGS `-l`.
pub fn format_load_double(v : Double) -> String {
  format_printf_g(v, 6)
}

///|
/// Check whether `--jobserver-auth` matches POSIX pipe format `"<int>,<int>"` (sscanf "%d,%d").
fn is_valid_jobserver_pipe_auth(auth : String) -> Bool {
  let len = auth.length()
  let mut i = 0
  while i < len && is_space(auth[i].to_int()) {
    i += 1
  }
  if i < len && (auth[i] == '-' || auth[i] == '+') {
    i += 1
  }
  let mut d1 = false
  while i < len && is_digit(auth[i].to_int()) {
    d1 = true
    i += 1
  }
  if !d1 || i >= len || auth[i] != ',' {
    return false
  }
  i += 1
  while i < len && is_space(auth[i].to_int()) {
    i += 1
  }
  if i < len && (auth[i] == '-' || auth[i] == '+') {
    i += 1
  }
  let mut d2 = false
  while i < len && is_digit(auth[i].to_int()) {
    d2 = true
    i += 1
  }
  d2
}

///|
/// C: quote_for_env() in main.c
fn quote_for_env(s : String) -> String {
  let sb = StringBuilder(capacity=s.length() * 2)
  for i = 0; i < s.length(); i = i + 1 {
    let ch = s[i]
    let c = ch.to_int()
    if ch == '$' {
      sb.write_char('$')
    } else if is_blank(c) || ch == '\\' {
      sb.write_char('\\')
    }
    sb.write_char(c.unsafe_to_char())
  }
  sb.to_string()
}

///|
/// C: disable_builtins() in main.c
async fn disable_builtins() -> Unit {
  if no_builtin_variables_flag.val {
    no_builtin_rules_flag.val = true
  }
  if no_builtin_rules_flag.val && !old_builtin_rules_flag.val {
    old_builtin_rules_flag.val = true
    match suffix_file.val {
      Some(sf) =>
        if sf.builtin {
          sf.deps = None
          sf.deps_tail = None
        }
      None => ()
    }
    let _ = define_variable("SUFFIXES", "", ODefault, false)
  }
  if no_builtin_variables_flag.val && !old_builtin_variables_flag.val {
    old_builtin_variables_flag.val = true
    undefine_default_variables()
  }
}

///|
/// C: handle_non_switch_argument() in main.c
async fn handle_non_switch_argument(
  arg : String,
  origin : VariableOrigin,
) -> Bool {
  if arg == "-" {
    return false
  }
  match try_variable_definition(None, arg, origin, SGlobal) {
    Some(v) => {
      let mut found = false
      for existing in command_variables.val {
        if physical_equal(existing, v) {
          found = true
          break
        }
      }
      if !found {
        command_variables.val.push(v)
      }
    }
    None =>
      if arg.length() > 0 && origin == OCommand {
        if arg == ".WAIT" {
          return true
        }
        let fname = expand_command_line_file(arg)
        let f = enter_file(fname)
        f.cmd_target = true
        let g = GoalDep::new()
        g.file = Some(f)
        match goals_tail.val {
          None => {
            goals_head.val = Some(g)
            goals_tail.val = Some(g)
          }
          Some(t) => {
            t.next = Some(g)
            goals_tail.val = Some(g)
          }
        }
        let new_goals = match lookup_variable("MAKECMDGOALS") {
          None => f.name
          Some(gv) => gv.value + " " + f.name
        }
        let _ = define_variable("MAKECMDGOALS", new_goals, ODefault, false)
      }
  }
  false
}

///|
/// Helper to read/write switch origin and values for decode_switches/define_makeflags.
fn get_switch_origin(c : Int32) -> VariableOrigin? {
  if c == 'k'.to_int() || c == 'S'.to_int() {
    Some(keep_going_origin.val)
  } else if c == 's'.to_int() || c == OPT_NO_SILENT {
    Some(silent_origin.val)
  } else if c == 'w'.to_int() || c == OPT_NO_PRINT_DIR {
    Some(print_directory_origin.val)
  } else {
    None
  }
}

///|
fn set_switch_origin(c : Int32, origin : VariableOrigin) -> Unit {
  if c == 'k'.to_int() || c == 'S'.to_int() {
    keep_going_origin.val = origin
  } else if c == 's'.to_int() || c == OPT_NO_SILENT {
    silent_origin.val = origin
  } else if c == 'w'.to_int() || c == OPT_NO_PRINT_DIR {
    print_directory_origin.val = origin
  }
}

///|
fn set_flag_switch(c : Int32, on : Bool) -> Unit {
  if c == 'B'.to_int() {
    always_make_set.val = on
  } else if c == 'd'.to_int() {
    debug_flag.val = on
  } else if c == 'e'.to_int() {
    env_overrides.val = on
  } else if c == 'h'.to_int() {
    print_usage_flag.val = on
  } else if c == 'i'.to_int() {
    ignore_errors_flag.val = on
  } else if c == 'k'.to_int() || c == 'S'.to_int() {
    keep_going_flag.val = on
  } else if c == 'L'.to_int() {
    check_symlink_flag.val = on
  } else if c == 'n'.to_int() {
    just_print_flag.val = on
  } else if c == 'p'.to_int() {
    print_data_base_flag.val = on
  } else if c == 'q'.to_int() {
    question_flag.val = on
  } else if c == 'r'.to_int() {
    no_builtin_rules_flag.val = on
  } else if c == 'R'.to_int() {
    no_builtin_variables_flag.val = on
  } else if c == 's'.to_int() || c == OPT_NO_SILENT {
    silent_flag.val = on
  } else if c == 't'.to_int() {
    touch_flag.val = on
  } else if c == 'v'.to_int() {
    print_version_flag.val = on
  } else if c == 'w'.to_int() || c == OPT_NO_PRINT_DIR {
    print_directory_flag.val = if on { 1 } else { 0 }
  } else if c == OPT_TRACE {
    trace_flag.val = on
  } else if c == OPT_WARN_UNDEF {
    warn_undefined_variables_flag.val = on
  } else if c == OPT_PRINT_TARGETS {
    print_targets_flag.val = on
  }
}

///|
/// Return (current_int_val, default_int_val_opt) for flag/flag_off switches.
fn get_flag_switch_val_and_default(c : Int32) -> (Int32, Int32?) {
  if c == 'B'.to_int() {
    (if always_make_set.val { 1 } else { 0 }, None)
  } else if c == 'd'.to_int() {
    (if debug_flag.val { 1 } else { 0 }, None)
  } else if c == 'e'.to_int() {
    (if env_overrides.val { 1 } else { 0 }, None)
  } else if c == 'h'.to_int() {
    (if print_usage_flag.val { 1 } else { 0 }, None)
  } else if c == 'i'.to_int() {
    (if ignore_errors_flag.val { 1 } else { 0 }, None)
  } else if c == 'k'.to_int() || c == 'S'.to_int() {
    (if keep_going_flag.val { 1 } else { 0 }, Some(0))
  } else if c == 'L'.to_int() {
    (if check_symlink_flag.val { 1 } else { 0 }, None)
  } else if c == 'n'.to_int() {
    (if just_print_flag.val { 1 } else { 0 }, None)
  } else if c == 'p'.to_int() {
    (if print_data_base_flag.val { 1 } else { 0 }, None)
  } else if c == 'q'.to_int() {
    (if question_flag.val { 1 } else { 0 }, None)
  } else if c == 'r'.to_int() {
    (if no_builtin_rules_flag.val { 1 } else { 0 }, None)
  } else if c == 'R'.to_int() {
    (if no_builtin_variables_flag.val { 1 } else { 0 }, None)
  } else if c == 's'.to_int() || c == OPT_NO_SILENT {
    (if silent_flag.val { 1 } else { 0 }, Some(0))
  } else if c == 't'.to_int() {
    (if touch_flag.val { 1 } else { 0 }, None)
  } else if c == 'v'.to_int() {
    (if print_version_flag.val { 1 } else { 0 }, None)
  } else if c == 'w'.to_int() || c == OPT_NO_PRINT_DIR {
    (print_directory_flag.val, Some(-1))
  } else if c == OPT_TRACE {
    (if trace_flag.val { 1 } else { 0 }, None)
  } else if c == OPT_WARN_UNDEF {
    (if warn_undefined_variables_flag.val { 1 } else { 0 }, None)
  } else if c == OPT_PRINT_TARGETS {
    (if print_targets_flag.val { 1 } else { 0 }, None)
  } else {
    (0, None)
  }
}

///|
fn set_string_switch(c : Int32, val : String) -> Unit {
  if c == 'O'.to_int() {
    output_sync_option.val = Some(val)
  } else if c == OPT_JOBSERVER_AUTH || c == OPT_JOBSERVER_FDS {
    jobserver_auth.val = Some(val)
  } else if c == OPT_SYNC_MUTEX {
    sync_mutex.val = Some(val)
  } else if c == OPT_SHUFFLE {
    shuffle_mode_opt.val = Some(val)
  } else if c == OPT_JOBSERVER_STYLE {
    jobserver_style.val = Some(val)
  }
}

///|
fn get_string_switch(c : Int32) -> String? {
  if c == 'O'.to_int() {
    output_sync_option.val
  } else if c == OPT_JOBSERVER_AUTH || c == OPT_JOBSERVER_FDS {
    jobserver_auth.val
  } else if c == OPT_SYNC_MUTEX {
    sync_mutex.val
  } else if c == OPT_SHUFFLE {
    shuffle_mode_opt.val
  } else if c == OPT_JOBSERVER_STYLE {
    jobserver_style.val
  } else {
    None
  }
}

///|
fn get_strlist_ref(c : Int32) -> Ref[Array[String]?]? {
  if c == 'E'.to_int() {
    Some(eval_strings)
  } else if c == 'C'.to_int() {
    Some(directories)
  } else if c == 'f'.to_int() || c == OPT_TEMP_STDIN {
    Some(makefiles_opt)
  } else if c == 'I'.to_int() {
    Some(include_dirs_opt)
  } else if c == 'o'.to_int() {
    Some(old_files)
  } else if c == 'W'.to_int() {
    Some(new_files)
  } else if c == OPT_DEBUG {
    Some(db_flags)
  } else if c == OPT_WARN {
    Some(warn_flags)
  } else {
    None
  }
}

///|
/// C: decode_switches() + GNU getopt_long() (RETURN_IN_ORDER mode).
async fn decode_switches(argv : Array[String], origin : VariableOrigin) -> Unit {
  let switches = get_switches()
  let long_opts = build_long_options(switches)
  let short_map = build_short_opt_map(switches)
  let sw_by_code : Map[Int32, CommandSwitch] = Map([])
  for s in switches {
    sw_by_code[s.c] = s
  }

  let argc = argv.length()
  let opterr = origin == OCommand
  let argv0 = if argc > 0 { argv[0] } else { program.val }

  let targets : Array[String] = []
  let mut bad = false
  let mut optind = 1
  let mut nextchar = 0 // 0 means not inside a short-option cluster

  while optind < argc {
    let mut c : Int32 = -1
    let mut coptarg : String? = None

    if nextchar == 0 {
      let arg = argv[optind]
      if arg == "--" {
        optind += 1
        break
      }
      if arg.length() < 2 || arg[0] != '-' {
        // Non-option argument (including plain "-").
        c = 1
        coptarg = Some(arg)
        optind += 1
      } else if arg[1] == '-' {
        // Long option: --name or --name=value
        let name_start = 2
        let eq_pos = str_index_char(arg, name_start, '='.to_int())
        let opt_name = if eq_pos >= 0 {
          str_slice(arg, name_start, eq_pos)
        } else {
          str_slice(arg, name_start, arg.length())
        }
        let mut exact : LongOpt? = None
        let mut found : LongOpt? = None
        let mut ambig = false
        for lo in long_opts {
          if lo.name == opt_name {
            exact = Some(lo)
            break
          } else if lo.name.has_prefix(opt_name) {
            if found is None {
              found = Some(lo)
            } else {
              ambig = true
            }
          }
        }
        let chosen = match exact {
          Some(e) => Some(e)
          None => if ambig { None } else { found }
        }
        if ambig && exact is None {
          if opterr {
            os_write_stderr("\{argv0}: option '\{arg}' is ambiguous\n")
          }
          optind += 1
          c = '?'.to_int()
        } else {
          match chosen {
            None => {
              if opterr {
                os_write_stderr("\{argv0}: unrecognized option '\{arg}'\n")
              }
              optind += 1
              c = '?'.to_int()
            }
            Some(lo) => {
              optind += 1
              if eq_pos >= 0 {
                match lo.has_arg {
                  NoArg => {
                    if opterr {
                      os_write_stderr(
                        "\{argv0}: option '--\{lo.name}' doesn't allow an argument\n",
                      )
                    }
                    c = '?'.to_int()
                  }
                  ReqArg | OptArg => {
                    c = lo.val
                    coptarg = Some(str_slice(arg, eq_pos + 1, arg.length()))
                  }
                }
              } else {
                match lo.has_arg {
                  ReqArg =>
                    if optind < argc {
                      c = lo.val
                      coptarg = Some(argv[optind])
                      optind += 1
                    } else {
                      if opterr {
                        os_write_stderr(
                          "\{argv0}: option '\{arg}' requires an argument\n",
                        )
                      }
                      c = '?'.to_int()
                    }
                  NoArg | OptArg => {
                    c = lo.val
                    coptarg = None
                  }
                }
              }
            }
          }
        }
      } else {
        // Start of a short-option cluster.
        nextchar = 1
      }
    }

    if nextchar > 0 {
      let arg = argv[optind]
      let ch = arg[nextchar].to_int()
      nextchar += 1
      if nextchar >= arg.length() {
        optind += 1
        nextchar = 0
      }
      match short_map.get(ch) {
        None => {
          if opterr {
            os_write_stderr(
              "\{argv0}: invalid option -- '\{ch.unsafe_to_char()}'\n",
            )
          }
          c = '?'.to_int()
        }
        Some(spec) =>
          match spec {
            NoArg => c = ch
            OptArg => {
              c = ch
              if nextchar > 0 {
                coptarg = Some(str_slice(arg, nextchar, arg.length()))
                optind += 1
                nextchar = 0
              }
            }
            ReqArg =>
              if nextchar > 0 {
                c = ch
                coptarg = Some(str_slice(arg, nextchar, arg.length()))
                optind += 1
                nextchar = 0
              } else if optind < argc {
                c = ch
                coptarg = Some(argv[optind])
                optind += 1
              } else {
                if opterr {
                  os_write_stderr(
                    "\{argv0}: option requires an argument -- '\{ch.unsafe_to_char()}'\n",
                  )
                }
                c = '?'.to_int()
              }
          }
      }
    }

    if c == '?'.to_int() {
      bad = true
    } else if c == 1 {
      match coptarg {
        Some(t) => targets.push(t)
        None => ()
      }
    } else {
      match sw_by_code.get(c) {
        None => ()
        Some(cs) => {
          let doit = origin == OCommand ||
            (
              cs.env &&
              (match get_switch_origin(cs.c) {
                None => true
                Some(cur_orig) => origin_rank(origin) >= origin_rank(cur_orig)
              })
            )
          if doit {
            switch_specified[cs.c] = true
          }
          match cs.sw_type {
            SwIgnore => ()
            SwFlag | SwFlagOff =>
              if doit {
                set_flag_switch(cs.c, cs.sw_type is SwFlag)
                set_switch_origin(cs.c, origin)
              }
            SwString | SwStrList | SwFilename =>
              if doit {
                let effective_arg : String? = match coptarg {
                  None => if cs.has_noarg { Some(cs.noarg_str) } else { None }
                  Some(s) =>
                    if s.length() == 0 {
                      let (pfx, op) = if is_short_option(cs.c) {
                        ("-", "\{cs.c.unsafe_to_char()}")
                      } else {
                        ("--", cs.long_name.unwrap_or(""))
                      }
                      error(
                        None,
                        "the '\{pfx}\{op}' option requires a non-empty string argument",
                      )
                      bad = true
                      None
                    } else {
                      Some(s)
                    }
                }
                match effective_arg {
                  None => ()
                  Some(val) =>
                    if cs.sw_type is SwString {
                      set_string_switch(cs.c, val)
                      set_switch_origin(cs.c, origin)
                    } else {
                      match get_strlist_ref(cs.c) {
                        None => ()
                        Some(sl_ref) => {
                          let arr = match sl_ref.val {
                            Some(a) => a
                            None => {
                              let a : Array[String] = []
                              sl_ref.val = Some(a)
                              a
                            }
                          }
                          let mut dup = false
                          if cs.c != 'f'.to_int() && cs.c != OPT_WARN {
                            for existing in arr {
                              if existing == val {
                                dup = true
                                break
                              }
                            }
                          }
                          if !dup {
                            if cs.sw_type is SwStrList {
                              arr.push(val)
                            } else if cs.c == OPT_TEMP_STDIN {
                              if stdin_offset.val >= 0 {
                                fatal(
                                  None,
                                  "INTERNAL: multiple --temp-stdin options provided!",
                                )
                              }
                              stdin_offset.val = arr.length()
                              arr.push(val)
                            } else {
                              arr.push(expand_command_line_file(val))
                            }
                            set_switch_origin(cs.c, origin)
                          }
                        }
                      }
                    }
                }
              }
            SwPosInt => {
              let mut pos_arg = coptarg
              if pos_arg is None && optind < argc {
                let next_s = argv[optind]
                let mut all_digits = true
                for k = 0; k < next_s.length(); k = k + 1 {
                  if !is_digit(next_s[k].to_int()) {
                    all_digits = false
                    break
                  }
                }
                if all_digits {
                  pos_arg = Some(next_s)
                  optind += 1
                }
              }
              if doit {
                match pos_arg {
                  Some(s) => {
                    let (v, err) = make_toui(s)
                    if err is Some(_) || v == 0U {
                      error(
                        None,
                        "the '-\{cs.c.unsafe_to_char()}' option requires a positive integer argument",
                      )
                      bad = true
                    } else {
                      arg_job_slots.val = Some(v)
                      set_switch_origin(cs.c, origin)
                    }
                  }
                  None => {
                    arg_job_slots.val = Some(0U) // inf_jobs
                    set_switch_origin(cs.c, origin)
                  }
                }
              }
            }
            SwFloat => {
              let mut flt_arg = coptarg
              if flt_arg is None && optind < argc {
                let next_s = argv[optind]
                if next_s.length() > 0 &&
                  (is_digit(next_s[0].to_int()) || next_s[0] == '.') {
                  flt_arg = Some(next_s)
                  optind += 1
                }
              }
              if doit {
                max_load_average.val = match flt_arg {
                  Some(s) => parse_load_double(s)
                  None => -1.0
                }
                set_switch_origin(cs.c, origin)
              }
            }
          }
        }
      }
    }
  }

  // Remaining args after "--" are targets/variable definitions.
  while optind < argc {
    targets.push(argv[optind])
    optind += 1
  }

  // Process non-switch arguments after option parsing finishes.
  let mut found_wait = false
  for a in targets {
    let prior_wait = found_wait
    found_wait = handle_non_switch_argument(a, origin)
    if prior_wait {
      match goals_tail.val {
        Some(g) => g.wait_here = true
        None => ()
      }
    }
  }

  if bad && origin == OCommand {
    print_usage(true)
  }

  decode_debug_flags()
  decode_output_sync_flags()

  if warn_undefined_variables_flag.val {
    decode_warn_actions("undefined-var", None)
    warn_undefined_variables_flag.val = false
  }
  match warn_flags.val {
    Some(wlist) =>
      for wf in wlist {
        decode_warn_actions(wf, None)
      }
    None => ()
  }

  run_silent.val = silent_flag.val
  reset_env_override()
}

///|
/// C: decode_env_switches() in main.c
async fn decode_env_switches(envar : String, origin : VariableOrigin) -> Unit {
  let raw = allocated_expand_variable(envar)
  let len = raw.length()
  let mut p = next_token_idx(raw, 0)
  if p >= len {
    return
  }
  let argv : Array[String] = [""]
  let mut cur = StringBuilder()
  while p < len {
    let c = raw[p].to_int()
    if c == '\\'.to_int() && p + 1 < len {
      p += 1
      cur.write_char(raw[p].to_int().unsafe_to_char())
      p += 1
    } else if is_blank(c) {
      argv.push(cur.to_string())
      cur = StringBuilder()
      while p < len && is_blank(raw[p].to_int()) {
        p += 1
      }
    } else {
      cur.write_char(c.unsafe_to_char())
      p += 1
    }
  }
  argv.push(cur.to_string())

  if argv.length() > 1 {
    let first = argv[1]
    if first.length() > 0 &&
      first[0] != '-' &&
      str_index_char(first, 0, '='.to_int()) < 0 {
      argv[1] = "-" + first
    }
  }
  decode_switches(argv, origin)
}

///|
/// C: reset_makeflags() in main.c (wired to reset_makeflags_hook).
pub async fn reset_makeflags(origin : VariableOrigin) -> Unit {
  env_overrides.val = false
  decode_env_switches(MAKEFLAGS_NAME, origin)
  let idirs = match include_dirs_opt.val {
    Some(a) => a
    None => []
  }
  construct_include_path(idirs)
  disable_builtins()
  let _ = define_makeflags(rebuilding_makefiles.val)
}

///|
/// Helper matching SHORT_NOT_DEFAULT in main.c:3531.
fn short_not_default(cs : CommandSwitch) -> Bool {
  let (val, def_opt) = get_flag_switch_val_and_default(cs.c)
  let is_off = cs.sw_type is SwFlagOff
  let matches_dir = (val == 0) == is_off
  if !matches_dir {
    return false
  }
  let spec = switch_specified.get(cs.c).unwrap_or(false)
  match def_opt {
    None => true
    Some(def) => spec || val != def
  }
}

///|
fn append_opt_prefix(sb : StringBuilder, cs : CommandSwitch) -> Unit {
  if is_short_option(cs.c) {
    sb.write_string(" -\{cs.c.unsafe_to_char()}")
  } else {
    sb.write_string(" --\{cs.long_name.unwrap_or("")}")
  }
}

///|
/// C: define_makeflags() in main.c
pub async fn define_makeflags(makefile : Bool) -> Variable {
  let switches = get_switches()
  let sb = StringBuilder()
  sb.write_char('-')

  // 1. Simple single-char boolean flags grouped after initial '-'.
  for cs in switches {
    if cs.toenv &&
      is_short_option(cs.c) &&
      (!makefile || !cs.no_makefile) &&
      (cs.sw_type is SwFlag || cs.sw_type is SwFlagOff) &&
      short_not_default(cs) {
      sb.write_char(cs.c.unsafe_to_char())
    }
  }

  // 2. Complex flags (options with arguments or long-only options).
  for cs in switches {
    if cs.toenv && (!makefile || !cs.no_makefile) {
      match cs.sw_type {
        SwIgnore => ()
        SwFlag | SwFlagOff =>
          if !is_short_option(cs.c) && short_not_default(cs) {
            append_opt_prefix(sb, cs)
          }
        SwPosInt =>
          match arg_job_slots.val {
            Some(slots) => {
              append_opt_prefix(sb, cs)
              if slots != 0U {
                if !is_short_option(cs.c) {
                  sb.write_char('=')
                }
                sb.write_string(slots.to_string())
              }
            }
            None => ()
          }
        SwFloat =>
          if max_load_average.val != -1.0 {
            append_opt_prefix(sb, cs)
            if !is_short_option(cs.c) {
              sb.write_char('=')
            }
            sb.write_string(format_load_double(max_load_average.val))
          }
        SwString =>
          match get_string_switch(cs.c) {
            Some(p) => {
              append_opt_prefix(sb, cs)
              if !is_short_option(cs.c) {
                sb.write_char('=')
              }
              sb.write_string(p)
            }
            None => ()
          }
        SwFilename | SwStrList =>
          if cs.c == OPT_WARN {
            sb.write_string(encode_warn_flag())
          } else {
            match get_strlist_ref(cs.c) {
              Some(sl_ref) =>
                match sl_ref.val {
                  Some(arr) =>
                    for item in arr {
                      append_opt_prefix(sb, cs)
                      if !is_short_option(cs.c) {
                        sb.write_char('=')
                      }
                      sb.write_string(item)
                    }
                  None => ()
                }
              None => ()
            }
          }
      }
    }
  }

  let mut flags_str = sb.to_string()
  if flags_str == "-" {
    flags_str = ""
  }

  // Define MFLAGS before appending eval/overrides.
  let mflags_val = if flags_str.has_prefix("- ") {
    str_slice(flags_str, 2, flags_str.length())
  } else {
    flags_str
  }
  let _ = define_variable("MFLAGS", mflags_val, OEnv, true)

  let mf_sb = StringBuilder()
  mf_sb.write_string(flags_str)

  if eval_strings.val is Some(_) {
    mf_sb.write_string(" $(-*-eval-flags-*-)")
  }

  let ovr_ref = if posix_pedantic.val {
    "-*-command-variables-*-"
  } else {
    "MAKEOVERRIDES"
  }
  match lookup_variable(ovr_ref) {
    Some(ov) =>
      if ov.value.length() > 0 {
        mf_sb.write_string(" -- $(\{ovr_ref})")
      }
    None => ()
  }

  let full = mf_sb.to_string()
  let final_mf = if full.length() > 0 && full[0] == '-' {
    str_slice(full, 1, full.length())
  } else {
    full
  }

  let v = define_variable(
    MAKEFLAGS_NAME,
    final_mf,
    if env_overrides.val {
      OEnvOverride
    } else {
      OFile
    },
    true,
  )
  v.special = true
  v
}

///|
/// Build re-exec argv when makefiles were remade (mirrors main.c:2573-2684).
fn build_reexec_args(orig_args : Array[String]) -> Array[String] {
  let mfs = match makefiles_opt.val {
    None => return orig_args
    Some(a) => a
  }
  let switches = get_switches()
  let short_map = build_short_opt_map(switches)
  let long_opts = build_long_options(switches)
  let res : Array[String] = []
  let mut mfidx = 0
  let mut i = 0
  let n = orig_args.length()
  while i < n {
    let a = orig_args[i]
    if a == "--" {
      // Stop parsing options at "--"; copy "--" and all remaining operands verbatim.
      while i < n {
        res.push(orig_args[i])
        i += 1
      }
      break
    }
    if a.length() <= 1 || a[0] != '-' || mfidx >= mfs.length() {
      res.push(a)
      i += 1
      continue
    }
    let mf = mfs[mfidx]
    if a[1] == '-' {
      // Long option.
      let eq = str_index_char(a, 2, '='.to_int())
      let opt_name = if eq >= 0 {
        str_slice(a, 2, eq)
      } else {
        str_slice(a, 2, a.length())
      }
      let mut is_file_opt = a == "--file" ||
        a == "--makefile" ||
        a.has_prefix("--file=") ||
        a.has_prefix("--makefile=")
      let mut takes_req_arg = false
      if !is_file_opt {
        let mut match_count = 0
        let mut matched_opt : LongOpt? = None
        for lo in long_opts {
          if lo.name == opt_name {
            matched_opt = Some(lo)
            match_count = 1
            break
          } else if lo.name.has_prefix(opt_name) {
            matched_opt = Some(lo)
            match_count += 1
          }
        }
        if match_count == 1 {
          match matched_opt {
            Some(lo) =>
              if lo.val == 'f'.to_int() {
                is_file_opt = true
              } else if eq < 0 && lo.has_arg is ReqArg {
                takes_req_arg = true
              }
            None => ()
          }
        }
      }
      if is_file_opt {
        i += if eq >= 0 { 1 } else { 2 }
        if mfidx == stdin_offset.val {
          res.push("--temp-stdin=" + mf)
        } else {
          res.push("-f" + mf)
        }
        mfidx += 1
      } else {
        res.push(a)
        if takes_req_arg && i + 1 < n {
          res.push(orig_args[i + 1])
          i += 2
        } else {
          i += 1
        }
      }
      continue
    }
    // Short option cluster: walk character by character using short_map so attached
    // arguments of other options (e.g. -C/tmp/from_dir) are never scanned for 'f'.
    let alen = a.length()
    let mut j = 1
    let mut handled = false
    while j < alen {
      let ch = a[j].to_int()
      if ch == 'f'.to_int() {
        let at_end = j + 1 == alen
        if mfidx == stdin_offset.val {
          if j > 1 {
            res.push(str_slice(a, 0, j))
          }
          res.push("--temp-stdin=" + mf)
          i += if at_end { 2 } else { 1 }
        } else if at_end {
          res.push(a)
          res.push(mf)
          i += 2
        } else {
          res.push(str_slice(a, 0, j + 1) + mf)
          i += 1
        }
        mfidx += 1
        handled = true
        break
      }
      match short_map.get(ch) {
        Some(ReqArg) => {
          res.push(a)
          if j + 1 == alen && i + 1 < n {
            res.push(orig_args[i + 1])
            i += 2
          } else {
            i += 1
          }
          handled = true
          break
        }
        Some(OptArg) => {
          if j + 1 < alen {
            res.push(a)
            i += 1
            handled = true
            break
          }
          j += 1
        }
        Some(NoArg) | None => j += 1
      }
    }
    if !handled {
      res.push(a)
      i += 1
    }
  }
  res
}

///|
/// Reset all global engine state (for unit tests and clean startup).
pub async fn reset_globals() -> Unit {
  reset_os_globals()
  reset_misc_globals()
  reset_output_globals()
  warn_init()
  reset_dir_globals()
  reset_expand_globals()
  reset_function_globals()
  reset_variable_globals()
  reset_file_globals()
  reset_commands_globals()
  reset_rule_globals()
  reset_vpath_globals()
  reset_read_globals()
  reset_shuffle_globals()
  reset_job_globals()
  reset_remake_globals()
  reset_main_globals()
  reset_makeflags_hook.val = Some(reset_makeflags)
  default_file.val = Some(enter_file(".DEFAULT"))
  suffix_file.val = Some(enter_file(".SUFFIXES"))
  default_goal_var.val = Some(
    define_variable(".DEFAULT_GOAL", "", OFile, false),
  )
}

///|
/// Initialize default GNU Make suffixes, built-in variables, and include path
/// (mirrors main.c before read_all_makefiles).
pub async fn init_default_database(include_dirs~ : Array[String] = []) -> Unit {
  set_default_suffixes()
  define_default_variables()
  construct_include_path(include_dirs)
}

///|
/// Finalize the file, rule, and VPATH databases after reading makefiles
/// (mirrors main.c lines 2253-2280).
pub async fn finalize_database() -> Unit {
  snap_deps()
  install_default_suffix_rules()
  convert_to_pattern()
  install_default_implicit_rules()
  snap_implicit_rules()
  build_vpath_lists()
}

///|
/// C: strcache_print_stats() in strcache.c (MoonBit uses native immutable Strings).
pub fn format_strcache_stats(prefix : String) -> String {
  "\n\{prefix} No strcache buffers\n"
}

///|
/// Dump the entire Make database in GNU Make's exact section order
/// (variables, directories, implicit rules, files, VPATH, strcache).
pub fn dump_database() -> String {
  let sb = StringBuilder()
  sb.write_string(format_variable_data_base())
  sb.write_string(format_dir_data_base())
  sb.write_string(format_rule_data_base())
  sb.write_string(format_file_data_base())
  sb.write_string(format_vpath_data_base())
  sb.write_string(format_strcache_stats("#"))
  sb.to_string()
}

///|
/// Core CLI entry point (port of main() in main.c).
/// Takes `argv0` and `cli_args` (excluding argv0 and `--mbt-argv0=`).
pub async fn run_make_main(argv0_in : String, cli_args : Array[String]) -> Unit {
  os_reset_cwd()
  reset_misc_globals()
  reset_output_globals()
  warn_init()
  reset_dir_globals()
  reset_expand_globals()
  reset_function_globals()
  // Initialize variable set without calling define_automatic_variables yet,
  // so host env vars (SHELL, MAKELEVEL, MAKEFILES) import cleanly first.
  reset_variable_globals(init_defaults=false)
  reset_makeflags_hook.val = Some(reset_makeflags)
  reset_file_globals()
  reset_commands_globals()
  reset_rule_globals()
  reset_vpath_globals()
  reset_read_globals()
  reset_shuffle_globals()
  reset_job_globals()
  reset_remake_globals()
  reset_main_globals()

  errdefer (if @async.is_being_cancelled() {
    @async.protect_from_cancel(async fn() {
      handling_fatal_signal.val = true
      temp_stdin_unlink()
      fatal_signal_cleanup_children()
      remove_intermediates(1)
      match output_context.val {
        Some(ctx) => {
          output_close(ctx)
          if !physical_equal(ctx, make_sync) {
            output_close(make_sync)
          }
          output_unset()
        }
        None => ()
      }
      output_close_stdio()
    })
  })
  with_job_runner(async fn() { run_make_main_inner(argv0_in, cli_args) })
}

///|
async fn resolve_moonrun_binary(env_map : Map[String, String]) -> String {
  match env_map.get("MOONRUN") {
    Some(p) => if p.length() > 0 { return p }
    None => ()
  }
  match resolve_program_in_path("moonrun", env_map) {
    Ok(p) => return p
    Err(_) => ()
  }
  match env_map.get("HOME") {
    Some(home) =>
      if home.length() > 0 {
        let cand = home + "/.moon/bin/moonrun"
        if os_can_execute(cand) {
          return cand
        }
      }
    None => ()
  }
  "moonrun"
}

///|
async fn run_make_main_inner(
  argv0_in : String,
  cli_args : Array[String],
) -> Unit {
  let mut argv0 = argv0_in
  let is_direct_wasm = argv0.has_suffix(".wasm")
  program.val = if argv0.length() == 0 {
    "make"
  } else {
    let base = extract_basename(argv0)
    if is_direct_wasm && base.has_suffix(".wasm") && base.length() > 5 {
      base[:base.length() - 5].to_owned()
    } else {
      base
    }
  }

  let mut current_directory = os_get_cwd()
  directory_before_chdir.val = Some(current_directory)

  // Initialize special variables (main.c:1448-1497).
  init_special_variables()
  let _ = define_variable(".SHELLFLAGS", "-c", ODefault, false)
  let _ = define_variable(".LOADED", "", ODefault, false)
  let features = "target-specific order-only second-expansion else-if shortest-stem undefine oneshell nocomment grouped-target extra-prereqs notintermediate shell-export check-symlink output-sync archives"
  let _ = define_variable(".FEATURES", features, ODefault, false)

  // Import host environment variables (main.c:1513-1572).
  let mut restarts : UInt32 = 0U
  let host_env = os_get_env_vars()
  for k, val in host_env {
    if k.length() == 0 {
      continue
    }
    let mut exp_mode : VariableExport = VExport
    let mut v_val = val
    if k == "MAKE_RESTARTS" {
      let mut s = val
      if s.length() > 0 && s[0] == '-' {
        stdio_traced.val = true
        s = str_slice(s, 1, s.length())
      }
      let (r, _) = make_toui(s)
      restarts = r
      exp_mode = VNoExport
      v_val = s
    }
    let v = define_variable_global(k, v_val, OEnv, true, None)
    if k == "SHELL" {
      exp_mode = VNoExport
      shell_var_value.val = Some(val)
    }
    v.export_mode = exp_mode
  }

  // Decode GNUMAKEFLAGS and MAKEFLAGS from environment (main.c:1583-1595).
  if lookup_variable(GNUMAKEFLAGS_NAME) is Some(_) {
    decode_env_switches(GNUMAKEFLAGS_NAME, OCommand)
    let _ = define_variable(GNUMAKEFLAGS_NAME, "", OEnv, false)
  }
  decode_env_switches(MAKEFLAGS_NAME, OCommand)

  // In output sync mode, collect output generated while parsing makefiles (main.c:1606-1608).
  let mut syncing = output_sync.val == OUTPUT_SYNC_LINE ||
    output_sync.val == OUTPUT_SYNC_TARGET
  make_sync.syncout = syncing
  output_set(make_sync)

  // Parse CLI arguments (main.c:1611-1620).
  let env_slots = arg_job_slots.val
  arg_job_slots.val = None

  let full_argv : Array[String] = Array(capacity=cli_args.length() + 1)
  full_argv.push(argv0)
  for a in cli_args {
    full_argv.push(a)
  }
  decode_switches(full_argv, OCommand)
  let argv_slots = arg_job_slots.val
  if arg_job_slots.val is None {
    arg_job_slots.val = env_slots
  }

  if print_usage_flag.val {
    print_usage(false)
  }
  if print_version_flag.val {
    print_version()
    die(MAKE_SUCCESS)
  }

  // Handle --shuffle mode (main.c:1640-1653).
  match shuffle_mode_opt.val {
    Some(sm) => {
      shuffle_set_mode(sm)
      shuffle_mode_opt.val = shuffle_get_mode()
    }
    None => ()
  }

  // Set MAKE_TERMOUT / MAKE_TERMERR if stdout/stderr is a TTY (main.c:1656-1671).
  if lookup_variable("MAKE_TERMOUT") is None {
    match os_isatty_name(1) {
      Some(tty) => {
        let v = define_variable("MAKE_TERMOUT", tty, ODefault, false)
        v.export_mode = VExport
      }
      None => ()
    }
  }
  if lookup_variable("MAKE_TERMERR") is None {
    match os_isatty_name(2) {
      Some(tty) => {
        let v = define_variable("MAKE_TERMERR", tty, ODefault, false)
        v.export_mode = VExport
      }
      None => ()
    }
  }

  // Update make_sync after CLI switches (main.c:1674-1681).
  syncing = output_sync.val == OUTPUT_SYNC_LINE ||
    output_sync.val == OUTPUT_SYNC_TARGET
  if make_sync.syncout && !syncing {
    output_close(make_sync)
  }
  make_sync.syncout = syncing
  output_set(make_sync)

  // Figure out MAKELEVEL (main.c:1684-1690).
  match lookup_variable(MAKELEVEL_NAME) {
    Some(v) =>
      if v.value.length() > 0 && v.value[0] != '-' {
        let (lvl, _) = make_toui(v.value)
        makelevel.val = lvl
      } else {
        makelevel.val = 0U
      }
    None => makelevel.val = 0U
  }

  // Set always_make_flag if -B was given and we haven't restarted yet.
  always_make_flag.val = always_make_set.val && restarts == 0U

  // -R implies -r.
  if no_builtin_variables_flag.val {
    no_builtin_rules_flag.val = true
  }

  if isdb(DB_BASIC) {
    print_version()
  }

  // Make relative argv0 with '/' absolute against starting cwd (main.c:1747-1755).
  if current_directory.length() > 0 &&
    argv0.length() > 0 &&
    argv0[0] != '/' &&
    str_index_char(argv0, 0, '/'.to_int()) >= 0 {
    argv0 = current_directory + "/" + argv0
  }

  starting_directory.val = Some(current_directory)

  // Process -C directories (logical cwd, main.c:1762-1814).
  match directories.val {
    Some(dirs) =>
      if dirs.length() > 0 {
        has_chdir_directories.val = true
        for dir in dirs {
          os_chdir_logical(dir) catch {
            err => pfatal_with_name(dir, os_error_message(err))
          }
        }
        current_directory = os_get_cwd()
        starting_directory.val = Some(current_directory)
      }
    None => ()
  }

  let _ = define_variable("CURDIR", current_directory, OFile, false)

  // Construct include path after -C (main.c:1820).
  let idirs = match include_dirs_opt.val {
    Some(a) => a
    None => []
  }
  construct_include_path(idirs)

  // Validate jobserver_auth if passed from an external parent make (main.c:1827-1851).
  // Cross-process jobserver is not supported; follow GNU's unavailable-jobserver paths.
  match jobserver_auth.val {
    Some(auth) => {
      if !auth.has_prefix("fifo:") && !is_valid_jobserver_pipe_auth(auth) {
        error(None, "invalid --jobserver-auth string '\{auth}'")
      }
      match argv_slots {
        None => {
          error(
            None,
            "warning: jobserver unavailable: using -j1 (add '+' to parent make rule)",
          )
          arg_job_slots.val = Some(1U)
        }
        Some(slots) =>
          if restarts == 0U && slots != 1U {
            error(
              None,
              "warning: -j\{slots} forced in submake: resetting jobserver mode",
            )
          }
      }
      jobserver_auth.val = None
    }
    None => ()
  }

  // Define MAKE_COMMAND and MAKE (main.c:1864-1866).
  // When invoked directly via `moonx` / `moonrun <path.wasm>` without a shell wrapper,
  // expose `moonrun --no-stack-trace <path.wasm> --` as MAKE_COMMAND so recursive $(MAKE) works.
  let make_command_val = if is_direct_wasm {
    let mr = resolve_moonrun_binary(host_env)
    "\{mr} --no-stack-trace \{argv0} --"
  } else {
    argv0
  }
  let _ = define_variable("MAKE_COMMAND", make_command_val, ODefault, false)
  let _ = define_variable("MAKE", "$(MAKE_COMMAND)", ODefault, true)

  // Set up -*-command-variables-*- and MAKEOVERRIDES (main.c:1868-1918).
  if command_variables.val.length() > 0 {
    let sb = StringBuilder()
    // C prepends to command_variables linked list, so iterate in reverse order.
    let ncv = command_variables.val.length()
    for idx = ncv - 1; idx >= 0; idx = idx - 1 {
      let v = command_variables.val[idx]
      if idx < ncv - 1 {
        sb.write_char(' ')
      }
      sb.write_string(quote_for_env(v.name))
      if !v.recursive {
        sb.write_char(':')
      }
      sb.write_char('=')
      sb.write_string(quote_for_env(v.value))
    }
    let _ = define_variable(
      "-*-command-variables-*-",
      sb.to_string(),
      OAutomatic,
      false,
    )
    let _ = define_variable(
      "MAKEOVERRIDES",
      "${-*-command-variables-*-}",
      ODefault,
      true,
    )
  }

  // Read any `-f -` stdin makefiles into a temp file (main.c:1922-1974).
  match makefiles_opt.val {
    Some(mfs) =>
      for i = 0; i < mfs.length(); i = i + 1 {
        if mfs[i] == "-" {
          if stdin_offset.val >= 0 {
            fatal(None, "Makefile from standard input specified twice")
          }
          let stdin_bytes = os_read_stdin_bytes() catch {
            err => {
              fatal(
                None,
                "cannot read makefile from stdin: \{os_error_message(err)}",
              )
              Bytes::make(0, b'\x00')
            }
          }
          let tmp_name = os_create_temp_stdin_file(stdin_bytes)
          mfs[i] = tmp_name
          stdin_offset.val = i
        }
      }
    None => ()
  }

  if stdin_offset.val >= 0 {
    match makefiles_opt.val {
      Some(mfs) => {
        let f = enter_file(mfs[stdin_offset.val])
        f.updated = true
        f.update_status = UsSuccess
        f.command_state = CsFinished
        f.intermediate = false
        f.dontcare = false
        let mt = f_mtime(f, false)
        f.last_mtime = mt
        f.mtime_before_update = mt
      }
      None => ()
    }
  }

  // Default suffixes, automatic vars, MAKEFLAGS, default vars (main.c:2019-2033).
  set_default_suffixes()
  define_automatic_variables()
  define_makeflags(false).export_mode = VExport
  define_default_variables()
  default_file.val = Some(enter_file(".DEFAULT"))
  default_goal_var.val = Some(
    define_variable(".DEFAULT_GOAL", "", OFile, false),
  )

  // Evaluate --eval strings (main.c:2038-2064).
  match eval_strings.val {
    Some(evs) => {
      let sb = StringBuilder()
      for i = 0; i < evs.length(); i = i + 1 {
        eval_buffer(evs[i], None)
        if i > 0 {
          sb.write_char(' ')
        }
        sb.write_string("--eval=")
        sb.write_string(quote_for_env(evs[i]))
      }
      let _ = define_variable(
        "-*-eval-flags-*-",
        sb.to_string(),
        OAutomatic,
        false,
      )
    }
    None => ()
  }

  // Read all makefiles (main.c:2066-2116).
  let old_arg_job_slots = arg_job_slots.val
  old_builtin_rules_flag.val = no_builtin_rules_flag.val
  old_builtin_variables_flag.val = no_builtin_variables_flag.val

  let mf_list = match makefiles_opt.val {
    Some(a) => a
    None => []
  }
  let mut read_mfs = read_all_makefiles(mf_list)

  arg_job_slots.val = None
  decode_env_switches(GNUMAKEFLAGS_NAME, OEnv)
  let _ = define_variable(GNUMAKEFLAGS_NAME, "", OOverride, false)
  decode_env_switches(MAKEFLAGS_NAME, OEnv)

  if arg_job_slots.val is None || argv_slots is Some(_) {
    arg_job_slots.val = old_arg_job_slots
  }

  // Update make_sync after makefile MAKEFLAGS (main.c:2106-2113).
  syncing = output_sync.val == OUTPUT_SYNC_LINE ||
    output_sync.val == OUTPUT_SYNC_TARGET
  if make_sync.syncout && !syncing {
    output_close(make_sync)
  }
  make_sync.syncout = syncing
  output_set(make_sync)

  disable_builtins()

  // Final job slots configuration (main.c:2162-2167).
  // job_slots = 0 for unlimited (-j), 1 for serial, >1 for bounded parallelism.
  job_slots.val = match arg_job_slots.val {
    None => 1U
    Some(s) => s
  }

  // Validate --jobserver-style only when parallel jobs are enabled (main.c:2191).
  if job_slots.val != 1U {
    match jobserver_style.val {
      Some(style) =>
        if style != "fifo" && style != "pipe" {
          fatal(None, "unknown jobserver auth style '\{style}'")
        }
      None => ()
    }
  }

  // Validate --sync-mutex (posixos.c:683-687).
  match sync_mutex.val {
    Some(mutex) =>
      if !mutex.has_prefix("fnm:") {
        error(None, "invalid --sync-mutex string '\{mutex}'")
        sync_mutex.val = None
        if syncing {
          output_unset()
          output_close(make_sync)
          syncing = false
        }
      }
    None => ()
  }

  // Disable output-sync for non-parallel builds (main.c:2207-2213).
  if syncing && job_slots.val == 1U {
    output_unset()
    output_close(make_sync)
    syncing = false
    output_sync.val = OUTPUT_SYNC_NONE
  }

  // Re-define MAKEFLAGS and MFLAGS after reading makefiles (main.c:2248).
  let _ = define_makeflags(false)

  // Finalize database (main.c:2253-2280).
  finalize_database()

  // Mark -o files as very old (main.c:2286-2297).
  match old_files.val {
    Some(ofs) =>
      for nm in ofs {
        let f = enter_file(nm)
        f.last_mtime = OLD_MTIME
        f.mtime_before_update = OLD_MTIME
        f.updated = true
        f.update_status = UsSuccess
        f.command_state = CsFinished
      }
    None => ()
  }

  if print_targets_flag.val {
    print_targets()
    die(MAKE_SUCCESS)
  }

  // Mark -W files as NEW_MTIME if not restarted (main.c:2307-2315).
  if restarts == 0U {
    match new_files.val {
      Some(nfs) =>
        for nm in nfs {
          let f = enter_file(nm)
          f.last_mtime = NEW_MTIME
          f.mtime_before_update = NEW_MTIME
        }
      None => ()
    }
  }

  // Dump any output collected while parsing makefiles (main.c:2322-2323).
  output_unset()
  output_close(make_sync)

  match shuffle_mode_opt.val {
    Some(sm) =>
      if isdb(DB_BASIC) {
        db_print(DB_BASIC, "Enabled shuffle mode: \{sm}\n")
      }
    None => ()
  }

  let mut makefile_status = MAKE_SUCCESS

  // Phase 1: Remake makefiles and re-exec if any changed (main.c:2328-2793).
  if read_mfs is Some(_) {
    if isdb(DB_BASIC) {
      db_print(DB_BASIC, "Updating makefiles....\n")
    }

    // Reverse read_mfs so we update in the order they were read.
    let mut rev : GoalDep? = None
    let mut cur = read_mfs
    while cur is Some(node) {
      let nxt = node.next
      node.next = rev
      rev = Some(node)
      cur = nxt
    }
    read_mfs = rev

    // Filter out phony / no-dep double-colon makefiles that would loop; record mtimes.
    let makefile_mtimes : Array[UInt64] = []
    let mut skipped_makefiles : GoalDep? = None
    let mut any_failed = false
    let mut last : GoalDep? = None
    let mut dcur = read_mfs
    while dcur is Some(d) {
      let mut skip = false
      let f0 = d.file.unwrap()
      if f0.phony {
        skip = true
      } else {
        let mut dc = f0.double_colon
        while dc is Some(dcf) {
          if dcf.deps is None && dcf.cmds is Some(_) {
            skip = true
            break
          }
          dc = dcf.prev
        }
      }
      if !skip {
        makefile_mtimes.push(file_mtime_no_search(f0))
        last = Some(d)
        dcur = d.next
      } else {
        if isdb(DB_VERBOSE) {
          db_print(
            DB_VERBOSE,
            "Makefile '\{f0.name}' might loop; not remaking it.\n",
          )
        }
        let nxt = d.next
        match last {
          Some(l) => l.next = nxt
          None => read_mfs = nxt
        }
        if d.error is Some(_) && (d.flags & RM_DONTCARE) == 0 {
          d.next = skipped_makefiles
          skipped_makefiles = Some(d)
          any_failed = true
        }
        dcur = nxt
      }
    }

    let _ = define_makeflags(true)

    let orig_db = db_level.val
    if !isdb(DB_MAKEFILES) {
      db_level.val = DB_NONE
    }
    rebuilding_makefiles.val = true
    let mut status = update_goal_chain(read_mfs)
    rebuilding_makefiles.val = false
    db_level.val = orig_db

    // Report errors for skipped makefiles.
    let mut sk = skipped_makefiles
    while sk is Some(sd) {
      match sd.error {
        Some(emsg) => error(sd.floc, "\{goaldep_name(sd)}: \{emsg}")
        None => ()
      }
      sk = sd.next
    }

    if any_failed && status == UsSuccess {
      status = UsNone
    }

    let mut do_reexec = false
    match status {
      UsQuestion | UsNone => ()
      UsSuccess => do_reexec = true
      UsFailed => {
        let mut any_remade = false
        let mut idx = 0
        let mut d = read_mfs
        while d is Some(node) {
          let df = node.file.unwrap()
          let old_mt = if idx < makefile_mtimes.length() {
            makefile_mtimes[idx]
          } else {
            UNKNOWN_MTIME
          }
          if df.updated {
            if df.update_status == UsSuccess {
              if file_mtime_no_search(df) != old_mt {
                any_remade = true
              }
            } else if (node.flags & RM_DONTCARE) == 0 {
              error(node.floc, "failed to remake makefile '\{df.name}'")
              let mt = file_mtime_no_search(df)
              if mt != NONEXISTENT_MTIME && mt != old_mt {
                any_remade = true
              }
              makefile_status = MAKE_FAILURE
              any_failed = true
            }
          } else if (node.flags & RM_DONTCARE) == 0 {
            let dnm = goaldep_name(node)
            if (node.flags & RM_INCLUDED) != 0 {
              error(node.floc, "included makefile '\{dnm}' was not found")
            } else {
              error(None, "makefile '\{dnm}' was not found")
              any_failed = true
            }
          }
          idx += 1
          d = node.next
        }
        if any_remade {
          do_reexec = true
        }
      }
    }

    if do_reexec {
      while job_slots_used.val > 0U {
        reap_children(true, false)
      }
      remove_intermediates(0)
      if print_data_base_flag.val {
        print_data_base()
      }
      let nargv = build_reexec_args(cli_args)
      restarts += 1U
      if isdb(DB_BASIC) {
        let sb = StringBuilder()
        sb.write_string("Re-executing[\{restarts}]: \{argv0}")
        for a in nargv {
          sb.write_char(' ')
          sb.write_string(a)
        }
        sb.write_char('\n')
        db_print(DB_BASIC, sb.to_string())
      }

      // Build re-exec environment from original host env + MAKELEVEL + MAKE_RESTARTS.
      let reexec_env : Map[String, String] = Map([])
      for k, v in host_env {
        reexec_env[k] = v
      }
      if reexec_env.contains(MAKELEVEL_NAME) {
        reexec_env[MAKELEVEL_NAME] = "\{makelevel.val}"
      }
      let trace_pfx = if stdio_traced.val { "-" } else { "" }
      reexec_env["MAKE_RESTARTS"] = "\{trace_pfx}\{restarts}"

      let reexec_cwd = directory_before_chdir.val.unwrap_or(os_get_cwd())
      let (reexec_prog, reexec_argv) = if is_direct_wasm {
        let mr = resolve_moonrun_binary(reexec_env)
        let args : Array[String] = ["--no-stack-trace", argv0, "--"]
        for a in nargv {
          args.push(a)
        }
        (mr, args)
      } else {
        (argv0, nargv)
      }
      let code = os_run_process_inherit(
        reexec_prog,
        reexec_argv,
        reexec_env,
        cwd=reexec_cwd,
      ) catch {
        err => {
          error(None, "\{reexec_prog}: \{os_error_message(err)}")
          temp_stdin_unlink()
          dying.val = true
          raise MakeExit(127)
        }
      }
      // Do NOT print Leaving directory here: the re-exec'd process handles it!
      dying.val = true
      let exit_code = if code < 0 { 128 - code } else { code }
      raise MakeExit(exit_code)
    }

    if any_failed {
      die(MAKE_FAILURE)
    }
  }

  // Phase 2: Build goal targets (main.c:2796-2908).
  let _ = define_makeflags(false)
  always_make_flag.val = always_make_set.val

  if restarts > 0U {
    match new_files.val {
      Some(nfs) =>
        for nm in nfs {
          let f = enter_file(nm)
          f.last_mtime = NEW_MTIME
          f.mtime_before_update = NEW_MTIME
        }
      None => ()
    }
  }

  temp_stdin_unlink()

  // If no command-line goals, use .DEFAULT_GOAL.
  if goals_head.val is None {
    match default_goal_var.val {
      Some(dgv) => {
        let p = if dgv.recursive {
          allocated_expand_string(dgv.value)
        } else {
          dgv.value
        }
        if p.length() > 0 {
          let f_opt : File? = match lookup_file(p) {
            Some(f) => Some(f)
            None => {
              let (ns, _) = parse_file_seq_ns(p, 0, MAP_NUL, None, PARSEFS_NONE)
              match ns {
                None => None
                Some(first) => {
                  if first.next is Some(_) {
                    fatal(None, ".DEFAULT_GOAL contains more than one target")
                  }
                  Some(enter_file(first.name))
                }
              }
            }
          }
          match f_opt {
            Some(f) => {
              let g = GoalDep::new()
              g.file = Some(f)
              goals_head.val = Some(g)
              goals_tail.val = Some(g)
            }
            None => ()
          }
        }
      }
      None => ()
    }
  }

  if goals_head.val is None {
    let has_mf = match lookup_variable("MAKEFILE_LIST") {
      Some(v) => v.value.length() > 0
      None => false
    }
    if has_mf {
      fatal(None, "No targets")
    }
    fatal(None, "No targets specified and no makefile found")
  }

  shuffle_goaldeps_recursive(goals_head.val)

  if isdb(DB_BASIC) {
    db_print(DB_BASIC, "Updating goal targets....\n")
  }

  match update_goal_chain(goals_head.val) {
    UsNone | UsSuccess => ()
    UsQuestion => makefile_status = MAKE_TROUBLE
    UsFailed => makefile_status = MAKE_FAILURE
  }

  if clock_skew_detected.val {
    error(None, "warning: clock skew detected: your build may be incomplete")
  }

  die(makefile_status)
}

///|
/// Top-level entry point called by cmd/make/main.mbt.
pub async fn run_main() -> Unit {
  try {
    let raw_args = os_args()
    let mut argv0 = if raw_args.length() > 0 { raw_args[0] } else { "make" }
    let cli_args : Array[String] = []
    if raw_args.length() > 1 && raw_args[1].has_prefix("--mbt-argv0=") {
      argv0 = raw_args[1][12:].to_owned()
      for i = 2; i < raw_args.length(); i = i + 1 {
        cli_args.push(raw_args[i])
      }
    } else {
      for i = 1; i < raw_args.length(); i = i + 1 {
        cli_args.push(raw_args[i])
      }
    }
    run_make_main(argv0, cli_args)
  } catch {
    MakeExit(code) => os_exit(code)
    err =>
      if os_is_broken_pipe(err) {
        // Match POSIX default SIGPIPE termination: clean up temp stdin and exit
        // quietly without emitting an internal error or status 2.
        temp_stdin_unlink()
        os_exit(141)
      } else {
        os_write_stderr(
          "\{program.val}: *** \{os_error_message(err)}.  Stop.\n",
        ) catch {
          _ => ()
        }
        main_die_cleanup(MAKE_FAILURE) catch {
          _ => ()
        }
        os_exit(MAKE_FAILURE)
      }
  }
}
