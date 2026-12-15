// Target file database and special targets (port of file.c / filedef.h).

///|
/// Special FILE_TIMESTAMP constants (filedef.h).
pub const UNKNOWN_MTIME : UInt64 = 0UL

///|
pub const NONEXISTENT_MTIME : UInt64 = 1UL

///|
pub const OLD_MTIME : UInt64 = 2UL

///|
pub const ORDINARY_MTIME_MIN : UInt64 = 3UL

///|
pub const NEW_MTIME : UInt64 = 0xFFFF_FFFF_FFFF_FFFFUL

///|
pub const FILE_TIMESTAMPS_PER_S : UInt64 = 1_000_000_000UL

///|
pub const FILE_TIMESTAMP_LO_BITS : Int32 = 30

///|
pub fn file_timestamp_s(ts : UInt64) -> UInt64 {
  (ts - ORDINARY_MTIME_MIN) >> FILE_TIMESTAMP_LO_BITS
}

///|
pub fn file_timestamp_ns(ts : UInt64) -> Int32 {
  ((ts - ORDINARY_MTIME_MIN) & ((1UL << FILE_TIMESTAMP_LO_BITS) - 1UL)).to_int()
}

///|
pub const ORDINARY_MTIME_MAX : UInt64 = (
    (0xFFFF_FFFF_FFFF_FFFFUL - 3UL) >> 30 << 30
  ) +
  3UL +
  1_000_000_000UL -
  1UL

///|
pub fn is_ordinary_mtime(ts : UInt64) -> Bool {
  ts >= ORDINARY_MTIME_MIN && ts <= ORDINARY_MTIME_MAX
}

///|
/// Status of the last attempt to update a file (enum update_status in filedef.h).
#derive(Eq, Debug)
pub(all) enum UpdateStatus {
  UsSuccess
  UsNone
  UsQuestion
  UsFailed
}

///|
/// State of commands for a file (enum cmd_state in filedef.h).
#derive(Eq, Debug)
pub(all) enum CmdState {
  CsNotStarted
  CsDepsRunning
  CsRunning
  CsFinished
}

///|
pub fn cmd_state_rank(s : CmdState) -> Int32 {
  match s {
    CsNotStarted => 0
    CsDepsRunning => 1
    CsRunning => 2
    CsFinished => 3
  }
}

///|
/// Target file entry in the file database (struct file in filedef.h).
/// Embeds WP1's TargetVars for target/pattern-specific variables and expansion context.
pub(all) struct File {
  mut name : String
  mut hname : String
  mut vpath : String?
  mut deps : Dep?
  mut deps_tail : Dep?
  mut cmds : Commands?
  mut stem : String?
  mut also_make : Dep?
  mut prev : File?
  mut last : File?
  mut renamed : File?
  vars : TargetVars
  mut parent : File?
  mut double_colon : File?
  mut last_mtime : UInt64
  mut mtime_before_update : UInt64
  mut considered : UInt32
  mut command_flags : Int32
  mut update_status : UpdateStatus
  mut command_state : CmdState
  mut builtin : Bool
  mut precious : Bool
  mut loaded : Bool
  mut unloaded : Bool
  mut low_resolution_time : Bool
  mut tried_implicit : Bool
  mut updating : Bool
  mut updated : Bool
  mut is_target : Bool
  mut cmd_target : Bool
  mut phony : Bool
  mut intermediate : Bool
  mut is_explicit : Bool
  mut secondary : Bool
  mut notintermediate : Bool
  mut dontcare : Bool
  mut ignore_vpath : Bool
  mut no_diag : Bool
  mut was_shuffled : Bool
  mut snapped : Bool
  mut suffix : Bool
}

///|
pub fn File::new(name : String) -> File {
  let f : File = {
    name,
    hname: name,
    vpath: None,
    deps: None,
    deps_tail: None,
    cmds: None,
    stem: None,
    also_make: None,
    prev: None,
    last: None,
    renamed: None,
    vars: TargetVars::new(name),
    parent: None,
    double_colon: None,
    last_mtime: UNKNOWN_MTIME,
    mtime_before_update: UNKNOWN_MTIME,
    considered: 0U,
    command_flags: 0,
    update_status: UsNone,
    command_state: CsNotStarted,
    builtin: false,
    precious: false,
    loaded: false,
    unloaded: false,
    low_resolution_time: false,
    tried_implicit: false,
    updating: false,
    updated: false,
    is_target: false,
    cmd_target: false,
    phony: false,
    intermediate: false,
    is_explicit: false,
    secondary: false,
    notintermediate: false,
    dontcare: false,
    ignore_vpath: false,
    no_diag: false,
    was_shuffled: false,
    snapped: false,
    suffix: false,
  }
  f.last = Some(f)
  f
}

