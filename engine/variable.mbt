// Variable database, scopes, origins, flavors, and target/pattern-specific variables
// (port of variable.c / variable.h).

///|
pub const EXP_COUNT_MAX : Int32 = 32767 // (1 << 15) - 1

///|
pub const MAKELEVEL_NAME : String = "MAKELEVEL"

///|
pub const MAKEFLAGS_NAME : String = "MAKEFLAGS"

///|
pub const GNUMAKEFLAGS_NAME : String = "GNUMAKEFLAGS"

///|
pub const RECIPEPREFIX_NAME : String = ".RECIPEPREFIX"

///|
pub const WARNINGS_NAME : String = ".WARNINGS"

///|
pub const MAKE_VERSION_STRING : String = "4.4.90"

///|
pub const MAKE_HOST_STRING : String = "moonbit"

///|
/// Variable origin (enum variable_origin in variable.h).
/// Increasing rank signifies less-overridable definitions.
#derive(Eq, Debug)
pub(all) enum VariableOrigin {
  ODefault
  OEnv
  OFile
  OEnvOverride
  OCommand
  OOverride
  OAutomatic
  OInvalid
}

///|
pub fn origin_rank(o : VariableOrigin) -> Int32 {
  match o {
    ODefault => 0
    OEnv => 1
    OFile => 2
    OEnvOverride => 3
    OCommand => 4
    OOverride => 5
    OAutomatic => 6
    OInvalid => 7
  }
}

///|
/// Variable assignment flavor (enum variable_flavor in variable.h).
#derive(Eq, Debug)
pub(all) enum VariableFlavor {
  FBogus
  FSimple // := or ::=
  FRecursive // =
  FExpand // :::=
  FAppend // +=
  FShell // !=
  FAppendValue // append unexpanded value
}

///|
/// Variable export control (enum variable_export in variable.h).
#derive(Eq, Debug)
pub(all) enum VariableExport {
  VDefault
  VExport
  VNoExport
  VIfSet
}

///|
/// Variable scope (enum variable_scope in variable.h).
#derive(Eq, Debug)
pub(all) enum VariableScope {
  SGlobal
  STarget
  SPattern
}

///|
/// Single variable definition (struct variable in variable.h).
pub(all) struct Variable {
  mut name : String
  mut value : String
  mut fileinfo : Floc?
  mut recursive : Bool
  mut append : Bool
  mut conditional : Bool
  mut per_target : Bool
  mut special : Bool
  mut exportable : Bool
  mut expanding : Bool
  mut private_var : Bool
  mut exp_count : Int32
  mut flavor : VariableFlavor
  mut origin : VariableOrigin
  mut export_mode : VariableExport
}

///|
pub fn Variable::new(name : String, value : String) -> Variable {
  {
    name,
    value,
    fileinfo: None,
    recursive: false,
    append: false,
    conditional: false,
    per_target: false,
    special: false,
    exportable: false,
    expanding: false,
    private_var: false,
    exp_count: 0,
    flavor: FBogus,
    origin: ODefault,
    export_mode: VDefault,
  }
}

///|
/// Hash table of variables (struct variable_set in variable.h).
pub struct VariableSet {
  table : Map[String, Variable]
}

///|
pub fn VariableSet::new() -> VariableSet {
  { table: Map([]), }
}

///|
/// Linked list of variable sets (struct variable_set_list in variable.h).
pub struct VariableSetList {
  mut next : VariableSetList?
  mut set : VariableSet
  mut next_is_parent : Bool
}

///|
/// Pattern-specific variable entry (struct pattern_var in variable.h).
pub struct PatternVar {
  mut next : PatternVar?
  target : String
  prefix_len : Int32
  suffix : String
  len : Int32
  variable : Variable
}

///|
/// Target variable container (subset of struct file used by variable.c / expand.c).
/// WP2's `File` embeds or delegates to `TargetVars`.
pub(all) struct TargetVars {
  mut name : String
  mut variables : VariableSetList?
  mut pat_variables : VariableSetList?
  mut pat_searched : Bool
  mut parent : TargetVars?
  mut double_colon : TargetVars?
  mut cmds_fileinfo : Floc?
}

///|
pub fn TargetVars::new(name : String) -> TargetVars {
  {
    name,
    variables: None,
    pat_variables: None,
    pat_searched: false,
    parent: None,
    double_colon: None,
    cmds_fileinfo: None,
  }
}

///|
/// Global variable state (variable.c).
pub let env_recursion : Ref[UInt64] = { val: 0UL, }

///|
let variable_changenum : Ref[UInt64] = { val: 0UL, }

///|
let last_variables_changenum : Ref[UInt64] = { val: 0UL, }

///|
let pattern_vars : Ref[PatternVar?] = { val: None, }

///|
let global_variable_set : Ref[VariableSet] = { val: VariableSet::new(), }

///|
let global_setlist : Ref[VariableSetList] = {
  val: { next: None, set: global_variable_set.val, next_is_parent: false, },
}

///|
pub let current_variable_set_list : Ref[VariableSetList] = {
  val: global_setlist.val,
}

///|
pub let default_goal_var : Ref[Variable?] = { val: None, }

///|
/// Holds original SHELL from the environment (shell_var in main.c / variable.c).
pub let shell_var_value : Ref[String?] = { val: None, }

///|
/// Hook for reset_makeflags() (wired by main.mbt in WP2).
pub let reset_makeflags_hook : Ref[(async (VariableOrigin) -> Unit)?] = {
  val: None,
}

