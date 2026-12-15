// OS abstraction layer (port of posixos.c / os.h).
// All filesystem, process, stdio, env, exit, and logical cwd access goes here.

///|
/// Logical current working directory (used for -C and CURDIR since there is no chdir).
let logical_cwd : Ref[String] = { val: "", }

///|
/// Optional stdout/stderr capture buffers for unit tests.
let stdout_capture : Ref[StringBuilder?] = { val: None, }

///|
let stderr_capture : Ref[StringBuilder?] = { val: None, }

///|
/// Initialize logical cwd from the host process current directory.
pub fn os_init_cwd() -> Unit {
  if logical_cwd.val.length() == 0 {
    match @env.current_dir() {
      Some(dir) => logical_cwd.val = normalize_cwd_path(dir)
      None => logical_cwd.val = "/"
    }
  }
}

///|
fn normalize_cwd_path(path : String) -> String {
  if path.length() > 1 && path[path.length() - 1] == '/' {
    let mut end = path.length()
    while end > 1 && path[end - 1] == '/' {
      end -= 1
    }
    path[0:end].to_owned()
  } else {
    path
  }
}

///|
/// Get the current logical working directory.
pub fn os_get_cwd() -> String {
  if logical_cwd.val.length() == 0 {
    os_init_cwd()
  }
  logical_cwd.val
}

///|
/// Set the logical working directory (for -C).
pub fn os_set_cwd(dir : String) -> Unit {
  let resolved = os_resolve_path(dir)
  logical_cwd.val = normalize_cwd_path(resolved)
}

///|
/// Resolve a path against the logical cwd. Absolute paths are returned unchanged.
pub fn os_resolve_path(path : String) -> String {
  if path.length() == 0 {
    return os_get_cwd()
  }
  if path[0] == '/' {
    return path
  }
  let cwd = os_get_cwd()
  if path == "." {
    return cwd
  }
  if cwd == "/" {
    "/" + path
  } else {
    cwd + "/" + path
  }
}

///|
/// Start capturing stdout/stderr for unit testing.
pub fn start_output_capture() -> Unit {
  stdout_capture.val = Some(StringBuilder())
  stderr_capture.val = Some(StringBuilder())
}

///|
/// Stop capturing stdout/stderr and return (stdout, stderr).
pub fn stop_output_capture() -> (String, String) {
  let out = match stdout_capture.val {
    Some(sb) => sb.to_string()
    None => ""
  }
  let err = match stderr_capture.val {
    Some(sb) => sb.to_string()
    None => ""
  }
  stdout_capture.val = None
  stderr_capture.val = None
  (out, err)
}

///|
/// Write raw bytes to stdout (or decode into capture buffer during tests).
pub async fn os_write_stdout_bytes(b : Bytes) -> Unit {
  if b.length() == 0 {
    return
  }
  match stdout_capture.val {
    Some(sb) => sb.write_string(bytes_to_make_string(b))
    None => @stdio.stdout.write(b[:])
  }
}

///|
/// Write raw bytes to stderr (or decode into capture buffer during tests).
pub async fn os_write_stderr_bytes(b : Bytes) -> Unit {
  if b.length() == 0 {
    return
  }
  match stderr_capture.val {
    Some(sb) => sb.write_string(bytes_to_make_string(b))
    None => @stdio.stderr.write(b[:])
  }
}

///|
/// Write a string to stdout (or capture buffer during tests).
pub async fn os_write_stdout(s : String) -> Unit {
  match stdout_capture.val {
    Some(sb) => sb.write_string(s)
    None => @stdio.stdout.text.write_string(s)
  }
}

///|
/// Write a string to stderr (or capture buffer during tests).
pub async fn os_write_stderr(s : String) -> Unit {
  match stderr_capture.val {
    Some(sb) => sb.write_string(s)
    None => @stdio.stderr.text.write_string(s)
  }
}