///|
/// Set file.cmds and synchronize file.vars.cmds_fileinfo.
pub fn file_set_cmds(f : File, cmds : Commands?) -> Unit {
  f.cmds = cmds
  f.vars.cmds_fileinfo = match cmds {
    Some(c) => Some(c.fileinfo)
    None => None
  }
}

///|
/// Set file.double_colon and synchronize file.vars.double_colon.
pub fn file_set_double_colon(f : File, dc : File?) -> Unit {
  f.double_colon = dc
  f.vars.double_colon = match dc {
    Some(d) => Some(d.vars)
    None => None
  }
}

///|
/// Set file.parent and synchronize file.vars.parent.
pub fn file_set_parent(f : File, parent : File?) -> Unit {
  f.parent = parent
  f.vars.parent = match parent {
    Some(p) => Some(p.vars)
    None => None
  }
}

///|
/// C: check_renamed(file) macro in filedef.h
pub fn check_renamed(file : File) -> File {
  let mut cur = file
  while cur.renamed is Some(r) {
    cur = r
  }
  cur
}

///|
/// C: define_variable_for_file() macro in variable.h
pub async fn define_variable_for_file(
  name : String,
  value : String,
  origin : VariableOrigin,
  recursive : Bool,
  file : File,
) -> Variable {
  if file.vars.variables is None {
    initialize_file_variables(file.vars, false)
  }
  let vsl = file.vars.variables.unwrap()
  define_variable_in_set(name, value, origin, recursive, Some(vsl.set), None)
}

///|
/// File database globals (file.c & main.c).
/// Uses GNU Make's open-addressed StringHashTable (initial size 1000 -> 1024 slots)
/// so iteration order (remove_intermediates, --print-targets, build_target_list)
/// matches GNU Make byte-for-byte.
let files_table : StringHashTable[File] = StringHashTable::new(1000)

///|
let rehashed_files : Array[File] = []

///|
pub let snapped_deps : Ref[Bool] = { val: false, }

///|
pub let all_secondary : Ref[Bool] = { val: false, }

///|
pub let no_intermediates : Ref[Bool] = { val: false, }

///|
pub let default_file : Ref[File?] = { val: None, }

///|
let last_targ_count : Ref[Int32] = { val: 0, }

///|
let cached_target_list : Ref[String] = { val: "", }

///|
/// Reset file database globals (called by reset_globals).
pub fn reset_file_globals() -> Unit {
  files_table.clear()
  rehashed_files.clear()
  snapped_deps.val = false
  all_secondary.val = false
  no_intermediates.val = false
  default_file.val = None
  last_targ_count.val = 0
  cached_target_list.val = ""
}

///|
/// Normalize leading `./` for lookup_file (file.c lines 117-134).
fn normalize_lookup_name(name : String) -> String {
  let len = name.length()
  let mut i = 0
  while len - i > 2 && name[i] == '.' && is_dirsep(name[i + 1].to_int()) {
    i += 2
    while i < len && is_dirsep(name[i].to_int()) {
      i += 1
    }
  }
  if i == 0 {
    name
  } else if i == len {
    "./"
  } else {
    str_slice(name, i, len)
  }
}

///|
/// C: lookup_file() in file.c
pub fn lookup_file(name : String) -> File? {
  if name.length() == 0 {
    return None
  }
  let key = normalize_lookup_name(name)
  files_table.get(key)
}

///|
/// Return the tail node of `f.deps`, caching it in `f.deps_tail` for O(1) appends.
pub fn file_deps_tail(f : File) -> Dep? {
  match f.deps {
    None => {
      f.deps_tail = None
      None
    }
    Some(head) => {
      let mut t = match f.deps_tail {
        Some(cached) => cached
        None => head
      }
      while t.next is Some(nxt) {
        t = nxt
      }
      f.deps_tail = Some(t)
      Some(t)
    }
  }
}

///|
/// C: enter_file() in file.c
pub fn enter_file(name : String) -> File {
  match files_table.get(name) {
    Some(f) =>
      if f.double_colon is None {
        f.builtin = false
        f
      } else {
        // Double-colon entry already exists; create a new entry chained via prev.
        let nf = File::new(name)
        file_set_double_colon(nf, Some(f))
        match f.last {
          Some(l) => l.prev = Some(nf)
          None => f.prev = Some(nf)
        }
        f.last = Some(nf)
        nf
      }
    None => {
      let nf = File::new(name)
      files_table.set(name, nf)
      nf
    }
  }
}

