// Directory cache and GNU glob/fnmatch support (port of dir.c & GNU glob).

///|
priv struct DirFile {
  mut impossible : Bool
}

///|
priv struct DirectoryContents {
  id : Int32
  mut counter : UInt64
  mut readable : Bool
  dirfiles : Map[String, DirFile]
}

///|
priv struct Directory {
  name : String
  mut counter : UInt64
  mut contents : DirectoryContents?
}

///|
let directories_cache : Map[String, Directory] = Map([])

///|
/// Deduplication index of DirectoryContents by @xfs.FileIdentity (dev, ino) equality,
/// independent of mutable directory mtime so modifying a directory never splits aliases.
let dir_contents_by_id : Array[(@xfs.FileIdentity, DirectoryContents)] = []

///|
let next_dir_contents_id : Ref[Int32] = { val: 1, }

///|
/// C: hash_init_directories() / reset for tests
pub fn reset_dir_globals() -> Unit {
  directories_cache.clear()
  dir_contents_by_id.clear()
  next_dir_contents_id.val = 1
}

///|
/// Refresh a DirectoryContents in-place from the filesystem.
fn populate_directory_contents(
  dc : DirectoryContents,
  dir_name : String,
) -> Unit {
  dc.counter = command_count.val
  dc.dirfiles.clear()
  match os_read_dir(dir_name) {
    None => dc.readable = false
    Some(entries) => {
      dc.readable = true
      // Ensure "." and ".." are present in the cache just like POSIX readdir.
      dc.dirfiles["."] = { impossible: false, }
      dc.dirfiles[".."] = { impossible: false, }
      for e in entries {
        dc.dirfiles[e] = { impossible: false, }
      }
    }
  }
}

///|
/// Populate or look up a deduplicated DirectoryContents by (dev, ino) identity.
fn load_directory_contents(dir_name : String) -> DirectoryContents? {
  if !os_is_dir(dir_name) {
    return None
  }
  match os_stat_identity(dir_name) {
    Some(fid) => {
      for entry in dir_contents_by_id {
        let (existing_fid, existing_dc) = entry
        if existing_fid == fid {
          if existing_dc.counter != command_count.val {
            populate_directory_contents(existing_dc, dir_name)
          }
          return Some(existing_dc)
        }
      }
      let id = next_dir_contents_id.val
      next_dir_contents_id.val += 1
      let dc : DirectoryContents = {
        id,
        counter: command_count.val,
        readable: false,
        dirfiles: Map([]),
      }
      populate_directory_contents(dc, dir_name)
      dir_contents_by_id.push((fid, dc))
      Some(dc)
    }
    None => {
      let id = next_dir_contents_id.val
      next_dir_contents_id.val += 1
      let dc : DirectoryContents = {
        id,
        counter: command_count.val,
        readable: false,
        dirfiles: Map([]),
      }
      populate_directory_contents(dc, dir_name)
      Some(dc)
    }
  }
}

///|
/// C: find_directory() in dir.c
fn find_directory(name : String) -> Directory {
  match directories_cache.get(name) {
    Some(dir) => {
      let ctr = match dir.contents {
        Some(dc) => dc.counter
        None => dir.counter
      }
      if ctr == command_count.val {
        return dir
      }
      dir.contents = load_directory_contents(name)
      dir.counter = command_count.val
      dir
    }
    None => {
      let dir : Directory = {
        name,
        counter: command_count.val,
        contents: load_directory_contents(name),
      }
      directories_cache[name] = dir
      dir
    }
  }
}

///|
/// C: dir_contents_file_exists_p() in dir.c
fn dir_contents_file_exists_p(dir : Directory, filename : String) -> Bool {
  match dir.contents {
    None => false
    Some(dc) => {
      if !dc.readable {
        return false
      }
      if filename.length() == 0 {
        return true
      }
      match dc.dirfiles.get(filename) {
        Some(df) => !df.impossible
        None => false
      }
    }
  }
}

///|
/// C: dir_file_exists_p() in dir.c
pub fn dir_file_exists_p(dirname : String, filename : String) -> Bool {
  dir_contents_file_exists_p(find_directory(dirname), filename)
}

