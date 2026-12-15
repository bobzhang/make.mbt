// Recipe execution and parallel/serial job management (port of job.c / job.h).

///|
/// Number of recipe commands started so far (commands_started in job.c).
pub let commands_started : Ref[UInt32] = { val: 0U, }

///|
/// Number of job slots (-j); 0 means unlimited, 1 means serial.
pub let job_slots : Ref[UInt32] = { val: 1U, }

///|
/// Number of job slots currently in use (job_slots_used in job.c).
pub let job_slots_used : Ref[UInt32] = { val: 0U, }

///|
/// Jobs started in the current second (for -l load estimation).
let job_counter : Ref[UInt32] = { val: 0U, }

///|
let last_load_sec : Ref[Double] = { val: 0.0, }

///|
let last_load_now : Ref[UInt64] = { val: 0UL, }

///|
let good_stdin_used : Ref[Bool] = { val: false, }

///|
let waiting_printed : Ref[Bool] = { val: false, }

///|
let next_child_id : Ref[Int32] = { val: 1, }

///|
/// Chain of live running children (children in job.c).
let children_head : Ref[Child?] = { val: None, }

///|
/// Chain of jobs waiting for load average to drop (waiting_jobs in job.c).
let waiting_jobs : Ref[Child?] = { val: None, }

///|
/// Active async TaskGroup and completion queue for spawning background jobs.
let job_task_group : Ref[@async.TaskGroup?] = { val: None, }

///|
let completion_queue : Ref[@aqueue.Queue[SpawnedResult]?] = { val: None, }

///|
/// Reset job module globals.
pub fn reset_job_globals() -> Unit {
  commands_started.val = 0U
  job_slots.val = 1U
  job_slots_used.val = 0U
  job_counter.val = 0U
  last_load_sec.val = 0.0
  last_load_now.val = 0UL
  good_stdin_used.val = false
  waiting_printed.val = false
  next_child_id.val = 1
  children_head.val = None
  waiting_jobs.val = None
  job_task_group.val = None
  completion_queue.val = None
}

///|
/// C: struct child in job.h
priv struct Child {
  id : Int32
  mut next : Child?
  file : File
  mut environment : Map[String, String]?
  command_lines : Array[String]
  mut command_line : Int32
  mut command_ptr : String?
  mut pid : Int32
  mut proc_handle : JobProcessHandle?
  mut noerror : Bool
  mut good_stdin : Bool
  mut deleted : Bool
  mut recursive : Bool
  mut jobslot : Bool
  dontcare : Bool
  output : Output
}

///|
/// Unix shell metacharacters (sh_chars in job.c).
fn is_job_sh_char(c : Int32) -> Bool {
  match c {
    0x23
    // '#'
    | 0x3b
    // ';'
    | 0x22
    // '"'
    | 0x2a
    // '*'
    | 0x3f
    // '?'
    | 0x5b
    // '['
    | 0x5d
    // ']'
    | 0x26
    // '&'
    | 0x7c
    // '|'
    | 0x3c
    // '<'
    | 0x3e
    // '>'
    | 0x28
    // '('
    | 0x29
    // ')'
    | 0x7b
    // '{'
    | 0x7d
    // '}'
    | 0x24
    // '$'
    | 0x60
    // '`'
    | 0x5e
    // '^'
    | 0x7e
    // '~'
    | 0x21 => true // '!'
    _ => false
  }
}

///|
/// Unix shell builtins (sh_cmds in job.c).
fn is_job_sh_cmd(word : String) -> Bool {
  match word {
    "."
    | ":"
    | "alias"
    | "bg"
    | "break"
    | "case"
    | "cd"
    | "command"
    | "continue"
    | "eval"
    | "exec"
    | "exit"
    | "export"
    | "fc"
    | "fg"
    | "for"
    | "getopts"
    | "hash"
    | "if"
    | "jobs"
    | "login"
    | "logout"
    | "read"
    | "readonly"
    | "return"
    | "set"
    | "shift"
    | "test"
    | "times"
    | "trap"
    | "type"
    | "ulimit"
    | "umask"
    | "unalias"
    | "unset"
    | "wait"
    | "while" => true
    _ => false
  }
}

///|
/// C: is_bourne_compatible_shell() in job.c
pub fn is_bourne_compatible_shell(path : String) -> Bool {
  let len = path.length()
  let mut start = len
  while start > 0 && !is_dirsep(path[start - 1].to_int()) {
    start -= 1
  }
  let base = str_slice(path, start, len)
  match base {
    "sh" | "bash" | "dash" | "ksh" | "rksh" | "zsh" | "ash" => true
    _ => false
  }
}

///|
/// C: child_error() in job.c
async fn child_error(
  child : Child,
  exit_code : Int32,
  exit_sig : Int32,
  coredump : Bool,
  ignored : Bool,
) -> Unit {
  if ignored && run_silent.val {
    return
  }
  let pre = if ignored { "" } else { "*** " }
  let post = if ignored { " (ignored)" } else { "" }
  let dump = if exit_sig != 0 && coredump { " (core dumped)" } else { "" }

  let f = child.file
  let nm = match f.cmds {
    Some(c) =>
      match c.fileinfo.filenm {
        None => "<builtin>"
        Some(fnm) => "\{fnm}:\{c.fileinfo.lineno + c.fileinfo.offset}"
      }
    None => "<builtin>"
  }

  let smode = match shuffle_get_mode() {
    Some(m) => " shuffle=\{m}"
    None => ""
  }

  output_set(child.output)
  show_goal_error()

  if exit_sig == 0 {
    error(None, "\{pre}[\{nm}: \{f.name}] Error \{exit_code}\{post}\{smode}")
  } else {
    let s = strsignal_name(exit_sig)
    error(None, "\{pre}[\{nm}: \{f.name}] \{s}\{dump}\{post}\{smode}")
  }
  output_unset()
}