///|
/// C: rehash_file() in file.c
pub async fn rehash_file(from_file_in : File, to_hname : String) -> Unit {
  let mut from_file = from_file_in
  from_file.builtin = false
  if from_file.hname == to_hname {
    return
  }
  let orig_hname = from_file.hname
  from_file = check_renamed(from_file)
  if from_file.hname != orig_hname {
    abort("rehash_file: hname changed unexpectedly")
  }
  match files_table.get(from_file.hname) {
    Some(existing) =>
      if !physical_equal(existing, from_file) {
        abort("rehash_file: from_file not stored in files_table")
      }
    None => abort("rehash_file: from_file not found in files_table")
  }
  files_table.remove(from_file.hname)

  // Update hname on from_file and all double-colon entries.
  from_file.hname = to_hname
  let mut cur = from_file.double_colon
  while cur is Some(f) {
    f.hname = to_hname
    cur = f.prev
  }

  match files_table.get(to_hname) {
    None => {
      files_table.set(to_hname, from_file)
      return
    }
    Some(to_file) => {
      // Merge from_file into existing to_file.
      match from_file.cmds {
        Some(fc) =>
          match to_file.cmds {
            None => file_set_cmds(to_file, Some(fc))
            Some(tc) =>
              if !physical_equal(fc, tc) {
                match tc.fileinfo.filenm {
                  Some(_) =>
                    match fc.fileinfo.filenm {
                      Some(fnm) =>
                        error(
                          Some(fc.fileinfo),
                          "recipe was specified for file '\{from_file.name}' at \{fnm}:\{fc.fileinfo.lineno},",
                        )
                      None =>
                        error(
                          Some(fc.fileinfo),
                          "recipe for file '\{from_file.name}' was found by implicit rule search,",
                        )
                    }
                  None =>
                    error(
                      Some(fc.fileinfo),
                      "recipe for file '\{from_file.name}' was found by implicit rule search,",
                    )
                }
                error(
                  Some(fc.fileinfo),
                  "but '\{from_file.name}' is now considered the same file as '\{to_hname}'",
                )
                error(
                  Some(fc.fileinfo),
                  "recipe for '\{from_file.name}' will be ignored in favor of the one for '\{to_hname}'",
                )
              }
          }
        None => ()
      }

      // Merge dependencies.
      match to_file.deps {
        None => {
          to_file.deps = from_file.deps
          to_file.deps_tail = from_file.deps_tail
        }
        Some(_) => {
          match file_deps_tail(to_file) {
            Some(d) => d.next = from_file.deps
            None => ()
          }
          to_file.deps_tail = from_file.deps_tail
        }
      }

      // Merge variable sets.
      let vref : Ref[VariableSetList?] = { val: to_file.vars.variables, }
      merge_variable_set_lists(vref, from_file.vars.variables)
      to_file.vars.variables = vref.val

      if to_file.double_colon is Some(_) &&
        from_file.is_target &&
        from_file.double_colon is None {
        fatal(
          None,
          "can't rename single-colon '\{from_file.name}' to double-colon '\{to_hname}'",
        )
      }
      if to_file.double_colon is None && from_file.double_colon is Some(fdc) {
        if to_file.is_target {
          fatal(
            None,
            "can't rename double-colon '\{from_file.name}' to single-colon '\{to_hname}'",
          )
        } else {
          file_set_double_colon(to_file, Some(fdc))
        }
      }

      if from_file.last_mtime > to_file.last_mtime {
        to_file.last_mtime = from_file.last_mtime
      }
      to_file.mtime_before_update = from_file.mtime_before_update

      to_file.precious = to_file.precious || from_file.precious
      to_file.loaded = to_file.loaded || from_file.loaded
      to_file.tried_implicit = to_file.tried_implicit ||
        from_file.tried_implicit
      to_file.updating = to_file.updating || from_file.updating
      to_file.updated = to_file.updated || from_file.updated
      to_file.is_target = to_file.is_target || from_file.is_target
      to_file.cmd_target = to_file.cmd_target || from_file.cmd_target
      to_file.phony = to_file.phony || from_file.phony
      // Don't merge intermediate because this file might be pre-existing.
      to_file.is_explicit = to_file.is_explicit || from_file.is_explicit
      to_file.secondary = to_file.secondary || from_file.secondary
      to_file.notintermediate = to_file.notintermediate ||
        from_file.notintermediate
      to_file.ignore_vpath = to_file.ignore_vpath || from_file.ignore_vpath
      to_file.snapped = to_file.snapped || from_file.snapped
      to_file.suffix = to_file.suffix || from_file.suffix

      to_file.builtin = false
      from_file.renamed = Some(to_file)
      rehashed_files.push(from_file)
    }
  }
}

///|
/// C: rename_file() in file.c
pub async fn rename_file(from_file : File, to_hname : String) -> Unit {
  rehash_file(from_file, to_hname)
  let mut cur : File? = Some(from_file)
  while cur is Some(f) {
    f.name = f.hname
    f.vars.name = f.hname
    cur = f.prev
  }
}