///|
/// Physical identity check for VariableSet / VariableSetList.
fn is_global_variable_set(set : VariableSet) -> Bool {
  physical_equal(set, global_variable_set.val)
}

///|
fn is_global_setlist(sl : VariableSetList) -> Bool {
  physical_equal(sl, global_setlist.val)
}

///|
/// Check if a variable name is valid for export (C identifier: [A-Za-z_][A-Za-z0-9_]*).
fn is_exportable_name(name : String) -> Bool {
  let len = name.length()
  if len == 0 {
    return false
  }
  let c0 = name[0].to_int()
  if c0 != '_'.to_int() && !is_alpha(c0) {
    return false
  }
  for i = 1; i < len; i = i + 1 {
    let c = name[i].to_int()
    if c != '_'.to_int() && !is_alnum(c) {
      return false
    }
  }
  true
}

///|
/// C: check_valid_name() in variable.c
async fn check_valid_name(flocp : Floc?, name : String) -> Unit {
  if !warn_check(WtInvalidVar) {
    return
  }
  let len = name.length()
  let mut has_space = false
  for i = 0; i < len; i = i + 1 {
    if is_space(name[i].to_int()) {
      has_space = true
      break
    }
  }
  if has_space {
    emit_warning(WtInvalidVar, flocp, "invalid variable name '\{name}'")
  }
}

///|
/// C: check_variable_reference() in variable.c
async fn check_variable_reference(name : String) -> Unit {
  if !warn_check(WtInvalidRef) {
    return
  }
  let len = name.length()
  let mut has_space = false
  for i = 0; i < len; i = i + 1 {
    if is_space(name[i].to_int()) {
      has_space = true
      break
    }
  }
  if has_space {
    emit_warning(
      WtInvalidRef,
      expanding_var.val.val,
      "invalid variable reference '\{name}'",
    )
  }
}

///|
/// Pointer to the last PatternVar for each pattern length 0..255 (C: last_pattern_vars[256]).
let last_pattern_vars : FixedArray[PatternVar?] = FixedArray::make(256, None)

///|
/// C: create_pattern_var() in variable.c
/// `target` is the pattern (e.g. "%.o"), `percent_idx` is the index of '%' in `target`.
/// Inserts in shortest-pattern-first order (same-length patterns in definition order) in O(1) amortized.
pub fn create_pattern_var(target : String, percent_idx : Int32) -> PatternVar {
  let len = target.length()
  let suffix = str_slice(target, percent_idx + 1, len)
  let p : PatternVar = {
    next: None,
    target,
    prefix_len: percent_idx,
    suffix,
    len,
    variable: Variable::new("", ""),
  }
  match pattern_vars.val {
    None => pattern_vars.val = Some(p)
    Some(head) =>
      if len < 256 && last_pattern_vars[len] is Some(last_same) {
        p.next = last_same.next
        last_same.next = Some(p)
      } else if head.len > len {
        p.next = Some(head)
        pattern_vars.val = Some(p)
      } else {
        // Walk from the closest shorter cached pack if available, else from head.
        let mut cur = head
        if len < 256 {
          for k = len - 1; k >= 1; k = k - 1 {
            match last_pattern_vars[k] {
              Some(prev_last) => {
                cur = prev_last
                break
              }
              None => ()
            }
          }
        }
        while true {
          match cur.next {
            None => {
              cur.next = Some(p)
              break
            }
            Some(nxt) =>
              if nxt.len > len {
                p.next = Some(nxt)
                cur.next = Some(p)
                break
              } else {
                cur = nxt
              }
          }
        }
      }
  }
  if len < 256 {
    last_pattern_vars[len] = Some(p)
  }
  p
}

///|
/// C: lookup_pattern_var() in variable.c
fn lookup_pattern_var(start : PatternVar?, target : String) -> PatternVar? {
  let targlen = target.length()
  let mut cur = match start {
    Some(s) => s.next
    None => pattern_vars.val
  }
  while cur is Some(p) {
    if p.len <= targlen {
      let stem_start = p.prefix_len
      let stem_len = targlen - p.len + 1
      let suffix_start = stem_start + stem_len
      let mut ok = true
      // Compare prefix.
      for i = 0; i < stem_start; i = i + 1 {
        if p.target[i] != target[i] {
          ok = false
          break
        }
      }
      // Compare suffix.
      if ok {
        let sfxlen = p.suffix.length()
        if targlen - suffix_start != sfxlen {
          ok = false
        } else {
          for i = 0; i < sfxlen; i = i + 1 {
            if p.suffix[i] != target[suffix_start + i] {
              ok = false
              break
            }
          }
        }
      }
      if ok {
        return Some(p)
      }
    }
    cur = p.next
  }
  None
}

///|
/// C: define_variable_in_set() in variable.c
pub async fn define_variable_in_set(
  name : String,
  value : String,
  origin : VariableOrigin,
  recursive : Bool,
  set : VariableSet?,
  flocp : Floc?,
) -> Variable {
  check_valid_name(flocp, name)
  let target_set = match set {
    Some(s) => s
    None => global_variable_set.val
  }
  let effective_origin = if env_overrides.val && origin == OEnv {
    OEnvOverride
  } else {
    origin
  }
  match target_set.table.get(name) {
    Some(v) => {
      if env_overrides.val && v.origin == OEnv {
        v.origin = OEnvOverride
      }
      if origin_rank(effective_origin) >= origin_rank(v.origin) {
        v.value = value
        v.fileinfo = match flocp {
          Some(fl) => Some(fl.copy())
          None => None
        }
        v.origin = effective_origin
        v.recursive = recursive
      }
      v
    }
    None => {
      let v = Variable::new(name, value)
      v.fileinfo = match flocp {
        Some(fl) => Some(fl.copy())
        None => None
      }
      v.origin = effective_origin
      v.recursive = recursive
      v.export_mode = VDefault
      v.exportable = is_exportable_name(name)
      target_set.table[name] = v
      if is_global_variable_set(target_set) {
        variable_changenum.val += 1UL
      }
      v
    }
  }
}

