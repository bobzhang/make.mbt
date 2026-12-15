// Pattern-matching file search paths VPATH / vpath / GPATH (port of vpath.c).

///|
/// Selective VPATH entry (struct vpath in vpath.c).
pub(all) struct Vpath {
  mut next : Vpath?
  pattern : String
  percent : Int32 // index of '%' in pattern, or -1
  patlen : Int32
  searchpath : Array[String]
  maxlen : Int32
}

///|
/// Global VPATH / GPATH state (vpath.c).
pub let vpaths : Ref[Vpath?] = { val: None, }

///|
pub let general_vpath : Ref[Vpath?] = { val: None, }

///|
pub let gpaths : Ref[Vpath?] = { val: None, }

///|
/// Reset vpath globals (called by reset_globals).
pub fn reset_vpath_globals() -> Unit {
  vpaths.val = None
  general_vpath.val = None
  gpaths.val = None
}

///|
/// C: construct_vpath_list() in vpath.c
/// Construct or remove VPATH entries for `pattern` and `dirpath`.
/// If `dirpath` is None, removes matching entries (or all entries if `pattern` is None).
pub fn construct_vpath_list(pattern : String?, dirpath : String?) -> Unit {
  let (pat_unq, pct) : (String?, Int32) = match pattern {
    Some(pat) => {
      let (u, p) = find_percent(pat)
      (Some(u), p)
    }
    None => (None, -1)
  }

  match dirpath {
    None => {
      // Remove matching listings.
      let mut lastpath : Vpath? = None
      let mut path = vpaths.val
      while path is Some(cur) {
        let next = cur.next
        let remove = match pat_unq {
          None => true
          Some(pu) => pct == cur.percent && pu == cur.pattern
        }
        if remove {
          match lastpath {
            None => vpaths.val = next
            Some(lp) => lp.next = next
          }
        } else {
          lastpath = Some(cur)
        }
        path = next
      }
      return
    }
    Some(dp) => {
      let pat_str = match pat_unq {
        Some(pu) => pu
        None => "%"
      }
      let len = dp.length()
      let mut p = 0
      while p < len && stop_set(dp[p].to_int(), MAP_BLANK | MAP_PATHSEP) {
        p += 1
      }
      let entries : Array[String] = []
      let mut maxvpath = 0
      while p < len {
        let v = p
        while p < len && dp[p] != ':' && !is_blank(dp[p].to_int()) {
          p += 1
        }
        let mut elen = p - v
        // Strip single trailing '/' unless root "/".
        if elen > 1 && dp[v + elen - 1] == '/' {
          elen -= 1
        }
        if elen > 1 || (elen == 1 && dp[v] != '.') {
          let dir_str = dir_name(str_slice(dp, v, v + elen))
          entries.push(dir_str)
          if elen > maxvpath {
            maxvpath = elen
          }
        }
        while p < len && stop_set(dp[p].to_int(), MAP_BLANK | MAP_PATHSEP) {
          p += 1
        }
      }
      if entries.length() > 0 {
        let vp : Vpath = {
          next: vpaths.val,
          pattern: pat_str,
          percent: pct,
          patlen: pat_str.length(),
          searchpath: entries,
          maxlen: maxvpath,
        }
        vpaths.val = Some(vp)
      }
    }
  }
}

///|
/// C: build_vpath_lists() in vpath.c
/// Reverse selective vpaths into makefile order and build general VPATH / GPATH lists.
pub async fn build_vpath_lists() -> Unit {
  // Reverse vpaths chain.
  let mut rev : Vpath? = None
  let mut old = vpaths.val
  while old is Some(cur) {
    let nexto = cur.next
    cur.next = rev
    rev = Some(cur)
    old = nexto
  }
  vpaths.val = rev

  // Build general_vpath from VPATH variable.
  let vpath_val = next_token(allocated_expand_variable("VPATH"))
  if vpath_val.length() > 0 {
    let save_vpaths = vpaths.val
    vpaths.val = None
    construct_vpath_list(Some("%"), Some(vpath_val))
    general_vpath.val = vpaths.val
    vpaths.val = save_vpaths
  }

  // Build gpaths from GPATH variable.
  let gpath_val = next_token(allocated_expand_variable("GPATH"))
  if gpath_val.length() > 0 {
    let save_vpaths = vpaths.val
    vpaths.val = None
    construct_vpath_list(Some("%"), Some(gpath_val))
    gpaths.val = vpaths.val
    vpaths.val = save_vpaths
  }
}

///|
/// C: gpath_search() in vpath.c
pub fn gpath_search(file : String, len : Int32) -> Bool {
  match gpaths.val {
    None => false
    Some(gp) => {
      if len > gp.maxlen {
        return false
      }
      let target = str_slice(file, 0, len)
      for entry in gp.searchpath {
        if entry == target {
          return true
        }
      }
      false
    }
  }
}