///|
/// C: remove_intermediates() in file.c
pub async fn remove_intermediates(sig : Int32) -> Unit {
  if question_flag.val ||
    touch_flag.val ||
    all_secondary.val ||
    no_intermediates.val {
    return
  }
  if sig != 0 && just_print_flag.val {
    return
  }
  let mut doneany = false
  for f in files_table.values_in_hash_order() {
    if f.intermediate &&
      (f.dontcare || !f.precious) &&
      !f.secondary &&
      !f.notintermediate &&
      !f.cmd_target {
      if f.update_status == UsNone {
        continue
      }
      let mut failed_err : String? = None
      if !just_print_flag.val {
        let mut disappeared = false
        os_remove_file(f.name) catch {
          err =>
            if os_is_not_found(err) {
              disappeared = true
            } else {
              failed_err = Some(os_error_message(err))
            }
        }
        if disappeared {
          continue
        }
      }
      if !f.dontcare {
        if sig != 0 {
          error(None, "*** deleting intermediate file '\{f.name}'")
        } else {
          if !doneany && isdb(DB_BASIC) {
            db_print(DB_BASIC, "Removing intermediate files...\n")
          }
          if !run_silent.val {
            if !doneany {
              outputs(false, "rm \{f.name}")
              doneany = true
            } else {
              outputs(false, " \{f.name}")
            }
          }
        }
        match failed_err {
          Some(msg) => {
            perror_with_name("\nunlink: ", f.name, msg)
            doneany = false
          }
          None => ()
        }
      }
    }
  }
  if doneany && sig == 0 {
    outputs(false, "\n")
  }
}

///|
/// C: split_prereqs() in file.c
/// Split an expanded prerequisites string into normal and order-only (after '|') Deps.
pub async fn split_prereqs(prereqstr : String) -> Dep? {
  let (first, pos) = parse_file_seq_deps(
    prereqstr,
    0,
    MAP_PIPE,
    None,
    PARSEFS_WAIT,
  )
  if pos < prereqstr.length() && prereqstr[pos] == '|' {
    let (ood, _end_pos) = parse_file_seq_deps(
      prereqstr,
      pos + 1,
      MAP_NUL,
      None,
      PARSEFS_WAIT,
    )
    let mut cur = ood
    while cur is Some(d) {
      d.ignore_mtime = true
      cur = d.next
    }
    match first {
      None => ood
      Some(head) => {
        let mut tail = head
        while tail.next is Some(nxt) {
          tail = nxt
        }
        tail.next = ood
        Some(head)
      }
    }
  } else {
    first
  }
}

///|
/// C: enter_prereqs() in file.c
/// Enter prerequisites into the file database; if stem is Some, expand % patterns first.
pub fn enter_prereqs(deps_in : Dep?, stem : String?) -> Dep? {
  let mut deps = deps_in
  if deps is None {
    return None
  }

  match stem {
    Some(st) => {
      let mut dp = deps
      let mut prev : Dep? = None
      while dp is Some(d) {
        let raw_name = dep_name(d)
        let (unq, pct) = find_percent(raw_name)
        if pct >= 0 {
          let expanded = if st.length() == 0 {
            str_slice(unq, 0, pct) + str_slice(unq, pct + 1, unq.length())
          } else {
            let sb = StringBuilder()
            patsubst_expand_pat(sb, st, "%", unq, 0, pct)
            sb.to_string()
          }
          if expanded.length() == 0 {
            match prev {
              None => deps = d.next
              Some(p) => p.next = d.next
            }
            dp = d.next
            continue
          }
          d.name = Some(expanded)
        }
        d.stem = Some(st)
        d.staticpattern = true
        prev = Some(d)
        dp = d.next
      }
    }
    None => ()
  }

  // Enter them as files, unless they need a 2nd expansion.
  let mut d1 = deps
  while d1 is Some(d) {
    if !d.need_2nd_expansion {
      let nm = dep_name(d)
      let f = match lookup_file(nm) {
        Some(existing) => existing
        None => enter_file(nm)
      }
      d.file = Some(f)
      d.staticpattern = false
      d.name = None
      if stem is None {
        f.is_explicit = true
      }
    }
    d1 = d.next
  }

  deps
}

///|
/// Replace the first '%' in each whitespace-separated word of `s` with "$*".
/// Mirrors file.c lines 602-640 in expand_deps().
fn replace_first_percent_per_word(s : String) -> String {
  let first = str_index_char(s, 0, '%'.to_int())
  if first < 0 {
    return s
  }
  let len = s.length()
  let sb = StringBuilder(capacity=len + 8)
  let mut pcs = 0
  let mut cs = first
  while cs >= 0 {
    sb.write_string(str_slice(s, pcs, cs))
    sb.write_string("$*")
    pcs = cs + 1
    let eot = end_of_token_idx(s, pcs)
    cs = str_index_char(s, eot, '%'.to_int())
  }
  sb.write_string(str_slice(s, pcs, len))
  sb.to_string()
}

