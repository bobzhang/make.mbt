// Dependency structures and filename sequence parsing (port of dep.h & parse_file_seq in read.c).

///|
/// Flag bits for eval_makefile / read_all_makefiles (dep.h).
pub const RM_NOFLAG : Int32 = 0

///|
pub const RM_NO_DEFAULT_GOAL : Int32 = 1 // 1 << 0

///|
pub const RM_INCLUDED : Int32 = 2 // 1 << 1

///|
pub const RM_DONTCARE : Int32 = 4 // 1 << 2

///|
pub const RM_NO_TILDE : Int32 = 8 // 1 << 3

///|
/// Options for parse_file_seq (dep.h).
pub const PARSEFS_NONE : Int32 = 0x0000

///|
pub const PARSEFS_NOSTRIP : Int32 = 0x0001

///|
pub const PARSEFS_NOAR : Int32 = 0x0002

///|
pub const PARSEFS_NOGLOB : Int32 = 0x0004

///|
pub const PARSEFS_EXISTS : Int32 = 0x0008

///|
pub const PARSEFS_NOCACHE : Int32 = 0x0010

///|
pub const PARSEFS_ONEWORD : Int32 = 0x0020

///|
pub const PARSEFS_WAIT : Int32 = 0x0040

///|
/// Chain of filenames for parsing and globbing (struct nameseq in dep.h).
pub(all) struct Nameseq {
  mut next : Nameseq?
  mut name : String
}

///|
pub fn Nameseq::new(name : String) -> Nameseq {
  { next: None, name, }
}

///|
/// Dependency entry for a target or pattern rule (struct dep in dep.h).
pub(all) struct Dep {
  mut next : Dep?
  mut name : String?
  mut file : File?
  mut shuf : Dep?
  mut stem : String?
  mut flags : Int32
  mut changed : Bool
  mut ignore_mtime : Bool
  mut staticpattern : Bool
  mut need_2nd_expansion : Bool
  mut ignore_automatic_vars : Bool
  mut is_explicit : Bool
  mut wait_here : Bool
}

///|
pub fn Dep::new(name? : String) -> Dep {
  {
    next: None,
    name,
    file: None,
    shuf: None,
    stem: None,
    flags: 0,
    changed: false,
    ignore_mtime: false,
    staticpattern: false,
    need_2nd_expansion: false,
    ignore_automatic_vars: false,
    is_explicit: false,
    wait_here: false,
  }
}

///|
/// Goal dependency entry for goals and read_all_makefiles (struct goaldep in dep.h).
pub(all) struct GoalDep {
  mut next : GoalDep?
  mut name : String?
  mut file : File?
  mut shuf : GoalDep?
  mut stem : String?
  mut flags : Int32
  mut changed : Bool
  mut ignore_mtime : Bool
  mut staticpattern : Bool
  mut need_2nd_expansion : Bool
  mut ignore_automatic_vars : Bool
  mut is_explicit : Bool
  mut wait_here : Bool
  mut error : String?
  mut floc : Floc?
}

///|
pub fn GoalDep::new(name? : String) -> GoalDep {
  {
    next: None,
    name,
    file: None,
    shuf: None,
    stem: None,
    flags: 0,
    changed: false,
    ignore_mtime: false,
    staticpattern: false,
    need_2nd_expansion: false,
    ignore_automatic_vars: false,
    is_explicit: false,
    wait_here: false,
    error: None,
    floc: None,
  }
}

///|
/// C: dep_name(d) macro in dep.h
pub fn dep_name(d : Dep) -> String {
  match d.name {
    Some(n) => n
    None =>
      match d.file {
        Some(f) => f.name
        None => ""
      }
  }
}

///|
/// C: dep_name(g) for GoalDep
pub fn goaldep_name(g : GoalDep) -> String {
  match g.name {
    Some(n) => n
    None =>
      match g.file {
        Some(f) => f.name
        None => ""
      }
  }
}

///|
/// C: copy_dep() in misc.c
pub fn copy_dep(d : Dep) -> Dep {
  {
    next: None,
    name: d.name,
    file: d.file,
    shuf: d.shuf,
    stem: d.stem,
    flags: d.flags,
    changed: d.changed,
    ignore_mtime: d.ignore_mtime,
    staticpattern: d.staticpattern,
    need_2nd_expansion: d.need_2nd_expansion,
    ignore_automatic_vars: d.ignore_automatic_vars,
    is_explicit: d.is_explicit,
    wait_here: d.wait_here,
  }
}

///|
/// C: copy_dep_chain() in misc.c
pub fn copy_dep_chain(d : Dep?) -> Dep? {
  let mut first : Dep? = None
  let mut last : Dep? = None
  let mut cur = d
  while cur is Some(node) {
    let c = copy_dep(node)
    match last {
      None => {
        first = Some(c)
        last = Some(c)
      }
      Some(l) => {
        l.next = Some(c)
        last = Some(c)
      }
    }
    cur = node.next
  }
  first
}