///|
/// Strip interior [@+-] prefix chars from each logical line in .ONESHELL mode
/// when using a Bourne-compatible shell (job.c lines 3249-3280).
fn strip_oneshell_prefixes(line : String) -> String {
  let sb = StringBuilder(capacity=line.length())
  let len = line.length()
  let mut i = 0
  while i < len {
    // Skip leading blanks and [@+-] on each logical line (not newlines).
    while i < len {
      let c = line[i].to_int()
      if is_blank(c) ||
        c == '-'.to_int() ||
        c == '@'.to_int() ||
        c == '+'.to_int() {
        i += 1
      } else {
        break
      }
    }
    let mut esc = false
    while i < len {
      let ch = line[i]
      sb.write_char(ch.to_int().unsafe_to_char())
      i += 1
      if ch == '\\' {
        esc = !esc
      } else {
        if ch == '\n' && !esc {
          break
        }
        esc = false
      }
    }
  }
  sb.to_string()
}

///|
/// C: construct_command_argv_internal() in job.c (POSIX/Unix path).
/// Returns (Some(argv), rest_idx, stripped_line) or (None, rest_idx, None) if empty.
/// When `has_restp` is true and a newline terminates the line, `rest_idx` is
/// the index of that `\n` in `line` (relative to `line`, before any leading blank skip).
/// `stripped_line` is Some(body) only when the .ONESHELL Bourne slow path actually
/// stripped interior recipe prefix characters [@+-].
pub fn construct_command_argv_internal(
  line : String,
  has_restp : Bool,
  shell_in : String?,
  shellflags_in : String?,
  ifs_in : String?,
  cmd_flags : Int32,
) -> (Array[String]?, Int32?, String?) {
  let len = line.length()
  let mut start = 0
  while start < len && is_blank(line[start].to_int()) {
    start += 1
  }
  if start >= len {
    return (None, None, None)
  }

  let shell = match shell_in {
    Some(s) => s
    None => default_shell.val
  }

  let mut use_slow = false
  if shell_in is Some(_) && shell != default_shell.val {
    use_slow = true
  }
  if !use_slow {
    match ifs_in {
      Some(ifs) =>
        for j = 0; j < ifs.length(); j = j + 1 {
          let c = ifs[j]
          if c != ' ' && c != '\t' && c != '\n' {
            use_slow = true
            break
          }
        }
      None => ()
    }
  }
  if !use_slow {
    match shellflags_in {
      Some(sf) => if sf != "-c" && sf != "-ec" { use_slow = true }
      None => ()
    }
  }

  // Fast path: try to tokenize directly without invoking /bin/sh.
  if !use_slow {
    let args : Array[String] = []
    let mut cur = StringBuilder()
    let mut instring : Int32 = 0
    let mut word_has_equals = false
    let mut seen_nonequals = false
    let mut last_argument_was_empty = false
    let mut rest_idx : Int32? = None
    let mut p = start

    while p < len {
      let c = line[p].to_int()
      if instring != 0 {
        if c == instring {
          instring = 0
          if cur.is_empty() {
            last_argument_was_empty = true
          }
        } else if c == '\\'.to_int() && p + 1 < len && line[p + 1] == '\n' {
          if instring == '"'.to_int() {
            p += 1
          } else {
            cur.write_char('\\')
            cur.write_char('\n')
            p += 1
          }
        } else if c == '\n'.to_int() && has_restp {
          rest_idx = Some(p)
          break
        } else if instring == '"'.to_int() &&
          (c == '\\'.to_int() || c == '$'.to_int() || c == '`'.to_int()) {
          use_slow = true
          break
        } else {
          cur.write_char(c.unsafe_to_char())
        }
      } else if is_job_sh_char(c) {
        use_slow = true
        break
      } else if one_shell.val && c == '\n'.to_int() {
        use_slow = true
        break
      } else if c == '='.to_int() {
        if !seen_nonequals {
          use_slow = true
          break
        }
        word_has_equals = true
        cur.write_char('=')
      } else if c == '\\'.to_int() {
        if p + 1 < len && line[p + 1] == '\n' {
          p += 1
          if cur.is_empty() {
            while p + 1 < len && is_blank(line[p + 1].to_int()) {
              p += 1
            }
          }
        } else if p + 1 < len {
          p += 1
          cur.write_char(line[p].to_int().unsafe_to_char())
        }
      } else if c == '\''.to_int() || c == '"'.to_int() {
        instring = c
      } else if c == '\n'.to_int() {
        if has_restp {
          rest_idx = Some(p)
          break
        } else {
          cur.write_char('\n')
        }
      } else if c == ' '.to_int() || c == '\t'.to_int() {
        args.push(cur.to_string())
        cur = StringBuilder()
        last_argument_was_empty = false
        seen_nonequals = seen_nonequals || !word_has_equals
        if word_has_equals && !seen_nonequals {
          use_slow = true
          break
        }
        word_has_equals = false
        if args.length() == 1 && is_job_sh_cmd(args[0]) {
          use_slow = true
          break
        }
        while p + 1 < len && is_blank(line[p + 1].to_int()) {
          p += 1
        }
      } else {
        cur.write_char(c.unsafe_to_char())
      }
      p += 1
    }

    if !use_slow {
      if instring != 0 {
        use_slow = true
      } else {
        if !cur.is_empty() || last_argument_was_empty {
          args.push(cur.to_string())
        }
        if args.length() == 1 && is_job_sh_cmd(args[0]) {
          use_slow = true
        } else if args.length() == 0 {
          return (None, rest_idx, None)
        } else {
          return (Some(args), rest_idx, None)
        }
      }
    }
  }

  // Slow path: invoke $(SHELL) $(.SHELLFLAGS) <line>
  let line_from_start = str_slice(line, start, len)
  if one_shell.val {
    let (body, stripped_line) = if is_bourne_compatible_shell(shell) {
      let b = strip_oneshell_prefixes(line_from_start)
      (b, Some(b))
    } else {
      (line_from_start, None)
    }
    let argv : Array[String] = [shell]
    match shellflags_in {
      None => argv.push("")
      Some(sf) => {
        let (sf_argv, _, _) = construct_command_argv_internal(
          sf,
          false,
          None,
          None,
          None,
          cmd_flags,
        )
        match sf_argv {
          Some(arr) =>
            for a in arr {
              argv.push(a)
            }
          None => ()
        }
      }
    }
    argv.push(body)
    return (Some(argv), None, stripped_line)
  }

  // Construct "$(SHELL) $(.SHELLFLAGS) <escaped_line>" and recursively parse.
  let sb = StringBuilder(
    capacity=shell.length() * 2 + line_from_start.length() * 2 + 16,
  )
  for j = 0; j < shell.length(); j = j + 1 {
    let ch = shell[j].to_int()
    if is_job_sh_char(ch) {
      sb.write_char('\\')
    }
    sb.write_char(ch.unsafe_to_char())
  }
  sb.write_char(' ')
  match shellflags_in {
    Some(sf) => {
      sb.write_string(sf)
      sb.write_char(' ')
    }
    None => ()
  }
  let mut rest_idx : Int32? = None
  let mut wrote_any = false
  let mut p = start
  while p < len {
    let c = line[p].to_int()
    if has_restp && c == '\n'.to_int() {
      rest_idx = Some(p)
      break
    } else if c == '\\'.to_int() && p + 1 < len && line[p + 1] == '\n' {
      sb.write_string("\\\\\n")
      wrote_any = true
      p += 2
      continue
    }
    if c == '\\'.to_int() ||
      c == '\''.to_int() ||
      c == '"'.to_int() ||
      is_space(c) ||
      is_job_sh_char(c) {
      sb.write_char('\\')
    }
    sb.write_char(c.unsafe_to_char())
    wrote_any = true
    p += 1
  }
  if !wrote_any {
    return (None, rest_idx, None)
  }
  let (res_argv, _, _) = construct_command_argv_internal(
    sb.to_string(),
    false,
    None,
    None,
    None,
    cmd_flags,
  )
  (res_argv, rest_idx, None)
}