///|
/// C: expand_deps() in file.c
/// Perform second expansion on any dependency of `f` marked `need_2nd_expansion`.
pub async fn expand_deps(f : File) -> Unit {
  if f.snapped {
    return
  }
  f.snapped = true

  let mut initialized = false
  let mut changed_dep = false
  let mut prev : Dep? = None
  let mut cur = f.deps
  while cur is Some(d) {
    if d.name is None || !d.need_2nd_expansion {
      prev = Some(d)
      cur = d.next
      continue
    }
    changed_dep = true

    let mut dname = d.name.unwrap()
    if d.staticpattern {
      dname = replace_first_percent_per_word(dname)
      d.name = Some(dname)
    }

    if !initialized {
      initialize_file_variables(f.vars, false)
      initialized = true
    }

    let stem_for_vars = match d.stem {
      Some(s) => Some(s)
      None => f.stem
    }
    set_file_variables(f, stem_for_vars)

    let expanded = expand_string_for_file(dname, Some(f.vars))
    let new_deps = split_prereqs(expanded)
    let next_dep = d.next
    let fstem = d.stem

    match new_deps {
      None => {
        match prev {
          None => f.deps = next_dep
          Some(p) => p.next = next_dep
        }
        f.deps_tail = None
        cur = next_dep
      }
      Some(nhead) => {
        match prev {
          None => f.deps = Some(nhead)
          Some(p) => p.next = Some(nhead)
        }
        f.deps_tail = None
        let mut nd : Dep? = Some(nhead)
        let mut ntail = nhead
        while nd is Some(node) {
          let nm = dep_name(node)
          let nf = match lookup_file(nm) {
            Some(existing) => existing
            None => enter_file(nm)
          }
          node.file = Some(nf)
          node.name = None
          node.stem = fstem
          if fstem is None {
            nf.is_explicit = true
          }
          ntail = node
          nd = node.next
        }
        ntail.next = next_dep
        prev = Some(ntail)
        cur = next_dep
      }
    }
  }
  if changed_dep {
    shuffle_deps_recursive(f.deps)
  }
}

///|
/// C: expand_extra_prereqs() in file.c
pub async fn expand_extra_prereqs(extra : Variable?) -> Dep? {
  let prereqs = match extra {
    None => None
    Some(v) => split_prereqs(expand_string(v.value))
  }
  let mut cur = prereqs
  while cur is Some(d) {
    let nm = dep_name(d)
    let f = match lookup_file(nm) {
      Some(existing) => existing
      None => enter_file(nm)
    }
    d.file = Some(f)
    d.name = None
    d.ignore_automatic_vars = true
    cur = d.next
  }
  prereqs
}

///|
/// C: snap_file() in file.c
async fn snap_file(f : File, global_extra : Dep?) -> Unit {
  if !second_expansion.val {
    f.updating = false
  }
  if all_secondary.val && !f.notintermediate {
    f.intermediate = true
  }
  if no_intermediates.val && !f.intermediate && !f.secondary {
    f.notintermediate = true
  }

  let prereqs : Dep? = match f.vars.variables {
    Some(vsl) => {
      let extra_var = lookup_variable_in_set(".EXTRA_PREREQS", vsl.set)
      let ep = expand_extra_prereqs(extra_var)
      if second_expansion.val {
        let mut d = ep
        while d is Some(node) {
          if node.name is None {
            match node.file {
              Some(nf) => node.name = Some(nf.name)
              None => ()
            }
          }
          node.need_2nd_expansion = true
          d = node.next
        }
      }
      ep
    }
    None => if f.is_target { copy_dep_chain(global_extra) } else { None }
  }

  match prereqs {
    Some(phead) => {
      // Skip circular dependencies.
      let mut circular = false
      let mut d : Dep? = Some(phead)
      while d is Some(node) {
        if f.name == dep_name(node) {
          circular = true
          break
        }
        d = node.next
      }
      if !circular {
        match f.deps {
          None => {
            f.deps = Some(phead)
            f.deps_tail = None
          }
          Some(_) => {
            match file_deps_tail(f) {
              Some(tail) => tail.next = Some(phead)
              None => ()
            }
            f.deps_tail = None
          }
        }
      }
    }
    None => ()
  }
}