///|
/// C: define_variable() macro in variable.h
pub async fn define_variable(
  name : String,
  value : String,
  origin : VariableOrigin,
  recursive : Bool,
) -> Variable {
  define_variable_in_set(
    name,
    value,
    origin,
    recursive,
    Some(current_variable_set_list.val.set),
    None,
  )
}

///|
/// C: define_variable_loc() macro in variable.h
pub async fn define_variable_loc(
  name : String,
  value : String,
  origin : VariableOrigin,
  recursive : Bool,
  flocp : Floc?,
) -> Variable {
  define_variable_in_set(
    name,
    value,
    origin,
    recursive,
    Some(current_variable_set_list.val.set),
    flocp,
  )
}

///|
/// C: define_variable_global() macro in variable.h
pub async fn define_variable_global(
  name : String,
  value : String,
  origin : VariableOrigin,
  recursive : Bool,
  flocp : Floc?,
) -> Variable {
  define_variable_in_set(name, value, origin, recursive, None, flocp)
}

///|
/// C: undefine_variable_in_set() in variable.c
pub async fn undefine_variable_in_set(
  flocp : Floc?,
  name : String,
  origin : VariableOrigin,
  set : VariableSet?,
) -> Unit {
  check_valid_name(flocp, name)
  let target_set = match set {
    Some(s) => s
    None => global_variable_set.val
  }
  let effective_origin = if env_overrides.val && origin == OEnv {
    OEnvOverride
  } else {
    origin
  }
  match target_set.table.get(name) {
    Some(v) => {
      if env_overrides.val && v.origin == OEnv {
        v.origin = OEnvOverride
      }
      if origin_rank(effective_origin) >= origin_rank(v.origin) {
        target_set.table.remove(name)
        if is_global_variable_set(target_set) {
          variable_changenum.val += 1UL
        }
      }
    }
    None => ()
  }
}

///|
/// C: undefine_variable_global() macro in variable.h
pub async fn undefine_variable_global(
  flocp : Floc?,
  name : String,
  origin : VariableOrigin,
) -> Unit {
  undefine_variable_in_set(flocp, name, origin, None)
}

///|
/// C: lookup_special_var() in variable.c
fn lookup_special_var(v : Variable) -> Variable {
  if variable_changenum.val != last_variables_changenum.val &&
    v.name == ".VARIABLES" {
    let sb = StringBuilder()
    let mut first = true
    for k, _ in global_variable_set.val.table {
      if !first {
        sb.write_char(' ')
      }
      sb.write_string(k)
      first = false
    }
    v.value = sb.to_string()
    last_variables_changenum.val = variable_changenum.val
  }
  v
}

///|
fn string_has_space(name : String) -> Bool {
  let len = name.length()
  for i = 0; i < len; i = i + 1 {
    if is_space(name[i].to_int()) {
      return true
    }
  }
  false
}

///|
/// Synchronous lookup_variable fast path (returns Err(()) only if WtInvalidRef warning would fire).
pub fn lookup_variable_sync(name : String) -> Result[Variable?, Unit] {
  if warn_check(WtInvalidRef) && string_has_space(name) {
    return Err(())
  }
  let mut cur : VariableSetList? = Some(current_variable_set_list.val)
  let mut is_parent = false
  while cur is Some(sl) {
    match sl.set.table.get(name) {
      Some(v) =>
        if !is_parent || !v.private_var {
          return Ok(Some(if v.special { lookup_special_var(v) } else { v }))
        }
      None => ()
    }
    is_parent = is_parent || sl.next_is_parent
    cur = sl.next
  }
  Ok(None)
}

///|
/// Synchronous fast path for defining a local automatic variable (e.g. $(0), $(1) in $(call),
/// or loop var in $(foreach)/$(let)) inside a freshly pushed local VariableSet.
pub fn define_local_auto_variable_sync(
  name : String,
  value : String,
) -> Variable {
  let set = current_variable_set_list.val.set
  match set.table.get(name) {
    Some(v) => {
      v.value = value
      v.origin = OAutomatic
      v.recursive = false
      v.append = false
      v.private_var = false
      v
    }
    None => {
      let v = Variable::new(name, value)
      v.origin = OAutomatic
      set.table[name] = v
      v
    }
  }
}

///|
/// C: lookup_variable() in variable.c
pub async fn lookup_variable(name : String) -> Variable? {
  check_variable_reference(name)
  let mut cur : VariableSetList? = Some(current_variable_set_list.val)
  let mut is_parent = false
  while cur is Some(sl) {
    match sl.set.table.get(name) {
      Some(v) =>
        if !is_parent || !v.private_var {
          return Some(if v.special { lookup_special_var(v) } else { v })
        }
      None => ()
    }
    is_parent = is_parent || sl.next_is_parent
    cur = sl.next
  }
  None
}

///|
/// C: lookup_variable_in_set() in variable.c
pub async fn lookup_variable_in_set(
  name : String,
  set : VariableSet,
) -> Variable? {
  check_variable_reference(name)
  set.table.get(name)
}

