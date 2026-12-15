// Pattern and suffix rule database (port of rule.c / rule.h).

///|
/// Pattern (implicit) rule entry (struct rule in rule.h).
pub(all) struct Rule {
  mut next : Rule?
  targets : Array[String]
  lens : Array[Int32]
  percent_idxs : Array[Int32]
  suffixes : Array[String]
  has_slash : Array[Bool]
  mut deps : Dep?
  mut cmds : Commands?
  mut defn : String?
  num : Int32
  mut terminal : Bool
  mut in_use : Bool
}

///|
/// Pattern rule specification for install_pattern_rule (struct pspec in rule.h).
pub(all) struct Pspec {
  target : String
  dep : String
  commands : String
}

///|
/// Global rule database state (rule.c).
pub let pattern_rules : Ref[Rule?] = { val: None, }

///|
pub let last_pattern_rule : Ref[Rule?] = { val: None, }

///|
pub let num_pattern_rules : Ref[Int32] = { val: 0, }

///|
pub let max_pattern_targets : Ref[Int32] = { val: 0, }

///|
pub let max_pattern_deps : Ref[Int32] = { val: 0, }

///|
pub let max_pattern_dep_length : Ref[Int32] = { val: 0, }

///|
pub let suffix_file : Ref[File?] = { val: None, }

///|
/// Reset rule database globals (called by reset_globals).
pub fn reset_rule_globals() -> Unit {
  pattern_rules.val = None
  last_pattern_rule.val = None
  num_pattern_rules.val = 0
  max_pattern_targets.val = 0
  max_pattern_deps.val = 0
  max_pattern_dep_length.val = 0
  suffix_file.val = None
}

///|
/// C: get_rule_defn() in rule.c
pub fn get_rule_defn(r : Rule) -> String {
  match r.defn {
    Some(s) => s
    None => {
      let sb = StringBuilder()
      for k = 0; k < r.num; k = k + 1 {
        if k > 0 {
          sb.write_char(' ')
        }
        sb.write_string(r.targets[k])
      }
      sb.write_char(':')
      if r.terminal {
        sb.write_char(':')
      }
      let mut ood : Dep? = None
      let mut dep = r.deps
      while dep is Some(d) {
        if !d.ignore_mtime {
          if d.wait_here {
            sb.write_string(" .WAIT")
          }
          sb.write_char(' ')
          sb.write_string(dep_name(d))
        } else if ood is None {
          ood = Some(d)
        }
        dep = d.next
      }
      match ood {
        Some(first_ood) => {
          let mut cur : Dep? = Some(first_ood)
          let mut sep = " | "
          while cur is Some(d) {
            if d.ignore_mtime {
              sb.write_string(sep)
              if d.wait_here {
                sb.write_string(".WAIT ")
              }
              sb.write_string(dep_name(d))
              sep = " "
            }
            cur = d.next
          }
        }
        None => ()
      }
      let s = sb.to_string()
      r.defn = Some(s)
      s
    }
  }
}

///|
/// C: snap_implicit_rules() in rule.c (formerly count_implicit_rule_limits)
pub async fn snap_implicit_rules() -> Unit {
  let extra_var = lookup_variable(".EXTRA_PREREQS")
  let prereqs = expand_extra_prereqs(extra_var)
  let mut pre_deps = 0
  max_pattern_dep_length.val = 0

  let mut cur = prereqs
  while cur is Some(dep) {
    let dname = dep_name(dep)
    let mut l = dname.length()
    if second_expansion.val {
      if dep.name is None {
        match dep.file {
          Some(f) => dep.name = Some(f.name)
          None => ()
        }
      }
      dep.need_2nd_expansion = true
    }
    if dep.need_2nd_expansion {
      let mut p = str_index_char(dname, 0, '%'.to_int())
      while p >= 0 {
        l += 4
        p = str_index_char(dname, p + 1, '%'.to_int())
      }
    }
    if l > max_pattern_dep_length.val {
      max_pattern_dep_length.val = l
    }
    pre_deps += 1
    cur = dep.next
  }

  num_pattern_rules.val = 0
  max_pattern_targets.val = 0
  max_pattern_deps.val = 0

  let mut rcur = pattern_rules.val
  while rcur is Some(rule) {
    let mut ndeps = pre_deps
    let mut lastdep : Dep? = None
    num_pattern_rules.val += 1
    if rule.num > max_pattern_targets.val {
      max_pattern_targets.val = rule.num
    }
    let mut dcur = rule.deps
    while dcur is Some(dep) {
      let dname = dep_name(dep)
      let len = dname.length()
      let slash = str_rindex_char(dname, '/'.to_int())
      let pct_after_slash = if slash >= 0 {
        str_index_char(dname, slash, '%'.to_int())
      } else {
        -1
      }
      ndeps += 1
      if len > max_pattern_dep_length.val {
        max_pattern_dep_length.val = len
      }
      if dep.next is None {
        lastdep = Some(dep)
      }
      if pct_after_slash >= 0 {
        let dir_end = if slash == 0 { 1 } else { slash }
        let dir_str = str_slice(dname, 0, dir_end)
        // In implicit rule deps, `changed` means nonexistent subdirectory.
        dep.changed = !dir_file_exists_p(dir_str, "")
      } else {
        dep.changed = false
      }
      dcur = dep.next
    }
    if prereqs is Some(_) {
      match lastdep {
        Some(ld) => ld.next = copy_dep_chain(prereqs)
        None => rule.deps = copy_dep_chain(prereqs)
      }
    }
    if ndeps > max_pattern_deps.val {
      max_pattern_deps.val = ndeps
    }
    rcur = rule.next
  }
}