///|
/// C: free_dep_chain() in dep.h (GC-managed in MoonBit)
pub fn free_dep_chain(_d : Dep?) -> Unit {
  ()
}

///|
/// C: free_ns_chain() in misc.c (GC-managed in MoonBit)
pub fn free_ns_chain(_n : Nameseq?) -> Unit {
  ()
}

///|
/// C: ar_name() in ar.c
/// Return true if `name` is an archive-member reference like `lib(member)`.
/// Raises fatal error on unsupported `lib((entry))`.
pub async fn ar_name(name : String) -> Bool {
  let lp = str_index_char(name, 0, '('.to_int())
  if lp <= 0 {
    return false
  }
  let end = name.length() - 1
  if name[end] != ')' || end == lp + 1 {
    return false
  }
  if name[lp + 1] == '(' && name[end - 1] == ')' {
    fatal(None, "attempt to use unsupported feature: '\{name}'")
  }
  true
}

///|
/// C: ar_parse_name() in ar.c
/// Split `lib(member)` into `(lib, member)`.
pub async fn ar_parse_name(name : String) -> (String, String) {
  let lp = str_index_char(name, 0, '('.to_int())
  if lp < 0 {
    fatal(None, "INTERNAL: ar_parse_name: bad name '\{name}'")
  }
  let arname = str_slice(name, 0, lp)
  let memname = str_slice(name, lp + 1, name.length() - 1)
  (arname, memname)
}

///|
/// C: tilde_expand() in read.c
/// Expand leading ~ or ~/ using the Make variable HOME (with undefined-var
/// warning suppressed), falling back to host environment HOME.
pub async fn tilde_expand_async(name : String) -> String? {
  if name.length() == 0 || name[0] != '~' {
    return None
  }
  if name.length() == 1 || name[1] == '/' {
    let save = warn_get(WtUndefinedVar)
    warn_set(WtUndefinedVar, WIgnore)
    let home_var = allocated_expand_variable("HOME")
    warn_set(WtUndefinedVar, save)
    let home_opt : String? = if home_var.length() > 0 {
      Some(home_var)
    } else {
      os_get_env_var("HOME")
    }
    match home_opt {
      Some(home) =>
        if home.length() > 0 {
          return Some(home + str_slice(name, 1, name.length()))
        }
      None => ()
    }
  }
  None
}

///|
/// Check if string contains any raw glob metacharacter ('?', '*', '[').
/// Mirrors `strpbrk(name, "?*[")` in read.c.
fn has_raw_glob_char(s : String) -> Bool {
  let len = s.length()
  for i = 0; i < len; i = i + 1 {
    let c = s[i]
    if c == '?' || c == '*' || c == '[' {
      return true
    }
  }
  false
}

///|
/// Strip leading `./` references from a filename (matching parse_file_seq in read.c).
fn strip_leading_dotslash(tok : String) -> String {
  let len = tok.length()
  let mut i = 0
  while len - i > 2 && tok[i] == '.' && tok[i + 1] == '/' {
    i += 2
    while i < len && tok[i] == '/' {
      i += 1
    }
  }
  if i == 0 {
    tok
  } else if i == len {
    "./"
  } else {
    str_slice(tok, i, len)
  }
}