///|
/// C: snap_deps() in file.c
/// Process special targets (.PRECIOUS, .LOW_RESOLUTION_TIME, .PHONY,
/// .NOTINTERMEDIATE, .INTERMEDIATE, .SECONDARY, .EXPORT_ALL_VARIABLES,
/// .IGNORE, .SILENT, .NOTPARALLEL, .EXTRA_PREREQS).
pub async fn snap_deps() -> Unit {
  snapped_deps.val = true

  // .PRECIOUS
  let mut f = lookup_file(".PRECIOUS")
  while f is Some(file) {
    let mut d = file.deps
    while d is Some(dep) {
      let mut f2 = dep.file
      while f2 is Some(t) {
        t.precious = true
        f2 = t.prev
      }
      d = dep.next
    }
    f = file.prev
  }

  // .LOW_RESOLUTION_TIME
  f = lookup_file(".LOW_RESOLUTION_TIME")
  while f is Some(file) {
    let mut d = file.deps
    while d is Some(dep) {
      let mut f2 = dep.file
      while f2 is Some(t) {
        t.low_resolution_time = true
        f2 = t.prev
      }
      d = dep.next
    }
    f = file.prev
  }

  // .PHONY
  f = lookup_file(".PHONY")
  while f is Some(file) {
    let mut d = file.deps
    while d is Some(dep) {
      let mut f2 = dep.file
      while f2 is Some(t) {
        t.phony = true
        t.is_target = true
        t.last_mtime = NONEXISTENT_MTIME
        t.mtime_before_update = NONEXISTENT_MTIME
        f2 = t.prev
      }
      d = dep.next
    }
    f = file.prev
  }

  // .NOTINTERMEDIATE
  f = lookup_file(".NOTINTERMEDIATE")
  while f is Some(file) {
    match file.deps {
      Some(head) => {
        let mut d : Dep? = Some(head)
        while d is Some(dep) {
          let mut f2 = dep.file
          while f2 is Some(t) {
            t.notintermediate = true
            f2 = t.prev
          }
          d = dep.next
        }
      }
      None => no_intermediates.val = true
    }
    f = file.prev
  }

  // .INTERMEDIATE
  f = lookup_file(".INTERMEDIATE")
  while f is Some(file) {
    let mut d = file.deps
    while d is Some(dep) {
      let mut f2 = dep.file
      while f2 is Some(t) {
        if t.notintermediate {
          fatal(
            None,
            "\{t.name} cannot be both .NOTINTERMEDIATE and .INTERMEDIATE",
          )
        } else {
          t.intermediate = true
        }
        f2 = t.prev
      }
      d = dep.next
    }
    f = file.prev
  }

  // .SECONDARY
  f = lookup_file(".SECONDARY")
  while f is Some(file) {
    match file.deps {
      Some(head) => {
        let mut d : Dep? = Some(head)
        while d is Some(dep) {
          let mut f2 = dep.file
          while f2 is Some(t) {
            if t.notintermediate {
              fatal(
                None,
                "\{t.name} cannot be both .NOTINTERMEDIATE and .SECONDARY",
              )
            } else {
              t.intermediate = true
              t.secondary = true
            }
            f2 = t.prev
          }
          d = dep.next
        }
      }
      None => all_secondary.val = true
    }
    f = file.prev
  }

  if no_intermediates.val && all_secondary.val {
    fatal(None, ".NOTINTERMEDIATE and .SECONDARY are mutually exclusive")
  }

  // .EXPORT_ALL_VARIABLES
  match lookup_file(".EXPORT_ALL_VARIABLES") {
    Some(ef) => if ef.is_target { export_all_variables.val = true }
    None => ()
  }

  // .IGNORE
  match lookup_file(".IGNORE") {
    Some(igf) =>
      if igf.is_target {
        match igf.deps {
          None => ignore_errors_flag.val = true
          Some(head) => {
            let mut d : Dep? = Some(head)
            while d is Some(dep) {
              let mut f2 = dep.file
              while f2 is Some(t) {
                t.command_flags = t.command_flags | COMMANDS_NOERROR
                f2 = t.prev
              }
              d = dep.next
            }
          }
        }
      }
    None => ()
  }

  // .SILENT
  match lookup_file(".SILENT") {
    Some(sf) =>
      if sf.is_target {
        match sf.deps {
          None => run_silent.val = true
          Some(head) => {
            let mut d : Dep? = Some(head)
            while d is Some(dep) {
              let mut f2 = dep.file
              while f2 is Some(t) {
                t.command_flags = t.command_flags | COMMANDS_SILENT
                f2 = t.prev
              }
              d = dep.next
            }
          }
        }
      }
    None => ()
  }

  // .NOTPARALLEL
  match lookup_file(".NOTPARALLEL") {
    Some(npf) =>
      if npf.is_target {
        match npf.deps {
          None => not_parallel.val = true
          Some(head) => {
            let mut d : Dep? = Some(head)
            while d is Some(dep) {
              let mut f2 = dep.file
              while f2 is Some(t) {
                match t.deps {
                  Some(first_dep) => {
                    let mut d2 = first_dep.next
                    while d2 is Some(node) {
                      node.wait_here = true
                      d2 = node.next
                    }
                  }
                  None => ()
                }
                f2 = t.prev
              }
              d = dep.next
            }
          }
        }
      }
    None => ()
  }

  // Global .EXTRA_PREREQS & per-file snap_file.
  let extra_var = lookup_variable(".EXTRA_PREREQS")
  let global_extra = expand_extra_prereqs(extra_var)
  let all_files = files_table.values_in_hash_order()
  for file in all_files {
    snap_file(file, global_extra)
  }
}

///|
/// C: set_command_state() in file.c
pub fn set_command_state(file : File, state : CmdState) -> Unit {
  file.command_state = state
  let new_rank = cmd_state_rank(state)
  let mut d = file.also_make
  while d is Some(dep) {
    match dep.file {
      Some(af) =>
        if new_rank > cmd_state_rank(af.command_state) {
          af.command_state = state
        }
      None => ()
    }
    d = dep.next
  }
}