///|
/// Alias for snap_implicit_rules() (legacy name count_implicit_rule_limits).
pub async fn count_implicit_rule_limits() -> Unit {
  snap_implicit_rules()
}

///|
/// C: freerule() in rule.c
/// Remove `rule` from the pattern_rules chain (`lastrule` is its predecessor, if any).
pub fn freerule(rule : Rule, lastrule : Rule?) -> Unit {
  let next = rule.next
  match pattern_rules.val {
    Some(head) =>
      if physical_equal(head, rule) {
        if lastrule is Some(_) {
          abort("freerule: lastrule non-null for head")
        }
        pattern_rules.val = next
      } else {
        match lastrule {
          Some(lr) => lr.next = next
          None => ()
        }
      }
    None => ()
  }
  match last_pattern_rule.val {
    Some(last) =>
      if physical_equal(last, rule) {
        last_pattern_rule.val = lastrule
      }
    None => ()
  }
}

///|
/// C: new_pattern_rule() in rule.c
/// Install `rule` at the end of `pattern_rules`.
/// Replaces duplicate if `override_existing` is true, else discards `rule` and returns false.
pub fn new_pattern_rule(rule : Rule, override_existing : Bool) -> Bool {
  rule.in_use = false
  rule.terminal = false
  rule.next = None

  let mut lastrule : Rule? = None
  let mut rcur = pattern_rules.val
  let mut matched = false

  while rcur is Some(r) {
    let mut found_dup = false
    for i = 0; i < rule.num; i = i + 1 {
      let mut all_matched = true
      for j = 0; j < r.num; j = j + 1 {
        if rule.targets[i] != r.targets[j] {
          all_matched = false
          break
        }
      }
      if all_matched {
        let mut d = rule.deps
        let mut d2 = r.deps
        while d is Some(n1) && d2 is Some(n2) {
          if dep_name(n1) != dep_name(n2) {
            break
          }
          d = n1.next
          d2 = n2.next
        }
        if d is None && d2 is None {
          if override_existing {
            freerule(r, lastrule)
            match pattern_rules.val {
              None => pattern_rules.val = Some(rule)
              Some(_) =>
                match last_pattern_rule.val {
                  Some(last) => last.next = Some(rule)
                  None => pattern_rules.val = Some(rule)
                }
            }
            last_pattern_rule.val = Some(rule)
            matched = true
            found_dup = true
            break
          } else {
            return false
          }
        }
      }
    }
    if found_dup {
      break
    }
    lastrule = Some(r)
    rcur = r.next
  }

  if !matched {
    match pattern_rules.val {
      None => pattern_rules.val = Some(rule)
      Some(_) =>
        match last_pattern_rule.val {
          Some(last) => last.next = Some(rule)
          None => pattern_rules.val = Some(rule)
        }
    }
    last_pattern_rule.val = Some(rule)
  }
  true
}

///|
/// C: create_pattern_rule() in rule.c
pub fn create_pattern_rule(
  targets : Array[String],
  target_percents : Array[Int32],
  terminal : Bool,
  deps : Dep?,
  commands : Commands?,
  override_existing : Bool,
) -> Unit {
  let n = targets.length()
  let lens : Array[Int32] = Array(capacity=n)
  let suffixes : Array[String] = Array(capacity=n)
  let has_slash : Array[Bool] = Array(capacity=n)
  for i = 0; i < n; i = i + 1 {
    let t = targets[i]
    let pct = target_percents[i]
    lens.push(t.length())
    suffixes.push(str_slice(t, pct + 1, t.length()))
    has_slash.push(str_index_char(t, 0, '/'.to_int()) >= 0)
  }
  let r : Rule = {
    next: None,
    targets,
    lens,
    percent_idxs: target_percents,
    suffixes,
    has_slash,
    deps,
    cmds: commands,
    defn: None,
    num: n,
    terminal: false,
    in_use: false,
  }
  if new_pattern_rule(r, override_existing) {
    r.terminal = terminal
  }
}