///|
/// Split path into (dirname, filename) matching dir.c logic.
fn split_dir_file(name : String) -> (String, String) {
  let slash = str_rindex_char(name, '/'.to_int())
  if slash < 0 {
    (".", name)
  } else if slash == 0 {
    ("/", str_slice(name, 1, name.length()))
  } else {
    (str_slice(name, 0, slash), str_slice(name, slash + 1, name.length()))
  }
}

///|
/// Combined synchronous directory cache lookup for non-archive paths:
/// returns -1 if impossible, 1 if exists, 0 if neither.
/// Avoids splitting the path and probing the directory cache twice in pattern_search().
pub fn dir_lookup_status(name : String) -> Int32 {
  let (dirname, filename) = split_dir_file(name)
  let dir = find_directory(dirname)
  match dir.contents {
    None => 0
    Some(dc) =>
      if filename.length() == 0 {
        if dc.readable {
          1
        } else {
          0
        }
      } else {
        match dc.dirfiles.get(filename) {
          Some(df) =>
            if df.impossible {
              -1
            } else if dc.readable {
              1
            } else {
              0
            }
          None => 0
        }
      }
  }
}

///|
/// Synchronous file_exists_p for non-archive paths (avoids async overhead in hot loops).
pub fn file_exists_p_nonar(name : String) -> Bool {
  let (dirname, filename) = split_dir_file(name)
  dir_file_exists_p(dirname, filename)
}

///|
/// C: file_exists_p() in dir.c
pub async fn file_exists_p(name : String) -> Bool {
  if ar_name_quick(name) && ar_name(name) {
    return ar_member_date(name) != -1L
  }
  file_exists_p_nonar(name)
}

///|
/// C: file_impossible() in dir.c
pub fn file_impossible(filename : String) -> Unit {
  let (dirname, base) = split_dir_file(filename)
  let dir = find_directory(dirname)
  let dc = match dir.contents {
    Some(c) => c
    None => {
      let id = next_dir_contents_id.val
      next_dir_contents_id.val += 1
      let c : DirectoryContents = {
        id,
        counter: command_count.val,
        readable: false,
        dirfiles: Map([]),
      }
      dir.contents = Some(c)
      c
    }
  }
  match dc.dirfiles.get(base) {
    Some(df) => df.impossible = true
    None => dc.dirfiles[base] = { impossible: true, }
  }
}

///|
/// C: file_impossible_p() in dir.c
pub fn file_impossible_p(filename : String) -> Bool {
  let (dirname, base) = split_dir_file(filename)
  let dir = find_directory(dirname)
  match dir.contents {
    None => false
    Some(dc) =>
      match dc.dirfiles.get(base) {
        Some(df) => df.impossible
        None => false
      }
  }
}

///|
/// C: dir_name() in dir.c
pub fn dir_name(dir : String) -> String {
  find_directory(dir).name
}

///|
/// Return true if string contains any unescaped glob metacharacters ('*', '?', '[').
fn has_glob_meta(pattern : String) -> Bool {
  let len = pattern.length()
  let mut i = 0
  while i < len {
    let c = pattern[i].to_int()
    if c == '\\'.to_int() {
      i += 2
      continue
    }
    if c == '*'.to_int() || c == '?'.to_int() || c == '['.to_int() {
      return true
    }
    i += 1
  }
  false
}

///|
/// Remove backslash escapes from a literal glob pattern component.
fn unescape_glob_literal(s : String) -> String {
  let len = s.length()
  let sb = StringBuilder(capacity=len)
  let mut i = 0
  while i < len {
    if s[i] == '\\' && i + 1 < len {
      i += 1
      sb.write_substring(s, i, 1)
    } else {
      sb.write_substring(s, i, 1)
    }
    i += 1
  }
  sb.to_string()
}

///|
/// GNU fnmatch (single path component, or full path when `pathname=true` for FNM_PATHNAME)
/// with FNM_PERIOD semantics.
/// Supports *, ?, [...], [!...] / [^...], POSIX classes [:alpha:] etc., ranges a-z, and backslash escaping.
pub fn fnmatch_component(
  pattern : String,
  name : String,
  pathname~ : Bool = false,
) -> Bool {
  let plen = pattern.length()
  let nlen = name.length()
  // FNM_PERIOD: leading '.' in name must be matched explicitly by '.' (or '\.') in pattern.
  if nlen > 0 && name[0] == '.' {
    let explicit_dot = (plen >= 1 && pattern[0] == '.') ||
      (plen >= 2 && pattern[0] == '\\' && pattern[1] == '.')
    if !explicit_dot {
      return false
    }
  }
  fnmatch_iter(pattern, plen, name, nlen, pathname)
}

