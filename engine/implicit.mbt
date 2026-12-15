// Implicit rule searching (port of implicit.c).

///|
/// C: struct patdeps in implicit.c
priv struct PatDep {
  name : String
  mut pattern : String?
  mut file : File?
  ignore_mtime : Bool
  ignore_automatic_vars : Bool
  mut is_explicit : Bool
  wait_here : Bool
}

///|
/// C: struct tryrule in implicit.c
priv struct TryRule {
  mut rule : Rule?
  stemlen : Int32
  matches : Int32
  order : Int32
  checked_lastslash : Bool
}

///|
/// C: get_next_word() in implicit.c
/// Scans `buffer` starting at `start` for the next whitespace-delimited word,
/// skipping variable references `$...` and stopping on `|`.
/// Returns Some((word_start, word_end)) or None if no word remains.
fn get_next_word(buffer : String, start : Int32) -> (Int32, Int32)? {
  let len = buffer.length()
  let mut p = next_token_idx(buffer, start)
  if p >= len {
    return None
  }
  let beg = p
  while p < len {
    let c = buffer[p].to_int()
    p += 1
    if c == ' '.to_int() || c == '\t'.to_int() {
      p -= 1
      break
    } else if c == '$'.to_int() {
      p = skip_reference(buffer, p)
    } else if c == '|'.to_int() {
      // Stop right after '|' if it's the first char, or before?
      // Match C: case '|': goto done; where p has already been incremented!
      // Wait: if beg had '|', p == beg + 1 (len == 1). If '|' appears inside a word, C includes '|' up to p.
      break
    }
  }
  Some((beg, p))
}

///|
/// C: try_implicit_rule() in implicit.c
/// For a FILE which has no commands specified, try to figure out some
/// from the implicit pattern rules.
pub async fn try_implicit_rule(file : File, depth : UInt32) -> Bool {
  if isdb(DB_IMPLICIT) {
    dbs_print(
      DB_IMPLICIT,
      depth,
      "Looking for an implicit rule for '\{file.name}'.\n",
    )
  }
  if pattern_search(file, false, depth, 0U, false) {
    return true
  }
  if ar_name_quick(file.name) && ar_name(file.name) {
    if isdb(DB_IMPLICIT) {
      dbs_print(
        DB_IMPLICIT,
        depth,
        "Looking for archive-member implicit rule for '\{file.name}'.\n",
      )
    }
    if pattern_search(file, true, depth, 0U, false) {
      return true
    }
    if isdb(DB_IMPLICIT) {
      dbs_print(
        DB_IMPLICIT,
        depth,
        "No archive-member implicit rule found for '\{file.name}'.\n",
      )
    }
  }
  false
}