///|
/// C: selective_vpath_search() in vpath.c
/// Returns Some((found_path, mtime, path_index)) or None.
pub async fn selective_vpath_search(
  path : Vpath,
  file : String,
  need_mtime~ : Bool = true,
) -> (String, UInt64, Int32)? {
  let not_target = match lookup_file(file) {
    None => true
    Some(f) => !f.is_target
  }

  let slash = str_rindex_char(file, '/'.to_int())
  let name_dplen = if slash >= 0 { slash } else { 0 }
  let dir_prefix = if name_dplen > 0 {
    str_slice(file, 0, name_dplen)
  } else {
    ""
  }
  let filename = if name_dplen > 0 {
    str_slice(file, name_dplen + 1, file.length())
  } else {
    file
  }

  for i = 0; i < path.searchpath.length(); i = i + 1 {
    let vdir = path.searchpath[i]
    let full_dir = if name_dplen > 0 { vdir + "/" + dir_prefix } else { vdir }
    let candidate = if full_dir.length() > 0 &&
      full_dir[full_dir.length() - 1] != '/' {
      full_dir + "/" + filename
    } else {
      full_dir + filename
    }

    let mut exists = false
    let mut exists_in_cache = false
    let mut mtime : UInt64? = None

    // Check if mentioned in the makefile.
    match lookup_file(candidate) {
      Some(f) => {
        exists = not_target || f.is_target
        if exists && (f.last_mtime == OLD_MTIME || f.last_mtime == NEW_MTIME) {
          mtime = Some(f.last_mtime)
        }
      }
      None => ()
    }

    if !exists {
      let check_dir = if full_dir.length() == 0 { "/" } else { full_dir }
      if dir_file_exists_p(check_dir, filename) {
        exists = true
        exists_in_cache = true
      }
    }

    if exists {
      if exists_in_cache {
        match os_stat_mtime(candidate) {
          None => continue
          Some((sec, nsec)) =>
            if need_mtime && mtime is None {
              mtime = Some(file_timestamp_cons(Some(candidate), sec, nsec))
            }
        }
      }
      let final_mtime = match mtime {
        Some(m) => m
        None => UNKNOWN_MTIME
      }
      return Some((candidate, final_mtime, i))
    }
  }
  None
}

///|
/// C: vpath_search() in vpath.c
/// Returns Some((found_path, mtime, vpath_index, path_index)) or None.
pub async fn vpath_search(
  file : String,
  need_mtime~ : Bool = true,
) -> (String, UInt64, Int32, Int32)? {
  if file.length() == 0 ||
    file[0] == '/' ||
    (vpaths.val is None && general_vpath.val is None) {
    return None
  }

  let mut vidx = 0
  let mut cur = vpaths.val
  while cur is Some(v) {
    if pattern_matches(v.pattern, v.percent, file) {
      match selective_vpath_search(v, file, need_mtime~) {
        Some((found, mtime, pidx)) => return Some((found, mtime, vidx, pidx))
        None => ()
      }
    }
    vidx += 1
    cur = v.next
  }

  match general_vpath.val {
    Some(gv) =>
      match selective_vpath_search(gv, file, need_mtime~) {
        Some((found, mtime, pidx)) => return Some((found, mtime, vidx, pidx))
        None => ()
      }
    None => ()
  }
  None
}

///|
/// Format VPATH search paths matching print_vpath_data_base() in vpath.c.
pub fn format_vpath_data_base() -> String {
  let sb = StringBuilder()
  sb.write_string("\n# VPATH Search Paths\n\n")
  let mut nvpaths = 0
  let mut cur = vpaths.val
  while cur is Some(v) {
    nvpaths += 1
    sb.write_string("vpath \{v.pattern} ")
    for i = 0; i < v.searchpath.length(); i = i + 1 {
      if i > 0 {
        sb.write_char(':')
      }
      sb.write_string(v.searchpath[i])
    }
    sb.write_char('\n')
    cur = v.next
  }
  if nvpaths == 0 {
    sb.write_string("# No 'vpath' search paths.\n")
  } else {
    sb.write_string("\n# \{nvpaths} 'vpath' search paths.\n")
  }
  match general_vpath.val {
    None => sb.write_string("\n# No general ('VPATH' variable) search path.\n")
    Some(gv) => {
      sb.write_string("\n# General ('VPATH' variable) search path:\n# ")
      for i = 0; i < gv.searchpath.length(); i = i + 1 {
        if i > 0 {
          sb.write_char(':')
        }
        sb.write_string(gv.searchpath[i])
      }
      sb.write_char('\n')
    }
  }
  sb.to_string()
}

///|
/// C: print_vpath_data_base() in vpath.c
pub async fn print_vpath_data_base() -> Unit {
  outputs(false, format_vpath_data_base())
}