///|
/// C: install_file_context() in variable.c
pub fn install_file_context(
  file : TargetVars,
  save_floc : Bool,
) -> (VariableSetList, Floc?) {
  let oldlist = current_variable_set_list.val
  match file.variables {
    Some(vsl) => current_variable_set_list.val = vsl
    None => ()
  }
  let oldfloc = reading_file.val
  if save_floc {
    reading_file.val = file.cmds_fileinfo
  }
  (oldlist, oldfloc)
}

///|
/// C: restore_file_context() in variable.c
pub fn restore_file_context(
  oldlist : VariableSetList,
  oldfloc : Floc?,
  restore_floc : Bool,
) -> Unit {
  current_variable_set_list.val = oldlist
  if restore_floc {
    reading_file.val = oldfloc
  }
}

///|
/// C: lookup_variable_for_file() in variable.c
pub async fn lookup_variable_for_file(
  name : String,
  file : TargetVars?,
) -> Variable? {
  match file {
    None => lookup_variable(name)
    Some(f) => {
      let (savev, _) = install_file_context(f, false)
      defer restore_file_context(savev, None, false)
      lookup_variable(name)
    }
  }
}

///|
/// C: create_new_variable_set() in variable.c
pub fn create_new_variable_set() -> VariableSetList {
  {
    next: Some(current_variable_set_list.val),
    set: VariableSet::new(),
    next_is_parent: false,
  }
}

///|
/// C: push_new_variable_scope() in variable.c
pub fn push_new_variable_scope() -> VariableSetList {
  let new_sl = create_new_variable_set()
  current_variable_set_list.val = new_sl
  if is_global_setlist(new_sl.next.unwrap()) {
    // Keep global_setlist at head of global chain by swapping sets.
    let new_set = new_sl.set
    new_sl.set = global_setlist.val.set
    global_setlist.val.set = new_set
    new_sl.next = global_setlist.val.next
    global_setlist.val.next = Some(new_sl)
    current_variable_set_list.val = global_setlist.val
  }
  current_variable_set_list.val
}

///|
/// C: pop_variable_scope() in variable.c
pub fn pop_variable_scope() -> Unit {
  if !is_global_setlist(current_variable_set_list.val) {
    match current_variable_set_list.val.next {
      Some(nxt) => current_variable_set_list.val = nxt
      None => ()
    }
  } else {
    match global_setlist.val.next {
      Some(sl) => {
        global_setlist.val.set = sl.set
        global_setlist.val.next = sl.next
        global_setlist.val.next_is_parent = sl.next_is_parent
      }
      None => ()
    }
  }
}

///|
/// C: initialize_file_variables() in variable.c (iterative to support arbitrary
/// parent chain depths without overflowing constrained wasm stacks).
pub async fn initialize_file_variables(
  file : TargetVars,
  reading : Bool,
) -> Unit {
  let chain : Array[(TargetVars, VariableSetList, Bool)] = []
  let mut cur : TargetVars? = Some(file)
  while cur is Some(f) {
    let l = match f.variables {
      Some(existing) => existing
      None => {
        let created : VariableSetList = {
          next: None,
          set: VariableSet::new(),
          next_is_parent: false,
        }
        f.variables = Some(created)
        created
      }
    }
    match f.double_colon {
      Some(dc) if !physical_equal(dc, f) => {
        chain.push((f, l, true))
        cur = Some(dc)
        continue
      }
      _ => ()
    }
    chain.push((f, l, false))
    cur = f.parent
  }
  let mut idx = chain.length() - 1
  while idx >= 0 {
    let (f, l, is_dc_delegate) = chain[idx]
    idx -= 1
    if is_dc_delegate {
      match f.double_colon {
        Some(dc) => {
          l.next = dc.variables
          l.next_is_parent = false
        }
        None => ()
      }
      continue
    }
    match f.parent {
      None => l.next = Some(global_setlist.val)
      Some(par) => l.next = par.variables
    }
    l.next_is_parent = true
    if !reading && !f.pat_searched {
      let mut p = lookup_pattern_var(None, f.name)
      if p is Some(_) {
        let saved_global = current_variable_set_list.val
        let pat_sl = create_new_variable_set()
        f.pat_variables = Some(pat_sl)
        current_variable_set_list.val = pat_sl
        defer {
          current_variable_set_list.val = saved_global
        }
        while p is Some(pv) {
          let v = if pv.variable.flavor == FSimple {
            let def = define_variable_loc(
              pv.variable.name,
              pv.variable.value,
              pv.variable.origin,
              false,
              pv.variable.fileinfo,
            )
            def.flavor = FSimple
            def
          } else {
            do_variable_definition(
              pv.variable.fileinfo,
              pv.variable.name,
              pv.variable.value,
              pv.variable.origin,
              pv.variable.flavor,
              pv.variable.conditional,
              SPattern,
            )
          }
          v.per_target = pv.variable.per_target
          v.export_mode = pv.variable.export_mode
          v.private_var = pv.variable.private_var
          p = lookup_pattern_var(Some(pv), f.name)
        }
      }
      f.pat_searched = true
    }
    match f.pat_variables {
      Some(pv) => {
        pv.next = l.next
        pv.next_is_parent = l.next_is_parent
        l.next = Some(pv)
        l.next_is_parent = false
      }
      None => ()
    }
  }
}