///|
/// C: construct_command_argv() in job.c
pub async fn construct_command_argv(
  line : String,
  has_restp : Bool,
  file : File?,
  cmd_flags : Int32,
) -> (Array[String]?, Int32?, String?) {
  let tv = match file {
    Some(f) => Some(f.vars)
    None => None
  }
  let save_warn = warn_get(WtUndefinedVar)
  warn_set(WtUndefinedVar, WIgnore)
  let shell = allocated_expand_variable_for_file("SHELL", tv)
  let shellflags : String = match lookup_variable_for_file(".SHELLFLAGS", tv) {
    None => ""
    Some(v) =>
      if v.origin != ODefault {
        expand_string_for_file(v.value, tv)
      } else if posix_pedantic.val &&
        !ignore_errors_flag.val &&
        (cmd_flags & COMMANDS_NOERROR) == 0 {
        "-ec"
      } else {
        "-c"
      }
  }
  let ifs = allocated_expand_variable_for_file("IFS", tv)
  warn_set(WtUndefinedVar, save_warn)

  construct_command_argv_internal(
    line,
    has_restp,
    Some(shell),
    Some(shellflags),
    Some(ifs),
    cmd_flags,
  )
}

///|
/// Collapse backslash-newline combinations inside variable/function references
/// before expanding a command line (job.c lines 1690-1782).
fn collapse_varref_bsnl(raw : String) -> String {
  if str_index_char(raw, 0, '$'.to_int()) < 0 {
    return raw
  }
  let len = raw.length()
  let out : Array[UInt16] = Array(capacity=len)
  let mut i = 0
  while i < len {
    let ref_pos = str_index_char(raw, i, '$'.to_int())
    if ref_pos < 0 {
      while i < len {
        out.push(raw[i])
        i += 1
      }
      break
    }
    while i <= ref_pos {
      out.push(raw[i])
      i += 1
    }
    if i < len && (raw[i] == '(' || raw[i] == '{') {
      let openp = raw[i]
      let closep : UInt16 = if openp == '(' {
        ')'.to_int().to_uint16()
      } else {
        '}'.to_int().to_uint16()
      }
      out.push(openp)
      i += 1
      let outref = out.length()
      let mut count = 0
      while i < len {
        if raw[i] == '\\' && i + 1 < len && raw[i + 1] == '\n' {
          let mut quoted = false
          let mut p = i - 1
          while p > ref_pos && raw[p] == '\\' {
            quoted = !quoted
            p -= 1
          }
          if quoted {
            out.push(raw[i])
            i += 1
          } else {
            i += 2
            while i < len && is_blank(raw[i].to_int()) {
              i += 1
            }
            while out.length() > outref &&
                  is_blank(out[out.length() - 1].to_int()) {
              let _ = out.pop()
            }
            out.push(' '.to_int().to_uint16())
          }
          continue
        }
        if raw[i] == closep {
          count -= 1
          if count < 0 {
            break
          }
        } else if raw[i] == openp {
          count += 1
        }
        out.push(raw[i])
        i += 1
      }
    }
  }
  let sb = StringBuilder(capacity=out.length())
  for ch in out {
    sb.write_char(ch.to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
/// Remove recipe prefix immediately following `\n` (POSIX backslash-newline rule, job.c:1203).
fn strip_recipe_prefix_after_nl(s : String, prefix : Int32) -> String {
  let len = s.length()
  let sb = StringBuilder(capacity=len)
  let mut i = 0
  while i < len {
    let ch = s[i]
    sb.write_char(ch.to_int().unsafe_to_char())
    if ch == '\n' && i + 1 < len && s[i + 1].to_int() == prefix {
      i += 1
    }
    i += 1
  }
  sb.to_string()
}

///|
/// C: job_next_command() in job.c
fn job_next_command(child : Child) -> Bool {
  let cmds = child.file.cmds.unwrap()
  while true {
    match child.command_ptr {
      Some(s) => if s.length() > 0 { break }
      None => ()
    }
    if child.command_line == cmds.ncommand_lines {
      child.command_ptr = None
      cmds.fileinfo.offset = 0UL
      return false
    }
    child.command_ptr = Some(child.command_lines[child.command_line])
    child.command_line += 1
  }
  cmds.fileinfo.offset = (child.command_line - 1).to_uint64()
  true
}

///|
fn delete_on_error_enabled() -> Bool {
  match lookup_file(".DELETE_ON_ERROR") {
    Some(f) => f.is_target
    None => false
  }
}

///|
/// Resolve `prog` against `env["PATH"]` (mirroring GNU Make's find_in_given_path).
/// Returns Ok(resolved_path) or Err(strerror_msg).
async fn resolve_program_in_path(
  prog : String,
  env : Map[String, String],
) -> Result[String, String] {
  if str_index_char(prog, 0, '/'.to_int()) >= 0 {
    match os_file_kind(prog) {
      Some(@xfs.Directory) => return Err("Permission denied")
      _ => return Ok(prog)
    }
  }
  let path_val = match env.get("PATH") {
    Some(p) => p
    None => "/usr/bin:/bin"
  }
  if path_val.length() == 0 {
    return Err("No such file or directory")
  }
  let plen = path_val.length()
  let mut pos = 0
  let mut saw_eacces = false
  while true {
    let colon = str_index_char(path_val, pos, ':'.to_int())
    let dir = if colon < 0 {
      str_slice(path_val, pos, plen)
    } else {
      str_slice(path_val, pos, colon)
    }
    let cand = if dir.length() == 0 || dir == "." {
      "./" + prog
    } else if dir[dir.length() - 1] == '/' {
      dir + prog
    } else {
      dir + "/" + prog
    }
    match os_file_kind(cand) {
      None => ()
      Some(@xfs.Directory) => saw_eacces = true
      Some(_) =>
        if os_can_execute(cand) {
          return Ok(os_resolve_path(cand))
        } else {
          saw_eacces = true
        }
    }
    if colon < 0 {
      break
    }
    pos = colon + 1
  }
  if saw_eacces {
    Err("Permission denied")
  } else {
    Err("No such file or directory")
  }
}

///|
/// Run `body` inside an async TaskGroup wired to `job_task_group` and `completion_queue`.
pub async fn[T] with_job_runner(body : async () -> T) -> T {
  let prev_tg = job_task_group.val
  let prev_q = completion_queue.val
  let mut result : T? = None
  @async.with_task_group(async fn(tg) {
    let q : @aqueue.Queue[SpawnedResult] = @aqueue.Queue(kind=Unbounded)
    job_task_group.val = Some(tg)
    completion_queue.val = Some(q)
    defer {
      job_task_group.val = prev_tg
      completion_queue.val = prev_q
    }
    result = Some(body())
  })
  result.unwrap()
}

///|
/// Remove `target` from `children_head`.
fn unlink_child(target : Child) -> Unit {
  let mut prev : Child? = None
  let mut cur = children_head.val
  while cur is Some(c) {
    if c.id == target.id {
      match prev {
        None => children_head.val = c.next
        Some(p) => p.next = c.next
      }
      c.next = None
      return
    }
    prev = Some(c)
    cur = c.next
  }
}

///|
/// C: free_child() in job.c
async fn free_child(child : Child) -> Unit {
  output_close(child.output)
}

///|
/// C: load_too_high() in job.c
async fn load_too_high() -> Bool {
  if max_load_average.val < 0.0 {
    return false
  }
  match os_read_proc_loadavg_running() {
    Some(cnt) => {
      if isdb(DB_JOBS) {
        db_print(
          DB_JOBS,
          "Running: system = \{cnt} / make = \{job_slots_used.val} (max requested = \{max_load_average.val})\n",
        )
      }
      return cnt.to_double() > max_load_average.val
    }
    None => ()
  }
  // Fallback when /proc/loadavg is unavailable (e.g. macOS): use live jobs as
  // a conservative lower bound on system load + Thomas Riedl's weighted counter.
  let load = job_slots_used.val.to_double()
  let (now_ts, _) = file_timestamp_now()
  let now_sec = file_timestamp_s(now_ts)
  if last_load_now.val < now_sec {
    if now_sec > 0UL && last_load_now.val == now_sec - 1UL {
      last_load_sec.val = 0.25 * job_counter.val.to_double()
    } else {
      last_load_sec.val = 0.0
    }
    job_counter.val = 0U
    last_load_now.val = now_sec
  }
  let guess = load + 0.25 * (job_counter.val.to_double() + last_load_sec.val)
  if isdb(DB_JOBS) {
    db_print(
      DB_JOBS,
      "Estimated system load = \{guess} (actual = \{load}) (max requested = \{max_load_average.val})\n",
    )
  }
  guess >= max_load_average.val
}

///|
/// Execute an argv constructed by `construct_command_argv` and collect stdout,
/// sharing PATH resolution and ENOEXEC `/bin/sh` fallback with recipe execution.
/// Used by `$(shell ...)` / `!=` in function.mbt.
pub async fn run_shell_argv_collect(
  argv : Array[String],
  env : Map[String, String],
) -> Result[(Int32, Bytes), Unit] {
  let orig_prog = argv[0]
  let exec_prog = match resolve_program_in_path(orig_prog, env) {
    Ok(p) => p
    Err(emsg) => {
      error(None, "\{orig_prog}: \{emsg}")
      return Err(())
    }
  }
  let args : Array[String] = Array(capacity=argv.length() - 1)
  for i = 1; i < argv.length(); i = i + 1 {
    args.push(argv[i])
  }
  let res = os_run_process_collect(exec_prog, args, env) catch {
    err => {
      if os_is_exec_format_error(err) {
        let sh_argv : Array[String] = Array(capacity=argv.length())
        sh_argv.push(exec_prog)
        for a in args {
          sh_argv.push(a)
        }
        let sh_res = os_run_process_collect(default_shell.val, sh_argv, env) catch {
          err2 => {
            error(None, "\{orig_prog}: \{os_error_message(err2)}")
            return Err(())
          }
        }
        return Ok(sh_res)
      }
      error(None, "\{orig_prog}: \{os_error_message(err)}")
      return Err(())
    }
  }
  Ok(res)
}

///|
/// Spawn a single argv asynchronously (or synchronously if no task group is active).
/// Returns child PID (> 0), or -1 on immediate spawn failure.
async fn spawn_argv_async(
  child : Child,
  argv : Array[String],
  env : Map[String, String],
) -> Int32 {
  let orig_prog = argv[0]
  let exec_prog = match resolve_program_in_path(orig_prog, env) {
    Ok(p) => p
    Err(emsg) => {
      error(None, "\{orig_prog}: \{emsg}")
      return -1
    }
  }
  let args : Array[String] = Array(capacity=argv.length() - 1)
  for i = 1; i < argv.length(); i = i + 1 {
    args.push(argv[i])
  }
  let collect_out = child.output.syncout && child.output.initialized
  let out_file = if collect_out { child.output.out_path } else { None }
  let err_file = if collect_out { child.output.err_path } else { None }
  let combine_stderr = collect_out && child.output.combined
  child.proc_handle = None
  match (job_task_group.val, completion_queue.val) {
    (Some(tg), Some(q)) => {
      let (pid, handle) = os_spawn_job_process(
        tg,
        q,
        child.id,
        exec_prog,
        args,
        env,
        child.good_stdin,
        collect_out,
        out_file~,
        err_file~,
        combine_stderr~,
      ) catch {
        err => {
          let emsg = os_error_message(err)
          if os_is_exec_format_error(err) {
            let sh_argv : Array[String] = Array(capacity=argv.length())
            sh_argv.push(exec_prog)
            for a in args {
              sh_argv.push(a)
            }
            let (sh_pid, sh_handle) = os_spawn_job_process(
              tg,
              q,
              child.id,
              default_shell.val,
              sh_argv,
              env,
              child.good_stdin,
              collect_out,
              out_file~,
              err_file~,
              combine_stderr~,
            ) catch {
              err2 => {
                error(None, "\{orig_prog}: \{os_error_message(err2)}")
                return -1
              }
            }
            child.proc_handle = Some(sh_handle)
            return sh_pid
          }
          error(None, "\{orig_prog}: \{emsg}")
          return -1
        }
      }
      child.proc_handle = Some(handle)
      pid
    }
    _ => {
      // Fallback for unit tests calling new_job without with_job_runner.
      let q = match completion_queue.val {
        Some(existing) => existing
        None => {
          let nq : @aqueue.Queue[SpawnedResult] = @aqueue.Queue(kind=Unbounded)
          completion_queue.val = Some(nq)
          nq
        }
      }
      let code = os_run_process_inherit(exec_prog, args, env) catch {
        err => {
          let emsg = os_error_message(err)
          if os_is_exec_format_error(err) {
            let sh_argv : Array[String] = Array(capacity=argv.length())
            sh_argv.push(exec_prog)
            for a in args {
              sh_argv.push(a)
            }
            let sh_code = os_run_process_inherit(
              default_shell.val,
              sh_argv,
              env,
            ) catch {
              err2 => {
                error(None, "\{orig_prog}: \{os_error_message(err2)}")
                return -1
              }
            }
            let (ec, es) = if sh_code < 0 {
              (0, -sh_code)
            } else {
              (sh_code, 0)
            }
            let _ = q.try_put({
              child_id: child.id,
              pid: 1,
              exit_code: ec,
              exit_sig: es,
              stdout_bytes: None,
              stderr_bytes: None,
            }) catch {
              _ => false
            }
            return 1
          }
          error(None, "\{orig_prog}: \{emsg}")
          return -1
        }
      }
      let (ec, es) = if code < 0 { (0, -code) } else { (code, 0) }
      let _ = q.try_put({
        child_id: child.id,
        pid: 1,
        exit_code: ec,
        exit_sig: es,
        stdout_bytes: None,
        stderr_bytes: None,
      }) catch {
        _ => false
      }
      1
    }
  }
}

///|
/// C: start_job_command() in job.c
async fn start_job_command(child : Child) -> Unit {
  let cmds = child.file.cmds.unwrap()
  let lines_flags = cmds.lines_flags.unwrap()

  while true {
    if child.command_ptr is None {
      if job_next_command(child) {
        continue
      } else {
        set_command_state(child.file, CsRunning)
        child.file.update_status = UsSuccess
        notice_finished_file(child.file)
        output_unset()
        return
      }
    }

    let line_idx = child.command_line - 1
    let raw_cmd = child.command_ptr.unwrap()
    let mut flags = child.file.command_flags | lines_flags[line_idx]
    child.noerror = (flags & COMMANDS_NOERROR) != 0

    let mut p = 0
    let rlen = raw_cmd.length()
    while p < rlen {
      let c = raw_cmd[p].to_int()
      if c == '@'.to_int() {
        flags = flags | COMMANDS_SILENT
      } else if c == '+'.to_int() {
        flags = flags | COMMANDS_RECURSE
      } else if c == '-'.to_int() {
        child.noerror = true
      } else if !is_blank(c) {
        break
      }
      p += 1
    }

    child.recursive = (flags & COMMANDS_RECURSE) != 0
    lines_flags[line_idx] = lines_flags[line_idx] | (flags & COMMANDS_RECURSE)

    let cleaned = strip_recipe_prefix_after_nl(
      str_slice(raw_cmd, p, rlen),
      cmds.recipe_prefix,
    )

    let (argv_opt, rest_idx, stripped_line) = construct_command_argv(
      cleaned,
      true,
      Some(child.file),
      lines_flags[line_idx] | child.file.command_flags,
    )

    let line_to_print : String = match rest_idx {
      None => {
        child.command_ptr = None
        match stripped_line {
          Some(s) => s
          None => cleaned
        }
      }
      Some(end_idx) => {
        child.command_ptr = Some(
          str_slice(cleaned, end_idx + 1, cleaned.length()),
        )
        match stripped_line {
          Some(s) => s
          None => str_slice(cleaned, 0, end_idx)
        }
      }
    }

    // -q mode: if there is a non-recursive command to execute, report UsQuestion.
    if argv_opt is Some(_) &&
      question_flag.val &&
      (flags & COMMANDS_RECURSE) == 0 {
      child.file.update_status = UsQuestion
      notice_finished_file(child.file)
      output_unset()
      return
    }

    // -t mode: skip non-recursive commands.
    let argv = if touch_flag.val && (flags & COMMANDS_RECURSE) == 0 {
      None
    } else {
      argv_opt
    }

    let argv_arr = match argv {
      None =>
        if job_next_command(child) {
          continue
        } else {
          set_command_state(child.file, CsRunning)
          child.file.update_status = UsSuccess
          notice_finished_file(child.file)
          output_unset()
          return
        }
      Some(a) => a
    }

    // Determine whether to sync this command's output (job.c:1325-1333).
    child.output.syncout = output_sync.val != OUTPUT_SYNC_NONE &&
      (
        output_sync.val == OUTPUT_SYNC_RECURSE ||
        (flags & COMMANDS_RECURSE) == 0
      )
    output_set(child.output)
    if !child.output.syncout {
      output_dump(child.output)
    }

    // Echo command line if appropriate.
    if just_print_flag.val ||
      isdb(DB_PRINT) ||
      ((flags & COMMANDS_SILENT) == 0 && !run_silent.val) {
      message(false, line_to_print)
    }

    commands_started.val += 1U

    // Optimize empty `:` command.
    if argv_arr.length() == 3 &&
      is_bourne_compatible_shell(argv_arr[0]) &&
      (argv_arr[1] == "-c" || argv_arr[1] == "-ec") &&
      argv_arr[2] == ":" {
      if job_next_command(child) {
        continue
      } else {
        set_command_state(child.file, CsRunning)
        child.file.update_status = UsSuccess
        notice_finished_file(child.file)
        output_unset()
        return
      }
    }

    // -n mode: skip non-recursive commands after echoing.
    if just_print_flag.val && (flags & COMMANDS_RECURSE) == 0 {
      if job_next_command(child) {
        continue
      } else {
        set_command_state(child.file, CsRunning)
        child.file.update_status = UsSuccess
        notice_finished_file(child.file)
        output_unset()
        return
      }
    }

    output_start()

    child.good_stdin = !good_stdin_used.val
    if child.good_stdin {
      good_stdin_used.val = true
    }

    let env = match child.environment {
      Some(e) => e
      None => {
        let e = target_environment(Some(child.file.vars), cmds.any_recurse)
        child.environment = Some(e)
        e
      }
    }

    child.deleted = false
    child.pid = spawn_argv_async(child, argv_arr, env)
    if child.pid >= 0 {
      job_counter.val += 1U
    }
    set_command_state(child.file, CsRunning)
    output_unset()
    return
  }
}

///|
/// C: start_waiting_job() in job.c
async fn start_waiting_job(c : Child) -> Bool {
  let f = c.file

  if job_slots_used.val > 0U && load_too_high() {
    set_command_state(f, CsRunning)
    c.next = waiting_jobs.val
    waiting_jobs.val = Some(c)
    return false
  }

  start_job_command(c)

  match f.command_state {
    CsRunning => {
      c.next = children_head.val
      if c.pid > 0 {
        if isdb(DB_JOBS) {
          db_print(
            DB_JOBS,
            "Putting child 0x\{c.id} (\{c.file.name}) PID \{c.pid} on the chain.\n",
          )
        }
        job_slots_used.val += 1U
        c.jobslot = true
      }
      children_head.val = Some(c)
    }
    CsNotStarted => {
      f.update_status = UsSuccess
      notice_finished_file(f)
      free_child(c)
    }
    CsFinished => {
      if !f.updated {
        notice_finished_file(f)
      }
      free_child(c)
    }
    _ => ()
  }
  true
}

///|
/// C: start_waiting_jobs() in job.c
pub async fn start_waiting_jobs() -> Unit {
  if waiting_jobs.val is None {
    return
  }
  while waiting_jobs.val is Some(job) {
    reap_children(false, false)
    waiting_jobs.val = job.next
    job.next = None
    if !start_waiting_job(job) {
      break
    }
  }
}

///|
/// C: reap_children() in job.c
pub async fn reap_children(block_in : Bool, err : Bool) -> Unit {
  let mut block = block_in
  while children_head.val is Some(_) {
    // Check for any child whose spawn failed immediately (pid < 0).
    let mut failed_spawn : Child? = None
    let mut cur = children_head.val
    while cur is Some(c) {
      if c.pid < 0 {
        failed_spawn = Some(c)
        break
      }
      cur = c.next
    }

    let mut reaped_child : Child? = None
    let mut exit_code : Int32 = 0
    let mut exit_sig : Int32 = 0
    let coredump = false

    match failed_spawn {
      Some(fc) => {
        if err && block && !waiting_printed.val {
          error(None, "*** Waiting for unfinished jobs....")
          waiting_printed.val = true
        }
        reaped_child = Some(fc)
        exit_code = 127
        exit_sig = 0
      }
      None => {
        let q = match completion_queue.val {
          Some(q) => q
          None => break
        }
        let ev_opt : SpawnedResult? = if block {
          if err && !waiting_printed.val {
            error(None, "*** Waiting for unfinished jobs....")
            waiting_printed.val = true
          }
          if isdb(DB_JOBS) {
            let mut lc = children_head.val
            while lc is Some(c) {
              db_print(
                DB_JOBS,
                "Live child 0x\{c.id} (\{c.file.name}) PID \{c.pid} \n",
              )
              lc = c.next
            }
          }
          let ev = q.get() catch {
            err => if @async.is_being_cancelled() { raise err } else { return }
          }
          Some(ev)
        } else {
          if isdb(DB_JOBS) {
            let mut lc = children_head.val
            while lc is Some(c) {
              db_print(
                DB_JOBS,
                "Live child 0x\{c.id} (\{c.file.name}) PID \{c.pid} \n",
              )
              lc = c.next
            }
          }
          q.try_get() catch {
            _ => None
          }
        }

        match ev_opt {
          None => break
          Some(ev) => {
            command_count.val += 1UL
            let mut cc = children_head.val
            while cc is Some(c) {
              if c.id == ev.child_id {
                reaped_child = Some(c)
                break
              }
              cc = c.next
            }
            match reaped_child {
              None => continue
              Some(c) => {
                exit_code = ev.exit_code
                exit_sig = ev.exit_sig
                match ev.stdout_bytes {
                  Some(b) =>
                    if b.length() > 0 {
                      output_append_bytes(c.output, false, b)
                    }
                  None => ()
                }
                match ev.stderr_bytes {
                  Some(b) =>
                    if b.length() > 0 {
                      output_append_bytes(c.output, true, b)
                    }
                  None => ()
                }
                if isdb(DB_JOBS) {
                  if exit_sig == 0 && exit_code == 0 {
                    db_print(
                      DB_JOBS,
                      "Reaping winning child 0x\{c.id} PID \{c.pid} \n",
                    )
                  } else {
                    db_print(
                      DB_JOBS,
                      "Reaping losing child 0x\{c.id} PID \{c.pid} \n",
                    )
                  }
                }
                if job_counter.val > 0U {
                  job_counter.val -= 1U
                }
              }
            }
          }
        }
      }
    }

    let c = match reaped_child {
      Some(c) => c
      None => break
    }

    let mut child_failed : Int32 = if exit_sig == 0 && exit_code == 0 {
      MAKE_SUCCESS
    } else if exit_sig == 0 &&
      exit_code == 1 &&
      question_flag.val &&
      c.recursive {
      MAKE_TROUBLE
    } else {
      MAKE_FAILURE
    }

    if c.good_stdin {
      good_stdin_used.val = false
    }

    let dontcare = c.dontcare

    if child_failed != 0 && !c.noerror && !ignore_errors_flag.val {
      if !dontcare && child_failed == MAKE_FAILURE {
        child_error(c, exit_code, exit_sig, coredump, false)
      }
      c.file.update_status = if child_failed == MAKE_FAILURE {
        UsFailed
      } else {
        UsQuestion
      }
      if exit_sig != 0 || delete_on_error_enabled() {
        delete_child_targets(c)
      }
    } else {
      if child_failed != 0 {
        child_error(c, exit_code, exit_sig, coredump, true)
        child_failed = 0
      }

      if job_next_command(c) {
        if handling_fatal_signal.val {
          c.file.update_status = UsFailed
        } else {
          if output_sync.val == OUTPUT_SYNC_LINE {
            output_dump(c.output)
          }
          start_job_command(c)
          if c.file.command_state == CsRunning {
            if !c.jobslot && c.pid > 0 {
              job_slots_used.val += 1U
              c.jobslot = true
            }
            continue
          }
        }
        if c.file.update_status != UsSuccess {
          delete_child_targets(c)
        }
      } else {
        c.file.update_status = UsSuccess
      }
    }

    output_close(c.output)

    if !handling_fatal_signal.val && !c.file.updated {
      notice_finished_file(c.file)
    }

    if c.pid > 0 {
      if isdb(DB_JOBS) {
        db_print(DB_JOBS, "Removing child 0x\{c.id} PID \{c.pid} from chain.\n")
      }
    }

    if job_slots_used.val > 0U && c.jobslot {
      job_slots_used.val -= 1U
    }

    unlink_child(c)
    free_child(c)

    if !err &&
      child_failed != 0 &&
      !dontcare &&
      !keep_going_flag.val &&
      !handling_fatal_signal.val {
      die(child_failed)
    }

    // Only block for one child.
    block = false
  }
}

///|
/// C: delete_child_targets() in commands.c
async fn delete_child_targets(child : Child) -> Unit {
  if child.deleted || child.pid < 0 {
    return
  }
  delete_file_targets(child.file)
  child.deleted = true
}

///|
/// Clean up live children on fatal signal (SIGTERM/SIGINT/SIGHUP) when cancelled.
/// MoonBit's async runtime does not expose which signal triggered global cancellation,
/// so we inspect each child's actual exit status via `try_exit_status()` (reporting the
/// real signal such as `Interrupt`, `Terminated`, `Hangup` when available) and fall back
/// to SIGTERM (15, the signal sent by `@process.graceful_cancel`) otherwise.
pub async fn fatal_signal_cleanup_children() -> Unit {
  let mut cur = children_head.val
  while cur is Some(c) {
    if !c.dontcare && c.pid > 0 {
      let raw_status = match c.proc_handle {
        Some(h) => h.try_exit_status()
        None => None
      }
      match raw_status {
        Some(code) =>
          if code < 0 {
            child_error(c, 0, -code, false, false)
          } else if code > 0 {
            child_error(c, code, 0, false, false)
          }
        None => child_error(c, 0, 15, false, false)
      }
    }
    output_close(c.output)
    delete_child_targets(c)
    cur = c.next
  }
  children_head.val = None
  job_slots_used.val = 0U
}

///|
/// C: new_job() in job.c
pub async fn new_job(file : File) -> Unit {
  start_waiting_jobs()
  reap_children(false, false)

  let cmds = match file.cmds {
    Some(c) => c
    None => return
  }
  chop_commands(Some(cmds))

  let raw_lines = cmds.command_lines.unwrap()
  let nlines = cmds.ncommand_lines
  let expanded_lines : Array[String] = Array(capacity=nlines)

  let cid = next_child_id.val
  next_child_id.val += 1
  let child : Child = {
    id: cid,
    next: None,
    file,
    environment: None,
    command_lines: expanded_lines,
    command_line: 0,
    command_ptr: None,
    pid: 0,
    proc_handle: None,
    noerror: false,
    good_stdin: false,
    deleted: false,
    recursive: false,
    jobslot: false,
    dontcare: file.dontcare,
    output: Output::new(),
  }

  // Start saving output in case recipe expansion uses $(info ...), $(shell ...), etc.
  output_set(child.output)

  for i = 0; i < nlines; i = i + 1 {
    let collapsed = collapse_varref_bsnl(raw_lines[i])
    cmds.fileinfo.offset = i.to_uint64()
    expanded_lines.push(expand_string_for_file(collapsed, Some(file.vars)))
  }
  cmds.fileinfo.offset = 0UL

  let _ = job_next_command(child)

  if job_slots.val != 0U {
    while job_slots_used.val == job_slots.val {
      reap_children(true, false)
    }
  }

  // Restore output context in case reap_children() cleared it while waiting for a slot.
  output_set(child.output)

  // Trace the build (--trace / --debug=why).
  if isdb(DB_WHY) {
    let nm = match cmds.fileinfo.filenm {
      None => "<builtin>"
      Some(fnm) => "\{fnm}:\{cmds.fileinfo.lineno}"
    }
    let tp = match file.also_make {
      None => file.name
      Some(am) => {
        let sb = StringBuilder()
        sb.write_string(file.name)
        let mut dp : Dep? = Some(am)
        while dp is Some(d) {
          sb.write_string("', '")
          sb.write_string(dep_name(d))
          dp = d.next
        }
        sb.to_string()
      }
    }
    if file.phony {
      message(false, "\{nm}: update target '\{tp}' due to: target is .PHONY")
    } else if file.last_mtime == NONEXISTENT_MTIME {
      message(
        false,
        "\{nm}: update target '\{tp}' due to: target does not exist",
      )
    } else {
      let newer = allocated_expand_variable_for_file("?", Some(file.vars))
      if newer.length() > 0 {
        message(false, "\{nm}: update target '\{tp}' due to: \{newer}")
      } else {
        let sb = StringBuilder()
        let mut d = file.deps
        while d is Some(dep) {
          match dep.file {
            Some(df) =>
              if df.last_mtime == NONEXISTENT_MTIME {
                if !sb.is_empty() {
                  sb.write_char(' ')
                }
                sb.write_string(df.name)
              }
            None => ()
          }
          d = dep.next
        }
        if sb.is_empty() {
          message(false, "\{nm}: update target '\{tp}' due to: unknown reasons")
        } else {
          message(
            false,
            "\{nm}: update target '\{tp}' due to: \{sb.to_string()}",
          )
        }
      }
    }
  }

  let _ = start_waiting_job(child)

  if job_slots.val == 1U || not_parallel.val {
    while file.command_state == CsRunning {
      reap_children(true, false)
    }
  }
  output_unset()
}
