// Makefile parser, directives, conditionals, and $(eval) (port of read.c).

///|
/// Input buffer for evaluating a makefile or $(eval) string (struct ebuffer in read.c).
priv struct Ebuffer {
  content : String
  mut pos : Int32
  mut line : String
  is_file : Bool
  floc : Floc
}

///|
/// Variable assignment modifiers (struct vmodifiers in read.c).
priv struct VModifiers {
  mut assign_v : Bool
  mut define_v : Bool
  mut undefine_v : Bool
  mut override_v : Bool
  mut private_v : Bool
  mut export_v : VariableExport
}

///|
fn VModifiers::new() -> VModifiers {
  {
    assign_v: false,
    define_v: false,
    undefine_v: false,
    override_v: false,
    private_v: false,
    export_v: VDefault,
  }
}

///|
/// Types of makefile words (enum make_word_type in read.c).
#derive(Eq)
priv enum MakeWordType {
  WEol
  WStatic
  WVariable
  WColon
  WDColon
  WSemicolon
  WAmpColon
  WAmpDColon
}

///|
/// Active conditional nesting state for a makefile/eval buffer (struct conditionals in read.c).
/// ignoring values: 0 = interpreting, 1 = not yet interpreted, 2 = already interpreted.
priv struct Conditionals {
  mut if_cmds : Int32
  ignoring : Array[Int32]
  seen_else : Array[Bool]
}

///|
fn Conditionals::new() -> Conditionals {
  { if_cmds: 0, ignoring: [], seen_else: [], }
}

///|
/// Default include directories (Unix, read.c).
let default_include_directories : FixedArray[String] = [
  "/usr/gnu/include", "/usr/local/include", "/usr/include",
]

///|
/// Global parser state (read.c).
let conditionals : Ref[Conditionals] = { val: Conditionals::new(), }

///|
let include_directories : Ref[Array[String]] = { val: [], }

///|
pub let read_files : Ref[GoalDep?] = { val: None, }

///|
let wait_prereq_warned : Ref[Bool] = { val: false, }

///|
let wait_cmd_warned : Ref[Bool] = { val: false, }

///|
let eval_makefile_depth : Ref[Int32] = { val: 0, }

///|
const MAX_MAKEFILE_DEPTH : Int32 = 512

///|
/// Reset read.mbt globals and wire eval_buffer_hook (called by reset_globals).
pub fn reset_read_globals() -> Unit {
  conditionals.val = Conditionals::new()
  include_directories.val = []
  read_files.val = None
  wait_prereq_warned.val = false
  wait_cmd_warned.val = false
  eval_makefile_depth.val = 0
  eval_buffer_hook.val = Some(eval_buffer)
}

///|
/// C: install_conditionals() in read.c
fn install_conditionals() -> Conditionals {
  let saved = conditionals.val
  conditionals.val = Conditionals::new()
  saved
}

///|
/// C: restore_conditionals() in read.c
fn restore_conditionals(saved : Conditionals) -> Unit {
  conditionals.val = saved
}

///|
/// C: remove_comments() in read.c
fn remove_comments(line : String) -> String {
  let (before, _pos) = find_map_unquote_token(
    line,
    0,
    MAP_COMMENT | MAP_VARIABLE,
  )
  before
}

///|
/// C: unescape_char() in read.c
/// Unescape occurrences of character `c` preceded by an odd number of backslashes.
pub fn unescape_char(s : String, c : Int32) -> String {
  let len = s.length()
  let sb = StringBuilder(capacity=len)
  let mut i = 0
  while i < len {
    if s[i] == '\\' {
      let mut e = i
      while e < len && s[e] == '\\' {
        e += 1
      }
      let l = e - i
      if e >= len || s[e].to_int() != c || (l & 1) == 0 {
        for _k = 0; _k < l; _k = _k + 1 {
          sb.write_char('\\')
        }
        if e >= len {
          break
        }
      } else if l > 1 {
        let half = l / 2
        for _k = 0; _k < half; _k = _k + 1 {
          sb.write_char('\\')
        }
      }
      i = e
    }
    sb.write_char(s[i].to_int().unsafe_to_char())
    i += 1
  }
  sb.to_string()
}

///|
/// C: readstring() in read.c
/// Read next logical line from a string buffer (eval_buffer). Returns 0 on success, -1 at EOF.
fn readstring(ebuf : Ebuffer) -> Int64 {
  let len = ebuf.content.length()
  if ebuf.pos >= len {
    return -1L
  }
  let start = ebuf.pos
  let mut eol = start
  while true {
    let nl = str_index_char(ebuf.content, eol, '\n'.to_int())
    if nl < 0 {
      ebuf.line = str_slice(ebuf.content, start, len)
      ebuf.pos = len + 1
      return 0L
    }
    // Check if newline is escaped by an odd number of backslashes.
    let mut backslash = false
    let mut p = nl
    while p > eol && ebuf.content[p - 1] == '\\' {
      backslash = !backslash
      p -= 1
    }
    if !backslash {
      ebuf.line = str_slice(ebuf.content, start, nl)
      ebuf.pos = nl + 1
      return 0L
    }
    eol = nl + 1
  }
  -1L
}

///|
/// C: readline() in read.c
/// Read next logical line (combining backslash-newline continuations).
/// For files: returns number of physical lines consumed (>= 1), or -1 at EOF.
/// For eval buffers: returns 0, or -1 at EOF.
async fn readline(ebuf : Ebuffer) -> Int64 {
  if !ebuf.is_file {
    return readstring(ebuf)
  }
  let s = ebuf.content
  let len = s.length()
  if ebuf.pos >= len {
    return -1L
  }
  let sb = StringBuilder()
  let mut nlines = 0L
  let mut has_content = false
  while ebuf.pos < len {
    let line_start = ebuf.pos
    let nl = str_index_char(s, line_start, '\n'.to_int())
    let raw_end = if nl >= 0 { nl } else { len }
    // Check for embedded NUL on this physical line.
    let nul_idx = lindex(s, line_start, raw_end, 0)
    let mut phys_end = if nul_idx >= 0 {
      error(
        Some(ebuf.floc),
        "warning: NUL character seen; rest of line ignored",
      )
      nul_idx
    } else {
      raw_end
    }
    let got_nl = nl >= 0
    ebuf.pos = if got_nl { nl + 1 } else { len }
    if got_nl {
      nlines += 1L
      // Strip trailing '\r' before '\n' (CRLF).
      if nul_idx < 0 && phys_end > line_start && s[phys_end - 1] == '\r' {
        phys_end -= 1
      }
    }
    let chunk = str_slice(s, line_start, phys_end)
    if chunk.length() > 0 || got_nl {
      has_content = true
    }
    if !got_nl {
      sb.write_string(chunk)
      break
    }
    // Count trailing backslashes on this physical chunk.
    let mut backslash = false
    let mut bp = chunk.length() - 1
    while bp >= 0 && chunk[bp] == '\\' {
      backslash = !backslash
      bp -= 1
    }
    if !backslash {
      sb.write_string(chunk)
      break
    }
    // Escaped newline: keep the '\n' and continue reading the next physical line.
    sb.write_string(chunk)
    sb.write_char('\n')
  }
  ebuf.line = sb.to_string()
  if nlines > 0L {
    nlines
  } else if has_content {
    1L
  } else {
    -1L
  }
}