///|
/// C: merge_variable_sets() in variable.c
fn merge_variable_sets(to_set : VariableSet, from_set : VariableSet) -> Unit {
  let inc = if is_global_variable_set(to_set) { 1UL } else { 0UL }
  for k, v in from_set.table {
    if !to_set.table.contains(k) {
      to_set.table[k] = v
      variable_changenum.val += inc
    }
  }
}

///|
/// C: merge_variable_set_lists() in variable.c
pub fn merge_variable_set_lists(
  setlist0 : Ref[VariableSetList?],
  setlist1 : VariableSetList?,
) -> Unit {
  let mut sl1 = match setlist1 {
    None => return
    Some(s) => if is_global_setlist(s) { return } else { s }
  }
  let mut last0 : VariableSetList? = None
  match setlist0.val {
    Some(head0) => {
      // Make sure sl1 is not already in setlist0.
      let mut check : VariableSetList? = Some(head0)
      while check is Some(c) && !is_global_setlist(c) {
        if physical_equal(c, sl1) {
          return
        }
        check = c.next
      }
      let mut to_cur : VariableSetList? = Some(head0)
      let mut from_cur : VariableSetList? = Some(sl1)
      while from_cur is Some(fc) &&
            !is_global_setlist(fc) &&
            to_cur is Some(tc) &&
            !is_global_setlist(tc) {
        merge_variable_sets(tc.set, fc.set)
        last0 = Some(tc)
        to_cur = tc.next
        from_cur = fc.next
      }
      match from_cur {
        Some(rem) => sl1 = rem
        None => return
      }
    }
    None => ()
  }
  if !is_global_setlist(sl1) {
    match last0 {
      None => setlist0.val = Some(sl1)
      Some(l0) => l0.next = Some(sl1)
    }
  }
}

///|
/// Initialize the 4 special variables (MAKEFLAGS, .VARIABLES, .RECIPEPREFIX, .WARNINGS).
pub async fn init_special_variables() -> Unit {
  define_variable(MAKEFLAGS_NAME, "", ODefault, false).special = true
  define_variable(".VARIABLES", "", ODefault, false).special = true
  define_variable(RECIPEPREFIX_NAME, "", ODefault, false).special = true
  define_variable(WARNINGS_NAME, "", ODefault, false).special = true
}

///|
/// C: define_automatic_variables() in variable.c
pub async fn define_automatic_variables() -> Unit {
  let _ = define_variable(MAKELEVEL_NAME, "\{makelevel.val}", OEnv, false)
  let _ = define_variable("MAKE_VERSION", MAKE_VERSION_STRING, ODefault, false)
  let _ = define_variable("MAKE_HOST", MAKE_HOST_STRING, ODefault, false)
  let v_shell = define_variable("SHELL", default_shell.val, ODefault, false)
  // Don't let SHELL come from the environment on POSIX.
  if v_shell.value.length() == 0 ||
    v_shell.origin == OEnv ||
    v_shell.origin == OEnvOverride {
    v_shell.origin = OFile
    v_shell.value = default_shell.val
  }
  let v_mf = define_variable("MAKEFILES", "", ODefault, false)
  v_mf.export_mode = VIfSet
  // Define magic D and F automatic variables.
  let _ = define_variable("@D", "$(patsubst %/,%,$(dir $@))", OAutomatic, true)
  let _ = define_variable("%D", "$(patsubst %/,%,$(dir $%))", OAutomatic, true)
  let _ = define_variable("*D", "$(patsubst %/,%,$(dir $*))", OAutomatic, true)
  let _ = define_variable("<D", "$(patsubst %/,%,$(dir $<))", OAutomatic, true)
  let _ = define_variable("?D", "$(patsubst %/,%,$(dir $?))", OAutomatic, true)
  let _ = define_variable("^D", "$(patsubst %/,%,$(dir $^))", OAutomatic, true)
  let _ = define_variable("+D", "$(patsubst %/,%,$(dir $+))", OAutomatic, true)
  let _ = define_variable("@F", "$(notdir $@)", OAutomatic, true)
  let _ = define_variable("%F", "$(notdir $%)", OAutomatic, true)
  let _ = define_variable("*F", "$(notdir $*)", OAutomatic, true)
  let _ = define_variable("<F", "$(notdir $<)", OAutomatic, true)
  let _ = define_variable("?F", "$(notdir $?)", OAutomatic, true)
  let _ = define_variable("^F", "$(notdir $^)", OAutomatic, true)
  let _ = define_variable("+F", "$(notdir $+)", OAutomatic, true)
}

///|
/// C: should_export() in variable.c
fn should_export(v : Variable) -> Bool {
  match v.export_mode {
    VExport => true
    VNoExport => false
    VIfSet => v.origin != ODefault
    VDefault => {
      if v.origin == ODefault || v.origin == OAutomatic {
        return false
      }
      if !v.exportable {
        return false
      }
      if !export_all_variables.val &&
        v.origin != OCommand &&
        v.origin != OEnv &&
        v.origin != OEnvOverride {
        return false
      }
      true
    }
  }
}