///|
/// FNM_PERIOD helper: returns true if `name[ni]` is a leading '.' (at index 0,
/// or immediately after '/' when `pathname` / FNM_PATHNAME is true).
fn is_leading_dot(name : String, ni : Int32, pathname : Bool) -> Bool {
  name[ni] == '.' && (ni == 0 || (pathname && name[ni - 1] == '/'))
}

///|
/// Iterative two-pointer glob matcher with O(n * m) worst-case complexity
/// (avoids exponential backtracking on repeated '*' wildcards).
fn fnmatch_iter(
  pat : String,
  plen : Int32,
  name : String,
  nlen : Int32,
  pathname : Bool,
) -> Bool {
  let mut pi = 0
  let mut ni = 0
  let mut star_pi = -1
  let mut star_ni = -1
  while ni < nlen {
    if pi < plen {
      let pc = pat[pi].to_int()
      if pc == '*'.to_int() {
        // FNM_PERIOD: '*' cannot match a leading '.' (even 0 chars).
        if !is_leading_dot(name, ni, pathname) {
          while pi < plen && pat[pi] == '*' {
            pi += 1
          }
          if pi == plen {
            if pathname {
              for k = ni; k < nlen; k = k + 1 {
                if name[k] == '/' {
                  return false
                }
              }
            }
            return true
          }
          star_pi = pi
          star_ni = ni
          continue
        }
      } else if pc == '?'.to_int() {
        if (!pathname || name[ni] != '/') && !is_leading_dot(name, ni, pathname) {
          pi += 1
          ni += 1
          continue
        }
      } else if pc == '['.to_int() {
        let nc = name[ni].to_int()
        if (!pathname || nc != '/'.to_int()) &&
          !is_leading_dot(name, ni, pathname) {
          match match_bracket(pat, pi + 1, plen, nc) {
            Some((matched, next_pi)) =>
              if matched {
                pi = next_pi
                ni += 1
                continue
              }
            None =>
              if nc == '['.to_int() {
                pi += 1
                ni += 1
                continue
              }
          }
        }
      } else if pc == '\\'.to_int() {
        if pi + 1 >= plen {
          if name[ni] == '\\' {
            pi += 1
            ni += 1
            continue
          }
        } else if name[ni] == pat[pi + 1] {
          pi += 2
          ni += 1
          continue
        }
      } else if name[ni].to_int() == pc {
        pi += 1
        ni += 1
        continue
      }
    }
    if star_pi >= 0 {
      // With FNM_PATHNAME/FNM_PERIOD, '*' cannot advance past '/' or a leading '.'.
      if (pathname && name[star_ni] == '/') ||
        is_leading_dot(name, star_ni, pathname) {
        return false
      }
      star_ni += 1
      ni = star_ni
      pi = star_pi
    } else {
      return false
    }
  }
  while pi < plen && pat[pi] == '*' {
    pi += 1
  }
  pi == plen
}

///|
/// Match a POSIX character class name (e.g. "alpha", "digit", "space").
fn match_posix_class(cls : String, ch : Int32) -> Bool {
  match cls {
    "alnum" =>
      (ch >= '0'.to_int() && ch <= '9'.to_int()) ||
      (ch >= 'A'.to_int() && ch <= 'Z'.to_int()) ||
      (ch >= 'a'.to_int() && ch <= 'z'.to_int())
    "alpha" =>
      (ch >= 'A'.to_int() && ch <= 'Z'.to_int()) ||
      (ch >= 'a'.to_int() && ch <= 'z'.to_int())
    "blank" => ch == ' '.to_int() || ch == '\t'.to_int()
    "cntrl" => (ch >= 0 && ch <= 0x1F) || ch == 0x7F
    "digit" => ch >= '0'.to_int() && ch <= '9'.to_int()
    "graph" => ch >= 0x21 && ch <= 0x7E
    "lower" => ch >= 'a'.to_int() && ch <= 'z'.to_int()
    "print" => ch >= 0x20 && ch <= 0x7E
    "punct" =>
      (ch >= 0x21 && ch <= 0x2F) ||
      (ch >= 0x3A && ch <= 0x40) ||
      (ch >= 0x5B && ch <= 0x60) ||
      (ch >= 0x7B && ch <= 0x7E)
    "space" =>
      ch == ' '.to_int() ||
      ch == '\t'.to_int() ||
      ch == '\n'.to_int() ||
      ch == '\r'.to_int() ||
      ch == 0x0B ||
      ch == 0x0C
    "upper" => ch >= 'A'.to_int() && ch <= 'Z'.to_int()
    "xdigit" =>
      (ch >= '0'.to_int() && ch <= '9'.to_int()) ||
      (ch >= 'A'.to_int() && ch <= 'F'.to_int()) ||
      (ch >= 'a'.to_int() && ch <= 'f'.to_int())
    _ => false
  }
}