///|
/// C: parse_var_assignment() in read.c
/// Returns (remaining_line_after_modifiers, VModifiers).
fn parse_var_assignment(line : String, targvar : Bool) -> (String, VModifiers) {
  let vmod = VModifiers::new()
  let trimmed = next_token(line)
  if trimmed.length() == 0 {
    return (trimmed, vmod)
  }
  let mut p = trimmed
  while true {
    if parse_variable_definition(p) is Some(_) {
      break
    }
    let eot = end_of_token_idx(p, 0)
    let word = str_slice(p, 0, eot)
    let rest = next_token(str_slice(p, eot, p.length()))
    if word == "export" {
      vmod.export_v = VExport
    } else if word == "unexport" {
      vmod.export_v = VNoExport
    } else if word == "override" {
      vmod.override_v = true
    } else if word == "private" {
      vmod.private_v = true
    } else if !targvar && word == "define" {
      vmod.define_v = true
      p = rest
      break
    } else if !targvar && word == "undefine" {
      vmod.undefine_v = true
      p = rest
      break
    } else {
      return (trimmed, VModifiers::new())
    }
    p = rest
    if p.length() == 0 {
      return (trimmed, VModifiers::new())
    }
  }
  vmod.assign_v = true
  (p, vmod)
}

///|
/// C: get_next_mword() in read.c
/// Returns (word_type, start_idx, end_idx).
fn get_next_mword(buf : String, start : Int32) -> (MakeWordType, Int32, Int32) {
  let len = buf.length()
  let mut p = next_token_idx(buf, start)
  let beg = p
  if p >= len {
    return (WEol, beg, beg)
  }
  let c0 = buf[p]
  p += 1
  if c0 == ';' {
    return (WSemicolon, beg, p)
  }
  if c0 == ':' {
    if p < len && buf[p] == ':' {
      p += 1
      return (WDColon, beg, p)
    }
    return (WColon, beg, p)
  }
  if c0 == '&' && p < len && buf[p] == ':' {
    p += 1
    if p < len && buf[p] == ':' {
      p += 1
      return (WAmpDColon, beg, p)
    }
    return (WAmpColon, beg, p)
  }

  let mut wtype = WStatic
  let mut c = c0.to_int()
  while true {
    if end_of_token_char(c) {
      p -= 1
      break
    }
    if c == ':'.to_int() {
      p -= 1
      break
    }
    if c == '$'.to_int() {
      if p >= len {
        // Trailing '$' at end of string: word ends before NUL.
        break
      }
      let nxt = buf[p].to_int()
      p += 1
      if nxt != '$'.to_int() {
        wtype = WVariable
        p = skip_reference(buf, p - 1)
      }
    } else if c == '\\'.to_int() {
      if p < len {
        let nxt = buf[p]
        if nxt == ':' || nxt == ';' || nxt == '=' || nxt == '\\' {
          p += 1
        }
      }
    } else if c == '&'.to_int() {
      if p < len && buf[p] == ':' {
        p -= 1
        break
      }
    }
    if p >= len {
      break
    }
    c = buf[p].to_int()
    p += 1
  }
  (wtype, beg, p)
}

///|
/// C: do_undefine() in read.c
async fn do_undefine(
  raw_name : String,
  origin : VariableOrigin,
  ebuf : Ebuffer,
) -> Unit {
  let expanded = allocated_expand_string(raw_name)
  let trimmed = next_token(expanded)
  if trimmed.length() == 0 {
    fatal(Some(ebuf.floc), "empty variable name")
  }
  let mut end = trimmed.length()
  while end > 0 && is_blank(trimmed[end - 1].to_int()) {
    end -= 1
  }
  let varname = str_slice(trimmed, 0, end)
  undefine_variable_global(Some(ebuf.floc), varname, origin)
}

///|
/// C: do_define() in read.c
async fn do_define(
  raw_name : String,
  origin : VariableOrigin,
  ebuf : Ebuffer,
) -> Variable {
  let defstart = ebuf.floc.copy()
  let (name_to_expand, flavor, conditional) = match
    parse_variable_definition(raw_name) {
    None => (raw_name, FRecursive, false)
    Some(parsed) => {
      if parsed.value.length() > 0 {
        error(Some(defstart), "extraneous text after 'define' directive")
      }
      (parsed.raw_name, parsed.flavor, parsed.conditional)
    }
  }

  let expanded = allocated_expand_string(name_to_expand)
  let trimmed = next_token(expanded)
  if trimmed.length() == 0 {
    fatal(Some(defstart), "empty variable name")
  }
  let mut end = trimmed.length()
  while end > 0 && is_blank(trimmed[end - 1].to_int()) {
    end -= 1
  }
  let varname = str_slice(trimmed, 0, end)

  let mut nlevels = 1
  let body = StringBuilder()
  let mut line_count = 0
  while true {
    let nlines = readline(ebuf)
    if nlines < 0L {
      fatal(Some(defstart), "missing 'endef', unterminated 'define'")
    }
    ebuf.floc.lineno += nlines.reinterpret_as_uint64()
    let line = collapse_continuations(ebuf.line)

    if line.length() == 0 || line[0].to_int() != cmd_prefix.val {
      let p = next_token(line)
      let plen = p.length()
      if (plen == 6 || (plen > 6 && is_blank(p[6].to_int()))) &&
        p.has_prefix("define") {
        nlevels += 1
      } else if (plen == 5 || (plen > 5 && is_blank(p[5].to_int()))) &&
        p.has_prefix("endef") {
        let after = remove_comments(str_slice(p, 5, plen))
        if next_token(after).length() > 0 {
          error(Some(ebuf.floc), "extraneous text after 'endef' directive")
        }
        nlevels -= 1
        if nlevels == 0 {
          break
        }
      }
    }

    if line_count > 0 {
      body.write_char('\n')
    }
    body.write_string(line)
    line_count += 1
  }

  do_variable_definition(
    Some(defstart),
    varname,
    body.to_string(),
    origin,
    flavor,
    conditional,
    SGlobal,
  )
}