///|
/// C: target_environment() in variable.c
/// Returns a Map[String, String] of environment variables for a child process or $(shell).
pub async fn target_environment(
  file : TargetVars?,
  _recursive : Bool,
) -> Map[String, String] {
  if file is None {
    env_recursion.val += 1UL
  }
  defer (if file is None { env_recursion.val -= 1UL })
  let res : Map[String, String] = Map([])
  let set_list = match file {
    Some(f) =>
      match f.variables {
        Some(vsl) => vsl
        None => current_variable_set_list.val
      }
    None => current_variable_set_list.val
  }
  let collected : Map[String, Variable] = Map([])
  let export_status : Map[String, VariableExport] = Map([])
  let mut s : VariableSetList? = Some(set_list)
  let mut islocal = true
  while s is Some(sl) {
    let isglobal = is_global_variable_set(sl.set)
    for name, v in sl.set.table {
      if !islocal && v.private_var {
        continue
      }
      match collected.get(name) {
        None =>
          if !isglobal || should_export(v) {
            collected[name] = v
            export_status[name] = v.export_mode
          }
        Some(_) =>
          if export_status.get(name) == Some(VDefault) {
            export_status[name] = v.export_mode
          }
      }
    }
    islocal = false
    s = sl.next
  }
  let mut added_shell = shell_var_value.val is None
  let mut found_makelevel = false
  for name, v in collected {
    let resolved_exp = match export_status.get(name) {
      Some(e) => e
      None => v.export_mode
    }
    let orig_exp = v.export_mode
    v.export_mode = resolved_exp
    let do_exp = should_export(v)
    v.export_mode = orig_exp
    if !do_exp {
      continue
    }
    let mut value = v.value
    if v.recursive &&
      ((v.origin != OEnv && v.origin != OEnvOverride) || name == MAKEFLAGS_NAME) {
      value = recursively_expand_for_file(v, file)
    }
    if !added_shell && name == "SHELL" {
      added_shell = true
      res[name] = value
      continue
    }
    if !found_makelevel && name == MAKELEVEL_NAME {
      found_makelevel = true
      res[name] = "\{makelevel.val + 1U}"
      continue
    }
    res[name] = value
  }
  if !added_shell {
    match shell_var_value.val {
      Some(sv) => res["SHELL"] = sv
      None => ()
    }
  }
  if !found_makelevel {
    res[MAKELEVEL_NAME] = "\{makelevel.val + 1U}"
  }
  res
}

///|
/// C: set_special_var() in variable.c
async fn set_special_var(v : Variable, origin : VariableOrigin) -> Variable {
  if v.name == MAKEFLAGS_NAME {
    match reset_makeflags_hook.val {
      Some(f) => f(origin)
      None => ()
    }
  } else if v.name == RECIPEPREFIX_NAME {
    cmd_prefix.val = if v.value.length() == 0 {
      '\t'.to_int()
    } else {
      v.value[0].to_int()
    }
  } else if v.name == WARNINGS_NAME {
    let actions = allocated_expand_variable(WARNINGS_NAME)
    decode_warn_actions(actions, v.fileinfo)
  }
  v
}

///|
/// C: shell_result() in variable.c
async fn shell_result(cmd : String) -> String {
  func_shell_base(cmd, false)
}

///|
/// C: do_variable_definition() in variable.c
pub async fn do_variable_definition(
  flocp : Floc?,
  varname : String,
  value : String,
  origin : VariableOrigin,
  flavor : VariableFlavor,
  conditional : Bool,
  scope : VariableScope,
) -> Variable {
  if conditional {
    match lookup_variable(varname) {
      Some(existing) => return existing
      None => ()
    }
  }
  let mut newval = ""
  let mut eff_flavor = flavor
  let mut append = false
  match flavor {
    FSimple => newval = allocated_expand_string(value)
    FExpand => {
      let t = allocated_expand_string(value)
      let sb = StringBuilder(capacity=t.length() * 2)
      for i = 0; i < t.length(); i = i + 1 {
        let c = t[i]
        if c == '$' {
          sb.write_char('$')
        }
        sb.write_char(c.to_int().unsafe_to_char())
      }
      newval = sb.to_string()
    }
    FShell => {
      let q = allocated_expand_string(value)
      newval = shell_result(q)
      eff_flavor = FRecursive
    }
    FRecursive => newval = value
    FAppend | FAppendValue => {
      let mut override_flag = false
      let existing : Variable? = if scope == SGlobal {
        lookup_variable(varname)
      } else {
        append = true
        let found = lookup_variable_in_set(
          varname,
          current_variable_set_list.val.set,
        )
        match found {
          Some(fv) => {
            if !fv.append {
              append = false
            }
            if scope == SPattern &&
              (fv.origin == OEnvOverride || fv.origin == OCommand) {
              override_flag = true
              append = true
            }
          }
          None => ()
        }
        found
      }
      match existing {
        None => {
          newval = value
          eff_flavor = FRecursive
        }
        Some(ev) =>
          if override_flag {
            newval = value
            eff_flavor = FRecursive
          } else {
            let mut val = value
            if ev.recursive {
              eff_flavor = FRecursive
            } else if flavor != FAppendValue {
              val = allocated_expand_string(val)
            }
            if val.length() == 0 {
              return if ev.special { set_special_var(ev, origin) } else { ev }
            }
            if ev.value.length() > 0 {
              let prefix_val = if varname == MAKEFLAGS_NAME {
                let sep = str_find_from(ev.value, " -- ", 0)
                if sep >= 0 {
                  str_slice(ev.value, 0, sep)
                } else {
                  ev.value
                }
              } else {
                ev.value
              }
              newval = prefix_val + " " + val
            } else {
              newval = val
            }
          }
      }
    }
    FBogus => abort("do_variable_definition: bogus flavor")
  }
  let target_set : VariableSet? = if scope == SGlobal {
    None
  } else {
    Some(current_variable_set_list.val.set)
  }
  let is_rec = eff_flavor == FRecursive || eff_flavor == FExpand
  let v = define_variable_in_set(
    varname, newval, origin, is_rec, target_set, flocp,
  )
  v.append = append
  v.conditional = conditional
  if v.special {
    set_special_var(v, origin)
  } else {
    v
  }
}

