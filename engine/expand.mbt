// Variable expansion engine (port of expand.c).

///|
/// C: variable_append() in expand.c
/// Recursively construct the value of an appending target/pattern-specific variable.
async fn variable_append(
  name : String,
  set_opt : VariableSetList?,
  is_local : Bool,
) -> String {
  match set_opt {
    None => ""
    Some(sl) => {
      let next_local = is_local && !sl.next_is_parent
      let v_opt = lookup_variable_in_set(name, sl.set)
      match v_opt {
        None => variable_append(name, sl.next, next_local)
        Some(v) =>
          if !is_local && v.private_var {
            variable_append(name, sl.next, next_local)
          } else {
            let prefix = if v.append {
              variable_append(name, sl.next, next_local)
            } else {
              ""
            }
            let part = if !v.recursive {
              v.value
            } else {
              allocated_expand_string(v.value)
            }
            if prefix.length() > 0 {
              prefix + " " + part
            } else {
              part
            }
          }
      }
    }
  }
}

///|
/// C: allocated_variable_append() in expand.c
async fn allocated_variable_append(v : Variable) -> String {
  variable_append(v.name, Some(current_variable_set_list.val), true)
}

///|
/// C: recursively_expand_for_file() in expand.c
pub async fn recursively_expand_for_file(
  v : Variable,
  file : TargetVars?,
) -> String {
  // If expanding for $(shell) environment and already expanding, return original env value.
  if v.expanding && env_recursion.val > 0UL {
    match os_get_env_var(v.name) {
      Some(ev) => return ev
      None => return ""
    }
  }
  let saved_varp = expanding_var.val
  match v.fileinfo {
    Some(fi) =>
      if fi.filenm is Some(_) {
        expanding_var.val = { val: Some(fi), }
      }
    None => ()
  }
  let mut set_reading = false
  if reading_file.val is None {
    set_reading = true
    reading_file.val = v.fileinfo
  }
  let mut savev : VariableSetList? = None
  let mut entered_expanding = false
  defer {
    if entered_expanding {
      v.expanding = false
    }
    if set_reading {
      reading_file.val = None
    }
    match savev {
      Some(sv) => restore_file_context(sv, None, false)
      None => ()
    }
    expanding_var.val = saved_varp
  }
  if v.expanding {
    if v.exp_count == 0 {
      fatal(
        expanding_var.val.val,
        "recursive variable '\{v.name}' references itself (eventually)",
      )
    }
    v.exp_count -= 1
  }
  match file {
    Some(f) => {
      let (sv, _) = install_file_context(f, false)
      savev = Some(sv)
    }
    None => ()
  }
  v.expanding = true
  entered_expanding = true
  let mut parent : Variable? = None
  if v.append {
    let mut sl_opt : VariableSetList? = Some(current_variable_set_list.val)
    while sl_opt is Some(sl) && parent is None {
      match lookup_variable_in_set(v.name, sl.set) {
        Some(vp) =>
          if !physical_equal(vp, v) && vp.origin == OOverride {
            parent = Some(vp)
          }
        None => ()
      }
      sl_opt = sl.next
    }
  }
  match parent {
    Some(par) =>
      if v.origin == OOverride {
        allocated_variable_append(v)
      } else {
        par.value
      }
    None =>
      if v.origin == OCommand || v.origin == OEnvOverride {
        allocated_expand_string(v.value)
      } else if v.append {
        allocated_variable_append(v)
      } else {
        allocated_expand_string(v.value)
      }
  }
}

///|
/// C: recursively_expand() macro in variable.h
pub async fn recursively_expand(v : Variable) -> String {
  recursively_expand_for_file(v, None)
}

///|
/// C: expand_variable_output() in expand.c
pub async fn expand_variable_output(out : StringBuilder, name : String) -> Unit {
  let v_opt = lookup_variable(name)
  match v_opt {
    None => {
      warn_undefined(name)
      return
    }
    Some(v) => {
      if v.value.length() == 0 && !v.append {
        return
      }
      let value = if v.recursive { recursively_expand(v) } else { v.value }
      out.write_string(value)
    }
  }
}

///|
/// C: allocated_expand_variable() in expand.c
pub async fn allocated_expand_variable(name : String) -> String {
  let sb = StringBuilder()
  expand_variable_output(sb, name)
  sb.to_string()
}

///|
/// C: allocated_expand_variable_for_file() in expand.c
pub async fn allocated_expand_variable_for_file(
  name : String,
  file : TargetVars?,
) -> String {
  match file {
    None => allocated_expand_variable(name)
    Some(f) => {
      let (savev, savef) = install_file_context(f, true)
      defer restore_file_context(savev, savef, true)
      allocated_expand_variable(name)
    }
  }
}