///|
/// C: conditional_line() in read.c
/// Returns: -2 if not a conditional, -1 if invalid syntax, 0 if interpret, 1 if ignore.
async fn conditional_line(
  line_in : String,
  wlen : Int32,
  flocp : Floc?,
) -> Int32 {
  let word = str_slice(line_in, 0, wlen)
  let cmdtype : Int32 = if word == "ifdef" {
    0
  } else if word == "ifndef" {
    1
  } else if word == "ifeq" {
    2
  } else if word == "ifneq" {
    3
  } else if word == "else" {
    4
  } else if word == "endif" {
    5
  } else {
    return -2
  }
  let cmdname = word
  let rest = next_token(str_slice(line_in, wlen, line_in.length()))
  let cond = conditionals.val

  let is_currently_ignoring = fn() -> Int32 {
    for i = 0; i < cond.if_cmds; i = i + 1 {
      if cond.ignoring[i] != 0 {
        return 1
      }
    }
    0
  }

  // endif
  if cmdtype == 5 {
    if rest.length() > 0 {
      error(flocp, "extraneous text after '\{cmdname}' directive")
    }
    if cond.if_cmds == 0 {
      fatal(flocp, "extraneous '\{cmdname}'")
    }
    cond.if_cmds -= 1
    return is_currently_ignoring()
  }

  // else
  if cmdtype == 4 {
    if cond.if_cmds == 0 {
      fatal(flocp, "extraneous '\{cmdname}'")
    }
    let o = cond.if_cmds - 1
    if cond.seen_else[o] {
      fatal(flocp, "only one 'else' per conditional")
    }
    if cond.ignoring[o] == 0 {
      cond.ignoring[o] = 2
    } else if cond.ignoring[o] == 1 {
      cond.ignoring[o] = 0
    }
    if rest.length() == 0 {
      cond.seen_else[o] = true
      return is_currently_ignoring()
    }
    // else <conditional>
    let mut p = 1
    let rlen = rest.length()
    while p < rlen && !stop_set(rest[p].to_int(), MAP_SPACE | MAP_NUL) {
      p += 1
    }
    let subword = str_slice(rest, 0, p)
    if subword == "else" || subword == "endif" {
      error(flocp, "extraneous text after '\{cmdname}' directive")
    } else {
      let sub_res = conditional_line(rest, p, flocp)
      if sub_res < 0 {
        error(flocp, "extraneous text after '\{cmdname}' directive")
      } else {
        if cond.ignoring[o] < 2 {
          cond.ignoring[o] = cond.ignoring[o + 1]
        }
        cond.if_cmds -= 1
      }
    }
    return is_currently_ignoring()
  }

  // Push new conditional level.
  let o = cond.if_cmds
  cond.if_cmds += 1
  if cond.ignoring.length() <= o {
    cond.ignoring.push(0)
    cond.seen_else.push(false)
  } else {
    cond.ignoring[o] = 0
    cond.seen_else[o] = false
  }

  // If already ignoring at an outer level, do not evaluate the condition.
  for i = 0; i < o; i = i + 1 {
    if cond.ignoring[i] != 0 {
      cond.ignoring[o] = 1
      return 1
    }
  }

  if cmdtype == 0 || cmdtype == 1 {
    // ifdef / ifndef
    let var_str = allocated_expand_string(rest)
    let l = end_of_token_idx(var_str, 0)
    let after = next_token_idx(var_str, l)
    if after < var_str.length() {
      return -1
    }
    let vname = str_slice(var_str, 0, l)
    let v_opt = lookup_variable(vname)
    let is_defined = match v_opt {
      Some(v) => v.value.length() > 0
      None => false
    }
    cond.ignoring[o] = if is_defined == (cmdtype == 1) { 1 } else { 0 }
  } else {
    // ifeq / ifneq
    let rlen = rest.length()
    if rlen == 0 {
      return -1
    }
    let first_ch = rest[0].to_int()
    let termin = if first_ch == '('.to_int() { ','.to_int() } else { first_ch }
    if termin != ','.to_int() &&
      termin != '"'.to_int() &&
      termin != '\''.to_int() {
      return -1
    }
    let s1_start = 1
    let mut p = s1_start
    while p < rlen && rest[p].to_int() != termin {
      if rest[p] == '$' {
        p = skip_reference(rest, p + 1)
      } else {
        p += 1
      }
    }
    if p >= rlen {
      return -1
    }
    let mut s1_end = p
    if termin == ','.to_int() {
      while s1_end > s1_start && is_blank(rest[s1_end - 1].to_int()) {
        s1_end -= 1
      }
    }
    let raw_s1 = str_slice(rest, s1_start, s1_end)
    p += 1 // skip termin

    let s1 = expand_string(raw_s1)

    if termin != ','.to_int() {
      p = next_token_idx(rest, p)
    }
    let termin2 = if termin == ','.to_int() {
      ')'.to_int()
    } else if p < rlen {
      rest[p].to_int()
    } else {
      0
    }
    if termin2 != ')'.to_int() &&
      termin2 != '"'.to_int() &&
      termin2 != '\''.to_int() {
      return -1
    }

    let mut s2_start = 0
    if termin2 == ')'.to_int() {
      p = next_token_idx(rest, p)
      s2_start = p
      let mut count = 0
      while p < rlen {
        if rest[p] == '(' {
          count += 1
        } else if rest[p] == ')' {
          if count <= 0 {
            break
          }
          count -= 1
        }
        p += 1
      }
    } else {
      p += 1
      s2_start = p
      while p < rlen && rest[p].to_int() != termin2 {
        p += 1
      }
    }

    if p >= rlen {
      return -1
    }
    let raw_s2 = str_slice(rest, s2_start, p)
    p += 1 // skip closing quote / ')'
    p = next_token_idx(rest, p)
    if p < rlen {
      error(flocp, "extraneous text after '\{cmdname}' directive")
    }
    let s2 = expand_string(raw_s2)
    cond.ignoring[o] = if (s1 == s2) == (cmdtype == 3) { 1 } else { 0 }
  }

  is_currently_ignoring()
}

///|
/// C: record_target_var() in read.c
async fn record_target_var(
  filenames_in : Nameseq?,
  defn : String,
  origin : VariableOrigin,
  vmod : VModifiers,
  flocp : Floc?,
) -> Unit {
  let global_vsl = current_variable_set_list.val
  let mut filenames = filenames_in

  while filenames is Some(ns) {
    let raw_name = ns.name
    let nextf = ns.next
    let (name, pct) = find_percent(raw_name)
    let v : Variable = if pct >= 0 {
      let pv = create_pattern_var(name, pct)
      pv.variable.fileinfo = match flocp {
        Some(fl) => Some(fl.copy())
        None => None
      }
      match assign_variable_definition(defn, flocp) {
        None => {
          fatal(flocp, "malformed target-specific variable definition")
          pv.variable
        }
        Some(assigned) => {
          pv.variable.name = assigned.name
          pv.variable.flavor = assigned.flavor
          pv.variable.conditional = assigned.conditional
          pv.variable.origin = origin
          pv.variable.value = if assigned.flavor == FSimple {
            allocated_expand_string(assigned.value)
          } else {
            assigned.value
          }
          pv.variable
        }
      }
    } else {
      let f : File = match lookup_file(name) {
        None => enter_file(name)
        Some(existing) =>
          match existing.double_colon {
            Some(dc) => dc
            None => existing
          }
      }
      initialize_file_variables(f.vars, true)
      current_variable_set_list.val = f.vars.variables.unwrap()
      let tv_opt = {
        defer {
          current_variable_set_list.val = global_vsl
        }
        try_variable_definition(flocp, defn, origin, STarget)
      }
      match tv_opt {
        None => {
          fatal(flocp, "malformed target-specific variable definition")
          Variable::new("", "")
        }
        Some(tv) => tv
      }
    }

    v.per_target = true
    v.private_var = vmod.private_v
    if vmod.export_v != VDefault {
      v.export_mode = vmod.export_v
    }

    // If not override, command-line or -e env settings win over target-specific vars.
    if v.origin != OOverride {
      match lookup_variable(v.name) {
        Some(gv) =>
          if !physical_equal(v, gv) &&
            (gv.origin == OEnvOverride || gv.origin == OCommand) {
            v.value = gv.value
            v.origin = gv.origin
            v.recursive = gv.recursive
            v.append = false
          }
        None => ()
      }
    }

    filenames = nextf
  }
}

