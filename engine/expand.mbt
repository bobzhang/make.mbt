// Variable expansion engine (port of expand.c).

///|
/// Set while inside `expand_string_into_async` after `try_expand_string_sync` failed,
/// preventing nested recursive expansions from re-entering `try_expand_string_sync`
/// at every recursion level ($O(D^2)$/$O(D^3)$ blowup).
let in_async_expand_fallback : Ref[Bool] = { val: false, }

///|
/// Pending fatal error detected during `try_expand_string_sync` (e.g. recursive variable
/// `EXP_COUNT_MAX` exhaustion) so `expand_string_into` can emit `fatal()` immediately
/// without re-running the entire recursion in the async path.
let sync_fatal_error : Ref[(Floc?, String)?] = { val: None, }

///|
pub fn reset_expand_globals() -> Unit {
  in_async_expand_fallback.val = false
  sync_fatal_error.val = None
}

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
    if isdb(DB_VERBOSE) {
      let (fnm, lno) = match v.fileinfo {
        Some(fi) =>
          match fi.filenm {
            Some(nm) => (nm, fi.lineno)
            None => ("", fi.lineno)
          }
        None => ("", 0UL)
      }
      db_print(
        DB_VERBOSE,
        "\{fnm}:\{lno}: not recursively expanding \{v.name} to export to shell function\n",
      )
    }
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
/// Scan forward from `beg` (just after `openparen`) for the matching `closeparen`.
/// Returns `Some(idx)` if balanced, or `None` if unmatched.
fn find_matching_paren(
  s : String,
  beg : Int32,
  openparen : Int32,
  closeparen : Int32,
) -> Int32? {
  let len = s.length()
  let mut count = 1
  let mut scan = beg
  while scan < len {
    let sc = s[scan].to_int()
    if sc == openparen {
      count += 1
    } else if sc == closeparen {
      count -= 1
      if count == 0 {
        return Some(scan)
      }
    }
    scan += 1
  }
  None
}

///|
/// Apply substitution reference $(VAR:A=B) synchronously on an already-expanded value.
fn apply_subst_ref_value(
  out : StringBuilder,
  value : String,
  subst_str : String,
  replace_str : String,
) -> Unit {
  let (pat_unq, p_pct) = find_percent(subst_str)
  if p_pct >= 0 {
    let (rep_unq, r_pct) = find_percent(replace_str)
    patsubst_expand_pat(out, value, pat_unq, rep_unq, p_pct, r_pct)
  } else {
    let pat_full = "%" + pat_unq
    let rep_full = "%" + replace_str
    patsubst_expand_pat(out, value, pat_full, rep_full, 0, 0)
  }
}

///|
/// Async helper for substitution reference $(VAR:A=B), hoisted out of expand_string_into
/// to keep per-level async stack frames small.
async fn expand_subst_ref(
  out : StringBuilder,
  var_spec : String,
  colon : Int32,
  subst_end : Int32,
) -> Unit {
  let spec_len = var_spec.length()
  let var_name = str_slice(var_spec, 0, colon)
  let subst_str = str_slice(var_spec, colon + 1, subst_end)
  let replace_str = str_slice(var_spec, subst_end + 1, spec_len)
  match lookup_variable(var_name) {
    None => warn_undefined(var_name)
    Some(v) =>
      if v.value.length() > 0 {
        let value = if v.recursive { recursively_expand(v) } else { v.value }
        apply_subst_ref_value(out, value, subst_str, replace_str)
      }
  }
}