///|
/// Result of parse_variable_definition().
pub struct ParsedVarDef {
  raw_name : String
  value : String
  flavor : VariableFlavor
  conditional : Bool
  after_eq_idx : Int32
}

///|
/// C: parse_variable_definition() in variable.c
/// Parses `str` as a variable definition. Returns Some(ParsedVarDef) or None.
pub fn parse_variable_definition(str : String) -> ParsedVarDef? {
  let len = str.length()
  let mut p = next_token_idx(str, 0)
  let name_start = p
  let mut end_idx = -1
  let mut conditional = false
  let mut flavor = FBogus
  while true {
    let c = char_at_or_nul(str, p)
    p += 1
    if c == 0 || c == '#'.to_int() {
      return None
    }
    if is_blank(c) {
      if end_idx >= 0 {
        return None
      }
      end_idx = p - 1
      p = next_token_idx(str, p)
      continue
    }
    let start = p - 1
    let mut cur_c = c
    if cur_c == '?'.to_int() {
      conditional = true
      cur_c = char_at_or_nul(str, p)
      p += 1
    }
    if cur_c == '='.to_int() {
      if end_idx < 0 {
        end_idx = start
      }
      flavor = FRecursive
      break
    }
    if cur_c == ':'.to_int() {
      if end_idx < 0 {
        end_idx = start
      }
      let c2 = char_at_or_nul(str, p)
      p += 1
      if c2 == '='.to_int() {
        flavor = FSimple
        break
      }
      if c2 == ':'.to_int() {
        let c3 = char_at_or_nul(str, p)
        p += 1
        if c3 == '='.to_int() {
          flavor = FSimple
          break
        }
        if c3 == ':'.to_int() && char_at_or_nul(str, p) == '='.to_int() {
          p += 1
          flavor = FExpand
          break
        }
      }
      return None
    }
    if char_at_or_nul(str, p) == '='.to_int() {
      if cur_c == '+'.to_int() {
        flavor = FAppend
        if end_idx < 0 {
          end_idx = start
        }
        p += 1
        break
      } else if cur_c == '!'.to_int() {
        flavor = FShell
        if end_idx < 0 {
          end_idx = start
        }
        p += 1
        break
      }
    }
    // Not part of an assignment operator.
    if end_idx >= 0 {
      return None
    }
    if cur_c == '$'.to_int() {
      p = skip_reference(str, p)
    } else if cur_c == 0 {
      return None
    }
    conditional = false
  }
  let raw_name = str_slice(str, name_start, end_idx)
  let val_start = next_token_idx(str, p)
  let value = str_slice(str, val_start, len)
  Some({ raw_name, value, flavor, conditional, after_eq_idx: p, })
}

///|
/// C: assign_variable_definition() in variable.c
pub async fn assign_variable_definition(
  line : String,
  flocp : Floc?,
) -> Variable? {
  match parse_variable_definition(line) {
    None => None
    Some(parsed) => {
      let expanded_name = allocated_expand_string(parsed.raw_name)
      if expanded_name.length() == 0 {
        fatal(flocp, "empty variable name")
      }
      let v = Variable::new(expanded_name, parsed.value)
      v.fileinfo = match flocp {
        Some(fl) => Some(fl.copy())
        None => None
      }
      v.flavor = parsed.flavor
      v.conditional = parsed.conditional
      Some(v)
    }
  }
}

///|
/// C: try_variable_definition() in variable.c
pub async fn try_variable_definition(
  flocp : Floc?,
  line : String,
  origin : VariableOrigin,
  scope : VariableScope,
) -> Variable? {
  match assign_variable_definition(line, flocp) {
    None => None
    Some(v) =>
      Some(
        do_variable_definition(
          flocp,
          v.name,
          v.value,
          origin,
          v.flavor,
          v.conditional,
          scope,
        ),
      )
  }
}

///|
/// Internal variables considered defined for warn_undefined (defined_vars in variable.c).
let internal_defined_vars : FixedArray[String] = [
  "MAKECMDGOALS", "MAKE_RESTARTS", "MAKE_TERMOUT", "MAKE_TERMERR", "MAKEOVERRIDES",
  ".DEFAULT", "-*-command-variables-*-", "-*-eval-flags-*-", "VPATH", "GPATH", ".WARNINGS",
  "GNUMAKEFLAGS",
]

///|
/// C: warn_undefined() in variable.c
pub async fn warn_undefined(name : String) -> Unit {
  if warn_check(WtUndefinedVar) {
    for d in internal_defined_vars {
      if d == name {
        return
      }
    }
    emit_warning(
      WtUndefinedVar,
      reading_file.val,
      "reference to undefined variable '\{name}'",
    )
  }
}

///|
/// C: reset_env_override() in variable.c
pub fn reset_env_override() -> Unit {
  let old_o = if env_overrides.val { OEnv } else { OEnvOverride }
  let new_o = if env_overrides.val { OEnvOverride } else { OEnv }
  for _, v in global_variable_set.val.table {
    if v.origin == old_o {
      v.origin = new_o
    }
  }
}

///|
/// Import host environment variables into global_variable_set (used during startup / tests).
pub async fn import_env_variables(env_map : Map[String, String]) -> Unit {
  for k, val in env_map {
    if k.length() == 0 {
      continue
    }
    if k == "SHELL" {
      shell_var_value.val = Some(val)
    }
    let v = define_variable_global(k, val, OEnv, true, None)
    v.export_mode = VExport
  }
}