///|
/// C: check_specials() in read.c
async fn check_specials(files : Nameseq?, set_default : Bool) -> Unit {
  let mut cur = files
  while cur is Some(t) {
    let nm = t.name
    if !posix_pedantic.val && nm == ".POSIX" {
      posix_pedantic.val = true
      let _ = define_variable(".SHELLFLAGS", "-ec", ODefault, false)
      let _ = define_variable("CC", "c99", ODefault, false)
      let _ = define_variable("CFLAGS", "-O1", ODefault, false)
      let _ = define_variable("FC", "fort77", ODefault, false)
      let _ = define_variable("FFLAGS", "-O1", ODefault, false)
      let _ = define_variable("SCCSGETFLAGS", "-s", ODefault, false)
      let _ = define_variable("ARFLAGS", "-rv", ODefault, false)
      cur = t.next
      continue
    }

    if !second_expansion.val && nm == ".SECONDEXPANSION" {
      second_expansion.val = true
      cur = t.next
      continue
    }

    if !one_shell.val && nm == ".ONESHELL" {
      one_shell.val = true
      cur = t.next
      continue
    }

    // Determine if this target should become .DEFAULT_GOAL.
    let need_default_goal = if set_default {
      match default_goal_var.val {
        Some(dgv) => dgv.value.length() == 0
        None => {
          let v = define_variable(".DEFAULT_GOAL", "", OFile, false)
          default_goal_var.val = Some(v)
          true
        }
      }
    } else {
      false
    }

    if need_default_goal {
      // Implicit rule target -> stop checking this line.
      if str_index_char(nm, 0, '%'.to_int()) >= 0 {
        break
      }
      // Target starting with '.' (unless containing '/') cannot be default goal.
      if nm.length() > 0 &&
        nm[0] == '.' &&
        str_index_char(nm, 0, '/'.to_int()) < 0 {
        cur = t.next
        continue
      }
      // Suffix or two-suffix rule target cannot be default goal.
      let mut reject = false
      match suffix_file.val {
        Some(sf) => {
          let mut d = sf.deps
          while d is Some(dep1) {
            let s1 = dep_name(dep1)
            if s1.length() > 0 && s1[0] != '.' && nm == s1 {
              reject = true
              break
            }
            let mut d2 = sf.deps
            while d2 is Some(dep2) {
              let s2 = dep_name(dep2)
              if nm.has_prefix(s2) &&
                str_slice(nm, s2.length(), nm.length()) == s1 {
                reject = true
                break
              }
              d2 = dep2.next
            }
            if reject {
              break
            }
            d = dep1.next
          }
        }
        None => ()
      }
      if !reject {
        let _ = define_variable_global(".DEFAULT_GOAL", nm, OFile, false, None)
      }
    }

    cur = t.next
  }
}

///|
/// C: check_special_file() in read.c
async fn check_special_file(file : File, flocp : Floc?) -> Unit {
  if file.name == ".WAIT" {
    if !wait_prereq_warned.val && file.deps is Some(_) {
      error(flocp, ".WAIT should not have prerequisites")
      wait_prereq_warned.val = true
    }
    if !wait_cmd_warned.val && file.cmds is Some(_) {
      error(flocp, ".WAIT should not have commands")
      wait_cmd_warned.val = true
    }
  }
}