///|
/// Extract a POSIX-style strerror message from an OS/IO error.
pub fn os_error_message(err : Error) -> String {
  match err {
    @os_error.OsError(_, raw_code=_, context~) => {
      let full = err.to_string()
      let prefix = context + ": "
      if full.has_prefix(prefix) {
        full[prefix.length():].to_owned()
      } else {
        full
      }
    }
    @xfs.IOError(msg) => msg
    _ => err.to_string()
  }
}

///|
/// Return true if err represents ENOENT / NotFound.
pub fn os_is_not_found(err : Error) -> Bool {
  match err {
    @os_error.OsError(NotFound, ..) => true
    @xfs.IOError(msg) =>
      str_find_from(msg, "No such file or directory", 0) >= 0 ||
      str_find_from(msg, "(os error 2)", 0) >= 0
    _ => false
  }
}

///|
/// Check if a path is executable (resolved against logical cwd).
pub async fn os_can_execute(path : String) -> Bool {
  @afs.can_execute(os_resolve_path(path)) catch {
    _ => false
  }
}

///|
/// Check if a path exists (resolved against logical cwd).
pub fn os_path_exists(path : String) -> Bool {
  @xfs.path_exists(os_resolve_path(path))
}

///|
/// Check if a path is an existing directory (resolved against logical cwd).
pub fn os_is_dir(path : String) -> Bool {
  @xfs.is_dir(os_resolve_path(path)) catch {
    _ => false
  }
}

///|
/// Check if a path is an existing regular file (resolved against logical cwd).
pub fn os_is_file(path : String) -> Bool {
  @xfs.is_file(os_resolve_path(path)) catch {
    _ => false
  }
}

///|
/// Get file kind (following symlinks by default).
pub fn os_file_kind(
  path : String,
  follow_symlink~ : Bool = true,
) -> @xfs.FileKind? {
  Some(@xfs.kind(os_resolve_path(path), follow_symlink~)) catch {
    _ => None
  }
}

///|
/// Get file mtime as (seconds, nanoseconds), or None if stat fails.
pub fn os_stat_mtime(
  path : String,
  follow_symlink~ : Bool = true,
) -> (Int64, Int32)? {
  try {
    let ts = @xfs.mtime(os_resolve_path(path), follow_symlink~)
    Some((ts.sec(), ts.nsec()))
  } catch {
    _ => None
  }
}

///|
/// Get file identity (dev/ino) for directory deduplication.
pub fn os_stat_identity(path : String) -> @xfs.FileIdentity? {
  @xfs.identity(os_resolve_path(path)) catch {
    _ => None
  }
}

///|
/// Read directory entries (resolved against logical cwd).
/// Returns None if directory cannot be opened.
pub fn os_read_dir(path : String) -> Array[String]? {
  try {
    let entries = @xfs.read_dir(os_resolve_path(path))
    let res : Array[String] = Array(capacity=entries.length())
    for e in entries {
      res.push(e)
    }
    Some(res)
  } catch {
    _ => None
  }
}

///|
/// Opaque open read-only file handle (kept open across eval_makefile to match GNU fopen semantics).
pub struct OpenReadFile {
  priv file : @afs.File
}

///|
pub fn OpenReadFile::close(self : OpenReadFile) -> Unit {
  self.file.close()
}

///|
/// Open a file read-only and read all its text while keeping the fd open until caller closes it.
pub async fn os_open_and_read_text(path : String) -> (OpenReadFile, String) {
  let f = @afs.open(os_resolve_path(path), mode=ReadOnly)
  errdefer f.close()
  let txt = f.text.read_all()
  ({ file: f, }, txt)
}

///|
/// Read a single-hop symlink target via `/usr/bin/readlink` (used only when `-L` encounters a symlink).
pub async fn os_readlink(path : String) -> String? {
  let resolved = os_resolve_path(path)
  let res = @process.run(
    "/usr/bin/readlink",
    [resolved][:],
    stdin=Empty,
    stdout=Collect,
    stderr=Discard,
    accepted_exit_code=fn(_) { true },
  ) catch {
    _ => return None
  }
  if res.exit_code != 0 {
    return None
  }
  let raw = res.stdout_text() catch { _ => return None }
  let len = raw.length()
  if len > 0 && raw[len - 1] == '\n' {
    Some(str_slice(raw, 0, len - 1))
  } else {
    Some(raw)
  }
}