///|
/// C: file_timestamp_cons() in file.c
pub async fn file_timestamp_cons(
  fname : String?,
  stamp : Int64,
  ns : Int32,
) -> UInt64 {
  let offset = ORDINARY_MTIME_MIN + ns.to_uint64()
  let s = stamp.reinterpret_as_uint64()
  let product = s << FILE_TIMESTAMP_LO_BITS
  let ts = product + offset
  if !(s <= file_timestamp_s(ORDINARY_MTIME_MAX) &&
    product <= ts &&
    ts <= ORDINARY_MTIME_MAX) {
    let f = match fname {
      Some(n) => n
      None => "Current time"
    }
    let clamped = if s <= OLD_MTIME {
      ORDINARY_MTIME_MIN
    } else {
      ORDINARY_MTIME_MAX
    }
    let buf = file_timestamp_sprintf(clamped)
    error(None, "\{f}: timestamp out of range: substituting \{buf}")
    return clamped
  }
  ts
}

///|
/// C: file_timestamp_now() in file.c
pub async fn file_timestamp_now() -> (UInt64, Int32) {
  let now_ms = @env.now()
  let sec = (now_ms / 1000UL).reinterpret_as_int64()
  let nsec = (now_ms % 1000UL * 1_000_000UL).to_int()
  let ts = file_timestamp_cons(None, sec, nsec)
  (ts, 1_000_000)
}

///|
/// C: file_timestamp_sprintf() in file.c
pub fn file_timestamp_sprintf(ts : UInt64) -> String {
  let s = file_timestamp_s(ts)
  let ns = file_timestamp_ns(ts)
  let base = if s <= 0x7FFF_FFFF_FFFF_FFFFUL {
    match os_format_epoch_local(s.reinterpret_as_int64()) {
      Some(dt) => dt
      None => "\{s}"
    }
  } else {
    "\{s}"
  }
  if ns == 0 {
    base
  } else {
    let mut frac = "\{ns}"
    while frac.length() < 9 {
      frac = "0" + frac
    }
    let mut end = frac.length()
    while end > 0 && frac[end - 1] == '0' {
      end -= 1
    }
    if end == 0 {
      base
    } else {
      "\{base}." + str_slice(frac, 0, end)
    }
  }
}

///|
/// C: build_target_list() in file.c
pub fn build_target_list() -> String {
  let count = files_table.length()
  if count != last_targ_count.val {
    let sb = StringBuilder()
    let mut first = true
    for f in files_table.values_in_hash_order() {
      if f.is_target {
        if !first {
          sb.write_char(' ')
        }
        sb.write_string(f.name)
        first = false
      }
    }
    cached_target_list.val = sb.to_string()
    last_targ_count.val = count
  }
  cached_target_list.val
}

///|
/// Return all files currently in the file database (sorted by name for deterministic inspection/dumping).
pub fn get_all_files_sorted() -> Array[File] {
  let arr : Array[File] = []
  for f in files_table.values_in_hash_order() {
    arr.push(f)
  }
  arr.sort_by(fn(a, b) { alpha_compare(a.name, b.name) })
  arr
}

///|
/// Format prerequisites string matching print_prereqs() in file.c.
pub fn format_prereqs(deps : Dep?) -> String {
  let sb = StringBuilder()
  let mut ood : Dep? = None
  let mut cur = deps
  while cur is Some(d) {
    if !d.ignore_mtime {
      let wait = if d.wait_here { ".WAIT " } else { "" }
      sb.write_string(" \{wait}\{dep_name(d)}")
    } else if ood is None {
      ood = Some(d)
    }
    cur = d.next
  }
  match ood {
    Some(first_ood) => {
      let wait = if first_ood.wait_here { ".WAIT " } else { "" }
      sb.write_string(" | \{wait}\{dep_name(first_ood)}")
      let mut o = first_ood.next
      while o is Some(d) {
        if d.ignore_mtime {
          let w = if d.wait_here { ".WAIT " } else { "" }
          sb.write_string(" \{w}\{dep_name(d)}")
        }
        o = d.next
      }
    }
    None => ()
  }
  sb.write_char('\n')
  sb.to_string()
}