///|
/// C: record_files() in read.c
async fn record_files(
  filenames_in : Nameseq,
  are_also_makes : Bool,
  pattern : String?,
  pattern_percent : Int32,
  depstr : String?,
  cmds_started : UInt64,
  commands_str : String,
  has_commands : Bool,
  two_colon : Bool,
  prefix : Int32,
  flocp : Floc,
) -> Unit {
  if snapped_deps.val {
    fatal(Some(flocp), "prerequisites cannot be defined in recipes")
  }

  let (first_name, first_pct) = find_percent(filenames_in.name)

  let cmds : Commands? = if has_commands {
    Some(
      Commands::new(
        Floc::new(flocp.filenm, cmds_started),
        commands_str,
        recipe_prefix=prefix,
      ),
    )
  } else if are_also_makes {
    fatal(Some(flocp), "grouped targets must provide a recipe")
    None
  } else {
    None
  }

  let deps : Dep? = match depstr {
    None => None
    Some(raw_ds) => {
      let ds = unescape_char(raw_ds, ':'.to_int())
      if second_expansion.val && str_index_char(ds, 0, '$'.to_int()) >= 0 {
        let d = Dep::new(name=ds)
        d.need_2nd_expansion = true
        d.staticpattern = pattern is Some(_)
        Some(d)
      } else {
        let parsed = split_prereqs(ds)
        if pattern is None && first_pct < 0 {
          enter_prereqs(parsed, None)
        } else {
          parsed
        }
      }
    }
  }

  // Implicit pattern rule: all targets must contain unescaped '%'.
  if first_pct >= 0 {
    if pattern is Some(_) {
      fatal(Some(flocp), "mixed implicit and static pattern rules")
    }
    let targets : Array[String] = [first_name]
    let target_pats : Array[Int32] = [first_pct]
    let mut cur = filenames_in.next
    while cur is Some(ns) {
      let (nm, pct) = find_percent(ns.name)
      if pct < 0 {
        fatal(Some(flocp), "mixed implicit and normal rules")
      }
      targets.push(nm)
      target_pats.push(pct)
      cur = ns.next
    }
    create_pattern_rule(targets, target_pats, two_colon, deps, cmds, true)
    return
  }

  // Normal, static-pattern, double-colon, or grouped targets.
  let mut also_make : Dep? = None
  let mut cur_ns = filenames_in
  let mut name = first_name

  while true {
    let nextf = cur_ns.next
    let mut this_deps : Dep? = None

    match pattern {
      Some(pat) =>
        if !pattern_matches(pat, pattern_percent, name) {
          error(
            Some(flocp),
            "target '\{name}' doesn't match the target pattern",
          )
        } else if deps is Some(_) {
          this_deps = match nextf {
            Some(_) => copy_dep_chain(deps)
            None => deps
          }
        }
      None =>
        if deps is Some(_) {
          this_deps = match nextf {
            Some(_) => copy_dep_chain(deps)
            None => deps
          }
        }
    }

    let f : File = if !two_colon {
      let ef = enter_file(name)
      if ef.double_colon is Some(_) {
        fatal(Some(flocp), "target file '\{ef.name}' has both : and :: entries")
      }
      match (cmds, ef.cmds) {
        (Some(c), Some(ec)) =>
          if physical_equal(c, ec) {
            error(
              Some(flocp),
              "target '\{ef.name}' given more than once in the same rule",
            )
          } else if ef.is_target {
            error(
              Some(c.fileinfo),
              "warning: overriding recipe for target '\{ef.name}'",
            )
            error(
              Some(ec.fileinfo),
              "warning: ignoring old recipe for target '\{ef.name}'",
            )
          }
        _ => ()
      }
      // Defining .DEFAULT with no deps or cmds clears it.
      match default_file.val {
        Some(df) =>
          if physical_equal(ef, df) && this_deps is None && cmds is None {
            file_set_cmds(ef, None)
          }
        None => ()
      }
      if cmds is Some(_) {
        file_set_cmds(ef, cmds)
      }
      // Defining .SUFFIXES with no dependencies clears out the list of suffixes.
      match suffix_file.val {
        Some(sf) =>
          if physical_equal(ef, sf) && this_deps is None {
            ef.deps = None
            ef.deps_tail = None
          }
        None => ()
      }
      ef.is_explicit = true
      ef
    } else {
      match lookup_file(name) {
        Some(existing) =>
          if existing.is_target && existing.double_colon is None {
            fatal(
              Some(flocp),
              "target file '\{existing.name}' has both : and :: entries",
            )
          }
        None => ()
      }
      let ef = enter_file(name)
      if ef.double_colon is None {
        file_set_double_colon(ef, Some(ef))
      }
      file_set_cmds(ef, cmds)
      ef
    }

    if are_also_makes {
      let also = Dep::new(name=f.name)
      also.file = Some(f)
      also.next = also_make
      also_make = Some(also)
    }

    f.is_target = true

    match pattern {
      Some(pat) => {
        let sb = StringBuilder()
        patsubst_expand_pat(sb, name, pat, "%", pattern_percent, 0)
        let stem = sb.to_string()
        f.stem = Some(stem)
        match this_deps {
          Some(td) =>
            if !td.need_2nd_expansion {
              this_deps = enter_prereqs(Some(td), Some(stem))
            } else {
              td.stem = Some(stem)
            }
          None => ()
        }
      }
      None => ()
    }

    // Attach prerequisites: if rule has commands, put new deps first; else at end.
    match this_deps {
      Some(td) => {
        let mut td_tail = td
        while td_tail.next is Some(nxt) {
          td_tail = nxt
        }
        match f.deps {
          None => {
            f.deps = Some(td)
            f.deps_tail = Some(td_tail)
          }
          Some(existing_deps) =>
            if cmds is Some(_) {
              td_tail.next = Some(existing_deps)
              f.deps = Some(td)
            } else {
              match file_deps_tail(f) {
                Some(tail) => {
                  tail.next = Some(td)
                  f.deps_tail = Some(td_tail)
                }
                None => {
                  f.deps = Some(td)
                  f.deps_tail = Some(td_tail)
                }
              }
            }
        }
      }
      None => ()
    }

    check_special_file(f, Some(flocp))

    match nextf {
      None => break
      Some(nxt) => {
        cur_ns = nxt
        let (next_nm, next_pct) = find_percent(cur_ns.name)
        name = next_nm
        if next_pct >= 0 {
          error(
            Some(flocp),
            "*** mixed implicit and normal rules: deprecated syntax",
          )
        }
      }
    }
  }

  // Populate also_make lists for grouped targets (&:).
  let mut i = also_make
  while i is Some(am) {
    let f = am.file.unwrap()
    if f.also_make is Some(_) {
      let cfloc = match cmds {
        Some(c) => Some(c.fileinfo)
        None => Some(flocp)
      }
      error(
        cfloc,
        "warning: overriding group membership for target '\{f.name}'",
      )
      f.also_make = None
    }
    let mut dp = also_make
    while dp is Some(node) {
      let nf = node.file.unwrap()
      if !physical_equal(nf, f) {
        let cpy = copy_dep(node)
        cpy.next = f.also_make
        f.also_make = Some(cpy)
      }
      dp = node.next
    }
    i = am.next
  }
}

///|
/// Find first unescaped ':' in `s` (matching read.c lines 1247-1258).
fn find_unescaped_colon(s : String) -> Int32 {
  let mut p = str_index_char(s, 0, ':'.to_int())
  while p >= 0 {
    let mut backslash = false
    let mut q = p - 1
    while q >= 0 && s[q] == '\\' {
      backslash = !backslash
      q -= 1
    }
    if !backslash {
      return p
    }
    p = str_index_char(s, p + 1, ':'.to_int())
  }
  -1
}