///|
/// C: print_variable() in variable.c
fn format_variable(sb : StringBuilder, v : Variable, prefix : String) -> Unit {
  let origin = match v.origin {
    OAutomatic => "automatic"
    ODefault => "default"
    OEnv => "environment"
    OFile => "makefile"
    OEnvOverride => "environment under -e"
    OCommand => "command line"
    OOverride => "'override' directive"
    OInvalid => "invalid"
  }
  sb.write_string("# ")
  sb.write_string(origin)
  if v.private_var {
    sb.write_string(" private")
  }
  match v.fileinfo {
    Some(fi) =>
      match fi.filenm {
        Some(nm) =>
          sb.write_string(" (from '\{nm}', line \{fi.lineno + fi.offset})")
        None => ()
      }
    None => ()
  }
  sb.write_char('\n')
  sb.write_string(prefix)
  // Is this a 'define'?
  if v.recursive && v.value.contains("\n") {
    sb.write_string("define \{v.name}\n\{v.value}\nendef\n")
  } else {
    let op = if v.recursive { if v.append { "+" } else { "" } } else { ":" }
    sb.write_string("\{v.name} \{op}= ")
    let vlen = v.value.length()
    let first_non_ws = next_token_idx(v.value, 0)
    if first_non_ws > 0 && first_non_ws == vlen {
      // All whitespace.
      sb.write_string("$(subst ,,\{v.value})")
    } else if v.recursive {
      sb.write_string(v.value)
    } else {
      // Double up dollar signs for simple variables.
      let mut seg_start = 0
      for i = 0; i < vlen; i = i + 1 {
        if v.value[i] == '$' {
          if i > seg_start {
            sb.write_substring(v.value, seg_start, i - seg_start)
          }
          sb.write_string("$$")
          seg_start = i + 1
        }
      }
      if seg_start < vlen {
        sb.write_substring(v.value, seg_start, vlen - seg_start)
      }
    }
    sb.write_char('\n')
  }
}

///|
/// C: print_variable_set() in variable.c
fn format_variable_set(
  sb : StringBuilder,
  set : VariableSet,
  prefix : String,
  pauto : Bool,
) -> Unit {
  let keys : Array[String] = []
  for k, _ in set.table {
    keys.push(k)
  }
  keys.sort_by(alpha_compare)
  for k in keys {
    match set.table.get(k) {
      Some(v) =>
        if !pauto || v.origin == OAutomatic {
          format_variable(sb, v, prefix)
        }
      None => ()
    }
  }
  let fill = set.table.length()
  let min_sz = if pauto { 13 } else { 523 }
  let sz = round_up_2(if fill > min_sz { fill } else { min_sz })
  sb.write_string("# variable set hash-table stats:\n# ")
  sb.write_string(format_hash_stats(fill, sz, 0, 0L, 0L))
  sb.write_char('\n')
}

///|
/// C: print_file_variables() in variable.c
pub fn format_file_variables(sb : StringBuilder, f : File) -> Unit {
  match f.vars.variables {
    Some(vsl) => format_variable_set(sb, vsl.set, "# ", true)
    None => ()
  }
}

///|
/// C: print_target_variables() in variable.c
pub fn format_target_variables(sb : StringBuilder, f : File) -> Unit {
  match f.vars.variables {
    Some(vsl) => {
      let prefix = "\{f.name}: "
      let keys : Array[String] = []
      for k, _ in vsl.set.table {
        keys.push(k)
      }
      keys.sort_by(alpha_compare)
      for k in keys {
        match vsl.set.table.get(k) {
          Some(v) =>
            if v.origin != OAutomatic {
              format_variable(sb, v, prefix)
            }
          None => ()
        }
      }
    }
    None => ()
  }
}

///|
/// C: print_variable_data_base() formatter in variable.c.
pub fn format_variable_data_base() -> String {
  let sb = StringBuilder()
  sb.write_string("\n# Variables\n\n")
  format_variable_set(sb, global_variable_set.val, "", false)
  sb.write_string("\n# Pattern-specific Variable Values\n")
  let mut rules = 0
  let mut cur = pattern_vars.val
  while cur is Some(pv) {
    rules += 1
    sb.write_string("\n\{pv.target} :\n")
    format_variable(sb, pv.variable, "# ")
    cur = pv.next
  }
  if rules == 0 {
    sb.write_string("\n# No pattern-specific variable values.\n")
  } else {
    sb.write_string("\n# \{rules} pattern-specific variable values")
  }
  sb.to_string()
}

///|
/// Reset variable database and state (called by reset_globals and run_make_main).
pub async fn reset_variable_globals(init_defaults~ : Bool = true) -> Unit {
  env_recursion.val = 0UL
  variable_changenum.val = 0UL
  last_variables_changenum.val = 0UL
  pattern_vars.val = None
  for i = 0; i < 256; i = i + 1 {
    last_pattern_vars[i] = None
  }
  let gset = VariableSet::new()
  global_variable_set.val = gset
  let gsl : VariableSetList = { next: None, set: gset, next_is_parent: false, }
  global_setlist.val = gsl
  current_variable_set_list.val = gsl
  default_goal_var.val = None
  shell_var_value.val = None
  reset_makeflags_hook.val = None
  if init_defaults {
    init_special_variables()
    define_automatic_variables()
    let _ = define_variable(".SHELLFLAGS", "-c", ODefault, false)
  }
}