///|
/// Match a bracket expression [...] starting just after '['.
/// Returns Some((matched, index_after_closing_bracket)) or None if no closing ']'.
fn match_bracket(
  pat : String,
  start : Int32,
  plen : Int32,
  ch : Int32,
) -> (Bool, Int32)? {
  let mut i = start
  if i >= plen {
    return None
  }
  let mut negate = false
  if pat[i] == '!' || pat[i] == '^' {
    negate = true
    i += 1
  }
  let mut matched = false
  let mut first = true
  while i < plen {
    if pat[i] == ']' && !first {
      let ok = if negate { !matched } else { matched }
      return Some((ok, i + 1))
    }
    first = false
    // Check for POSIX character class [:class:].
    if pat[i] == '[' && i + 1 < plen && pat[i + 1] == ':' {
      let mut j = i + 2
      while j + 1 < plen && !(pat[j] == ':' && pat[j + 1] == ']') {
        j += 1
      }
      if j + 1 < plen && pat[j] == ':' && pat[j + 1] == ']' {
        let cls = str_slice(pat, i + 2, j)
        if match_posix_class(cls, ch) {
          matched = true
        }
        i = j + 2
        continue
      }
    }
    // Read first char (with backslash escape).
    let mut c1 = pat[i].to_int()
    if c1 == '\\'.to_int() && i + 1 < plen {
      i += 1
      c1 = pat[i].to_int()
    }
    i += 1
    // Check for range c1-c2 (only if '-' is followed by something other than ']').
    if i + 1 < plen && pat[i] == '-' && pat[i + 1] != ']' {
      i += 1 // skip '-'
      let mut c2 = pat[i].to_int()
      if c2 == '\\'.to_int() && i + 1 < plen {
        i += 1
        c2 = pat[i].to_int()
      }
      i += 1
      if ch >= c1 && ch <= c2 {
        matched = true
      }
    } else if ch == c1 {
      matched = true
    }
  }
  None
}

///|
/// Check if a path exists on disk (including dangling symlinks, matching lstat).
fn glob_path_exists(path : String) -> Bool {
  if os_file_kind(path, follow_symlink=false) is Some(_) {
    return true
  }
  os_path_exists(path)
}