///|
/// C: eval() in read.c
/// Core makefile / buffer evaluator loop.
async fn eval_ebuffer(ebuf : Ebuffer, set_default : Bool) -> Unit {
  let mut commands_buf = StringBuilder()
  let mut has_commands = false
  let mut cmds_started = 1UL
  let mut tgts_started = 1UL
  let mut ignoring = false
  let mut in_ignored_define = false
  let mut no_targets = false
  let mut also_make_targets = false
  let mut filenames : Nameseq? = None
  let mut depstr : String? = None
  let mut nlines = 0L
  let mut two_colon = false
  let mut prefix = cmd_prefix.val
  let mut pattern : String? = None
  let mut pattern_percent = -1

  let record_waiting_files = async fn() -> Unit {
    match filenames {
      Some(fns) => {
        let fi = Floc::new(ebuf.floc.filenm, tgts_started)
        record_files(
          fns,
          also_make_targets,
          pattern,
          pattern_percent,
          depstr,
          cmds_started,
          commands_buf.to_string(),
          has_commands,
          two_colon,
          prefix,
          fi,
        )
        filenames = None
      }
      None => ()
    }
    commands_buf = StringBuilder()
    has_commands = false
    no_targets = false
    pattern = None
    pattern_percent = -1
    also_make_targets = false
  }

  while true {
    ebuf.floc.lineno += nlines.reinterpret_as_uint64()
    nlines = readline(ebuf)
    if nlines < 0L {
      break
    }

    let mut line = ebuf.line

    // Skip UTF-8 BOM on line 1.
    if ebuf.floc.lineno == 1UL &&
      line.length() > 0 &&
      line[0].to_int() == 0xFEFF {
      if isdb(DB_BASIC) {
        match ebuf.floc.filenm {
          Some(fnm) =>
            db_print(DB_BASIC, "Skipping UTF-8 BOM in makefile '\{fnm}'\n")
          None => db_print(DB_BASIC, "Skipping UTF-8 BOM in makefile buffer\n")
        }
      }
      line = str_slice(line, 1, line.length())
    }

    if line.length() == 0 {
      continue
    }

    // Check for a recipe line first.
    if line[0].to_int() == cmd_prefix.val {
      if no_targets || ignoring {
        continue
      }
      if filenames is Some(_) {
        if !has_commands {
          cmds_started = ebuf.floc.lineno
        }
        commands_buf.write_string(str_slice(line, 1, line.length()))
        commands_buf.write_char('\n')
        has_commands = true
        continue
      }
    }

    // Not a recipe line: collapse continuations and remove comments on a copy.
    let collapsed = remove_comments(collapse_continuations(line))
    let trimmed = next_token(collapsed)

    // Check variable assignment / define / undefine early.
    let (var_line, vmod) = parse_var_assignment(trimmed, false)
    if vmod.assign_v {
      let origin = if vmod.override_v { OOverride } else { OFile }
      if ignoring {
        if vmod.define_v {
          in_ignored_define = true
        }
        continue
      }
      record_waiting_files()
      if vmod.undefine_v {
        do_undefine(var_line, origin, ebuf)
        continue
      }
      let v = if vmod.define_v {
        do_define(var_line, origin, ebuf)
      } else {
        try_variable_definition(Some(ebuf.floc), var_line, origin, SGlobal).unwrap()
      }
      if vmod.export_v != VDefault {
        v.export_mode = vmod.export_v
      }
      if vmod.private_v {
        v.private_var = true
      }
      continue
    }

    if trimmed.length() == 0 {
      continue
    }

    let wlen = end_of_token_idx(trimmed, 0)
    let word = str_slice(trimmed, 0, wlen)
    let p2 = next_token(str_slice(trimmed, wlen, trimmed.length()))
    let is_rule = p2.length() > 0 &&
      (
        p2[0] == ':' ||
        ((p2[0] == '&' || p2[0] == '|') && p2.length() > 1 && p2[1] == ':')
      )

    if in_ignored_define {
      if word == "endef" && (p2.length() == 0 || p2[0] == '#') {
        in_ignored_define = false
      }
      continue
    }

    // Conditionals.
    let ci = conditional_line(trimmed, wlen, Some(ebuf.floc))
    if ci != -2 {
      if ci == -1 {
        fatal(Some(ebuf.floc), "invalid syntax in conditional")
      }
      ignoring = ci != 0
      continue
    }

    if ignoring {
      continue
    }

    // Standalone export / unexport.
    if word == "export" || word == "unexport" {
      let exporting = word == "export"
      record_waiting_files()
      if p2.length() == 0 {
        export_all_variables.val = exporting
      } else {
        let exp_str = allocated_expand_string(p2)
        let mut pos = 0
        while find_next_token(exp_str, pos) is Some((ts, te)) {
          pos = te
          let vname = str_slice(exp_str, ts, te)
          let v = match lookup_variable(vname) {
            Some(existing) => existing
            None =>
              define_variable_global(vname, "", OFile, false, Some(ebuf.floc))
          }
          v.export_mode = if exporting { VExport } else { VNoExport }
        }
      }
      continue
    }

    // vpath directive.
    if word == "vpath" {
      record_waiting_files()
      let exp_str = expand_string(p2)
      match find_next_token(exp_str, 0) {
        None => construct_vpath_list(None, None)
        Some((t1s, t1e)) => {
          let vpat = str_slice(exp_str, t1s, t1e)
          let rest_start = next_token_idx(exp_str, t1e)
          let dirpath : String? = if rest_start < exp_str.length() {
            Some(str_slice(exp_str, rest_start, exp_str.length()))
          } else {
            None
          }
          construct_vpath_list(Some(vpat), dirpath)
        }
      }
      continue
    }

    // include / -include / sinclude directives.
    if word == "include" || word == "-include" || word == "sinclude" {
      let noerror = word != "include"
      record_waiting_files()
      let exp_str = allocated_expand_string(p2)
      if exp_str.length() == 0 {
        continue
      }
      let (inc_files, _) = parse_file_seq_ns(
        exp_str,
        0,
        MAP_NUL,
        None,
        PARSEFS_NOAR,
      )
      let saved_cond = install_conditionals()
      defer restore_conditionals(saved_cond)
      let mut cur = inc_files
      while cur is Some(ns) {
        let mut flags = RM_INCLUDED | RM_NO_TILDE
        if noerror {
          flags = flags | RM_DONTCARE
        }
        if !set_default {
          flags = flags | RM_NO_DEFAULT_GOAL
        }
        let d = eval_makefile(ns.name, flags)
        d.floc = Some(ebuf.floc.copy())
        cur = ns.next
      }
      continue
    }

    // load / -load directives (allow target named "load").
    if (word == "load" || word == "-load") && !is_rule {
      let noerror = word == "-load"
      record_waiting_files()
      let exp_str = allocated_expand_string(p2)
      if exp_str.length() == 0 {
        continue
      }
      let (ld_files, _) = parse_file_seq_ns(
        exp_str,
        0,
        MAP_NUL,
        None,
        PARSEFS_NOAR,
      )
      let mut cur = ld_files
      while cur is Some(ns) {
        let tmp = File::new(ns.name)
        let r = load_file(Some(ebuf.floc), tmp, noerror)
        if r == 0 && !noerror {
          fatal(Some(ebuf.floc), "\{ns.name}: failed to load")
        }
        let f = match lookup_file(tmp.name) {
          Some(existing) => existing
          None => enter_file(tmp.name)
        }
        f.loaded = true
        f.unloaded = false
        if r != -1 {
          let g = GoalDep::new()
          g.next = read_files.val
          g.floc = Some(ebuf.floc.copy())
          g.file = Some(f)
          read_files.val = Some(g)
        }
        cur = ns.next
      }
      continue
    }

    // Recipe line without preceding target.
    if line[0].to_int() == cmd_prefix.val {
      fatal(Some(ebuf.floc), "recipe commences before first target")
    }

    // Target rule or target-specific variable assignment.
    record_waiting_files()
    tgts_started = ebuf.floc.lineno

    let (before_semi, semi_pos) = find_map_unquote_token(
      line,
      0,
      MAP_SEMI | MAP_COMMENT | MAP_VARIABLE,
    )
    let mut cmdleft : String? = None
    let mut raw_after_semi : String? = None
    if semi_pos < line.length() && line[semi_pos] == ';' {
      raw_after_semi = Some(str_slice(line, semi_pos, line.length()))
      cmdleft = Some(str_slice(line, semi_pos + 1, line.length()))
    }
    let work_line = collapse_continuations(before_semi)

    let (wtype0, ws0, we0) = get_next_mword(work_line, 0)
    match wtype0 {
      WEol => {
        if cmdleft is Some(_) {
          fatal(Some(ebuf.floc), "missing rule before recipe")
        }
        continue
      }
      WColon | WDColon | WAmpColon | WAmpDColon => {
        no_targets = true
        continue
      }
      _ => ()
    }

    let mut wtype = wtype0
    let mut lb_next = we0
    let buf_sb = StringBuilder(capacity=work_line.length())
    let mut buf_len = 0
    let mut cur_seg = expand_string(str_slice(work_line, ws0, we0))
    let mut colon_idx = -1

    while true {
      if cmdleft is None {
        let (unq_seg, rel_semi) = find_char_unquote(cur_seg, ';'.to_int())
        if rel_semi >= 0 {
          let before_s = str_slice(unq_seg, 0, rel_semi)
          let after_s = str_slice(unq_seg, rel_semi + 1, unq_seg.length())
          let tail_exp = expand_string(
            str_slice(work_line, lb_next, work_line.length()),
          )
          cmdleft = Some(after_s + tail_exp)
          cur_seg = before_s
          lb_next = work_line.length()
        } else {
          cur_seg = unq_seg
        }
      }

      let (unq_seg2, rel_colon) = find_char_unquote(cur_seg, ':'.to_int())
      let seg_base = buf_len
      buf_sb.write_string(unq_seg2)
      buf_len += unq_seg2.length()
      if rel_colon >= 0 {
        colon_idx = seg_base + rel_colon
        if rel_colon > 0 && unq_seg2[rel_colon - 1] == '&' {
          colon_idx -= 1
        }
        break
      }

      let (wt, ws, we) = get_next_mword(work_line, lb_next)
      wtype = wt
      if wtype == WEol {
        break
      }
      buf_sb.write_char(' ')
      buf_len += 1
      cur_seg = expand_string(str_slice(work_line, ws, we))
      lb_next = we
    }
    let buf = buf_sb.to_string()

    if wtype == WEol {
      if next_token(buf).length() == 0 {
        continue
      }
      if cmd_prefix.val == '\t'.to_int() && line.has_prefix("        ") {
        fatal(
          Some(ebuf.floc),
          "missing separator (did you mean TAB instead of 8 spaces?)",
        )
      }
      let ltrim = next_token(line)
      if (
          ltrim.has_prefix("ifneq") &&
          (ltrim.length() <= 5 || !is_blank(ltrim[5].to_int()))
        ) ||
        (
          ltrim.has_prefix("ifeq") &&
          (ltrim.length() <= 4 || !is_blank(ltrim[4].to_int()))
        ) {
        fatal(
          Some(ebuf.floc),
          "missing separator (ifeq/ifneq must be followed by whitespace)",
        )
      }
      fatal(Some(ebuf.floc), "missing separator")
    }

    // Split targets before colon_idx.
    let save_ch = buf[colon_idx]
    if save_ch == '&' {
      also_make_targets = true
    }
    let targets_str = str_slice(buf, 0, colon_idx)
    let (parsed_fns, _) = parse_file_seq_ns(
      targets_str,
      0,
      MAP_NUL,
      None,
      PARSEFS_NONE,
    )
    filenames = parsed_fns
    if filenames is None {
      no_targets = true
      continue
    }

    let mut after_colon = colon_idx + (if save_ch == '&' { 2 } else { 1 })
    two_colon = after_colon < buf.length() && buf[after_colon] == ':'
    if two_colon {
      after_colon += 1
    }

    let already_expanded_rest = str_slice(buf, after_colon, buf.length())
    let unexpanded_tail = str_slice(work_line, lb_next, work_line.length())

    // Check for target-specific variable assignment.
    let cand_tvar = already_expanded_rest + unexpanded_tail
    let (tvar_rest0, tvar_vmod) = parse_var_assignment(cand_tvar, true)
    if tvar_vmod.assign_v {
      let tvar_rest = match raw_after_semi {
        Some(semi_str) => tvar_rest0 + collapse_continuations(semi_str)
        None => tvar_rest0
      }
      record_target_var(
        filenames,
        tvar_rest,
        if tvar_vmod.override_v {
          OOverride
        } else {
          OFile
        },
        tvar_vmod,
        Some(ebuf.floc),
      )
      filenames = None
      continue
    }

    // Normal target / static pattern / implicit pattern rule.
    let (unq_tail, _) = find_char_unquote(unexpanded_tail, '='.to_int())
    prefix = cmd_prefix.val
    no_targets = false

    let mut prereq_rest = if unq_tail.length() > 0 {
      let combined = already_expanded_rest + expand_string(unq_tail)
      if cmdleft is None {
        let (unq_comb, s_idx) = find_char_unquote(combined, ';'.to_int())
        if s_idx >= 0 {
          cmdleft = Some(str_slice(unq_comb, s_idx + 1, unq_comb.length()))
          str_slice(unq_comb, 0, s_idx)
        } else {
          unq_comb
        }
      } else {
        combined
      }
    } else {
      already_expanded_rest
    }

    // Check for static pattern rule: "targets: target-pattern: prereq-patterns"
    let sp_colon = find_unescaped_colon(prereq_rest)
    if sp_colon >= 0 {
      let (targ_ns, next_p) = parse_file_seq_ns(
        prereq_rest,
        0,
        MAP_COLON,
        None,
        PARSEFS_NOGLOB,
      )
      prereq_rest = str_slice(prereq_rest, next_p + 1, prereq_rest.length())
      match targ_ns {
        None => fatal(Some(ebuf.floc), "missing target pattern")
        Some(tns) => {
          if tns.next is Some(_) {
            fatal(Some(ebuf.floc), "multiple target patterns")
          }
          let (pat_unq, pat_pct) = find_percent(tns.name)
          if pat_pct < 0 {
            fatal(Some(ebuf.floc), "target pattern contains no '%'")
          }
          pattern = Some(pat_unq)
          pattern_percent = pat_pct
        }
      }
    } else {
      pattern = None
      pattern_percent = -1
    }

    let (beg, end) = strip_whitespace_bounds(prereq_rest)
    depstr = if beg < end {
      Some(str_slice(prereq_rest, beg, end))
    } else {
      None
    }

    commands_buf = StringBuilder()
    has_commands = false
    match cmdleft {
      Some(cl) => {
        cmds_started = ebuf.floc.lineno
        commands_buf.write_string(cl)
        commands_buf.write_char('\n')
        has_commands = true
      }
      None => ()
    }

    check_specials(filenames, set_default)
  }

  if conditionals.val.if_cmds > 0 {
    fatal(Some(ebuf.floc), "missing 'endif'")
  }

  record_waiting_files()
}