///|
/// Format a single file entry (and its double-colon prev chain) matching print_file() in file.c.
fn format_single_file(sb : StringBuilder, f : File) -> Unit {
  if no_builtin_rules_flag.val && f.builtin {
    return
  }
  sb.write_char('\n')
  match f.cmds {
    Some(c) =>
      if c.recipe_prefix != cmd_prefix.val {
        sb.write_string(".RECIPEPREFIX = ")
        cmd_prefix.val = c.recipe_prefix
        if cmd_prefix.val != RECIPEPREFIX_DEFAULT {
          sb.write_char(cmd_prefix.val.unsafe_to_char())
        }
        sb.write_char('\n')
      }
    None => ()
  }
  // Target-specific variables.
  if f.vars.variables is Some(_) {
    format_target_variables(sb, f)
  }
  if !f.is_target {
    sb.write_string("# Not a target:\n")
  }
  let colon = if f.double_colon is Some(_) { "::" } else { ":" }
  sb.write_string("\{f.name}\{colon}")
  sb.write_string(format_prereqs(f.deps))
  if f.precious {
    sb.write_string("#  Precious file (prerequisite of .PRECIOUS).\n")
  }
  if f.phony {
    sb.write_string("#  Phony target (prerequisite of .PHONY).\n")
  }
  if f.cmd_target {
    sb.write_string("#  Command line target.\n")
  }
  if f.dontcare {
    sb.write_string("#  A default, MAKEFILES, or -include/sinclude makefile.\n")
  }
  if f.builtin {
    sb.write_string("#  Builtin rule\n")
  }
  if f.tried_implicit {
    sb.write_string("#  Implicit rule search has been done.\n")
  } else {
    sb.write_string("#  Implicit rule search has not been done.\n")
  }
  match f.stem {
    Some(st) => sb.write_string("#  Implicit/static pattern stem: '\{st}'\n")
    None => ()
  }
  if f.intermediate {
    sb.write_string("#  File is an intermediate prerequisite.\n")
  }
  if f.notintermediate {
    sb.write_string("#  File is a prerequisite of .NOTINTERMEDIATE.\n")
  }
  if f.secondary {
    sb.write_string("#  File is secondary (prerequisite of .SECONDARY).\n")
  }
  match f.also_make {
    Some(head) => {
      sb.write_string("#  Also makes:")
      let mut d : Dep? = Some(head)
      while d is Some(node) {
        sb.write_string(" \{dep_name(node)}")
        d = node.next
      }
      sb.write_char('\n')
    }
    None => ()
  }
  if f.last_mtime == UNKNOWN_MTIME {
    sb.write_string("#  Modification time never checked.\n")
  } else if f.last_mtime == NONEXISTENT_MTIME {
    sb.write_string("#  File does not exist.\n")
  } else if f.last_mtime == OLD_MTIME {
    sb.write_string("#  File is very old.\n")
  } else {
    sb.write_string(
      "#  Last modified \{file_timestamp_sprintf(f.last_mtime)}\n",
    )
  }
  if f.updated {
    sb.write_string("#  File has been updated.\n")
  } else {
    sb.write_string("#  File has not been updated.\n")
  }
  match f.command_state {
    CsRunning =>
      sb.write_string("#  Recipe currently running (THIS IS A BUG).\n")
    CsDepsRunning =>
      sb.write_string("#  Dependencies recipe running (THIS IS A BUG).\n")
    CsNotStarted | CsFinished =>
      match f.update_status {
        UsNone => ()
        UsSuccess => sb.write_string("#  Successfully updated.\n")
        UsQuestion => sb.write_string("#  Needs to be updated (-q is set).\n")
        UsFailed => sb.write_string("#  Failed to be updated.\n")
      }
  }
  if f.vars.variables is Some(_) {
    format_file_variables(sb, f)
  }
  match f.cmds {
    Some(c) => sb.write_string(format_commands(c))
    None => ()
  }
  match f.prev {
    Some(p) => format_single_file(sb, p)
    None => ()
  }
}

///|
/// C: print_file_data_base() formatter.
pub fn format_file_data_base() -> String {
  let sb = StringBuilder()
  sb.write_string("\n# Files\n")
  for f in files_table.values_in_hash_order() {
    format_single_file(sb, f)
  }
  sb.write_string("\n# files hash-table stats:\n# ")
  sb.write_string(files_table.format_stats())
  sb.to_string()
}

///|
/// C: print_file_data_base() in file.c
pub async fn print_file_data_base() -> Unit {
  outputs(false, format_file_data_base())
}

///|
/// C: print_targets() in file.c
pub async fn print_targets() -> Unit {
  let sb = StringBuilder()
  for f in files_table.values_in_hash_order() {
    if !f.is_target || f.suffix {
      continue
    }
    // Ignore POSIX special targets (leading '.' followed by all uppercase ASCII letters).
    if f.name.length() > 1 && f.name[0] == '.' {
      let c1 = f.name[1].to_int()
      if c1 >= 'A'.to_int() && c1 <= 'Z'.to_int() {
        let mut all_upper = true
        for i = 2; i < f.name.length(); i = i + 1 {
          let c = f.name[i].to_int()
          if !(c >= 'A'.to_int() && c <= 'Z'.to_int()) {
            all_upper = false
            break
          }
        }
        if all_upper {
          continue
        }
      }
    }
    sb.write_string("\{f.name}\n")
  }
  outputs(false, sb.to_string())
}