///|
/// Non-recursive synchronous rule-matching and shortest-stem sorting hoisted out of pattern_search().
/// Uses zero-allocation suffix/prefix checks (rejecting suffix mismatches in O(1) before scanning).
fn pattern_search_collect_rules(
  filename : String,
  namelen : Int32,
  lastslash : Int32,
  pathlen : Int32,
  recursions : UInt32,
  skipped_in_use : Array[Rule]?,
) -> Array[TryRule] {
  let tryrules : Array[TryRule] = []
  let deferred_ma : Array[TryRule] = []
  let mut specific_rule_matched = false
  let mut order_seq = 0

  let mut rcur = pattern_rules.val
  while rcur is Some(rule) {
    if rule.deps is Some(_) && rule.cmds is None {
      rcur = rule.next
      continue
    }
    if rule.in_use {
      match skipped_in_use {
        Some(arr) => arr.push(rule)
        None => ()
      }
      rcur = rule.next
      continue
    }

    for ti = 0; ti < rule.num; ti = ti + 1 {
      let rlen = rule.lens[ti]

      if rlen == 1 && !rule.terminal {
        if recursions > 0U || (specific_rule_matched && rule.num == 1) {
          continue
        }
      }
      if rlen > namelen {
        continue
      }

      // Check suffix FIRST (zero-allocation): stem_start + stemlen == namelen - suffix.length()
      // regardless of check_lastslash, and last-char check rejects ~95% of rules immediately.
      let suffix = rule.suffixes[ti]
      let sfxlen = suffix.length()
      if sfxlen > 0 {
        if filename[namelen - 1] != suffix[sfxlen - 1] {
          continue
        }
        if sfxlen > 1 && !str_eq_at(filename, namelen - sfxlen, suffix) {
          continue
        }
      }

      let pct = rule.percent_idxs[ti]
      let mut stemlen = namelen - rlen + 1
      let check_lastslash = lastslash >= 0 && !rule.has_slash[ti]

      if check_lastslash {
        if pathlen > stemlen {
          continue
        }
        stemlen -= pathlen
      }

      if pct > 0 {
        let pfx_off = if check_lastslash { pathlen } else { 0 }
        if !str_eq_prefix_at(filename, pfx_off, rule.targets[ti], pct) {
          continue
        }
      }

      if rlen != 1 {
        specific_rule_matched = true
      }

      if rule.deps is None && rule.cmds is None {
        continue
      }

      let tr : TryRule = {
        rule: Some(rule),
        matches: ti,
        stemlen: stemlen + (if check_lastslash { pathlen } else { 0 }),
        order: order_seq,
        checked_lastslash: check_lastslash,
      }
      order_seq += 1
      if rlen == 1 && !rule.terminal && rule.num == 1 {
        deferred_ma.push(tr)
      } else {
        tryrules.push(tr)
      }
    }
    rcur = rule.next
  }

  if !specific_rule_matched {
    for tr in deferred_ma {
      tryrules.push(tr)
    }
  }

  let nrules = tryrules.length()
  if nrules > 1 {
    tryrules.sort_by(fn(r1, r2) {
      let c = r1.stemlen - r2.stemlen
      if c != 0 {
        c
      } else {
        r1.order - r2.order
      }
    })
  }

  if specific_rule_matched {
    for ri = 0; ri < nrules; ri = ri + 1 {
      match tryrules[ri].rule {
        Some(r) =>
          if !r.terminal && r.num > 1 {
            for j = 0; j < r.num; j = j + 1 {
              if r.lens[j] == 1 {
                tryrules[ri].rule = None
                break
              }
            }
          }
        None => ()
      }
    }
  }
  tryrules
}

