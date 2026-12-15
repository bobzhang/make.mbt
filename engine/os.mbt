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
/// Cached timezone for `os_format_epoch_local` (keyed by TZ env var value).
let cached_local_zone : Ref[(String?, @time.Zone)?] = { val: None, }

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
/// Resolve a path against the logical cwd. Absolute paths and empty paths are returned unchanged.
pub fn os_resolve_path(path : String) -> String {
  if path.length() == 0 {
    return ""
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
/// Lossless "surrogateescape" decoder (PEP 383): decode `b[start..end]` as UTF-8.
/// Valid canonical non-surrogate UTF-8 sequences decode normally; every invalid
/// byte (including overlong, out-of-range, surrogate, and truncated sequences,
/// byte by byte) decodes to a lone low surrogate `U+DC00 + byte` (`U+DC80..U+DCFF`).
/// Never calls `unsafe_to_char` and can never trap on any byte sequence.
pub fn os_bytes_to_string_slice(
  b : Bytes,
  start : Int32,
  end : Int32,
) -> String {
  if end <= start {
    return ""
  }
  let out : Array[Byte] = Array(capacity=(end - start) * 2)
  let mut i = start
  while i < end {
    let b0 = b[i].to_int()
    if b0 < 0x80 {
      out.push(b0.to_byte())
      out.push(b'\x00')
      i += 1
    } else if b0 >= 0xC2 && b0 <= 0xDF && i + 1 < end {
      let b1 = b[i + 1].to_int()
      if (b1 & 0xC0) == 0x80 {
        let cp = ((b0 & 0x1F) << 6) | (b1 & 0x3F)
        out.push((cp & 0xFF).to_byte())
        out.push(((cp >> 8) & 0xFF).to_byte())
        i += 2
      } else {
        let cu = 0xDC00 + b0
        out.push((cu & 0xFF).to_byte())
        out.push(((cu >> 8) & 0xFF).to_byte())
        i += 1
      }
    } else if b0 >= 0xE0 && b0 <= 0xEF && i + 2 < end {
      let b1 = b[i + 1].to_int()
      let b2 = b[i + 2].to_int()
      if (b1 & 0xC0) == 0x80 && (b2 & 0xC0) == 0x80 {
        let cp = ((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F)
        if cp >= 0x800 && (cp < 0xD800 || cp > 0xDFFF) {
          out.push((cp & 0xFF).to_byte())
          out.push(((cp >> 8) & 0xFF).to_byte())
          i += 3
        } else {
          let cu = 0xDC00 + b0
          out.push((cu & 0xFF).to_byte())
          out.push(((cu >> 8) & 0xFF).to_byte())
          i += 1
        }
      } else {
        let cu = 0xDC00 + b0
        out.push((cu & 0xFF).to_byte())
        out.push(((cu >> 8) & 0xFF).to_byte())
        i += 1
      }
    } else if b0 >= 0xF0 && b0 <= 0xF4 && i + 3 < end {
      let b1 = b[i + 1].to_int()
      let b2 = b[i + 2].to_int()
      let b3 = b[i + 3].to_int()
      if (b1 & 0xC0) == 0x80 && (b2 & 0xC0) == 0x80 && (b3 & 0xC0) == 0x80 {
        let cp = ((b0 & 0x07) << 18) |
          ((b1 & 0x3F) << 12) |
          ((b2 & 0x3F) << 6) |
          (b3 & 0x3F)
        if cp >= 0x10000 && cp <= 0x10FFFF {
          let v = cp - 0x10000
          let hi = 0xD800 | (v >> 10)
          let lo = 0xDC00 | (v & 0x3FF)
          out.push((hi & 0xFF).to_byte())
          out.push(((hi >> 8) & 0xFF).to_byte())
          out.push((lo & 0xFF).to_byte())
          out.push(((lo >> 8) & 0xFF).to_byte())
          i += 4
        } else {
          let cu = 0xDC00 + b0
          out.push((cu & 0xFF).to_byte())
          out.push(((cu >> 8) & 0xFF).to_byte())
          i += 1
        }
      } else {
        let cu = 0xDC00 + b0
        out.push((cu & 0xFF).to_byte())
        out.push(((cu >> 8) & 0xFF).to_byte())
        i += 1
      }
    } else {
      let cu = 0xDC00 + b0
      out.push((cu & 0xFF).to_byte())
      out.push(((cu >> 8) & 0xFF).to_byte())
      i += 1
    }
  }
  Bytes::from_array(out[:]).to_unchecked_string()
}

///|
/// Lossless "surrogateescape" decode of an entire Bytes buffer to String.
pub fn os_bytes_to_string(b : Bytes) -> String {
  os_bytes_to_string_slice(b, 0, b.length())
}

///|
/// Inverse of `os_bytes_to_string`: encode a MoonBit String (UTF-16) to UTF-8 Bytes,
/// restoring lone surrogateescape code units (`U+DC80..U+DCFF`) back to raw bytes
/// `0x80..0xFF`. Other unpaired surrogates encode as UTF-8 U+FFFD. Never traps.
pub fn os_string_to_bytes(s : String) -> Bytes {
  let len = s.length()
  let out : Array[Byte] = Array(capacity=len)
  let mut i = 0
  while i < len {
    let c = s[i].to_int()
    if c < 0x80 {
      out.push(c.to_byte())
      i += 1
    } else if c < 0x800 {
      out.push((0xC0 | (c >> 6)).to_byte())
      out.push((0x80 | (c & 0x3F)).to_byte())
      i += 1
    } else if c >= 0xD800 && c <= 0xDBFF {
      if i + 1 < len {
        let c2 = s[i + 1].to_int()
        if c2 >= 0xDC00 && c2 <= 0xDFFF {
          let cp = 0x10000 + ((c - 0xD800) << 10) + (c2 - 0xDC00)
          out.push((0xF0 | (cp >> 18)).to_byte())
          out.push((0x80 | ((cp >> 12) & 0x3F)).to_byte())
          out.push((0x80 | ((cp >> 6) & 0x3F)).to_byte())
          out.push((0x80 | (cp & 0x3F)).to_byte())
          i += 2
          continue
        }
      }
      out.push(b'\xEF')
      out.push(b'\xBF')
      out.push(b'\xBD')
      i += 1
    } else if c >= 0xDC80 && c <= 0xDCFF {
      out.push((c - 0xDC00).to_byte())
      i += 1
    } else if c >= 0xDC00 && c <= 0xDFFF {
      out.push(b'\xEF')
      out.push(b'\xBF')
      out.push(b'\xBD')
      i += 1
    } else {
      out.push((0xE0 | (c >> 12)).to_byte())
      out.push((0x80 | ((c >> 6) & 0x3F)).to_byte())
      out.push((0x80 | (c & 0x3F)).to_byte())
      i += 1
    }
  }
  Bytes::from_array(out[:])
}

///|
/// Return the index of the first lone surrogate (0xD800..0xDFFF not part of a valid
/// surrogate pair) in `s`, or -1 if `s` is already valid UTF-16.
fn first_lone_surrogate_idx(s : String) -> Int32 {
  let len = s.length()
  let mut i = 0
  while i < len {
    let c = s[i].to_int()
    if c >= 0xD800 && c <= 0xDFFF {
      if c <= 0xDBFF && i + 1 < len {
        let c2 = s[i + 1].to_int()
        if c2 >= 0xDC00 && c2 <= 0xDFFF {
          i += 2
          continue
        }
      }
      return i
    }
    i += 1
  }
  -1
}

///|
/// Sanitize a MoonBit String before passing it to stdlib host boundaries
/// (`@process`, `@xfs`, `@afs`, `@env`) that require valid UTF-16 with no lone surrogates.
/// Fast-paths valid strings by returning `s` unchanged; replaces lone surrogates
/// (`U+D800..U+DFFF`) with `U+FFFD`.
pub fn os_sanitize_utf16_for_host(s : String) -> String {
  let first = first_lone_surrogate_idx(s)
  if first < 0 {
    return s
  }
  let len = s.length()
  let sb = StringBuilder(capacity=len)
  if first > 0 {
    sb.write_string(str_slice(s, 0, first))
  }
  let mut i = first
  while i < len {
    let c = s[i].to_int()
    if c >= 0xD800 && c <= 0xDFFF {
      if c <= 0xDBFF && i + 1 < len {
        let c2 = s[i + 1].to_int()
        if c2 >= 0xDC00 && c2 <= 0xDFFF {
          let cp = 0x10000 + ((c - 0xD800) << 10) + (c2 - 0xDC00)
          sb.write_char(cp.unsafe_to_char())
          i += 2
          continue
        }
      }
      sb.write_char('\u{FFFD}')
      i += 1
    } else {
      sb.write_char(c.unsafe_to_char())
      i += 1
    }
  }
  sb.to_string()
}

///|
fn os_host_path(path : String) -> String {
  os_sanitize_utf16_for_host(os_resolve_path(path))
}

///|
fn os_sanitize_args_for_host(args : Array[String]) -> Array[String] {
  let mut dirty = false
  for a in args {
    if first_lone_surrogate_idx(a) >= 0 {
      dirty = true
      break
    }
  }
  if !dirty {
    return args
  }
  let out : Array[String] = Array(capacity=args.length())
  for a in args {
    out.push(os_sanitize_utf16_for_host(a))
  }
  out
}

///|
fn os_sanitize_env_for_host(env : Map[String, String]) -> Map[String, String] {
  let mut dirty = false
  for k, v in env {
    if first_lone_surrogate_idx(k) >= 0 || first_lone_surrogate_idx(v) >= 0 {
      dirty = true
      break
    }
  }
  if !dirty {
    return env
  }
  let out : Map[String, String] = Map([], capacity=env.length())
  for k, v in env {
    out[os_sanitize_utf16_for_host(k)] = os_sanitize_utf16_for_host(v)
  }
  out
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
    Some(sb) => sb.write_string(os_bytes_to_string(b))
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
    Some(sb) => sb.write_string(os_bytes_to_string(b))
    None => @stdio.stderr.write(b[:])
  }
}

///|
/// Write a string to stdout (or capture buffer during tests).
pub async fn os_write_stdout(s : String) -> Unit {
  match stdout_capture.val {
    Some(sb) => sb.write_string(s)
    None => {
      let b = os_string_to_bytes(s)
      if b.length() > 0 {
        @stdio.stdout.write(b[:])
      }
    }
  }
}

///|
/// Write a string to stderr (or capture buffer during tests).
pub async fn os_write_stderr(s : String) -> Unit {
  match stderr_capture.val {
    Some(sb) => sb.write_string(s)
    None => {
      let b = os_string_to_bytes(s)
      if b.length() > 0 {
        @stdio.stderr.write(b[:])
      }
    }
  }
}

///|
/// Extract a POSIX-style strerror message from an OS/IO error,
/// unwrapping `@io.ReaderError::TransportError` and `@io.WriterError::TransportError`.
pub fn os_error_message(err : Error) -> String {
  match err {
    @io.ReaderError::TransportError(inner, ..) => os_error_message(inner)
    @io.WriterError::TransportError(inner, ..) => os_error_message(inner)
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
/// Return true if err represents EPIPE / broken pipe (POSIX errno 32 on Darwin and Linux).
pub fn os_is_broken_pipe(err : Error) -> Bool {
  match err {
    @io.WriterError::TransportError(inner, ..) => os_is_broken_pipe(inner)
    @io.ReaderError::TransportError(inner, ..) => os_is_broken_pipe(inner)
    @io.PipeClosed => true
    @os_error.OsError(_, raw_code~, ..) => raw_code == 32
    _ => os_error_message(err) == "Broken pipe"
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
/// Return true if err represents ENOEXEC (Exec format error, errno 8 on POSIX).
pub fn os_is_exec_format_error(err : Error) -> Bool {
  match err {
    @os_error.OsError(_, raw_code~, ..) => raw_code == 8
    _ => os_error_message(err) == "Exec format error"
  }
}

///|
/// Return true if err is an unrecoverable fopen error (EMFILE, ENFILE, ENOMEM).
/// On both Darwin and Linux: ENOMEM=12, ENFILE=23, EMFILE=24.
pub fn os_is_fatal_fopen_error(err : Error) -> Bool {
  match err {
    @os_error.OsError(_, raw_code~, ..) =>
      raw_code == 12 || raw_code == 23 || raw_code == 24
    _ => {
      let msg = os_error_message(err)
      msg == "Too many open files" ||
      msg == "Too many open files in system" ||
      msg == "Cannot allocate memory"
    }
  }
}

///|
/// Check if a path is executable (resolved against logical cwd).
pub async fn os_can_execute(path : String) -> Bool {
  if path.length() == 0 {
    return false
  }
  @afs.can_execute(os_host_path(path)) catch {
    _ => false
  }
}

///|
/// Check if a path exists (resolved against logical cwd).
pub fn os_path_exists(path : String) -> Bool {
  if path.length() == 0 {
    return false
  }
  @xfs.path_exists(os_host_path(path))
}

///|
/// Check if a path is an existing directory (resolved against logical cwd).
pub fn os_is_dir(path : String) -> Bool {
  if path.length() == 0 {
    return false
  }
  @xfs.is_dir(os_host_path(path)) catch {
    _ => false
  }
}

///|
/// Check if a path is an existing regular file (resolved against logical cwd).
pub fn os_is_file(path : String) -> Bool {
  if path.length() == 0 {
    return false
  }
  @xfs.is_file(os_host_path(path)) catch {
    _ => false
  }
}

///|
/// Get file kind (following symlinks by default).
pub fn os_file_kind(
  path : String,
  follow_symlink~ : Bool = true,
) -> @xfs.FileKind? {
  if path.length() == 0 {
    return None
  }
  Some(@xfs.kind(os_host_path(path), follow_symlink~)) catch {
    _ => None
  }
}

///|
/// Get file mtime as (seconds, nanoseconds), or None if stat fails.
pub fn os_stat_mtime(
  path : String,
  follow_symlink~ : Bool = true,
) -> (Int64, Int32)? {
  if path.length() == 0 {
    return None
  }
  try {
    let ts = @xfs.mtime(os_host_path(path), follow_symlink~)
    Some((ts.sec(), ts.nsec()))
  } catch {
    _ => None
  }
}

///|
/// Get file identity (dev/ino) for directory deduplication.
pub fn os_stat_identity(path : String) -> @xfs.FileIdentity? {
  if path.length() == 0 {
    return None
  }
  @xfs.identity(os_host_path(path)) catch {
    _ => None
  }
}

///|
/// Read directory entries (resolved against logical cwd).
/// Returns None if directory cannot be opened.
/// Pre-checks readability with `@xfs.open(..., mode=ReadOnly)` so unreadable
/// directories (e.g. mode 0111/0000) return None quietly without triggering
/// `moonbitlang/x/fs`'s native C `perror("opendir")` on stderr.
pub fn os_read_dir(path : String) -> Array[String]? {
  if path.length() == 0 {
    return None
  }
  let resolved = os_host_path(path)
  try {
    let probe = @xfs.open(resolved, mode=ReadOnly)
    probe.close()
    let entries = @xfs.read_dir(resolved)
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
/// Open a file read-only and read all its bytes decoded losslessly via surrogateescape,
/// keeping the fd open until caller closes it.
pub async fn os_open_and_read_text(path : String) -> (OpenReadFile, String) {
  let f = @afs.open(os_host_path(path), mode=ReadOnly)
  errdefer f.close()
  let raw = f.read_all()
  ({ file: f, }, os_bytes_to_string(raw))
}

///|
/// Get file mtime as Ok(Some((sec, nsec))), Ok(None) on ENOENT/ENOTDIR, or Err(strerror)
/// on other stat/lstat errors (e.g., EACCES, ELOOP, ENAMETOOLONG).
/// Uses synchronous @xfs.mtime on the fast path to avoid async thread-pool overhead.
pub async fn os_stat_mtime_result(
  path : String,
  follow_symlink~ : Bool = true,
) -> Result[(Int64, Int32)?, String] {
  if path.length() == 0 {
    return Ok(None)
  }
  let resolved = os_host_path(path)
  try {
    let ts = @xfs.mtime(resolved, follow_symlink~)
    return Ok(Some((ts.sec(), ts.nsec())))
  } catch {
    err => if os_is_not_found(err) { return Ok(None) }
  }
  try {
    let ts = @afs.mtime(resolved, follow_symlink~)
    Ok(Some((ts.sec(), ts.subsec_nanos())))
  } catch {
    @os_error.OsError(NotFound, ..) | @os_error.OsError(NotDirectory, ..) =>
      Ok(None)
    err => Err(os_error_message(err))
  }
}

///|
/// Get file kind as Ok(Some(kind)), Ok(None) on ENOENT/ENOTDIR, or Err(strerror)
/// on other stat/lstat errors.
pub async fn os_file_kind_result(
  path : String,
  follow_symlink~ : Bool = true,
) -> Result[@afs.FileKind?, String] {
  if path.length() == 0 {
    return Ok(None)
  }
  try {
    let k = @afs.kind(os_host_path(path), follow_symlink~)
    Ok(Some(k))
  } catch {
    @os_error.OsError(NotFound, ..) | @os_error.OsError(NotDirectory, ..) =>
      Ok(None)
    err => Err(os_error_message(err))
  }
}

///|
/// Resolve an executable name in the host PATH (for internal helpers like `readlink`).
async fn os_find_in_host_path(prog : String) -> String? {
  let path_val = match os_get_env_var("PATH") {
    Some(p) => if p.length() > 0 { p } else { "/usr/bin:/bin" }
    None => "/usr/bin:/bin"
  }
  let plen = path_val.length()
  let mut pos = 0
  while true {
    let colon = str_index_char(path_val, pos, ':'.to_int())
    let dir = if colon < 0 {
      str_slice(path_val, pos, plen)
    } else {
      str_slice(path_val, pos, colon)
    }
    let cand = if dir.length() == 0 || dir == "." {
      prog
    } else if dir[dir.length() - 1] == '/' {
      dir + prog
    } else {
      dir + "/" + prog
    }
    if os_is_file(cand) && os_can_execute(cand) {
      return Some(cand)
    }
    if colon < 0 {
      break
    }
    pos = colon + 1
  }
  None
}

///|
/// Read a single-hop symlink target via `readlink -- <path>` resolved through PATH
/// (used only when `-L` encounters a symlink). Decodes output via surrogateescape.
pub async fn os_readlink_result(path : String) -> Result[String, String] {
  let resolved = os_host_path(path)
  if resolved.length() == 0 {
    return Err("No such file or directory")
  }
  let readlink_bin = match os_find_in_host_path("readlink") {
    Some(p) => os_sanitize_utf16_for_host(p)
    None => "/usr/bin/readlink"
  }
  let res = @process.run(
    readlink_bin,
    ["--", resolved][:],
    stdin=Empty,
    stdout=Collect,
    stderr=Collect,
    accepted_exit_code=fn(_) { true },
  ) catch {
    err => return Err(os_error_message(err))
  }
  if res.exit_code != 0 {
    let err_raw = os_bytes_to_string(res.stderr_binary())
    let msg = if err_raw.length() > 0 {
      let mut end = err_raw.length()
      while end > 0 && (err_raw[end - 1] == '\n' || err_raw[end - 1] == '\r') {
        end -= 1
      }
      str_slice(err_raw, 0, end)
    } else {
      "Invalid argument"
    }
    return Err(msg)
  }
  let raw = os_bytes_to_string(res.stdout_binary())
  let len = raw.length()
  if len > 0 && raw[len - 1] == '\n' {
    Ok(str_slice(raw, 0, len - 1))
  } else {
    Ok(raw)
  }
}

///|
/// Read a single-hop symlink target, returning None on error.
pub async fn os_readlink(path : String) -> String? {
  match os_readlink_result(path) {
    Ok(t) => Some(t)
    Err(_) => None
  }
}

///|
/// Detect if stdout (fd=1) or stderr (fd=2) is attached to a TTY.
/// Returns Some(ttyname) or Some("true") if it is a TTY, or None otherwise.
/// Fast-paths non-CharDevice streams (pipes, files) and `/dev/null` with zero spawns.
pub async fn os_isatty_name(fd : Int32) -> String? {
  let fd_path = if fd == 1 {
    "/dev/fd/1"
  } else if fd == 2 {
    "/dev/fd/2"
  } else {
    return None
  }
  let kind = @afs.kind(fd_path) catch { _ => return None }
  match kind {
    @afs.Regular
    | @afs.Directory
    | @afs.Pipe
    | @afs.Socket
    | @afs.BlockDevice
    | @afs.SymLink => return None
    @afs.Console => return Some("true")
    _ => ()
  }
  match (os_stat_identity(fd_path), os_stat_identity("/dev/null")) {
    (Some(id1), Some(id2)) => if id1 == id2 { return None }
    _ => ()
  }
  if fd == 1 {
    let res = @process.run(
      "/bin/sh",
      [
        "-c", "if [ -t 1 ]; then tty <&1 >&2 2>/dev/null || echo true >&2; else exit 1; fi",
      ][:],
      stdin=Empty,
      stdout=Inherit,
      stderr=Collect,
      accepted_exit_code=fn(_) { true },
    ) catch {
      _ => return None
    }
    if res.exit_code != 0 {
      return None
    }
    let s = os_bytes_to_string(res.stderr_binary())
    let mut end = s.length()
    while end > 0 && (s[end - 1] == '\n' || s[end - 1] == '\r') {
      end -= 1
    }
    let name = str_slice(s, 0, end)
    Some(if name.length() > 0 { name } else { "true" })
  } else {
    let res = @process.run(
      "/bin/sh",
      [
        "-c", "if [ -t 2 ]; then tty <&2 2>/dev/null || echo true; else exit 1; fi",
      ][:],
      stdin=Empty,
      stdout=Collect,
      stderr=Inherit,
      accepted_exit_code=fn(_) { true },
    ) catch {
      _ => return None
    }
    if res.exit_code != 0 {
      return None
    }
    let s = os_bytes_to_string(res.stdout_binary())
    let mut end = s.length()
    while end > 0 && (s[end - 1] == '\n' || s[end - 1] == '\r') {
      end -= 1
    }
    let name = str_slice(s, 0, end)
    Some(if name.length() > 0 { name } else { "true" })
  }
}

///|
/// Read entire file decoded losslessly via surrogateescape (async, uses @afs for accurate OsError).
pub async fn os_read_file_text(path : String) -> String {
  let raw = @afs.read_binary(os_host_path(path))
  os_bytes_to_string(raw)
}

///|
/// Read entire file as bytes (async, uses @afs for accurate OsError).
pub async fn os_read_file_bytes(path : String) -> Bytes {
  @afs.read_binary(os_host_path(path))
}

///|
/// Write text to a file using lossless surrogateescape inverse encoding (truncate or append; async),
/// distinguishing open vs write errors for GNU Make's `$(file >...)` diagnostics.
pub async fn os_file_write_text(
  path : String,
  content : String,
  append~ : Bool = false,
) -> Result[Unit, (String, String)] {
  let resolved = os_host_path(path)
  let bytes = os_string_to_bytes(content)
  let create_mode : @afs.CreateMode = if append {
    OpenOrCreate
  } else {
    CreateOrTruncate
  }
  let f = @afs.open(resolved, mode=WriteOnly, append~, create_mode~) catch {
    err => return Err(("open", os_error_message(err)))
  }
  defer f.close()
  f.write(bytes[:]) catch {
    err => return Err(("write", os_error_message(err)))
  }
  Ok(())
}

///|
/// Read text from a file using lossless surrogateescape decoding (async),
/// distinguishing open (incl. ENOENT) vs read errors for GNU Make's `$(file <...)` diagnostics.
pub async fn os_file_read_text(
  path : String,
) -> Result[String?, (String, String)] {
  let resolved = os_host_path(path)
  let f = @afs.open(resolved, mode=ReadOnly) catch {
    err =>
      if os_is_not_found(err) {
        return Ok(None)
      } else {
        return Err(("open", os_error_message(err)))
      }
  }
  defer f.close()
  let raw = f.read_all() catch {
    err => return Err(("read", os_error_message(err)))
  }
  Ok(Some(os_bytes_to_string(raw)))
}

///|
/// Write text to a file using lossless surrogateescape inverse encoding (truncate or append; async).
pub async fn os_write_file_text(
  path : String,
  content : String,
  append~ : Bool = false,
) -> Unit {
  let resolved = os_host_path(path)
  let bytes = os_string_to_bytes(content)
  if append {
    @afs.write_binary(resolved, bytes[:], append=true, create_mode=OpenOrCreate)
  } else {
    @afs.write_binary(resolved, bytes[:], create_mode=CreateOrTruncate)
  }
}

///|
/// Open/create or touch a file without writing data (for $(file >foo) with no 2nd arg).
pub async fn os_open_write_empty(path : String, append~ : Bool = false) -> Unit {
  let resolved = os_host_path(path)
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
  let resolved = os_host_path(path)
  try {
    let rp = @afs.realpath(resolved)
    // Verify the resolved path exists (matching GNU Make's stat check).
    if @afs.exists(os_sanitize_utf16_for_host(rp)) {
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
  @xfs.create_dir(os_host_path(path))
}

///|
/// Remove a file (resolved against logical cwd).
pub fn os_remove_file(path : String) -> Unit raise {
  @xfs.remove_file(os_host_path(path))
}

///|
/// Remove a directory recursively (async).
pub async fn os_remove_recursive(path : String) -> Unit nocancel {
  @afs.remove(os_host_path(path), recursive=true, allow_missing=true)
}

///|
/// Get all environment variables from the host process.
pub fn os_get_env_vars() -> Map[String, String] {
  @env.get_env_vars()
}

///|
/// Get a single environment variable from the host process.
pub fn os_get_env_var(name : String) -> String? {
  @env.get_env_var(os_sanitize_utf16_for_host(name))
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
/// Check whether stdout (fd 1) and stderr (fd 2) refer to the same underlying file/stream
/// (matching GNU Make output.c check_io_state() fstat(1)==fstat(2) check).
pub fn os_stdout_stderr_same() -> Bool {
  if stdout_capture.val is Some(_) || stderr_capture.val is Some(_) {
    return false
  }
  match (os_stat_identity("/dev/fd/1"), os_stat_identity("/dev/fd/2")) {
    (Some(id1), Some(id2)) => id1 == id2
    _ => false
  }
}

///|
/// Monotonic counter mixed into temporary filename generation to reduce collisions
/// across concurrent sub-makes started in the same timestamp tick.
let tmpfile_nonce : Ref[UInt32] = { val: 0U, }

///|
/// Generate a candidate `GmXXXXXX` path in `tmpdir` by mixing `make_rand()`,
/// `@env.now()`, logical cwd hash, monotonic nonce, and retry attempt.
fn os_next_tmpfile_path(tmpdir : String, attempt : Int32) -> String {
  tmpfile_nonce.val += 1U
  let now = @env.now()
  let now_lo = (now & 0xFFFF_FFFFUL).to_uint()
  let now_hi = ((now >> 32) & 0xFFFF_FFFFUL).to_uint()
  let cwd_h = jhash_string(os_get_cwd())
  let mut x = make_rand() ^
    now_lo ^
    (now_hi * 0x85EB_CA6BU) ^
    (cwd_h * 0xC2B2_AE35U) ^
    (tmpfile_nonce.val * 0x9E37_79B9U) ^
    (attempt.reinterpret_as_uint() * 0x27D4_EB2DU)
  x = (x ^ (x >> 16)) * 0x85EB_CA6BU
  x = (x ^ (x >> 13)) * 0xC2B2_AE35U
  x = x ^ (x >> 16)
  let hex = "0123456789abcdef"
  let sb = StringBuilder(capacity=tmpdir.length() + 16)
  sb.write_string(tmpdir)
  if tmpdir != "/" {
    sb.write_char('/')
  }
  sb.write_string("Gm")
  for k = 0; k < 6; k = k + 1 {
    let nibble = ((x >> (k * 4)) & 0xfU).reinterpret_as_int()
    sb.write_char(hex[nibble].to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
/// Create a unique empty temporary file in TMPDIR for output-sync capture (mode 0600).
/// Returns Some(absolute_path) on success, or None if TMPDIR is unwritable/missing.
pub async fn os_create_output_tmpfile() -> String? {
  let tmpdir_raw = match os_get_env_var("TMPDIR") {
    Some(d) => if d.length() > 0 { d } else { "/tmp" }
    None => "/tmp"
  }
  let tmpdir = normalize_cwd_path(os_host_path(tmpdir_raw))
  let empty = Bytes::make(0, b'\x00')
  for attempt = 0; attempt < 64; attempt = attempt + 1 {
    let path = os_next_tmpfile_path(tmpdir, attempt)
    let ok = try {
      @afs.write_binary(path, empty[:], create_mode=CreateNew, permission=0o600)
      true
    } catch {
      _ => false
    }
    if ok {
      return Some(path)
    }
  }
  None
}

///|
/// Append raw bytes to a file (used by output-sync temp files).
pub async fn os_append_file_bytes(path : String, b : Bytes) -> Unit {
  if b.length() == 0 {
    return
  }
  @afs.write_binary(
    os_sanitize_utf16_for_host(path),
    b[:],
    append=true,
    create_mode=OpenOrCreate,
  )
}

///|
/// Run a child process, collecting stdout and returning (exit_code, stdout_bytes).
/// Stderr is inherited (or redirected to output_context temp file / stderr_capture if active).
pub async fn os_run_process_collect(
  prog : String,
  args : Array[String],
  env : Map[String, String],
  cwd? : String,
) -> (Int32, Bytes) {
  let workdir = match cwd {
    Some(d) => os_host_path(d)
    None => os_sanitize_utf16_for_host(os_get_cwd())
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
  let sync_err_file : String? = match sync_out {
    Some(ctx) => ctx.err_path
    None => None
  }
  let capture_err = sync_err_file is None &&
    (stderr_capture.val is Some(_) || sync_out is Some(_))
  let stderr_mode : @process.ProcessOutput = match sync_err_file {
    Some(ep) => AppendFile(os_sanitize_utf16_for_host(ep))
    None => if capture_err { Collect } else { Inherit }
  }
  let host_prog = os_sanitize_utf16_for_host(prog)
  let host_args = os_sanitize_args_for_host(args)
  let host_env = os_sanitize_env_for_host(env)
  let res = @process.run(
    host_prog,
    host_args[:],
    extra_env=host_env,
    inherit_env=false,
    stdin=Inherit,
    stdout=Collect,
    stderr=stderr_mode,
    cwd=workdir,
    accepted_exit_code=fn(_) { true },
  )
  if sync_err_file is None {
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
            Some(sb) => sb.write_string(os_bytes_to_string(res.stderr_binary()))
            None => ()
          }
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
    Some(d) => os_host_path(d)
    None => os_sanitize_utf16_for_host(os_get_cwd())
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
  let host_prog = os_sanitize_utf16_for_host(prog)
  let host_args = os_sanitize_args_for_host(args)
  let host_env = os_sanitize_env_for_host(env)
  let res = @process.run(
    host_prog,
    host_args[:],
    extra_env=host_env,
    inherit_env=false,
    stdin=Inherit,
    stdout=stdout_mode,
    stderr=stderr_mode,
    cwd=workdir,
    accepted_exit_code=fn(_) { true },
  )
  if capture_out {
    match stdout_capture.val {
      Some(sb) => sb.write_string(os_bytes_to_string(res.stdout_binary()))
      None => ()
    }
  }
  if capture_err {
    match stderr_capture.val {
      Some(sb) => sb.write_string(os_bytes_to_string(res.stderr_binary()))
      None => ()
    }
  }
  res.exit_code
}

///|
/// Opaque handle to a spawned child process (exposes non-blocking exit status query for cleanup).
pub struct JobProcessHandle {
  priv proc : @process.Process
}

///|
/// Return the child's raw exit status if already exited (negative `-sig` if killed by signal).
pub fn JobProcessHandle::try_exit_status(self : JobProcessHandle) -> Int32? {
  self.proc.try_wait() catch {
    _ => None
  }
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
/// Returns `(pid, handle)` immediately.
/// For `--output-sync` (`-O`), `out_file`/`err_file` redirect child stdout/stderr
/// directly to temp files (with `DuplicateStdout` when `combine_stderr` is true),
/// avoiding pipe deadlocks on backgrounded grandchildren and preserving interleaving.
pub async fn os_spawn_job_process(
  tg : @async.TaskGroup,
  queue : @aqueue.Queue[SpawnedResult],
  child_id : Int32,
  prog : String,
  args : Array[String],
  env : Map[String, String],
  good_stdin : Bool,
  collect_output : Bool,
  out_file~ : String? = None,
  err_file~ : String? = None,
  combine_stderr~ : Bool = false,
  cwd? : String,
) -> (Int32, JobProcessHandle) {
  let workdir = match cwd {
    Some(d) => os_host_path(d)
    None => os_sanitize_utf16_for_host(os_get_cwd())
  }
  let stdin_mode : @process.ProcessInput = if good_stdin {
    Inherit
  } else {
    Empty
  }
  let use_tmpfiles = collect_output && out_file is Some(_)
  let capture_out = (!use_tmpfiles && collect_output) ||
    (!use_tmpfiles && stdout_capture.val is Some(_))
  let capture_err = (!use_tmpfiles && collect_output && !combine_stderr) ||
    (!use_tmpfiles && !collect_output && stderr_capture.val is Some(_))
  let stdout_mode : @process.ProcessOutput = match out_file {
    Some(op) if collect_output => AppendFile(os_sanitize_utf16_for_host(op))
    _ => if capture_out { Collect } else { Inherit }
  }
  let stderr_mode : @process.ProcessOutput = if collect_output &&
    use_tmpfiles &&
    combine_stderr {
    DuplicateStdout
  } else {
    match err_file {
      Some(ep) if collect_output => AppendFile(os_sanitize_utf16_for_host(ep))
      _ =>
        if collect_output && combine_stderr {
          DuplicateStdout
        } else if capture_err {
          Collect
        } else {
          Inherit
        }
    }
  }
  let host_prog = os_sanitize_utf16_for_host(prog)
  let host_args = os_sanitize_args_for_host(args)
  let host_env = os_sanitize_env_for_host(env)
  let proc = @process.spawn(
    tg,
    host_prog,
    host_args[:],
    extra_env=host_env,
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
  let handle : JobProcessHandle = { proc, }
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
        code = proc.wait() catch {
          err => {
            if @async.is_being_cancelled() {
              raise err
            }
            127
          }
        }
      })
    } else {
      code = proc.wait() catch {
        err => {
          if @async.is_being_cancelled() {
            raise err
          }
          127
        }
      }
    }
    if !collect_output {
      match (stdout_capture.val, out_bytes) {
        (Some(sb), Some(b)) => sb.write_string(os_bytes_to_string(b))
        _ => ()
      }
      match (stderr_capture.val, err_bytes) {
        (Some(sb), Some(b)) => sb.write_string(os_bytes_to_string(b))
        _ => ()
      }
    }
    let (exit_code, exit_sig) = if code < 0 { (0, -code) } else { (code, 0) }
    let _ = queue.try_put({
      child_id,
      pid,
      exit_code,
      exit_sig,
      stdout_bytes: if collect_output && !use_tmpfiles {
        out_bytes
      } else {
        None
      },
      stderr_bytes: if collect_output && !use_tmpfiles && !combine_stderr {
        err_bytes
      } else {
        None
      },
    }) catch {
      _ => false
    }
  })
  (pid, handle)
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
  let resolved = os_host_path(path)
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
/// Touch a file on disk: create if absent, or update mtime by rewriting 1 byte on the
/// open descriptor (matching GNU Make remake.c:1305-1339).
/// Returns `Err((phase, strerror))` with phase `"open"`, `"fstat"`, `"read"`, or `"write"`.
pub fn os_touch_file(path : String) -> Result[Unit, (String, String)] {
  let resolved = os_host_path(path)
  let f = @xfs.open(resolved, mode=ReadWrite, create_mode=OpenOrCreate) catch {
    err => return Err(("open", os_error_message(err)))
  }
  let sz = f.size() catch {
    err => {
      f.close()
      return Err(("fstat", os_error_message(err)))
    }
  }
  if sz > 0L {
    defer f.close()
    let b = f.read_exactly(1) catch {
      err => return Err(("read", os_error_message(err)))
    }
    f.write_at(b[:], position=0L) catch {
      err => return Err(("write", os_error_message(err)))
    }
    Ok(())
  } else {
    // Write 1 byte on the already-open handle to bump mtime, then truncate back to 0.
    let one = Bytes::make(1, b'x')
    let write_err : String? = try {
      f.write_at(one[:], position=0L)
      None
    } catch {
      err => Some(os_error_message(err))
    }
    f.close()
    match write_err {
      Some(msg) => return Err(("write", msg))
      None => ()
    }
    let f2 = @xfs.open(resolved, mode=ReadWrite, create_mode=TruncateExisting) catch {
      err => return Err(("open", os_error_message(err)))
    }
    f2.close()
    Ok(())
  }
}

///|
/// Logical chdir for `-C`: verifies target is a searchable (+x) directory (raising
/// accurate OsError on ENOENT/ENOTDIR/EACCES without requiring +r permission)
/// and updates logical cwd to its realpath.
pub async fn os_chdir_logical(dir : String) -> Unit {
  let resolved = os_host_path(dir)
  if resolved.length() == 0 {
    let _ = @afs.kind("")
    return
  }
  let probe = if resolved == "/" { "/." } else { resolved + "/." }
  let _ = @afs.kind(probe)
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
  let tmpdir = normalize_cwd_path(os_host_path(tmpdir_raw))
  let empty = Bytes::make(0, b'\x00')
  for attempt = 0; attempt < 16; attempt = attempt + 1 {
    let path = os_next_tmpfile_path(tmpdir, attempt)
    let ok = try {
      @afs.write_binary(path, empty[:], create_mode=CreateNew, permission=0o600)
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
  let tmpdir = normalize_cwd_path(os_host_path(tmpdir_raw))
  for attempt = 0; attempt < 100; attempt = attempt + 1 {
    let path = os_next_tmpfile_path(tmpdir, attempt)
    let ok = try {
      @afs.write_binary(
        path,
        content[:],
        create_mode=CreateNew,
        permission=0o600,
      )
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
/// Handle for random-access positional reads (used by ar_scan to avoid loading entire archives).
pub struct OsRandFile {
  priv file : @xfs.File
  size : Int64
}

///|
/// Open a file for positional read_at access. Returns None if open/size fails.
pub fn os_open_rand_file(path : String) -> OsRandFile? {
  if path.length() == 0 {
    return None
  }
  let resolved = os_host_path(path)
  let file = @xfs.open(resolved, mode=@xfs.Mode::ReadOnly) catch {
    _ => return None
  }
  let size = file.size() catch {
    _ => {
      file.close()
      return None
    }
  }
  Some({ file, size, })
}

///|
/// Read exactly `len` bytes at `pos` into `buf[0 .. len]`. Returns false on short read or error.
pub fn OsRandFile::read_exact_at(
  self : OsRandFile,
  buf : FixedArray[Byte],
  len : Int32,
  pos : Int64,
) -> Bool {
  if len == 0 {
    return true
  }
  if pos < 0L || pos + len.to_int64() > self.size {
    return false
  }
  let mut got = 0
  while got < len {
    let n = self.file.read_into_at(
      buf.mut_view(start=got, end=len),
      position=pos + got.to_int64(),
    ) catch {
      _ => return false
    }
    if n <= 0 {
      return false
    }
    got += n
  }
  true
}

///|
/// Close a random-access file handle.
pub fn OsRandFile::close(self : OsRandFile) -> Unit {
  self.file.close()
}

///|
/// Reset logical cwd to the host process cwd (without disturbing unit-test stdio capture).
pub fn os_reset_cwd() -> Unit {
  logical_cwd.val = ""
  os_init_cwd()
}

///|
fn pad_zero_int(v : Int32, width : Int32) -> String {
  let neg = v < 0
  let s = if neg { (-v).to_string() } else { v.to_string() }
  if s.length() >= width {
    if neg {
      "-" + s
    } else {
      s
    }
  } else {
    let sb = StringBuilder(capacity=width + 1)
    if neg {
      sb.write_char('-')
    }
    for _i = 0; _i < width - s.length(); _i = _i + 1 {
      sb.write_char('0')
    }
    sb.write_string(s)
    sb.to_string()
  }
}

///|
fn load_tzif_zone(id : String, path : String) -> @time.Zone? {
  let bytes = @xfs.read_file_to_bytes(os_sanitize_utf16_for_host(path)) catch {
    _ => return None
  }
  let z = @time.Zone::from_tzif(id, bytes[:]) catch { _ => return None }
  Some(z)
}

///|
/// Parse a simple POSIX `TZ` string `STD[+-]HH[:MM[:SS]]` (or `<STD>[+-]HH[:MM[:SS]]`)
/// into a fixed-offset `@time.Zone`. Per POSIX, positive offsets are west of UTC
/// (e.g. `EST5` => UTC-05:00) and negative offsets are east of UTC (`UTC-2` => UTC+02:00).
fn parse_posix_tz_zone(tz : String) -> @time.Zone? {
  let len = tz.length()
  if len < 4 {
    return None
  }
  let mut i = 0
  let abbrev : String = if tz[0] == '<' {
    let close = str_index_char(tz, 1, '>'.to_int())
    if close <= 1 {
      return None
    }
    i = close + 1
    str_slice(tz, 1, close)
  } else {
    while i < len && is_alpha(tz[i].to_int()) {
      i += 1
    }
    if i < 3 {
      return None
    }
    str_slice(tz, 0, i)
  }
  if i >= len {
    return None
  }
  let mut west = true
  if tz[i] == '+' {
    west = true
    i += 1
  } else if tz[i] == '-' {
    west = false
    i += 1
  }
  if i >= len || !is_digit(tz[i].to_int()) {
    return None
  }
  let mut hh = 0
  let mut digits = 0
  while i < len && is_digit(tz[i].to_int()) && digits < 2 {
    hh = hh * 10 + (tz[i].to_int() - '0'.to_int())
    i += 1
    digits += 1
  }
  if hh > 18 {
    return None
  }
  let mut mm = 0
  let mut ss = 0
  if i < len && tz[i] == ':' {
    i += 1
    let mut md = 0
    while i < len && is_digit(tz[i].to_int()) && md < 2 {
      mm = mm * 10 + (tz[i].to_int() - '0'.to_int())
      i += 1
      md += 1
    }
    if md == 0 || mm >= 60 {
      return None
    }
    if i < len && tz[i] == ':' {
      i += 1
      let mut sd = 0
      while i < len && is_digit(tz[i].to_int()) && sd < 2 {
        ss = ss * 10 + (tz[i].to_int() - '0'.to_int())
        i += 1
        sd += 1
      }
      if sd == 0 || ss >= 60 {
        return None
      }
    }
  }
  // Ignore any trailing DST rule only if we consumed a valid offset (e.g., EST5 or EST5:00).
  let total_sec = hh * 3600 + mm * 60 + ss
  let offset_sec = if west { -total_sec } else { total_sec }
  Some(@time.fixed_zone(tz, offset_sec, abbrev~)) catch {
    _ => None
  }
}

///|
fn resolve_local_zone() -> @time.Zone {
  let tz_env = os_get_env_var("TZ")
  match cached_local_zone.val {
    Some((cached_tz, z)) if cached_tz == tz_env => return z
    _ => ()
  }
  let resolved : @time.Zone = match tz_env {
    Some(raw) if raw.length() > 0 => {
      let tz = if raw[0] == ':' { raw[1:].to_owned() } else { raw }
      if tz == "UTC" || tz == "UTC0" || tz == "GMT" || tz == "GMT0" || tz == "Z" {
        @time.utc_zone
      } else if tz.length() > 0 && tz[0] == '/' {
        match load_tzif_zone(tz, tz) {
          Some(z) => z
          None => @time.utc_zone
        }
      } else {
        match load_tzif_zone(tz, "/usr/share/zoneinfo/" + tz) {
          Some(z) => z
          None =>
            match load_tzif_zone(tz, "/var/db/timezone/zoneinfo/" + tz) {
              Some(z) => z
              None =>
                match parse_posix_tz_zone(tz) {
                  Some(z) => z
                  None => @time.utc_zone
                }
            }
        }
      }
    }
    _ => {
      let native_z : @time.Zone? = Some(@time.local_zone()) catch { _ => None }
      match native_z {
        Some(z) => z
        None =>
          match load_tzif_zone("local", "/etc/localtime") {
            Some(z) => z
            None => @time.utc_zone
          }
      }
    }
  }
  cached_local_zone.val = Some((tz_env, resolved))
  resolved
}

///|
/// Format Unix epoch seconds as `YYYY-MM-DD HH:MM:SS` in local time (falling back to UTC).
/// Returns None if the timestamp is outside representable civil range (matches C `localtime` == NULL).
pub fn os_format_epoch_local(sec : Int64) -> String? {
  let zone = resolve_local_zone()
  let zdt = @time.unix(sec, nanosecond=0, zone~) catch { _ => return None }
  let y = pad_zero_int(zdt.year(), 4)
  let mo = pad_zero_int(zdt.month(), 2)
  let d = pad_zero_int(zdt.day(), 2)
  let h = pad_zero_int(zdt.hour(), 2)
  let mi = pad_zero_int(zdt.minute(), 2)
  let s = pad_zero_int(zdt.second(), 2)
  Some("\{y}-\{mo}-\{d} \{h}:\{mi}:\{s}")
}

///|
/// Reset OS module state (for unit tests).
pub fn reset_os_globals() -> Unit {
  logical_cwd.val = ""
  os_init_cwd()
  stdout_capture.val = None
  stderr_capture.val = None
  cached_local_zone.val = None
}
