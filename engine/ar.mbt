// Interface to 'ar' archives (port of ar.c).

///|
/// Fast O(1) synchronous pre-check: can `name` possibly be an archive-member reference `lib(mem)`?
pub fn ar_name_quick(name : String) -> Bool {
  let len = name.length()
  len >= 4 && name[len - 1] == ')'
}

///|
/// C: ar_name() in ar.c
/// Return true if NAME is an archive-member reference like `lib(member)`.
/// Signals fatal error for unsupported `lib((entry))`.
pub async fn ar_name(name : String) -> Bool {
  if !ar_name_quick(name) {
    return false
  }
  let p = str_index_char(name, 0, '('.to_int())
  if p <= 0 {
    return false
  }
  let end = name.length() - 1
  if end == p + 1 {
    return false
  }
  if name[p + 1] == '(' && name[end - 1] == ')' {
    fatal(None, "attempt to use unsupported feature: '\{name}'")
  }
  true
}

///|
/// C: ar_parse_name() in ar.c
/// Split `lib(member)` into `(lib, member)`.
pub async fn ar_parse_name(name : String) -> (String, String) {
  let p = str_index_char(name, 0, '('.to_int())
  if p < 0 {
    fatal(None, "INTERNAL: ar_parse_name: bad name '\{name}'")
  }
  let arname = str_slice(name, 0, p)
  let memname = str_slice(name, p + 1, name.length() - 1)
  (arname, memname)
}

///|
/// C: ar_member_date() in ar.c
/// Return the modification time (Unix seconds) of archive member NAME, or -1 if absent.
pub async fn ar_member_date(name : String) -> Int64 {
  let (arname, memname) = ar_parse_name(name)

  // Make sure we know the modtime of the archive itself if it exists.
  let mut arfile = lookup_file(arname)
  if arfile is None && file_exists_p(arname) {
    arfile = Some(enter_file(arname))
  }
  match arfile {
    Some(af) => {
      let _ = f_mtime(af, false)
    }
    None => ()
  }

  let val = ar_scan(arname, fn(mem, truncated, _, _, _, date) {
    if ar_name_equal(memname, mem, truncated) {
      date
    } else {
      0L
    }
  })

  if val > 0L {
    val
  } else {
    -1L
  }
}

///|
/// C: ar_touch() in ar.c
/// Set archive member NAME's modtime to now. Returns 0 on success, non-zero on error.
pub async fn ar_touch(name : String) -> Int32 {
  let (arname, memname) = ar_parse_name(name)

  let arfile = enter_file(arname)
  let _ = f_mtime(arfile, false)

  let (rc, emsg) = ar_member_touch(arname, memname)
  match rc {
    -1 => {
      error(None, "touch: archive '\{arname}' does not exist")
      1
    }
    -2 => {
      error(None, "touch: '\{arname}' is not a valid archive")
      1
    }
    -3 => {
      perror_with_name("touch: ", arname, emsg)
      1
    }
    1 => {
      error(None, "touch: member '\{memname}' does not exist in '\{arname}'")
      1
    }
    0 => 0
    _ => {
      error(None, "touch: bad return code from ar_member_touch on '\{name}'")
      1
    }
  }
}

///|
/// C: ar_glob_pattern_p() in ar.c
fn ar_glob_pattern_p(pattern : String, quote : Bool) -> Bool {
  let len = pattern.length()
  let mut opened = false
  let mut i = 0
  while i < len {
    let ch = pattern[i]
    if ch == '?' || ch == '*' {
      return true
    } else if ch == '\\' {
      if quote {
        i += 2
        continue
      }
    } else if ch == '[' {
      opened = true
    } else if ch == ']' {
      if opened {
        return true
      }
    }
    i += 1
  }
  false
}

///|
/// C: ar_glob() in ar.c
/// Glob for MEMBER_PATTERN inside archive ARNAME.
/// Returns sorted array of "ARNAME(MEMBER)" matches, or None if not a glob or no matches.
pub async fn ar_glob(
  arname : String,
  member_pattern : String,
) -> Array[String]? {
  if !ar_glob_pattern_p(member_pattern, true) {
    return None
  }
  let matches : Array[String] = []
  let _ = ar_scan(arname, fn(mem, _, _, _, _, _) {
    if fnmatch_component(member_pattern, mem, pathname=true) {
      matches.push("\{arname}(\{mem})")
    }
    0L
  })
  if matches.length() == 0 {
    return None
  }
  matches.sort_by(alpha_compare)
  Some(matches)
}