///|
/// Non-recursive installation of a matched pattern rule (hoisted out of pattern_search()).
async fn pattern_search_install_rule(
  file : File,
  filename : String,
  pathdir : String,
  depth : UInt32,
  recursions : UInt32,
  rule : Rule,
  found_try : TryRule,
  deplist : Array[PatDep],
  found_stem_start : Int32,
  found_stemlen : Int32,
) -> Unit {
  if recursions > 0U {
    file.name = rule.targets[found_try.matches]
  }

  for idx = deplist.length() - 1; idx >= 0; idx = idx - 1 {
    let pat = deplist[idx]
    match pat.file {
      Some(imf) => {
        let f = match lookup_file(imf.name) {
          Some(existing) => existing
          None => enter_file(imf.name)
        }
        f.deps = imf.deps
        f.deps_tail = None
        file_set_cmds(f, imf.cmds)
        f.stem = imf.stem
        let f_vars_ref : Ref[VariableSetList?] = { val: f.vars.variables, }
        merge_variable_set_lists(f_vars_ref, imf.vars.variables)
        f.vars.variables = f_vars_ref.val
        f.vars.pat_variables = imf.vars.pat_variables
        f.vars.pat_searched = imf.vars.pat_searched
        f.also_make = imf.also_make
        f.is_target = true
        f.is_explicit = f.is_explicit || imf.is_explicit || pat.is_explicit
        f.notintermediate = f.notintermediate ||
          imf.notintermediate ||
          no_intermediates.val
        f.intermediate = f.intermediate ||
          (!f.is_explicit && !f.notintermediate)
        f.tried_implicit = true

        match pat.pattern {
          Some(pstr) =>
            match lookup_file(pstr) {
              Some(pf) => if pf.precious { f.precious = true }
              None => ()
            }
          None => ()
        }

        let mut dcur = f.deps
        while dcur is Some(dep) {
          let df = enter_file(dep_name(dep))
          dep.file = Some(df)
          dep.name = None
          if dep.changed {
            df.tried_implicit = true
          }
          dcur = dep.next
        }
      }
      None => ()
    }

    let dep = Dep::new()
    dep.ignore_mtime = pat.ignore_mtime
    dep.is_explicit = pat.is_explicit
    dep.ignore_automatic_vars = pat.ignore_automatic_vars
    dep.wait_here = pat.wait_here
    if recursions > 0U {
      dep.name = Some(pat.name)
    } else {
      let df = match lookup_file(pat.name) {
        Some(existing) => existing
        None => enter_file(pat.name)
      }
      dep.file = Some(df)
    }

    if pat.file is None && rule.terminal {
      match dep.file {
        None => dep.changed = true
        Some(df) => df.tried_implicit = true
      }
    }

    dep.next = file.deps
    file.deps = Some(dep)
    file.deps_tail = None
    file.was_shuffled = false
  }

  if !file.was_shuffled {
    shuffle_deps_recursive(file.deps)
  }

  let stem_slice = str_slice(
    filename,
    found_stem_start,
    found_stem_start + found_stemlen,
  )
  let full_stem = if found_try.checked_lastslash {
    pathdir + stem_slice
  } else {
    stem_slice
  }
  file.stem = Some(full_stem)

  file_set_cmds(file, rule.cmds)
  file.is_target = true

  match lookup_file(rule.targets[found_try.matches]) {
    Some(pf) => {
      if pf.precious {
        file.precious = true
      }
      if pf.notintermediate || no_intermediates.val {
        file.notintermediate = true
      }
    }
    None => ()
  }

  if rule.num > 1 {
    for ti = 0; ti < rule.num; ti = ti + 1 {
      if ti != found_try.matches {
        let t = rule.targets[ti]
        let pct = rule.percent_idxs[ti]
        let nm = str_slice(t, 0, pct) + full_stem + rule.suffixes[ti]
        let new_dep = Dep::new(name=nm)
        let nf = enter_file(nm)
        new_dep.file = Some(nf)
        new_dep.next = file.also_make

        match lookup_file(t) {
          Some(pf) => {
            if pf.precious {
              nf.precious = true
            }
            if pf.notintermediate || no_intermediates.val {
              nf.notintermediate = true
            }
          }
          None => ()
        }
        nf.is_target = true
        file.also_make = Some(new_dep)
      }
    }
  }

  if isdb(DB_IMPLICIT) {
    dbs_print(
      DB_IMPLICIT,
      depth - 1U,
      "Found implicit rule '\{get_rule_defn(rule)}' for '\{filename}'.\n",
    )
  }
}

///|
/// Synchronous fast-path check: can `depname` be turned into a single Dep directly
/// without running `parse_file_seq_deps` (no whitespace/escape/glob/tilde/archive/`.WAIT`/`./`)?
fn is_simple_oneword_dep(s : String) -> Bool {
  let len = s.length()
  if len == 0 {
    return false
  }
  let c0 = s[0]
  if c0 == '~' || c0 == ' ' || c0 == '\t' {
    return false
  }
  if len > 2 && c0 == '.' && s[1] == '/' {
    return false
  }
  if s == ".WAIT" {
    return false
  }
  for i = 0; i < len; i = i + 1 {
    let ch = s[i]
    if ch == '\\' || ch == '?' || ch == '*' || ch == '[' || ch == '(' {
      return false
    }
  }
  true
}