///|
/// C: parse_file_seq() in read.c (returning Dep chain and updated string index).
pub async fn parse_file_seq_deps(
  s : String,
  start : Int32,
  stopmap : Int32,
  prefix : String?,
  flags : Int32,
) -> (Dep?, Int32) {
  let len = s.length()
  let mut findmap = stopmap | MAP_NUL
  if (flags & PARSEFS_ONEWORD) == 0 {
    findmap = findmap | MAP_BLANK
  }
  let full_stopmap = stopmap | MAP_NUL
  let pfx = match prefix {
    Some(p) => p
    None => ""
  }

  let mut head : Dep? = None
  let mut tail : Dep? = None
  let mut found_wait = false
  let mut ar_prefix : String? = None
  let mut p = start

  let emit = fn(nm : String) {
    let d = Dep::new(name=pfx + nm)
    if found_wait {
      d.wait_here = true
      found_wait = false
    }
    match tail {
      None => {
        head = Some(d)
        tail = Some(d)
      }
      Some(t) => {
        t.next = Some(d)
        tail = Some(d)
      }
    }
  }

  while true {
    p = next_token_idx(s, p)
    if p >= len || stop_set(s[p].to_int(), full_stopmap) {
      break
    }

    let (raw_tok, next_p) = find_map_unquote_token(s, p, findmap)
    p = next_p

    if (flags & PARSEFS_WAIT) != 0 && raw_tok == ".WAIT" {
      found_wait = true
      continue
    }

    let mut tok = if (flags & PARSEFS_NOSTRIP) == 0 {
      strip_leading_dotslash(raw_tok)
    } else {
      raw_tok
    }

    // Archive group expansion: "libf.a(x.o y.o z.o)" -> "libf.a(x.o)" "libf.a(y.o)" "libf.a(z.o)"
    if (flags & PARSEFS_NOAR) == 0 {
      if ar_prefix is None &&
        tok.length() > 0 &&
        tok[0] != '(' &&
        tok[tok.length() - 1] != ')' {
        let lp = str_index_char(tok, 0, '('.to_int())
        if lp >= 0 {
          // Look ahead for a word ending with ')'.
          let mut e = p
          let mut found_close = false
          while e < len {
            let o = e
            e = next_token_idx(s, e)
            while e < len && !stop_set(s[e].to_int(), findmap) {
              e += 1
            }
            if e == o {
              break
            }
            if e > 0 && s[e - 1] == ')' {
              found_close = true
              break
            }
          }
          if found_close {
            ar_prefix = Some(str_slice(tok, 0, lp + 1))
            tok = str_slice(tok, lp + 1, tok.length())
            if tok.length() == 0 {
              continue
            }
          }
        }
      }

      match ar_prefix {
        Some(ap) =>
          if tok.length() > 0 && tok[tok.length() - 1] == ')' {
            ar_prefix = None
            if tok.length() == 1 {
              continue
            }
            tok = ap + tok
          } else {
            tok = ap + tok + ")"
          }
        None => ()
      }
    }

    if (flags & PARSEFS_NOGLOB) != 0 {
      emit(tok)
      continue
    }

    // Globbing path.
    let mut name = tok
    if name.length() > 0 && name[0] == '~' {
      match tilde_expand_async(name) {
        Some(expanded) => name = expanded
        None => ()
      }
    }

    let mut memname : String? = None
    if (flags & PARSEFS_NOAR) == 0 && ar_name(name) {
      let (an, mn) = ar_parse_name(name)
      name = an
      memname = Some(mn)
    }

    let nlist : Array[String] = if (flags & PARSEFS_EXISTS) == 0 &&
      !has_raw_glob_char(name) {
      [name]
    } else {
      let matches = glob_pattern(name)
      if matches.length() > 0 {
        matches
      } else if (flags & PARSEFS_EXISTS) != 0 {
        []
      } else {
        [name]
      }
    }

    for item in nlist {
      match memname {
        Some(mn) =>
          // Archive member globbing (ar_glob) deferred until ar.c port; keep memname as-is.
          emit(item + "(" + mn + ")")
        None => emit(item)
      }
    }
  }

  (head, p)
}

///|
/// C: parse_file_seq() returning a Nameseq chain and updated string index.
pub async fn parse_file_seq_ns(
  s : String,
  start : Int32,
  stopmap : Int32,
  prefix : String?,
  flags : Int32,
) -> (Nameseq?, Int32) {
  let (deps, end_p) = parse_file_seq_deps(s, start, stopmap, prefix, flags)
  let mut head : Nameseq? = None
  let mut tail : Nameseq? = None
  let mut cur = deps
  while cur is Some(d) {
    let ns = Nameseq::new(dep_name(d))
    match tail {
      None => {
        head = Some(ns)
        tail = Some(ns)
      }
      Some(t) => {
        t.next = Some(ns)
        tail = Some(ns)
      }
    }
    cur = d.next
  }
  (head, end_p)
}

///|
/// Convenience alias matching C name parse_file_seq().
pub async fn parse_file_seq(
  s : String,
  start : Int32,
  stopmap : Int32,
  prefix : String?,
  flags : Int32,
) -> (Dep?, Int32) {
  parse_file_seq_deps(s, start, stopmap, prefix, flags)
}

///|
/// C: multi_glob() helper: expand wildcards and tildes across a Dep chain.
pub async fn multi_glob(chain : Dep?, exists_only~ : Bool = false) -> Dep? {
  let mut head : Dep? = None
  let mut tail : Dep? = None
  let mut cur = chain
  while cur is Some(d) {
    let mut name = dep_name(d)
    if name.length() > 0 && name[0] == '~' {
      match tilde_expand_async(name) {
        Some(exp) => name = exp
        None => ()
      }
    }
    let items : Array[String] = if !exists_only && !has_raw_glob_char(name) {
      [name]
    } else {
      let matches = glob_pattern(name)
      if matches.length() > 0 {
        matches
      } else if exists_only {
        []
      } else {
        [name]
      }
    }
    for item in items {
      let c = copy_dep(d)
      c.name = Some(item)
      match tail {
        None => {
          head = Some(c)
          tail = Some(c)
        }
        Some(t) => {
          t.next = Some(c)
          tail = Some(c)
        }
      }
    }
    cur = d.next
  }
  head
}