///|
/// Read entire file as UTF-8 string (async, uses @afs for accurate OsError).
pub async fn os_read_file_text(path : String) -> String {
  @afs.read_text(os_resolve_path(path))
}

///|
/// Read entire file as bytes (async, uses @afs for accurate OsError).
pub async fn os_read_file_bytes(path : String) -> Bytes {
  @afs.read_binary(os_resolve_path(path))
}

///|
/// Write UTF-8 text to a file (truncate or append; async, uses @afs for accurate OsError).
pub async fn os_write_file_text(
  path : String,
  content : String,
  append~ : Bool = false,
) -> Unit {
  let resolved = os_resolve_path(path)
  if append {
    @afs.write_text(resolved, content, append=true, create_mode=OpenOrCreate)
  } else {
    @afs.write_text(resolved, content, create_mode=CreateOrTruncate)
  }
}

///|
/// Open/create or touch a file without writing data (for $(file >foo) with no 2nd arg).
pub async fn os_open_write_empty(path : String, append~ : Bool = false) -> Unit {
  let resolved = os_resolve_path(path)
  let create_mode : @afs.CreateMode = if append {
    OpenOrCreate
  } else {
    CreateOrTruncate
  }
  let f = @afs.open(resolved, mode=WriteOnly, append~, create_mode~)
  f.close()
}

///|
/// Resolve canonical realpath (following symlinks). Returns None if path doesn't exist or fails.
pub async fn os_realpath(path : String) -> String? {
  let resolved = os_resolve_path(path)
  try {
    let rp = @afs.realpath(resolved)
    // Verify the resolved path exists (matching GNU Make's stat check).
    if @afs.exists(rp) {
      Some(rp)
    } else {
      None
    }
  } catch {
    _ => None
  }
}

///|
/// Create a directory (resolved against logical cwd).
pub fn os_create_dir(path : String) -> Unit raise {
  @xfs.create_dir(os_resolve_path(path))
}

///|
/// Remove a file (resolved against logical cwd).
pub fn os_remove_file(path : String) -> Unit raise {
  @xfs.remove_file(os_resolve_path(path))
}

///|
/// Remove a directory recursively (async).
pub async fn os_remove_recursive(path : String) -> Unit nocancel {
  @afs.remove(os_resolve_path(path), recursive=true, allow_missing=true)
}

///|
/// Get all environment variables from the host process.
pub fn os_get_env_vars() -> Map[String, String] {
  @env.get_env_vars()
}

///|
/// Get a single environment variable from the host process.
pub fn os_get_env_var(name : String) -> String? {
  @env.get_env_var(name)
}

///|
/// Get command-line arguments.
pub fn os_args() -> Array[String] {
  @env.args()
}

///|
/// Exit the process with the given exit code.
pub fn[T] os_exit(code : Int32) -> T {
  @env.exit(code)
}

///|
/// Run a child process, collecting stdout and returning (exit_code, stdout_bytes).
/// Stderr is inherited (or collected into output_context / stderr_capture if active).
pub async fn os_run_process_collect(
  prog : String,
  args : Array[String],
  env : Map[String, String],
  cwd? : String,
) -> (Int32, Bytes) {
  let workdir = match cwd {
    Some(d) => os_resolve_path(d)
    None => os_get_cwd()
  }
  let mut sync_out : Output? = None
  match output_context.val {
    Some(ctx) =>
      if ctx.syncout {
        output_start()
        if ctx.syncout && ctx.initialized {
          sync_out = Some(ctx)
        }
      }
    None => ()
  }
  let capture_err = stderr_capture.val is Some(_) || sync_out is Some(_)
  let stderr_mode : @process.ProcessOutput = if capture_err {
    Collect
  } else {
    Inherit
  }
  let res = @process.run(
    prog,
    args[:],
    extra_env=env,
    inherit_env=false,
    stdin=Inherit,
    stdout=Collect,
    stderr=stderr_mode,
    cwd=workdir,
    accepted_exit_code=fn(_) { true },
  )
  match sync_out {
    Some(ctx) => {
      let eb = res.stderr_binary()
      if eb.length() > 0 {
        output_append_bytes(ctx, true, eb)
      }
    }
    None =>
      if capture_err {
        match stderr_capture.val {
          Some(sb) => {
            let err_txt = res.stderr_text() catch { _ => "" }
            sb.write_string(err_txt)
          }
          None => ()
        }
      }
  }
  (res.exit_code, res.stdout_binary())
}