///|
/// Synchronous fast path for recursively expanding a variable when no async builtins
/// ($(shell), $(wildcard), $(eval), $(file), etc.) or warnings/errors are reached.
/// Returns `Some(expanded)` on success, or `None` to fall back cleanly to async.
pub fn try_recursively_expand_sync(v : Variable) -> String? {
  if v.expanding && env_recursion.val > 0UL {
    if isdb(DB_VERBOSE) {
      return None
    }
    return match os_get_env_var(v.name) {
      Some(ev) => Some(ev)
      None => Some("")
    }
  }
  if v.append {
    return None
  }
  if v.expanding && v.exp_count == 0 {
    let err_floc = match v.fileinfo {
      Some(fi) =>
        if fi.filenm is Some(_) {
          Some(fi)
        } else {
          expanding_var.val.val
        }
      None => expanding_var.val.val
    }
    sync_fatal_error.val = Some(
      (
        err_floc,
        "recursive variable '\{v.name}' references itself (eventually)",
      ),
    )
    return None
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
  let was_expanding = v.expanding
  let saved_exp_count = v.exp_count
  if was_expanding {
    v.exp_count -= 1
  }
  v.expanding = true
  let sb = StringBuilder()
  let ok = try_expand_string_sync(sb, v.value)
  if ok {
    // Match C expand.c:199,251: clear expanding and do not restore decremented exp_count.
    v.expanding = false
  } else {
    // Roll back state before falling back to async expansion.
    v.expanding = was_expanding
    v.exp_count = saved_exp_count
  }
  if set_reading {
    reading_file.val = None
  }
  expanding_var.val = saved_varp
  if ok {
    Some(sb.to_string())
  } else {
    None
  }
}

///|
/// Synchronous fast path for `expand_variable_output`.
pub fn try_expand_variable_output_sync(
  out : StringBuilder,
  name : String,
) -> Bool {
  let v_opt = match lookup_variable_sync(name) {
    Ok(v) => v
    Err(_) => return false
  }
  match v_opt {
    None => !warn_check(WtUndefinedVar)
    Some(v) => {
      if v.value.length() == 0 && !v.append {
        return true
      }
      if !v.recursive {
        out.write_string(v.value)
        return true
      }
      match try_recursively_expand_sync(v) {
        Some(val) => {
          out.write_string(val)
          true
        }
        None => false
      }
    }
  }
}

///|
/// Synchronous fast path for `expand_argument`.
pub fn try_expand_argument_sync(
  s : String,
  start : Int32,
  end : Int32,
) -> String? {
  if start >= end {
    return Some("")
  }
  let sub = str_slice(s, start, end)
  if str_index_char(sub, 0, '$'.to_int()) < 0 {
    return Some(sub)
  }
  let sb = StringBuilder()
  if try_expand_string_sync(sb, sub) {
    Some(sb.to_string())
  } else {
    None
  }
}

///|
/// Deferred cleanup entries for tail-call iterations inside `try_expand_string_sync`.
priv enum SyncCleanup {
  CleanupVar(Variable, Bool, Int32, Ref[Floc?], Bool)
  CleanupCall(Variable, Int32, Int32)
}

///|
/// Result of `try_handle_function_sync_tail`.
priv enum SyncFuncResult {
  NotFunc
  NeedAsync
  Done(Int32)
  TailStr(String)
  TailVar(Variable)
}

///|
fn unwind_sync_cleanups(cleanups : Array[SyncCleanup], ok : Bool) -> Unit {
  let mut idx = cleanups.length() - 1
  while idx >= 0 {
    match cleanups[idx] {
      CleanupVar(v, was_expanding, saved_exp_count, saved_varp, set_reading) => {
        if ok {
          v.expanding = false
        } else {
          v.expanding = was_expanding
          v.exp_count = saved_exp_count
        }
        if set_reading {
          reading_file.val = None
        }
        expanding_var.val = saved_varp
      }
      CleanupCall(v, saved_exp_count, saved_max) => {
        call_max_args.val = saved_max
        if ok {
          v.exp_count = 0
        } else {
          v.exp_count = saved_exp_count
        }
        pop_variable_scope()
      }
    }
    idx -= 1
  }
}

///|
/// Synchronous fast path for `expand_string_into`.
/// Handles all pure variable references, substitution refs, and pure built-in functions
/// (including `$(if)`, `$(or)`, `$(and)`, `$(call)`, `$(foreach)`, `$(let)`, `$(wordlist)`, etc.)
/// without creating async coroutine frames. Uses an iterative tail-call loop with an
/// explicit `SyncCleanup` stack so tail-recursive `$(if)`/`$(call)`/`$(var)` chains
/// (including `EXP_COUNT_MAX` 32,767 exhaustion and `deep_call.sh`) run in O(1) call stack.
/// Returns `false` (leaving global state untouched) if any async function, warning, or
/// fatal error is encountered so the caller can fall back cleanly to the async path.
pub fn try_expand_string_sync(out : StringBuilder, s_in : String) -> Bool {
  let cleanups : Array[SyncCleanup] = []
  let mut s = s_in
  let mut len = s.length()
  let mut p = 0
  let mut ok = true
  while p < len {
    let p1 = str_index_char(s, p, '$'.to_int())
    if p1 < 0 {
      out.write_substring(s, p, len - p)
      break
    }
    if p1 > p {
      out.write_substring(s, p, p1 - p)
    }
    p = p1 + 1
    if p >= len {
      out.write_char('$')
      break
    }
    let ch = s[p].to_int()
    if ch == '$'.to_int() {
      out.write_char('$')
      p += 1
    } else if ch == '('.to_int() || ch == '{'.to_int() {
      let openparen = ch
      let closeparen = if openparen == '('.to_int() {
        ')'.to_int()
      } else {
        '}'.to_int()
      }
      match try_handle_function_sync_tail(out, s, p, cleanups) {
        Done(fn_end) => {
          p = fn_end + 1
          continue
        }
        NeedAsync => {
          ok = false
          break
        }
        TailStr(next_s) => {
          s = next_s
          len = s.length()
          p = 0
          continue
        }
        TailVar(v) => {
          if v.value.length() == 0 && !v.append {
            break
          }
          if !v.recursive {
            out.write_string(v.value)
            break
          }
          if v.expanding && env_recursion.val > 0UL {
            if isdb(DB_VERBOSE) {
              ok = false
              break
            }
            match os_get_env_var(v.name) {
              Some(ev) => out.write_string(ev)
              None => ()
            }
            break
          }
          if v.append {
            ok = false
            break
          }
          if v.expanding && v.exp_count == 0 {
            let err_floc = match v.fileinfo {
              Some(fi) =>
                if fi.filenm is Some(_) {
                  Some(fi)
                } else {
                  expanding_var.val.val
                }
              None => expanding_var.val.val
            }
            sync_fatal_error.val = Some(
              (
                err_floc,
                "recursive variable '\{v.name}' references itself (eventually)",
              ),
            )
            ok = false
            break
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
          let was_expanding = v.expanding
          let saved_exp_count = v.exp_count
          if was_expanding {
            v.exp_count -= 1
          }
          v.expanding = true
          cleanups.push(
            CleanupVar(
              v, was_expanding, saved_exp_count, saved_varp, set_reading,
            ),
          )
          s = v.value
          len = s.length()
          p = 0
          continue
        }
        NotFunc => ()
      }
      let beg = p + 1
      let simple_end = str_index_char(s, beg, closeparen)
      if simple_end < 0 {
        ok = false
        break
      }
      let dollar_in = lindex(s, beg, simple_end, '$'.to_int())
      let var_spec : String = if dollar_in >= 0 {
        match find_matching_paren(s, beg, openparen, closeparen) {
          Some(scan) => {
            p = scan
            match try_expand_argument_sync(s, beg, scan) {
              Some(v) => v
              None => {
                ok = false
                break
              }
            }
          }
          None => {
            p = len
            str_slice(s, beg, simple_end)
          }
        }
      } else {
        p = simple_end
        str_slice(s, beg, simple_end)
      }
      let spec_len = var_spec.length()
      let colon = lindex(var_spec, 0, spec_len, ':'.to_int())
      if colon >= 0 {
        let subst_end = lindex(var_spec, colon + 1, spec_len, '='.to_int())
        if subst_end >= 0 {
          let var_name = str_slice(var_spec, 0, colon)
          let v_opt = match lookup_variable_sync(var_name) {
            Ok(v) => v
            Err(_) => {
              ok = false
              break
            }
          }
          match v_opt {
            None =>
              if warn_check(WtUndefinedVar) {
                ok = false
                break
              }
            Some(v) =>
              if v.value.length() > 0 {
                let value = if v.recursive {
                  match try_recursively_expand_sync(v) {
                    Some(val) => val
                    None => {
                      ok = false
                      break
                    }
                  }
                } else {
                  v.value
                }
                apply_subst_ref_value(
                  out,
                  value,
                  str_slice(var_spec, colon + 1, subst_end),
                  str_slice(var_spec, subst_end + 1, spec_len),
                )
              }
          }
          if p >= len {
            break
          }
          p += 1
          continue
        }
      }
      // Tail-call optimize simple variable expansion at end of current string.
      if p + 1 >= len {
        let v_opt = match lookup_variable_sync(var_spec) {
          Ok(v) => v
          Err(_) => {
            ok = false
            break
          }
        }
        match v_opt {
          None => {
            if warn_check(WtUndefinedVar) {
              ok = false
            }
            break
          }
          Some(v) => {
            if v.value.length() == 0 && !v.append {
              break
            }
            if !v.recursive {
              out.write_string(v.value)
              break
            }
            if v.expanding && env_recursion.val > 0UL {
              if isdb(DB_VERBOSE) {
                ok = false
                break
              }
              match os_get_env_var(v.name) {
                Some(ev) => out.write_string(ev)
                None => ()
              }
              break
            }
            if v.append {
              ok = false
              break
            }
            if v.expanding && v.exp_count == 0 {
              let err_floc = match v.fileinfo {
                Some(fi) =>
                  if fi.filenm is Some(_) {
                    Some(fi)
                  } else {
                    expanding_var.val.val
                  }
                None => expanding_var.val.val
              }
              sync_fatal_error.val = Some(
                (
                  err_floc,
                  "recursive variable '\{v.name}' references itself (eventually)",
                ),
              )
              ok = false
              break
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
            let was_expanding = v.expanding
            let saved_exp_count = v.exp_count
            if was_expanding {
              v.exp_count -= 1
            }
            v.expanding = true
            cleanups.push(
              CleanupVar(
                v, was_expanding, saved_exp_count, saved_varp, set_reading,
              ),
            )
            s = v.value
            len = s.length()
            p = 0
            continue
          }
        }
      }
      if !try_expand_variable_output_sync(out, var_spec) {
        ok = false
        break
      }
      if p >= len {
        break
      }
      p += 1
    } else {
      let single_name = str_slice(s, p, p + 1)
      if !try_expand_variable_output_sync(out, single_name) {
        ok = false
        break
      }
      p += 1
    }
  }
  unwind_sync_cleanups(cleanups, ok)
  ok
}

///|
/// C: expand_string_buf() in expand.c
/// Expand all variable references and function calls in `s`, appending to `out`.
pub async fn expand_string_into(out : StringBuilder, s : String) -> Unit {
  let len = s.length()
  if len == 0 {
    return
  }
  if !in_async_expand_fallback.val {
    // Synchronous fast path: avoids async frames for pure expansions (including deep $(call)).
    sync_fatal_error.val = None
    let fast_sb = StringBuilder(capacity=len)
    if try_expand_string_sync(fast_sb, s) {
      out.write_string(fast_sb.to_string())
      return
    }
    match sync_fatal_error.val {
      Some((floc, msg)) => {
        sync_fatal_error.val = None
        fatal(floc, msg)
      }
      None => ()
    }
    in_async_expand_fallback.val = true
    defer {
      in_async_expand_fallback.val = false
    }
    expand_string_into_async(out, s)
    return
  }
  expand_string_into_async(out, s)
}

///|
/// Async slow path for expand_string_into (invoked when an async builtin, warning, or error is hit).
async fn expand_string_into_async(out : StringBuilder, s : String) -> Unit {
  let len = s.length()
  let mut p = 0
  while p < len {
    let p1 = str_index_char(s, p, '$'.to_int())
    if p1 < 0 {
      out.write_substring(s, p, len - p)
      break
    }
    if p1 > p {
      out.write_substring(s, p, p1 - p)
    }
    p = p1 + 1
    if p >= len {
      out.write_char('$')
      break
    }
    let ch = s[p].to_int()
    if ch == '$'.to_int() {
      out.write_char('$')
      p += 1
    } else if ch == '('.to_int() || ch == '{'.to_int() {
      let openparen = ch
      let closeparen = if openparen == '('.to_int() {
        ')'.to_int()
      } else {
        '}'.to_int()
      }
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
      let dollar_in = lindex(s, beg, simple_end, '$'.to_int())
      let var_spec : String = if dollar_in >= 0 {
        match find_matching_paren(s, beg, openparen, closeparen) {
          Some(scan) => {
            p = scan
            expand_argument(s, beg, scan)
          }
          None => {
            p = len
            str_slice(s, beg, simple_end)
          }
        }
      } else {
        p = simple_end
        str_slice(s, beg, simple_end)
      }
      let spec_len = var_spec.length()
      let colon = lindex(var_spec, 0, spec_len, ':'.to_int())
      if colon >= 0 {
        let subst_end = lindex(var_spec, colon + 1, spec_len, '='.to_int())
        if subst_end >= 0 {
          expand_subst_ref(out, var_spec, colon, subst_end)
          if p >= len {
            break
          }
          p += 1
          continue
        }
      }
      expand_variable_output(out, var_spec)
      if p >= len {
        break
      }
      p += 1
    } else {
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