///|
/// C: install_pattern_rule() in rule.c
pub async fn install_pattern_rule(p : Pspec, terminal : Bool) -> Unit {
  let (unq_target, pct) = find_percent(p.target)
  let (deps, _) = parse_file_seq_deps(p.dep, 0, MAP_NUL, None, PARSEFS_NONE)
  let r : Rule = {
    next: None,
    targets: [unq_target],
    lens: [unq_target.length()],
    percent_idxs: [pct],
    suffixes: [str_slice(unq_target, pct + 1, unq_target.length())],
    has_slash: [str_index_char(unq_target, 0, '/'.to_int()) >= 0],
    deps,
    cmds: None,
    defn: None,
    num: 1,
    terminal: false,
    in_use: false,
  }
  if new_pattern_rule(r, false) {
    r.terminal = terminal
    r.cmds = Some(
      Commands::new(
        Floc::new(None, 0UL),
        p.commands,
        recipe_prefix=RECIPEPREFIX_DEFAULT,
      ),
    )
  }
}

///|
/// C: convert_suffix_rule() in rule.c
fn convert_suffix_rule(
  target : String?,
  source : String?,
  cmds : Commands?,
) -> Unit {
  let (tname, tpct) = match target {
    None => ("(%.o)", 1)
    Some(t) => ("%" + t, 0)
  }
  let deps : Dep? = match source {
    None => None
    Some(s) => Some(Dep::new(name="%" + s))
  }
  create_pattern_rule([tname], [tpct], false, deps, cmds, false)
}

///|
/// C: convert_to_pattern() in rule.c
/// Convert old-style suffix rules from .SUFFIXES into pattern rules.
pub async fn convert_to_pattern() -> Unit {
  let sfx_file = match suffix_file.val {
    Some(sf) => sf
    None => return
  }
  let mut d = sfx_file.deps
  while d is Some(dep1) {
    let s1 = dep_name(dep1)
    // Rule with just the suffix, no deps/cmds: disqualifies match-anything rules.
    convert_suffix_rule(Some(s1), None, None)

    match dep1.file {
      Some(df) =>
        if df.cmds is Some(_) {
          convert_suffix_rule(Some(""), Some(s1), df.cmds)
        }
      None => ()
    }

    match lookup_file(s1) {
      Some(f) =>
        match f.cmds {
          Some(fc) =>
            if f.deps is None {
              f.suffix = true
            } else if !posix_pedantic.val {
              error(
                Some(fc.fileinfo),
                "warning: ignoring prerequisites on suffix rule definition",
              )
              f.suffix = true
            }
          None => ()
        }
      None => ()
    }

    // Two-suffix rules: .X.Y -> %.Y: %.X (and .X.a -> (%.o): %.X plus %.a: %.X).
    let mut d2 = sfx_file.deps
    while d2 is Some(dep2) {
      let s2 = dep_name(dep2)
      if s1 == s2 {
        d2 = dep2.next
        continue
      }
      let rulename = s1 + s2
      match lookup_file(rulename) {
        Some(f) =>
          match f.cmds {
            Some(fc) => {
              if f.deps is Some(_) {
                if posix_pedantic.val {
                  d2 = dep2.next
                  continue
                }
                error(
                  Some(fc.fileinfo),
                  "warning: ignoring prerequisites on suffix rule definition",
                )
              }
              f.suffix = true
              if s2 == ".a" {
                convert_suffix_rule(None, Some(s1), f.cmds)
              }
              convert_suffix_rule(Some(s2), Some(s1), f.cmds)
            }
            None => ()
          }
        None => ()
      }
      d2 = dep2.next
    }
    d = dep1.next
  }
}

///|
/// Format pattern rules database matching print_rule_data_base() in rule.c.
pub fn format_rule_data_base() -> String {
  let sb = StringBuilder()
  sb.write_string("\n# Implicit Rules\n")
  let mut rules = 0
  let mut terminal = 0
  let mut cur = pattern_rules.val
  while cur is Some(r) {
    rules += 1
    sb.write_char('\n')
    sb.write_string(get_rule_defn(r))
    sb.write_char('\n')
    match r.cmds {
      Some(c) => sb.write_string(format_commands(c))
      None => ()
    }
    if r.terminal {
      terminal += 1
    }
    cur = r.next
  }
  if rules == 0 {
    sb.write_string("\n# No implicit rules.\n")
  } else {
    let pct10 = (terminal.to_double() / rules.to_double() * 1000.0 + 0.5).to_int()
    let whole = pct10 / 10
    let frac = pct10 % 10
    sb.write_string(
      "\n# \{rules} implicit rules, \{terminal} (\{whole}.\{frac}%) terminal.",
    )
  }
  sb.to_string()
}

///|
/// C: print_rule_data_base() in rule.c
pub async fn print_rule_data_base() -> Unit {
  outputs(false, format_rule_data_base())
}