///|
/// Run a child process inheriting stdin/stdout/stderr (or capturing into test buffers).
/// Returns exit_code (negative -sig if killed by signal).
pub async fn os_run_process_inherit(
  prog : String,
  args : Array[String],
  env : Map[String, String],
  cwd? : String,
) -> Int32 {
  let workdir = match cwd {
    Some(d) => os_resolve_path(d)
    None => os_get_cwd()
  }
  let capture_out = stdout_capture.val is Some(_)
  let capture_err = stderr_capture.val is Some(_)
  let stdout_mode : @process.ProcessOutput = if capture_out {
    Collect
  } else {
    Inherit
  }
  let stderr_mode : @process.ProcessOutput = if capture_err {
    Collect
  } else {
    Inherit
  }
  let res = @process.run(
    prog,
    args[:],
    extra_env=env,
    inherit_env=false,
    stdin=Inherit,
    stdout=stdout_mode,
    stderr=stderr_mode,
    cwd=workdir,
    accepted_exit_code=fn(_) { true },
  )
  if capture_out {
    match stdout_capture.val {
      Some(sb) => {
        let out_txt = res.stdout_text() catch { _ => "" }
        sb.write_string(out_txt)
      }
      None => ()
    }
  }
  if capture_err {
    match stderr_capture.val {
      Some(sb) => {
        let err_txt = res.stderr_text() catch { _ => "" }
        sb.write_string(err_txt)
      }
      None => ()
    }
  }
  res.exit_code
}

///|
/// Completion event for a background job process.
pub struct SpawnedResult {
  child_id : Int32
  pid : Int32
  exit_code : Int32
  exit_sig : Int32
  stdout_bytes : Bytes?
  stderr_bytes : Bytes?
}

///|
/// Spawn a child process inside a TaskGroup and push its completion onto `queue`.
/// Returns the child's PID immediately.
/// When `collect_output` is true, stdout and stderr are collected (or combined
/// when `combine_stderr` is true) and attached to `SpawnedResult`.
pub async fn os_spawn_job_process(
  tg : @async.TaskGroup,
  queue : @aqueue.Queue[SpawnedResult],
  child_id : Int32,
  prog : String,
  args : Array[String],
  env : Map[String, String],
  good_stdin : Bool,
  collect_output : Bool,
  combine_stderr~ : Bool = false,
  cwd? : String,
) -> Int32 {
  let workdir = match cwd {
    Some(d) => os_resolve_path(d)
    None => os_get_cwd()
  }
  let stdin_mode : @process.ProcessInput = if good_stdin {
    Inherit
  } else {
    Empty
  }
  let capture_out = collect_output || stdout_capture.val is Some(_)
  let capture_err = (collect_output && !combine_stderr) ||
    (!collect_output && stderr_capture.val is Some(_))
  let stdout_mode : @process.ProcessOutput = if capture_out {
    Collect
  } else {
    Inherit
  }
  let stderr_mode : @process.ProcessOutput = if collect_output && combine_stderr {
    DuplicateStdout
  } else if capture_err {
    Collect
  } else {
    Inherit
  }
  let proc = @process.spawn(
    tg,
    prog,
    args[:],
    extra_env=env,
    inherit_env=false,
    stdin=stdin_mode,
    stdout=stdout_mode,
    stderr=stderr_mode,
    cwd=workdir,
    accepted_exit_code=fn(_) { true },
    no_wait=true,
  )
  proc.stdin.close()
  let pid = proc.pid
  tg.spawn_bg(no_wait=true, allow_failure=true, async fn() {
    let mut out_bytes : Bytes? = None
    let mut err_bytes : Bytes? = None
    let mut code : Int32 = 0
    if capture_out || capture_err {
      @async.with_task_group(async fn(rg) {
        if capture_out {
          rg.spawn_bg(allow_failure=true, async fn() {
            defer proc.stdout.close()
            out_bytes = Some(proc.stdout.read_all())
          })
        }
        if capture_err {
          rg.spawn_bg(allow_failure=true, async fn() {
            defer proc.stderr.close()
            err_bytes = Some(proc.stderr.read_all())
          })
        }
        code = proc.wait() catch { _ => 127 }
      })
    } else {
      code = proc.wait() catch { _ => 127 }
    }
    if !collect_output {
      match (stdout_capture.val, out_bytes) {
        (Some(sb), Some(b)) => sb.write_string(bytes_to_make_string(b))
        _ => ()
      }
      match (stderr_capture.val, err_bytes) {
        (Some(sb), Some(b)) => sb.write_string(bytes_to_make_string(b))
        _ => ()
      }
    }
    let (exit_code, exit_sig) = if code < 0 { (0, -code) } else { (code, 0) }
    let _ = queue.try_put({
      child_id,
      pid,
      exit_code,
      exit_sig,
      stdout_bytes: if collect_output {
        out_bytes
      } else {
        None
      },
      stderr_bytes: if collect_output && !combine_stderr {
        err_bytes
      } else {
        None
      },
    }) catch {
      _ => false
    }
  })
  pid
}