///|
/// Glob a single path pattern using the directory cache and GNU glob semantics.
/// Tilde expansion is performed by callers (parse_file_seq / multi_glob) via tilde_expand_async.
/// Returns sorted matching paths. If no matches, returns empty array.
pub fn glob_pattern(pattern : String) -> Array[String] {
  if pattern.length() == 0 {
    return []
  }
  // Check trailing slash requirement (matches directories only and preserves trailing '/').
  let mut trailing_slash = false
  let mut pat_body = pattern
  if pat_body.length() > 1 && pat_body[pat_body.length() - 1] == '/' {
    trailing_slash = true
    let mut end = pat_body.length()
    while end > 1 && pat_body[end - 1] == '/' {
      end -= 1
    }
    pat_body = str_slice(pat_body, 0, end)
  }
  // Root "/" special case.
  if pat_body == "/" {
    if os_is_dir("/") {
      return ["/"]
    }
    return []
  }
  // Fast path: no glob metacharacters anywhere.
  if !has_glob_meta(pat_body) {
    let literal = unescape_glob_literal(pat_body)
    if trailing_slash {
      if os_is_dir(literal) {
        return [literal + "/"]
      }
      return []
    } else {
      if glob_path_exists(literal) {
        return [literal]
      }
      return []
    }
  }
  // Split into path segments, preserving leading '/' if absolute.
  let is_abs = pat_body[0] == '/'
  let segments : Array[String] = []
  let plen = pat_body.length()
  let mut idx = if is_abs { 1 } else { 0 }
  while idx < plen {
    while idx < plen && pat_body[idx] == '/' {
      idx += 1
    }
    if idx >= plen {
      break
    }
    let start = idx
    while idx < plen && pat_body[idx] != '/' {
      if pat_body[idx] == '\\' && idx + 1 < plen {
        idx += 2
      } else {
        idx += 1
      }
    }
    segments.push(str_slice(pat_body, start, idx))
  }
  if segments.length() == 0 {
    if is_abs && os_is_dir("/") {
      return ["/"]
    }
    return []
  }
  // Expand segment by segment.
  let mut current : Array[String] = [if is_abs { "/" } else { "" }]
  let nseg = segments.length()
  for si = 0; si < nseg; si = si + 1 {
    let seg = segments[si]
    let is_last = si == nseg - 1
    let need_dir = !is_last || trailing_slash
    let seg_is_glob = has_glob_meta(seg)
    let next : Array[String] = []
    for base in current {
      let dir_to_read = if base.length() == 0 { "." } else { base }
      if !seg_is_glob {
        let lit = unescape_glob_literal(seg)
        let candidate = join_glob_path(base, lit)
        if need_dir {
          if os_is_dir(candidate) {
            next.push(candidate)
          }
        } else if lit == "." || lit == ".." {
          if os_is_dir(candidate) {
            next.push(candidate)
          }
        } else if glob_path_exists(candidate) {
          next.push(candidate)
        }
      } else {
        // Iterate dc.dirfiles directly without allocating a copy of all entries.
        let dir = find_directory(dir_to_read)
        match dir.contents {
          Some(dc) if dc.readable =>
            for entry, df in dc.dirfiles {
              if !df.impossible && fnmatch_component(seg, entry) {
                let candidate = join_glob_path(base, entry)
                if need_dir {
                  if os_is_dir(candidate) {
                    next.push(candidate)
                  }
                } else {
                  next.push(candidate)
                }
              }
            }
          _ => ()
        }
      }
    }
    current = next
    if current.length() == 0 {
      return []
    }
  }
  // Apply trailing slash if requested.
  if trailing_slash {
    for i = 0; i < current.length(); i = i + 1 {
      current[i] = current[i] + "/"
    }
  }
  // Sort results in ASCII/lexicographical order (matching GNU glob).
  current.sort_by(alpha_compare)
  current
}

///|
fn join_glob_path(base : String, entry : String) -> String {
  if base.length() == 0 {
    entry
  } else if base == "/" {
    "/" + entry
  } else {
    base + "/" + entry
  }
}

///|
/// C: print_dir_data_base() formatter in dir.c.
pub fn format_dir_data_base() -> String {
  let sb = StringBuilder()
  sb.write_string("\n# Directories\n\n")
  let mut files = 0
  let mut impossible = 0
  for _, dir in directories_cache {
    match dir.contents {
      None => sb.write_string("# \{dir.name}: could not be stat'd.\n")
      Some(dc) =>
        if !dc.readable {
          sb.write_string(
            "# \{dir.name} (device 0, inode \{dc.id}): could not be opened.\n",
          )
        } else {
          let mut f = 0
          let mut im = 0
          for _, df in dc.dirfiles {
            if df.impossible {
              im += 1
            } else {
              f += 1
            }
          }
          sb.write_string("# \{dir.name} (device 0, inode \{dc.id}): ")
          if f == 0 {
            sb.write_string("No")
          } else {
            sb.write_string("\{f}")
          }
          sb.write_string(" files, ")
          if im == 0 {
            sb.write_string("no")
          } else {
            sb.write_string("\{im}")
          }
          sb.write_string(" impossibilities.\n")
          files += f
          impossible += im
        }
    }
  }
  sb.write_string("\n# ")
  if files == 0 {
    sb.write_string("No")
  } else {
    sb.write_string("\{files}")
  }
  sb.write_string(" files, ")
  if impossible == 0 {
    sb.write_string("no")
  } else {
    sb.write_string("\{impossible}")
  }
  sb.write_string(
    " impossibilities in \{directories_cache.length()} directories.\n",
  )
  sb.to_string()
}

///|
/// C: print_dir_data_base() in dir.c.
pub async fn print_dir_data_base() -> Unit {
  outputs(false, format_dir_data_base())
}