///|
/// C: expand_string_buf() in expand.c
/// Expand all variable references and function calls in `s`, appending to `out`.
pub async fn expand_string_into(out : StringBuilder, s : String) -> Unit {
  let len = s.length()
  if len == 0 {
    return
  }
  let mut p = 0
  while p < len {
    let p1 = str_index_char(s, p, '$'.to_int())
    if p1 < 0 {
      out.write_string(str_slice(s, p, len))
      break
    }
    if p1 > p {
      out.write_string(str_slice(s, p, p1))
    }
    p = p1 + 1
    if p >= len {
      // Trailing '$' outputs single '$'.
      out.write_char('$')
      break
    }
    let ch = s[p].to_int()
    if ch == '$'.to_int() {
      // '$$' outputs single '$'.
      out.write_char('$')
      p += 1
    } else if ch == '('.to_int() || ch == '{'.to_int() {
      let openparen = ch
      let closeparen = if openparen == '('.to_int() {
        ')'.to_int()
      } else {
        '}'.to_int()
      }
      // First check if it's a built-in function call.
      match handle_function(out, s, p) {
        Some(end_idx) => {
          p = end_idx + 1
          continue
        }
        None => ()
      }
      let beg = p + 1
      let simple_end = str_index_char(s, beg, closeparen)
      if simple_end < 0 {
        fatal(expanding_var.val.val, "unterminated variable reference")
      }
      // Check if there's a '$' before the first closeparen (computed variable name).
      let dollar_in = lindex(s, beg, simple_end, '$'.to_int())
      let var_spec : String = if dollar_in >= 0 {
        let mut count = 1
        let mut scan = beg
        while scan < len {
          let sc = s[scan].to_int()
          if sc == openparen {
            count += 1
          } else if sc == closeparen {
            count -= 1
            if count == 0 {
              break
            }
          }
          scan += 1
        }
        if count == 0 {
          p = scan
          expand_argument(s, beg, scan)
        } else {
          // Unmatched open parens: fall back to simple case like "$($(a)".
          p = simple_end
          str_slice(s, beg, simple_end)
        }
      } else {
        p = simple_end
        str_slice(s, beg, simple_end)
      }
      // Check for substitution reference $(VAR:A=B).
      let spec_len = var_spec.length()
      let mut colon = lindex(var_spec, 0, spec_len, ':'.to_int())
      if colon >= 0 {
        let subst_beg = colon + 1
        let subst_end = lindex(var_spec, subst_beg, spec_len, '='.to_int())
        if subst_end < 0 {
          // No '=' after ':', treat whole thing as variable name.
          colon = -1
        } else {
          let var_name = str_slice(var_spec, 0, colon)
          let subst_str = str_slice(var_spec, subst_beg, subst_end)
          let replace_str = str_slice(var_spec, subst_end + 1, spec_len)
          let v_opt = lookup_variable(var_name)
          match v_opt {
            None => warn_undefined(var_name)
            Some(v) =>
              if v.value.length() > 0 || v.append {
                let value = if v.recursive {
                  recursively_expand(v)
                } else {
                  v.value
                }
                let (pat_unq, p_pct) = find_percent(subst_str)
                if p_pct >= 0 {
                  let (rep_unq, r_pct) = find_percent(replace_str)
                  patsubst_expand_pat(
                    out, value, pat_unq, rep_unq, p_pct, r_pct,
                  )
                } else {
                  // No '%' in pattern: prepend '%' to both pattern and replacement!
                  let pat_full = "%" + pat_unq
                  let rep_full = "%" + replace_str
                  patsubst_expand_pat(out, value, pat_full, rep_full, 0, 0)
                }
              }
          }
        }
      }
      if colon < 0 {
        expand_variable_output(out, var_spec)
      }
      p += 1
    } else {
      // Single-character variable reference: $x
      let single_name = str_slice(s, p, p + 1)
      expand_variable_output(out, single_name)
      p += 1
    }
  }
}

///|
/// C: expand_string() / allocated_expand_string() in expand.c
pub async fn expand_string(s : String) -> String {
  let sb = StringBuilder()
  expand_string_into(sb, s)
  sb.to_string()
}

///|
/// Alias matching C name allocated_expand_string().
pub async fn allocated_expand_string(s : String) -> String {
  expand_string(s)
}

///|
/// C: expand_argument() in expand.c
/// Expand s[start..end).
pub async fn expand_argument(s : String, start : Int32, end : Int32) -> String {
  if start >= end {
    return ""
  }
  expand_string(str_slice(s, start, end))
}

///|
/// C: expand_string_for_file() / allocated_expand_string_for_file() in expand.c
pub async fn expand_string_for_file(s : String, file : TargetVars?) -> String {
  match file {
    None => expand_string(s)
    Some(f) => {
      let (savev, savef) = install_file_context(f, true)
      defer restore_file_context(savev, savef, true)
      expand_string(s)
    }
  }
}