///|
/// C: pattern_search() in implicit.c
async fn pattern_search(
  file : File,
  archive : Bool,
  depth_in : UInt32,
  recursions : UInt32,
  allow_compat_rules : Bool,
) -> Bool {
  let filename = if archive {
    let lp = str_index_char(file.name, 0, '('.to_int())
    if lp >= 0 {
      str_slice(file.name, lp, file.name.length())
    } else {
      file.name
    }
  } else {
    file.name
  }
  let namelen = filename.length()
  let depth = depth_in + 1U

  // Set lastslash to the last '/' in filename, not counting a trailing '/'.
  let lastslash : Int32 = if archive ||
    (ar_name_quick(filename) && ar_name(filename)) {
    -1
  } else if namelen > 1 {
    let mut ls = -1
    for i = namelen - 2; i >= 0; i = i - 1 {
      if filename[i] == '/' {
        ls = i
        break
      }
    }
    ls
  } else {
    -1
  }
  let pathlen = if lastslash >= 0 { lastslash + 1 } else { 0 }
  let pathdir = if pathlen > 0 { str_slice(filename, 0, pathlen) } else { "" }

  let dbg_imp = isdb(DB_IMPLICIT)
  let skipped_in_use : Array[Rule]? = if dbg_imp { Some([]) } else { None }
  let tryrules = pattern_search_collect_rules(
    filename, namelen, lastslash, pathlen, recursions, skipped_in_use,
  )
  match skipped_in_use {
    Some(arr) =>
      for r in arr {
        dbs_print(
          DB_IMPLICIT,
          depth,
          "Avoiding implicit rule recursion for rule '\{get_rule_defn(r)}'.\n",
        )
      }
    None => ()
  }
  let nrules = tryrules.length()
  if nrules == 0 {
    if dbg_imp {
      dbs_print(
        DB_IMPLICIT,
        depth - 1U,
        "No implicit rule found for '\{filename}'.\n",
      )
    }
    return false
  }

  let deplist : Array[PatDep] = []
  let mut found_rule : Rule? = None
  let mut found_ri = 0
  let mut found_stem_start = 0
  let mut found_stemlen = 0
  let mut found_compat_rule = false
  let mut file_vars_initialized = false

  // Try each rule once without intermediate files, then once with them.
  for intermed_ok = 0; intermed_ok < 2; intermed_ok = intermed_ok + 1 {
    deplist.clear()
    if intermed_ok != 0 && dbg_imp {
      dbs_print(DB_IMPLICIT, depth, "Trying harder.\n")
    }

    let mut ri = 0
    while ri < nrules {
      let rule = match tryrules[ri].rule {
        Some(r) => r
        None => {
          ri += 1
          continue
        }
      }
      if intermed_ok != 0 && rule.terminal {
        ri += 1
        continue
      }

      let matches = tryrules[ri].matches
      let check_lastslash = tryrules[ri].checked_lastslash
      let mut stem_start = rule.percent_idxs[matches]
      let mut stemlen = namelen - rule.lens[matches] + 1
      if check_lastslash {
        stem_start += pathlen
        stemlen -= pathlen
      }

      if dbg_imp {
        let stem_slice = str_slice(filename, stem_start, stem_start + stemlen)
        dbs_print(
          DB_IMPLICIT,
          depth,
          "Trying pattern rule '\{get_rule_defn(rule)}' with stem '\{stem_slice}'.\n",
        )
      }

      let full_stem_len = if check_lastslash {
        pathlen + stemlen
      } else {
        stemlen
      }
      if full_stem_len > 4096 {
        if dbg_imp {
          let stem_slice = str_slice(filename, stem_start, stem_start + stemlen)
          let stem_str = if check_lastslash {
            pathdir + stem_slice
          } else {
            stem_slice
          }
          dbs_print(DB_IMPLICIT, depth, "Stem too long: '\{stem_str}'.\n")
        }
        ri += 1
        continue
      }

      // If there are no prerequisites, this rule matches immediately.
      if rule.deps is None {
        found_rule = Some(rule)
        found_ri = ri
        found_stem_start = stem_start
        found_stemlen = stemlen
        break
      }

      rule.in_use = true
      deplist.clear()

      let mut failed = false
      let mut file_variables_set = false
      let mut order_only = false

      let mut dep_opt = rule.deps
      let mut nstr : String = match dep_opt {
        Some(d) => dep_name(d)
        None => ""
      }
      let mut npos = 0
      let mut need_next_dep = false

      while true {
        if need_next_dep {
          dep_opt = match dep_opt {
            Some(d) => d.next
            None => None
          }
          match dep_opt {
            None => break
            Some(d) => {
              nstr = dep_name(d)
              npos = 0
              need_next_dep = false
            }
          }
        }
        let dep = match dep_opt {
          Some(d) => d
          None => break
        }

        let mut dl : Dep? = None
        if !dep.need_2nd_expansion {
          let mut is_explicit = true
          let cp = str_index_char(nstr, 0, '%'.to_int())
          let depname = if cp < 0 {
            nstr
          } else {
            is_explicit = false
            let nlen = nstr.length()
            let sb = StringBuilder(
              capacity=(if check_lastslash { pathlen } else { 0 }) +
                nlen -
                1 +
                stemlen,
            )
            if check_lastslash && pathlen > 0 {
              sb.write_substring(filename, 0, pathlen)
            }
            if cp > 0 {
              sb.write_substring(nstr, 0, cp)
            }
            if stemlen > 0 {
              sb.write_substring(filename, stem_start, stemlen)
            }
            if cp + 1 < nlen {
              sb.write_substring(nstr, cp + 1, nlen - cp - 1)
            }
            sb.to_string()
          }
          if is_simple_oneword_dep(depname) {
            // Fast path: evaluate single plain prerequisite directly without allocating a Dep node!
            let dname = depname
            let is_ar = ar_name_quick(dname)
            let dir_status = if !is_ar { dir_lookup_status(dname) } else { 0 }
            if dir_status == -1 || (is_ar && file_impossible_p(dname)) {
              if dbg_imp {
                let is_rule = dname == dep_name(dep)
                if is_rule {
                  dbs_print(
                    DB_IMPLICIT,
                    depth,
                    "Rejecting rule '\{get_rule_defn(rule)}' due to impossible rule prerequisite '\{dname}'.\n",
                  )
                } else {
                  dbs_print(
                    DB_IMPLICIT,
                    depth,
                    "Rejecting rule '\{get_rule_defn(rule)}' due to impossible implicit prerequisite '\{dname}'.\n",
                  )
                }
              }
              tryrules[ri].rule = None
              failed = true
              break
            }
            if dbg_imp {
              let is_rule = dname == dep_name(dep)
              if is_rule {
                dbs_print(
                  DB_IMPLICIT,
                  depth,
                  "Trying rule prerequisite '\{dname}'.\n",
                )
              } else {
                dbs_print(
                  DB_IMPLICIT,
                  depth,
                  "Trying implicit prerequisite '\{dname}'.\n",
                )
              }
            }
            let df = lookup_file(dname)
            let mut pat_is_explicit = is_explicit
            match df {
              Some(df_f) => {
                if df_f.is_explicit {
                  pat_is_explicit = true
                }
                if !df_f.is_explicit && !is_explicit {
                  df_f.intermediate = true
                }
              }
              None => ()
            }
            let mut explicit_flag = match df {
              Some(df_f) => df_f.is_target
              None => false
            }
            if !explicit_flag {
              let mut dp = file.deps
              while dp is Some(fdp) {
                if dname == dep_name(fdp) {
                  explicit_flag = true
                  break
                }
                dp = fdp.next
              }
            }
            let mut resolved_ok = false
            let mut int_pat_name : String? = None
            let mut int_pat_file : File? = None
            if explicit_flag {
              if dbg_imp {
                dbs_print(DB_IMPLICIT, depth, "'\{dname}' ought to exist.\n")
              }
              resolved_ok = true
            } else if (!is_ar && dir_status == 1) ||
              (is_ar && file_exists_p(dname)) {
              if dbg_imp {
                dbs_print(DB_IMPLICIT, depth, "Found '\{dname}'.\n")
              }
              resolved_ok = true
            } else if df is Some(_) && allow_compat_rules {
              if dbg_imp {
                dbs_print(
                  DB_IMPLICIT,
                  depth,
                  "Using compatibility rule '\{get_rule_defn(rule)}' due to '\{dname}'.\n",
                )
              }
              resolved_ok = true
            } else {
              if df is Some(_) {
                if dbg_imp {
                  dbs_print(
                    DB_IMPLICIT,
                    depth,
                    "Prerequisite '\{dname}' of rule '\{get_rule_defn(rule)}' does not qualify as ought to exist.\n",
                  )
                }
                found_compat_rule = true
              }
              if vpaths.val is Some(_) || general_vpath.val is Some(_) {
                match vpath_search(dname, need_mtime=false) {
                  Some((vname, _, _, _)) => {
                    if dbg_imp {
                      dbs_print(
                        DB_IMPLICIT,
                        depth,
                        "Found prerequisite '\{dname}' as VPATH '\{vname}'.\n",
                      )
                    }
                    resolved_ok = true
                  }
                  None => ()
                }
              }
              if !resolved_ok && intermed_ok != 0 {
                if dbg_imp {
                  let is_exp = is_explicit ||
                    (match df {
                      Some(df_f) => df_f.is_explicit
                      None => false
                    })
                  if is_exp {
                    dbs_print(
                      DB_IMPLICIT,
                      depth,
                      "Looking for a rule with explicit file '\{dname}'.\n",
                    )
                  } else {
                    dbs_print(
                      DB_IMPLICIT,
                      depth,
                      "Looking for a rule with intermediate file '\{dname}'.\n",
                    )
                  }
                }
                let int_file = File::new(dname)
                if pattern_search(
                    int_file,
                    false,
                    depth,
                    recursions + 1U,
                    allow_compat_rules,
                  ) {
                  int_pat_name = Some(int_file.name)
                  int_file.name = dname
                  int_pat_file = Some(int_file)
                  resolved_ok = true
                } else if df is None {
                  file_impossible(dname)
                }
              }
            }
            if resolved_ok {
              deplist.push({
                name: dname,
                pattern: int_pat_name,
                file: int_pat_file,
                ignore_mtime: dep.ignore_mtime,
                ignore_automatic_vars: dep.ignore_automatic_vars,
                is_explicit: pat_is_explicit,
                wait_here: dep.wait_here,
              })
              need_next_dep = true
              continue
            } else {
              if dbg_imp {
                if intermed_ok != 0 {
                  dbs_print(
                    DB_IMPLICIT,
                    depth,
                    "Rejecting rule '\{get_rule_defn(rule)}' due to impossible prerequisite '\{dname}'.\n",
                  )
                } else {
                  dbs_print(DB_IMPLICIT, depth, "Not found '\{dname}'.\n")
                }
              }
              failed = true
              break
            }
          } else {
            let (parsed, _) = parse_file_seq_deps(
              depname,
              0,
              MAP_NUL,
              None,
              PARSEFS_ONEWORD | PARSEFS_WAIT,
            )
            dl = parsed
            let mut dcur = dl
            while dcur is Some(d) {
              d.ignore_mtime = dep.ignore_mtime
              d.ignore_automatic_vars = dep.ignore_automatic_vars
              d.wait_here = d.wait_here || dep.wait_here
              d.is_explicit = is_explicit
              dcur = d.next
            }
          }
          need_next_dep = true
        } else {
          // Second expansion on pattern rule prerequisite.
          match get_next_word(nstr, npos) {
            None => {
              need_next_dep = true
              continue
            }
            Some((wbeg, wend)) => {
              let wlen = wend - wbeg
              if !order_only && wlen == 1 && nstr[wbeg] == '|' {
                order_only = true
                npos = wend
                continue
              }

              let mut add_dir = false
              let mut is_explicit = true
              let mut cp = lindex(nstr, wbeg, wend, '%'.to_int())
              let depname = if cp < 0 {
                str_slice(nstr, wbeg, wend)
              } else {
                is_explicit = false
                let sb = StringBuilder()
                let mut cur_pos = wbeg
                while cp >= 0 {
                  sb.write_string(str_slice(nstr, cur_pos, cp))
                  if check_lastslash {
                    add_dir = true
                    sb.write_string("$(*F)")
                  } else {
                    sb.write_string("$*")
                  }
                  cur_pos = cp + 1
                  if cur_pos >= wend {
                    break
                  }
                  let mut scan = cur_pos
                  while scan < wend && !end_of_token_char(nstr[scan].to_int()) {
                    scan += 1
                  }
                  cp = lindex(nstr, scan, wend, '%'.to_int())
                }
                sb.write_string(str_slice(nstr, cur_pos, wend))
                sb.to_string()
              }
              npos = wend

              if !file_vars_initialized {
                let stem_slice = str_slice(
                  filename,
                  stem_start,
                  stem_start + stemlen,
                )
                let stem_str = if check_lastslash {
                  pathdir + stem_slice
                } else {
                  stem_slice
                }
                initialize_file_variables(file.vars, false)
                set_file_variables(file, Some(stem_str))
                file_vars_initialized = true
                file_variables_set = true
              } else if !file_variables_set {
                let stem_slice = str_slice(
                  filename,
                  stem_start,
                  stem_start + stemlen,
                )
                let stem_str = if check_lastslash {
                  pathdir + stem_slice
                } else {
                  stem_slice
                }
                let _ = define_variable_for_file(
                  "*",
                  stem_str,
                  OAutomatic,
                  false,
                  file,
                )
                file_variables_set = true
              }

              let expanded = expand_string_for_file(depname, Some(file.vars))
              let mut ep = 0
              let elen = expanded.length()
              let mut tail : Dep? = None
              while true {
                let stopmap = if order_only { MAP_NUL } else { MAP_PIPE }
                let pfx : String? = if add_dir { Some(pathdir) } else { None }
                let (dp, next_ep) = parse_file_seq_deps(
                  expanded,
                  ep,
                  stopmap,
                  pfx,
                  PARSEFS_WAIT,
                )
                let mut dcur = dp
                while dcur is Some(d) {
                  if order_only {
                    d.ignore_mtime = true
                  }
                  d.is_explicit = is_explicit
                  match tail {
                    None => dl = Some(d)
                    Some(t) => t.next = Some(d)
                  }
                  tail = Some(d)
                  dcur = d.next
                }
                ep = next_ep
                if ep < elen && expanded[ep] == '|' {
                  order_only = true
                  ep += 1
                }
                if ep >= elen {
                  break
                }
              }
            }
          }
        }

        // Go through the parsed prereq nameseq.
        let mut dcur = dl
        while dcur is Some(d) {
          let dname = dep_name(d)
          let is_rule = dname == dep_name(dep)

          if file_impossible_p(dname) {
            if dbg_imp {
              if is_rule {
                dbs_print(
                  DB_IMPLICIT,
                  depth,
                  "Rejecting rule '\{get_rule_defn(rule)}' due to impossible rule prerequisite '\{dname}'.\n",
                )
              } else {
                dbs_print(
                  DB_IMPLICIT,
                  depth,
                  "Rejecting rule '\{get_rule_defn(rule)}' due to impossible implicit prerequisite '\{dname}'.\n",
                )
              }
            }
            tryrules[ri].rule = None
            failed = true
            break
          }

          let pat : PatDep = {
            name: dname,
            pattern: None,
            file: None,
            ignore_mtime: d.ignore_mtime,
            ignore_automatic_vars: d.ignore_automatic_vars,
            is_explicit: d.is_explicit,
            wait_here: d.wait_here,
          }

          if dbg_imp {
            if is_rule {
              dbs_print(
                DB_IMPLICIT,
                depth,
                "Trying rule prerequisite '\{dname}'.\n",
              )
            } else {
              dbs_print(
                DB_IMPLICIT,
                depth,
                "Trying implicit prerequisite '\{dname}'.\n",
              )
            }
          }

          let df = lookup_file(dname)
          match df {
            Some(df_f) => {
              if df_f.is_explicit {
                pat.is_explicit = true
              }
              if !df_f.is_explicit && !d.is_explicit {
                df_f.intermediate = true
              }
            }
            None => ()
          }

          let mut explicit_flag = match df {
            Some(df_f) => df_f.is_target
            None => false
          }
          if !explicit_flag {
            let mut dp = file.deps
            while dp is Some(fdp) {
              if dname == dep_name(fdp) {
                explicit_flag = true
                break
              }
              dp = fdp.next
            }
          }

          if explicit_flag {
            deplist.push(pat)
            if dbg_imp {
              dbs_print(DB_IMPLICIT, depth, "'\{dname}' ought to exist.\n")
            }
            dcur = d.next
            continue
          }

          let exists = if !ar_name_quick(dname) {
            file_exists_p_nonar(dname)
          } else {
            file_exists_p(dname)
          }
          if exists {
            deplist.push(pat)
            if dbg_imp {
              dbs_print(DB_IMPLICIT, depth, "Found '\{dname}'.\n")
            }
            dcur = d.next
            continue
          }

          if df is Some(_) && allow_compat_rules {
            deplist.push(pat)
            if dbg_imp {
              dbs_print(
                DB_IMPLICIT,
                depth,
                "Using compatibility rule '\{get_rule_defn(rule)}' due to '\{dname}'.\n",
              )
            }
            dcur = d.next
            continue
          }

          if df is Some(_) {
            if dbg_imp {
              dbs_print(
                DB_IMPLICIT,
                depth,
                "Prerequisite '\{dname}' of rule '\{get_rule_defn(rule)}' does not qualify as ought to exist.\n",
              )
            }
            found_compat_rule = true
          }

          if vpaths.val is Some(_) || general_vpath.val is Some(_) {
            match vpath_search(dname) {
              Some((vname, _, _, _)) => {
                if dbg_imp {
                  dbs_print(
                    DB_IMPLICIT,
                    depth,
                    "Found prerequisite '\{dname}' as VPATH '\{vname}'.\n",
                  )
                }
                deplist.push(pat)
                dcur = d.next
                continue
              }
              None => ()
            }
          }

          // Second pass: search for an implicit rule to make this intermediate file.
          if intermed_ok != 0 {
            if dbg_imp {
              let is_exp = d.is_explicit ||
                (match df {
                  Some(df_f) => df_f.is_explicit
                  None => false
                })
              if is_exp {
                dbs_print(
                  DB_IMPLICIT,
                  depth,
                  "Looking for a rule with explicit file '\{dname}'.\n",
                )
              } else {
                dbs_print(
                  DB_IMPLICIT,
                  depth,
                  "Looking for a rule with intermediate file '\{dname}'.\n",
                )
              }
            }

            let int_file = File::new(dname)
            if pattern_search(
                int_file,
                false,
                depth,
                recursions + 1U,
                allow_compat_rules,
              ) {
              pat.pattern = Some(int_file.name)
              int_file.name = dname
              pat.file = Some(int_file)
              deplist.push(pat)
              dcur = d.next
              continue
            }

            if df is None {
              file_impossible(dname)
            }
          }

          if dbg_imp {
            if intermed_ok != 0 {
              dbs_print(
                DB_IMPLICIT,
                depth,
                "Rejecting rule '\{get_rule_defn(rule)}' due to impossible prerequisite '\{dname}'.\n",
              )
            } else {
              dbs_print(DB_IMPLICIT, depth, "Not found '\{dname}'.\n")
            }
          }
          failed = true
          break
        }

        if failed {
          break
        }
      }

      rule.in_use = false

      if !failed {
        found_rule = Some(rule)
        found_ri = ri
        found_stem_start = stem_start
        found_stemlen = stemlen
        break
      }

      ri += 1
    }

    if found_rule is Some(_) {
      break
    }
  }

  let rule = match found_rule {
    Some(r) => r
    None => {
      if found_compat_rule {
        if dbg_imp {
          dbs_print(
            DB_IMPLICIT,
            depth - 1U,
            "Searching for a compatibility rule for '\{filename}'.\n",
          )
        }
        return pattern_search(file, archive, depth - 1U, recursions, true)
      }
      if dbg_imp {
        dbs_print(
          DB_IMPLICIT,
          depth - 1U,
          "No implicit rule found for '\{filename}'.\n",
        )
      }
      return false
    }
  }

  pattern_search_install_rule(
    file,
    filename,
    pathdir,
    depth,
    recursions,
    rule,
    tryrules[found_ri],
    deplist,
    found_stem_start,
    found_stemlen,
  )
  true
}