///|
/// Read /proc/loadavg runnable process count if available (Linux).
pub async fn os_read_proc_loadavg_running() -> UInt32? {
  let content = @afs.read_text("/proc/loadavg") catch { _ => return None }
  // Format: "<1m> <5m> <15m> <running>/<total> <pid>"
  let len = content.length()
  let mut spaces = 0
  let mut i = 0
  while i < len && spaces < 3 {
    if content[i] == ' ' {
      spaces += 1
    }
    i += 1
  }
  if spaces == 3 && i < len && is_digit(content[i].to_int()) {
    let mut end = i
    while end < len && is_digit(content[end].to_int()) {
      end += 1
    }
    let (v, err) = make_toui(str_slice(content, i, end))
    if err is None {
      return Some(v)
    }
  }
  None
}

///|
/// Read all bytes from stdin and decode to string (for `-f -`).
pub async fn os_read_stdin_bytes() -> Bytes {
  @stdio.stdin.read_all()
}

///|
/// Update the 12-byte ASCII `ar_date` field of an archive member header at `hdrpos`
/// to the archive file's current mtime (seconds), matching ar_member_touch() in arscan.c.
pub fn os_ar_write_date(path : String, hdrpos : Int64) -> Result[Unit, String] {
  let resolved = os_resolve_path(path)
  try {
    let f = @xfs.open(resolved, mode=ReadWrite, create_mode=OpenExisting)
    defer f.close()
    let mtime_sec : Int64 = match os_stat_mtime(path) {
      Some((sec, _)) => sec
      None => return Err("No such file or directory")
    }
    let date_str = mtime_sec.to_string()
    if date_str.length() >= 12 {
      return Err("Invalid argument")
    }
    let buf : Array[Byte] = Array::make(12, b' ')
    for i = 0; i < date_str.length(); i = i + 1 {
      buf[i] = date_str[i].to_int().to_byte()
    }
    let bytes = Bytes::from_array(buf[:])
    f.write_at(bytes[:], position=hdrpos + 16L)
    Ok(())
  } catch {
    err => Err(os_error_message(err))
  }
}

///|
/// Touch a file on disk: create if absent, or update mtime by rewriting 1 byte.
pub async fn os_touch_file(path : String) -> Unit {
  let resolved = os_resolve_path(path)
  let f = @xfs.open(resolved, mode=ReadWrite, create_mode=OpenOrCreate)
  let sz = {
    errdefer f.close()
    f.size()
  }
  if sz > 0L {
    defer f.close()
    let b = f.read_exactly(1)
    f.write_at(b[:], position=0L)
  } else {
    f.close()
    @afs.write_text(resolved, " ", create_mode=CreateOrTruncate)
    os_open_write_empty(resolved, append=false)
  }
}