///|
/// C: eval_buffer() in read.c
/// Evaluate a makefile fragment string (used by $(eval ...) and --eval).
pub async fn eval_buffer(buffer : String, flocp : Floc?) -> Unit {
  let floc = match flocp {
    Some(f) => f.copy()
    None =>
      match reading_file.val {
        Some(rf) => rf.copy()
        None => Floc::new(None, 1UL)
      }
  }
  let ebuf : Ebuffer = {
    content: buffer,
    pos: 0,
    line: "",
    is_file: false,
    floc,
  }
  let curfile = reading_file.val
  reading_file.val = Some(ebuf.floc)
  let saved = install_conditionals()
  defer {
    restore_conditionals(saved)
    reading_file.val = curfile
  }
  eval_ebuffer(ebuf, true)
}

///|
/// C: eval_makefile() in read.c
/// Read and evaluate a makefile by filename (searching include_directories if RM_INCLUDED).
pub async fn eval_makefile(filename_in : String, flags : Int32) -> GoalDep {
  let deps = GoalDep::new()
  deps.next = read_files.val
  read_files.val = Some(deps)

  let orig_filename = filename_in
  let mut filename = filename_in
  if isdb(DB_VERBOSE) {
    let sb = StringBuilder()
    sb.write_string("Reading makefile '\{filename}'")
    if (flags & RM_NO_DEFAULT_GOAL) != 0 {
      sb.write_string(" (no default goal)")
    }
    if (flags & RM_INCLUDED) != 0 {
      sb.write_string(" (search path)")
    }
    if (flags & RM_DONTCARE) != 0 {
      sb.write_string(" (don't care)")
    }
    if (flags & RM_NO_TILDE) != 0 {
      sb.write_string(" (no ~ expansion)")
    }
    sb.write_string("...\n")
    db_print(DB_VERBOSE, sb.to_string())
  }
  if (flags & RM_NO_TILDE) == 0 && filename.length() > 0 && filename[0] == '~' {
    match tilde_expand_async(filename) {
      Some(expanded) => filename = expanded
      None => ()
    }
  }

  let mut content_opt : String? = None
  let mut open_handle : OpenReadFile? = None
  let mut err_msg : String? = None
  let mut was_not_found = false

  if eval_makefile_depth.val >= MAX_MAKEFILE_DEPTH {
    fatal(reading_file.val, "Too many open files")
  } else {
    try {
      let (fh, txt) = os_open_and_read_text(filename)
      open_handle = Some(fh)
      content_opt = Some(txt)
    } catch {
      err => {
        let emsg = os_error_message(err)
        if os_is_fatal_fopen_error(err) {
          fatal(reading_file.val, emsg)
        }
        err_msg = Some(emsg)
        was_not_found = os_is_not_found(err)
      }
    }

    // Search include_directories if not found and RM_INCLUDED is set.
    if content_opt is None &&
      was_not_found &&
      (flags & RM_INCLUDED) != 0 &&
      filename.length() > 0 &&
      !is_dirsep(filename[0].to_int()) {
      for dir in include_directories.val {
        let included = dir + "/" + filename
        try {
          let (fh, txt) = os_open_and_read_text(included)
          open_handle = Some(fh)
          content_opt = Some(txt)
          filename = included
          err_msg = None
          break
        } catch {
          err => {
            let emsg = os_error_message(err)
            if os_is_fatal_fopen_error(err) {
              fatal(reading_file.val, emsg)
            }
            if !os_is_not_found(err) {
              filename = included
              err_msg = Some(emsg)
              break
            }
          }
        }
      }
    }
  }
  defer (match open_handle {
    Some(fh) => fh.close()
    None => ()
  })

  let f = match lookup_file(filename) {
    Some(existing) => existing
    None => enter_file(filename)
  }
  deps.file = Some(f)
  deps.flags = flags
  f.is_explicit = true

  match content_opt {
    None => {
      deps.error = err_msg
      f.last_mtime = NONEXISTENT_MTIME
      return deps
    }
    Some(content) => {
      deps.error = None
      if f.last_mtime == NONEXISTENT_MTIME {
        f.last_mtime = UNKNOWN_MTIME
      }
      let ebuf : Ebuffer = {
        content,
        pos: 0,
        line: "",
        is_file: true,
        floc: Floc::new(Some(orig_filename), 1UL),
      }
      let _ = do_variable_definition(
        Some(ebuf.floc),
        "MAKEFILE_LIST",
        f.name,
        OFile,
        FAppendValue,
        false,
        SGlobal,
      )
      let curfile = reading_file.val
      reading_file.val = Some(ebuf.floc)
      eval_makefile_depth.val += 1
      defer {
        eval_makefile_depth.val -= 1
        reading_file.val = curfile
      }
      eval_ebuffer(ebuf, (flags & RM_NO_DEFAULT_GOAL) == 0)
      deps
    }
  }
}