///|
/// Logical chdir for `-C`: verifies target is an accessible directory (raising
/// accurate OsError on ENOENT/ENOTDIR/EACCES) and updates logical cwd to its realpath.
pub async fn os_chdir_logical(dir : String) -> Unit {
  let resolved = os_resolve_path(dir)
  let d = @afs.opendir(resolved)
  d.close()
  let canonical = @afs.realpath(resolved) catch { _ => resolved }
  logical_cwd.val = normalize_cwd_path(canonical)
}

///|
/// Check whether TMPDIR is writable by probing with a temporary file (and
/// immediately removing it). Used by output-sync setup_tmpfile() (SV 63333).
pub async fn os_check_tmpdir_writable() -> Bool {
  let tmpdir_raw = match os_get_env_var("TMPDIR") {
    Some(d) => if d.length() > 0 { d } else { "/tmp" }
    None => "/tmp"
  }
  let tmpdir = normalize_cwd_path(os_resolve_path(tmpdir_raw))
  let hex = "0123456789abcdef"
  let empty = Bytes::make(0, b'\x00')
  for attempt = 0; attempt < 16; attempt = attempt + 1 {
    let r1 = make_rand()
    let r2 = make_rand()
    let sb = StringBuilder(capacity=tmpdir.length() + 16)
    sb.write_string(tmpdir)
    if tmpdir != "/" {
      sb.write_char('/')
    }
    sb.write_string("Gm")
    for k = 0; k < 6; k = k + 1 {
      let nibble = if k < 4 {
        ((r1 >> (k * 4)) & 0xfU).reinterpret_as_int()
      } else {
        ((r2 >> ((k - 4) * 4)) & 0xfU).reinterpret_as_int()
      }
      sb.write_char(hex[nibble].to_int().unsafe_to_char())
    }
    let path = sb.to_string()
    let ok = try {
      @afs.write_binary(path, empty[:], create_mode=CreateNew)
      true
    } catch {
      _ => false
    }
    if ok {
      @xfs.remove_file(path) catch {
        _ => ()
      }
      return true
    }
  }
  false
}

///|
/// Create a unique temporary file for `-f -` stdin makefile and write content.
pub async fn os_create_temp_stdin_file(content : Bytes) -> String {
  let tmpdir_raw = match os_get_env_var("TMPDIR") {
    Some(d) => if d.length() > 0 { d } else { "/tmp" }
    None => "/tmp"
  }
  let tmpdir = normalize_cwd_path(tmpdir_raw)
  let hex = "0123456789abcdef"
  for attempt = 0; attempt < 100; attempt = attempt + 1 {
    let r1 = make_rand()
    let r2 = make_rand()
    let sb = StringBuilder(capacity=tmpdir.length() + 16)
    sb.write_string(tmpdir)
    if tmpdir != "/" {
      sb.write_char('/')
    }
    sb.write_string("Gm")
    for k = 0; k < 6; k = k + 1 {
      let nibble = if k < 4 {
        ((r1 >> (k * 4)) & 0xfU).reinterpret_as_int()
      } else {
        ((r2 >> ((k - 4) * 4)) & 0xfU).reinterpret_as_int()
      }
      sb.write_char(hex[nibble].to_int().unsafe_to_char())
    }
    let path = sb.to_string()
    let ok = try {
      @afs.write_binary(path, content[:], create_mode=CreateNew)
      true
    } catch {
      _ => false
    }
    if ok {
      return path
    }
  }
  fatal(None, "cannot store makefile from stdin to a temporary file")
  ""
}

///|
/// Reset OS module state (for unit tests).
pub fn reset_os_globals() -> Unit {
  logical_cwd.val = ""
  os_init_cwd()
  stdout_capture.val = None
  stderr_capture.val = None
}