///|
/// C: read_all_makefiles() in read.c
pub async fn read_all_makefiles(makefiles : Array[String]) -> GoalDep? {
  let _ = define_variable("MAKEFILE_LIST", "", OFile, false)
  if isdb(DB_BASIC) {
    db_print(DB_BASIC, "Reading makefiles...\n")
  }

  // First read any makefiles listed in the MAKEFILES variable.
  let mf_val = allocated_expand_variable("MAKEFILES")
  let mut pos = 0
  while find_next_token(mf_val, pos) is Some((ts, te)) {
    pos = te
    let name = str_slice(mf_val, ts, te)
    let _ = eval_makefile(name, RM_NO_DEFAULT_GOAL | RM_INCLUDED | RM_DONTCARE)
  }

  let mut num_makefiles = 0
  for mf in makefiles {
    let d = eval_makefile(mf, RM_NOFLAG)
    match d.error {
      Some(msg) => perror_with_name("", mf, msg)
      None => ()
    }
    num_makefiles += 1
  }

  if num_makefiles == 0 {
    let default_makefiles : FixedArray[String] = [
      "GNUmakefile", "makefile", "Makefile",
    ]
    let mut found : String? = None
    for cand in default_makefiles {
      if file_exists_p(cand) {
        found = Some(cand)
        break
      }
    }
    match found {
      Some(mf) => {
        let d = eval_makefile(mf, RM_NOFLAG)
        match d.error {
          Some(msg) => perror_with_name("", mf, msg)
          None => ()
        }
      }
      None =>
        for cand in default_makefiles {
          let g = GoalDep::new()
          g.file = Some(enter_file(cand))
          g.flags = RM_DONTCARE
          g.next = read_files.val
          read_files.val = Some(g)
        }
    }
  }

  read_files.val
}

///|
/// C: construct_include_path() in read.c
pub async fn construct_include_path(arg_dirs : Array[String]) -> Unit {
  let dirs : Array[String] = []
  let mut disable = false

  for raw_dir in arg_dirs {
    if raw_dir == "-" {
      disable = true
      dirs.clear()
      continue
    }
    let dir = if raw_dir.length() > 0 && raw_dir[0] == '~' {
      match tilde_expand_async(raw_dir) {
        Some(exp) => exp
        None => raw_dir
      }
    } else {
      raw_dir
    }
    if os_is_dir(dir) {
      let mut len = dir.length()
      while len > 1 && dir[len - 1] == '/' {
        len -= 1
      }
      dirs.push(str_slice(dir, 0, len))
    }
  }

  if !disable {
    for d in default_include_directories {
      if os_is_dir(d) {
        let mut len = d.length()
        while len > 1 && d[len - 1] == '/' {
          len -= 1
        }
        dirs.push(str_slice(d, 0, len))
      }
    }
  }

  let _ = do_variable_definition(
    None,
    ".INCLUDE_DIRS",
    "",
    ODefault,
    FSimple,
    false,
    SGlobal,
  )
  for d in dirs {
    let _ = do_variable_definition(
      None,
      ".INCLUDE_DIRS",
      d,
      ODefault,
      FAppend,
      false,
      SGlobal,
    )
  }
  include_directories.val = dirs
}
