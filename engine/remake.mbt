// Dependency graph evaluation and target remaking (port of remake.c).

///|
/// Set when a file with a future modification time is detected (remake.c / main.c).
pub let clock_skew_detected : Ref[Bool] = { val: false, }

///|
let goal_list : Ref[GoalDep?] = { val: None, }

///|
let goal_dep : Ref[Dep?] = { val: None, }

///|
let considered : Ref[UInt32] = { val: 0U, }

///|
let adjusted_now : Ref[UInt64] = { val: 0UL, }

///|
/// Reset remake module globals.
pub fn reset_remake_globals() -> Unit {
  clock_skew_detected.val = false
  goal_list.val = None
  goal_dep.val = None
  considered.val = 0U
  adjusted_now.val = 0UL
}

///|
/// Numeric ordering of UpdateStatus matching C enum update_status:
/// us_success = 0, us_none = 1, us_question = 2, us_failed = 3.
pub fn update_status_rank(s : UpdateStatus) -> Int32 {
  match s {
    UsSuccess => 0
    UsNone => 1
    UsQuestion => 2
    UsFailed => 3
  }
}

///|
fn update_status_gt(a : UpdateStatus, b : UpdateStatus) -> Bool {
  update_status_rank(a) > update_status_rank(b)
}

///|
/// Double-colon-aware updating flag helpers (remake.c lines 54-59).
fn dc_base(f : File) -> File {
  match f.double_colon {
    Some(dc) => dc
    None => f
  }
}

///|
fn start_updating(f : File) -> Unit {
  dc_base(f).updating = true
}

///|
fn finish_updating(f : File) -> Unit {
  dc_base(f).updating = false
}

///|
fn is_updating(f : File) -> Bool {
  dc_base(f).updating
}

///|
/// Resolve renamed file inside a Dep and return it.
fn dep_file_resolved(d : Dep) -> File {
  let f = check_renamed(d.file.unwrap())
  d.file = Some(f)
  f
}

///|
/// C: file_mtime_1() macro in filedef.h
pub async fn file_mtime_1(f : File, search : Bool) -> UInt64 {
  if f.last_mtime == UNKNOWN_MTIME {
    f_mtime(f, search)
  } else {
    f.last_mtime
  }
}

///|
/// C: file_mtime() macro in filedef.h
pub async fn file_mtime(f : File) -> UInt64 {
  file_mtime_1(f, true)
}

///|
/// C: file_mtime_no_search() macro in filedef.h
pub async fn file_mtime_no_search(f : File) -> UInt64 {
  file_mtime_1(f, false)
}

///|
/// Copy a GoalDep chain into a mutable Dep chain, remapping shuf pointers.
fn copy_goaldep_to_dep_chain(goals : GoalDep?) -> Dep? {
  let orig : Array[GoalDep] = []
  let copies : Array[Dep] = []
  let mut cur = goals
  let mut idx = 0
  while cur is Some(g) {
    g.shuf_idx = idx
    orig.push(g)
    let d = Dep::new()
    d.name = g.name
    d.file = g.file
    d.stem = g.stem
    d.flags = g.flags
    d.changed = g.changed
    d.ignore_mtime = g.ignore_mtime
    d.staticpattern = g.staticpattern
    d.need_2nd_expansion = g.need_2nd_expansion
    d.ignore_automatic_vars = g.ignore_automatic_vars
    d.is_explicit = g.is_explicit
    d.wait_here = g.wait_here
    copies.push(d)
    idx += 1
    cur = g.next
  }
  let n = copies.length()
  if n == 0 {
    return None
  }
  for i = 0; i < n; i = i + 1 {
    if i + 1 < n {
      copies[i].next = Some(copies[i + 1])
    }
    match orig[i].shuf {
      Some(sg) =>
        if sg.shuf_idx >= 0 && sg.shuf_idx < n {
          copies[i].shuf = Some(copies[sg.shuf_idx])
        }
      None => ()
    }
  }
  for i = 0; i < n; i = i + 1 {
    orig[i].shuf_idx = -1
  }
  Some(copies[0])
}

///|
/// C: check_also_make() in remake.c
async fn check_also_make(file : File) -> Unit {
  let mut mtime = file.last_mtime
  if mtime == UNKNOWN_MTIME {
    mtime = name_mtime(file.name)
  }
  if is_ordinary_mtime(mtime) && mtime > file.mtime_before_update {
    let floc = match file.cmds {
      Some(c) => Some(c.fileinfo)
      None => None
    }
    let mut ad = file.also_make
    while ad is Some(dep) {
      match dep.file {
        Some(af) =>
          if af.last_mtime == NONEXISTENT_MTIME {
            error(
              floc,
              "warning: pattern recipe did not update peer target '\{af.name}'",
            )
          }
        None => ()
      }
      ad = dep.next
    }
  }
}

///|
/// C: show_goal_error() in remake.c
pub async fn show_goal_error() -> Unit {
  let gd = match goal_dep.val {
    Some(d) => d
    None => return
  }
  if (gd.flags & (RM_INCLUDED | RM_DONTCARE)) != RM_INCLUDED {
    return
  }
  let gdf = match gd.file {
    Some(f) => f
    None => return
  }
  let mut cur = goal_list.val
  while cur is Some(goal) {
    match goal.file {
      Some(gf) =>
        if physical_equal(gdf, gf) {
          match goal.error {
            Some(err_msg) => {
              error(goal.floc, "\{gf.name}: \{err_msg}")
              goal.error = None
            }
            None => ()
          }
          return
        }
      None => ()
    }
    cur = goal.next
  }
}

///|
/// C: update_goal_chain() in remake.c
pub async fn update_goal_chain(goaldeps : GoalDep?) -> UpdateStatus {
  if job_task_group.val is None {
    with_job_runner(async fn() { update_goal_chain_inner(goaldeps) })
  } else {
    update_goal_chain_inner(goaldeps)
  }
}

///|
async fn update_goal_chain_inner(goaldeps : GoalDep?) -> UpdateStatus {
  let mut last_cmd_count : UInt64 = 0UL
  let t = touch_flag.val
  let q = question_flag.val
  let n = just_print_flag.val
  let mut status = UsNone
  let depth : UInt32 = if rebuilding_makefiles.val { 1U } else { 0U }

  let mut goals = copy_goaldep_to_dep_chain(goaldeps)
  goal_list.val = if rebuilding_makefiles.val { goaldeps } else { None }

  considered.val += 1U

  while goals is Some(_) {
    let mut running = false
    let mut wait = false
    let mut lastgoal : Dep? = None

    start_waiting_jobs()

    reap_children(last_cmd_count == command_count.val, false)
    last_cmd_count = command_count.val

    let mut gu = goals

    while gu is Some(gu_node) {
      let g = match gu_node.shuf {
        Some(s) => s
        None => gu_node
      }
      goal_dep.val = Some(g)
      let gfile = dep_file_resolved(g)
      let dchead = dc_base(gfile)
      let mut stop = false
      let mut all_updated = true

      let mut fcur : File? = Some(dchead)
      while fcur is Some(file_in) {
        let mut file = file_in
        file.dontcare = (g.flags & RM_DONTCARE) != 0
        file = check_renamed(file)

        if rebuilding_makefiles.val {
          if file.cmd_target {
            touch_flag.val = t
            question_flag.val = q
            just_print_flag.val = n
          } else {
            touch_flag.val = false
            question_flag.val = false
            just_print_flag.val = false
          }
        }

        let ocommands_started = commands_started.val
        stop = false

        wait = physical_equal(file, dchead) && g.wait_here && running
        if wait {
          dbs_print(DB_VERBOSE, depth, ".WAIT is blocking '\{file.name}'.\n")
          break
        }

        let fail = update_file(file, depth)
        file = check_renamed(file)
        running = running ||
          file.command_state == CsRunning ||
          file.command_state == CsDepsRunning

        if commands_started.val > ocommands_started {
          g.changed = true
        }

        if (fail != UsSuccess || file.updated) &&
          update_status_rank(status) < update_status_rank(UsQuestion) {
          if file.update_status != UsSuccess {
            status = file.update_status
            stop = question_flag.val &&
              !keep_going_flag.val &&
              !rebuilding_makefiles.val
          } else {
            let mtime = if rebuilding_makefiles.val {
              file_mtime_no_search(file)
            } else {
              file_mtime(file)
            }
            file = check_renamed(file)
            if file.updated && mtime != file.mtime_before_update {
              if !rebuilding_makefiles.val ||
                (!just_print_flag.val && !question_flag.val) {
                status = UsSuccess
              }
              if rebuilding_makefiles.val && file.dontcare {
                stop = true
              }
            }
          }
        }

        all_updated = all_updated && file.updated
        file.dontcare = false

        if stop {
          break
        }
        fcur = file.prev
      }

      let file = dep_file_resolved(g)
      if wait {
        break
      }

      if stop || all_updated {
        if !rebuilding_makefiles.val &&
          file.update_status == UsSuccess &&
          !g.changed &&
          !run_silent.val &&
          !question_flag.val {
          if file.phony || file.cmds is None {
            message(true, "Nothing to be done for '\{file.name}'.")
          } else {
            message(true, "'\{file.name}' is up to date.")
          }
        }

        match lastgoal {
          None => goals = gu_node.next
          Some(lg) => lg.next = gu_node.next
        }

        if stop {
          break
        }
      } else {
        lastgoal = Some(gu_node)
      }

      gu = gu_node.next
    }

    if gu is None || wait {
      considered.val += 1U
    }
  }

  if rebuilding_makefiles.val {
    touch_flag.val = t
    question_flag.val = q
    just_print_flag.val = n
  }

  status
}

///|
/// Synchronous prune check for update_file(). Returns Some(status) if pruned.
fn update_file_can_prune(file : File, f : File) -> UpdateStatus? {
  if f.considered == considered.val {
    let need_diag = f.updated &&
      update_status_rank(f.update_status) > update_status_rank(UsNone) &&
      !f.dontcare &&
      f.no_diag
    let more_dc = file.double_colon is Some(_) &&
      file.command_state == CsFinished &&
      f.prev is Some(_)
    if !need_diag && !more_dc {
      return Some(
        if f.command_state == CsFinished {
          f.update_status
        } else {
          UsSuccess
        },
      )
    }
  }
  None
}

///|
/// Heap-allocated frame types for the iterative `update_file` <-> `update_file_1` <->
/// `check_dep` driver loop (P1-5: prevents wasm call-stack overflow on deep dependency
/// chains even under `ulimit -H -s 8192`).
priv struct DcFrame {
  depth : UInt32
  mut status : UpdateStatus
  mut cur : File?
  mut waiting_child : Bool
}

///|
priv struct U1Frame {
  file : File
  ofile : File
  depth_in : UInt32
  depth : UInt32
  this_mtime : UInt64
  noexist : Bool
  mut dep_status : UpdateStatus
  mut running : Bool
  mut must_make : Bool
  mut has_intermediate : Bool
  // 0 = main dep loop, 1 = waiting main dep child, 2 = intermediates loop, 3 = waiting inter child
  mut phase : Int32
  mut ad_cur : Dep?
  mut target_f : File?
  mut target_started : Bool
  mut lastd : Dep?
  mut du : Dep?
  mut inter_du : Dep?
  mut cur_du_node : Dep?
  mut cur_d : Dep?
  mut cur_odfile : File?
  mut cur_mtime : UInt64
  mut cur_saved_dontcare : Bool
  mut cur_is_intermediate : Bool
  mut cur_maybe_make : Ref[Bool]?
}

///|
priv struct CheckDepNonInterFrame {
  file : File
  ofile : File
  this_mtime : UInt64
  must_make_ptr : Ref[Bool]
}

///|
priv struct CheckDepInterFrame {
  file : File
  ofile : File
  depth : UInt32
  this_mtime : UInt64
  must_make_ptr : Ref[Bool]
  mut dep_status : UpdateStatus
  mut deps_running : Bool
  mut ld : Dep?
  mut d : Dep?
  mut waiting_child : Bool
  mut cur_dep : Dep?
  mut cur_maybe_make : Ref[Bool]?
}

///|
priv enum UpdateFrame {
  UFDoubleColon(DcFrame)
  UFUpdate1(U1Frame)
  UFCheckDepNonInter(CheckDepNonInterFrame)
  UFCheckDepInter(CheckDepInterFrame)
}

///|
/// Push a `UFUpdate1` frame for `(file, depth_in)`, or return `Some(status)`
/// immediately if `update_file_1_pre` short-circuits.
async fn push_update_file_1(
  stack : Array[UpdateFrame],
  file_in : File,
  depth_in : UInt32,
) -> UpdateStatus? {
  match update_file_1_pre(file_in, depth_in) {
    Done(st) => Some(st)
    Continue(file, ofile, this_mtime, noexist) => {
      stack.push(
        UFUpdate1({
          file,
          ofile,
          depth_in,
          depth: depth_in + 1U,
          this_mtime,
          noexist,
          dep_status: UsSuccess,
          running: false,
          must_make: noexist,
          has_intermediate: false,
          phase: 0,
          ad_cur: file.also_make,
          target_f: Some(file),
          target_started: false,
          lastd: None,
          du: None,
          inter_du: None,
          cur_du_node: None,
          cur_d: None,
          cur_odfile: None,
          cur_mtime: 0UL,
          cur_saved_dontcare: false,
          cur_is_intermediate: false,
          cur_maybe_make: None,
        }),
      )
      None
    }
  }
}

///|
/// Push frames for `update_file(file, depth)`, or return `Some(status)` immediately
/// if pruned or short-circuited.
async fn push_update_file(
  stack : Array[UpdateFrame],
  file : File,
  depth : UInt32,
) -> UpdateStatus? {
  let base = dc_base(file)
  match update_file_can_prune(file, base) {
    Some(st) => {
      if isdb(DB_VERBOSE) {
        dbs_print(DB_VERBOSE, depth, "Pruning file '\{file.name}'.\n")
      }
      return Some(st)
    }
    None => ()
  }
  if file.double_colon is Some(_) || base.prev is Some(_) {
    stack.push(
      UFDoubleColon({
        depth,
        status: UsSuccess,
        cur: Some(base),
        waiting_child: false,
      }),
    )
    return None
  }
  base.considered = considered.val
  push_update_file_1(stack, base, depth)
}

///|
/// Push frames for `check_dep(file_in, depth, this_mtime, must_make_ptr)`,
/// or return `Some(status)` immediately if resolved without further descent.
async fn push_check_dep(
  stack : Array[UpdateFrame],
  file_in : File,
  depth : UInt32,
  this_mtime : UInt64,
  must_make_ptr : Ref[Bool],
) -> UpdateStatus? {
  let mut file = file_in
  start_updating(file)
  let ofile = file
  if file.phony || !file.intermediate {
    match push_update_file(stack, file, depth) {
      Some(st) => {
        let mut f = check_renamed(file)
        let mtime = file_mtime(f)
        f = check_renamed(f)
        if mtime == NONEXISTENT_MTIME || mtime > this_mtime {
          must_make_ptr.val = true
        }
        finish_updating(f)
        finish_updating(ofile)
        return Some(st)
      }
      None => {
        // Insert UFCheckDepNonInter immediately below the pushed child frame.
        let child = stack.unsafe_pop()
        stack.push(
          UFCheckDepNonInter({ file, ofile, this_mtime, must_make_ptr, }),
        )
        stack.push(child)
        return None
      }
    }
  }
  // Intermediate file branch (mirrors check_dep() in remake.c).
  if !file.phony && file.cmds is None && !file.tried_implicit {
    let _ = try_implicit_rule(file, depth)
    file.tried_implicit = true
  }
  if file.cmds is None && !file.is_target {
    match default_file.val {
      Some(df) =>
        match df.cmds {
          Some(dcmds) => {
            if isdb(DB_IMPLICIT) {
              dbs_print(
                DB_IMPLICIT,
                depth,
                "Using default commands for '\{file.name}'.\n",
              )
            }
            file_set_cmds(file, Some(dcmds))
          }
          None => ()
        }
      None => ()
    }
  }
  file = check_renamed(file)
  let mtime = file_mtime(file)
  file = check_renamed(file)
  if mtime != NONEXISTENT_MTIME && mtime > this_mtime {
    must_make_ptr.val = true
    finish_updating(file)
    finish_updating(ofile)
    return Some(UsSuccess)
  }
  if file.command_state != CsRunning {
    if file.command_state == CsDepsRunning {
      file.considered = 0U
    }
    set_command_state(file, CsNotStarted)
  }
  if second_expansion.val {
    expand_deps(file)
  }
  stack.push(
    UFCheckDepInter({
      file,
      ofile,
      depth,
      this_mtime,
      must_make_ptr,
      dep_status: UsSuccess,
      deps_running: false,
      ld: None,
      d: file.deps,
      waiting_child: false,
      cur_dep: None,
      cur_maybe_make: None,
    }),
  )
  None
}

///|
/// Complete one prerequisite step in a `U1Frame` main dep loop after its child finishes.
async fn u1_finish_main_dep(
  frame : U1Frame,
  du_node : Dep,
  d : Dep,
  odfile : File,
  mtime : UInt64,
  saved_dontcare : Bool,
  is_intermediate : Bool,
  maybe_make : Ref[Bool]?,
  new_status : UpdateStatus,
) -> Unit {
  if !is_intermediate {
    let mut df2 = check_renamed(odfile)
    let dm = file_mtime(df2)
    df2 = check_renamed(df2)
    if !d.ignore_mtime && (dm == NONEXISTENT_MTIME || dm > frame.this_mtime) {
      frame.must_make = true
    }
    finish_updating(df2)
    finish_updating(odfile)
  } else if !d.ignore_mtime {
    match maybe_make {
      Some(mm) => frame.must_make = mm.val
      None => ()
    }
  }
  if update_status_gt(new_status, frame.dep_status) {
    frame.dep_status = new_status
  }
  if rebuilding_makefiles.val {
    odfile.dontcare = saved_dontcare
  }
  let dfile = dep_file_resolved(d)
  if !frame.running && is_dc_running(dfile) {
    frame.running = true
  }
  if frame.dep_status != UsSuccess && !keep_going_flag.val {
    frame.du = None
  } else {
    if !frame.running {
      d.changed = file_mtime(dfile) != mtime || mtime == NONEXISTENT_MTIME
    }
    frame.lastd = Some(du_node)
    frame.du = du_node.next
  }
}

///|
/// Complete one prerequisite step in a `U1Frame` intermediates loop after its child finishes.
async fn u1_finish_inter_dep(
  frame : U1Frame,
  du_node : Dep,
  d : Dep,
  odfile : File,
  mtime : UInt64,
  saved_dontcare : Bool,
  new_status : UpdateStatus,
) -> Unit {
  if update_status_gt(new_status, frame.dep_status) {
    frame.dep_status = new_status
  }
  if rebuilding_makefiles.val {
    odfile.dontcare = saved_dontcare
  }
  let dfile = dep_file_resolved(d)
  if !frame.running && is_dc_running(dfile) {
    frame.running = true
  }
  if frame.dep_status != UsSuccess && !keep_going_flag.val {
    frame.inter_du = None
  } else {
    if !frame.running {
      d.changed = (frame.file.phony && frame.file.cmds is Some(_)) ||
        file_mtime(dfile) != mtime
    }
    frame.inter_du = du_node.next
  }
}

///|
/// C: update_file() in remake.c
/// Iterative driver over explicit heap-allocated `UpdateFrame` stack so arbitrary
/// dependency chain depths use O(1) call-stack space on both wasm and native.
async fn update_file(file : File, depth : UInt32) -> UpdateStatus {
  let stack : Array[UpdateFrame] = []
  match push_update_file(stack, file, depth) {
    Some(st) => return st
    None => ()
  }
  let mut pending_status : UpdateStatus? = None
  while !stack.is_empty() {
    let top_idx = stack.length() - 1
    match stack[top_idx] {
      UFDoubleColon(frame) => {
        if frame.waiting_child {
          frame.waiting_child = false
          let new_status = match pending_status {
            Some(st) => {
              pending_status = None
              st
            }
            None => UsSuccess
          }
          match frame.cur {
            Some(f_in) => {
              let f = check_renamed(f_in)
              if new_status != UsSuccess && !keep_going_flag.val {
                let _ = stack.unsafe_pop()
                pending_status = Some(new_status)
                continue
              }
              if f.command_state == CsRunning ||
                f.command_state == CsDepsRunning {
                let _ = stack.unsafe_pop()
                pending_status = Some(UsSuccess)
                continue
              }
              if update_status_gt(new_status, frame.status) {
                frame.status = new_status
              }
              frame.cur = f.prev
            }
            None => ()
          }
        }
        let mut done = false
        while !done {
          match frame.cur {
            None => {
              let _ = stack.unsafe_pop()
              pending_status = Some(frame.status)
              done = true
            }
            Some(f_in) => {
              f_in.considered = considered.val
              match push_update_file_1(stack, f_in, frame.depth) {
                Some(new_status) => {
                  let f = check_renamed(f_in)
                  if new_status != UsSuccess && !keep_going_flag.val {
                    let _ = stack.unsafe_pop()
                    pending_status = Some(new_status)
                    done = true
                  } else if f.command_state == CsRunning ||
                    f.command_state == CsDepsRunning {
                    let _ = stack.unsafe_pop()
                    pending_status = Some(UsSuccess)
                    done = true
                  } else {
                    if update_status_gt(new_status, frame.status) {
                      frame.status = new_status
                    }
                    frame.cur = f.prev
                  }
                }
                None => {
                  frame.waiting_child = true
                  done = true
                }
              }
            }
          }
        }
      }
      UFCheckDepNonInter(frame) => {
        let dep_status = match pending_status {
          Some(st) => {
            pending_status = None
            st
          }
          None => UsSuccess
        }
        let mut f = check_renamed(frame.file)
        let mtime = file_mtime(f)
        f = check_renamed(f)
        if mtime == NONEXISTENT_MTIME || mtime > frame.this_mtime {
          frame.must_make_ptr.val = true
        }
        finish_updating(f)
        finish_updating(frame.ofile)
        let _ = stack.unsafe_pop()
        pending_status = Some(dep_status)
      }
      UFCheckDepInter(frame) => {
        if frame.waiting_child {
          frame.waiting_child = false
          let new_status = match pending_status {
            Some(st) => {
              pending_status = None
              st
            }
            None => UsSuccess
          }
          match frame.cur_dep {
            Some(dep) => {
              if update_status_gt(new_status, frame.dep_status) {
                frame.dep_status = new_status
              }
              if !dep.ignore_mtime {
                match frame.cur_maybe_make {
                  Some(mm) => frame.must_make_ptr.val = mm.val
                  None => ()
                }
              }
              let dfile = dep_file_resolved(dep)
              if frame.dep_status != UsSuccess && !keep_going_flag.val {
                frame.d = None
              } else {
                if dfile.command_state == CsRunning ||
                  dfile.command_state == CsDepsRunning {
                  frame.deps_running = true
                }
                frame.ld = Some(dep)
                frame.d = dep.next
              }
            }
            None => ()
          }
        }
        let mut pushed = false
        while frame.d is Some(dep) {
          let dfile = dep_file_resolved(dep)
          if is_updating(dfile) {
            error(
              None,
              "circular \{frame.file.name} <- \{dfile.name} dependency dropped",
            )
            match frame.ld {
              None => {
                frame.file.deps = dep.next
                frame.d = frame.file.deps
              }
              Some(prev_d) => {
                prev_d.next = dep.next
                frame.d = prev_d.next
              }
            }
            frame.file.deps_tail = None
            continue
          }
          file_set_parent(dfile, Some(frame.file))
          let maybe_make : Ref[Bool] = { val: frame.must_make_ptr.val, }
          match
            push_check_dep(
              stack,
              dfile,
              frame.depth + 1U,
              frame.this_mtime,
              maybe_make,
            ) {
            Some(new_status) => {
              if update_status_gt(new_status, frame.dep_status) {
                frame.dep_status = new_status
              }
              if !dep.ignore_mtime {
                frame.must_make_ptr.val = maybe_make.val
              }
              let dfile2 = dep_file_resolved(dep)
              if frame.dep_status != UsSuccess && !keep_going_flag.val {
                frame.d = None
                break
              }
              if dfile2.command_state == CsRunning ||
                dfile2.command_state == CsDepsRunning {
                frame.deps_running = true
              }
              frame.ld = Some(dep)
              frame.d = dep.next
            }
            None => {
              frame.waiting_child = true
              frame.cur_dep = Some(dep)
              frame.cur_maybe_make = Some(maybe_make)
              pushed = true
              break
            }
          }
        }
        if !pushed {
          if frame.deps_running {
            set_command_state(frame.file, CsDepsRunning)
          }
          finish_updating(frame.file)
          finish_updating(frame.ofile)
          let _ = stack.unsafe_pop()
          pending_status = Some(frame.dep_status)
        }
      }
      UFUpdate1(frame) => {
        if frame.phase == 1 {
          frame.phase = 0
          let new_status = match pending_status {
            Some(st) => {
              pending_status = None
              st
            }
            None => UsSuccess
          }
          match (frame.cur_du_node, frame.cur_d, frame.cur_odfile) {
            (Some(du_node), Some(d), Some(odfile)) =>
              u1_finish_main_dep(
                frame,
                du_node,
                d,
                odfile,
                frame.cur_mtime,
                frame.cur_saved_dontcare,
                frame.cur_is_intermediate,
                frame.cur_maybe_make,
                new_status,
              )
            _ => ()
          }
        } else if frame.phase == 3 {
          frame.phase = 2
          let new_status = match pending_status {
            Some(st) => {
              pending_status = None
              st
            }
            None => UsSuccess
          }
          match (frame.cur_du_node, frame.cur_d, frame.cur_odfile) {
            (Some(du_node), Some(d), Some(odfile)) =>
              u1_finish_inter_dep(
                frame,
                du_node,
                d,
                odfile,
                frame.cur_mtime,
                frame.cur_saved_dontcare,
                new_status,
              )
            _ => ()
          }
        }
        if frame.phase == 0 {
          let mut suspended = false
          while true {
            if !frame.target_started {
              match frame.target_f {
                None => break
                Some(tf) => {
                  if second_expansion.val {
                    expand_deps(tf)
                  }
                  frame.lastd = None
                  frame.du = tf.deps
                  frame.target_started = true
                }
              }
            }
            match frame.du {
              None => {
                match frame.ad_cur {
                  Some(ad_node) => {
                    frame.target_f = Some(dep_file_resolved(ad_node))
                    frame.ad_cur = ad_node.next
                  }
                  None => frame.target_f = None
                }
                frame.target_started = false
                continue
              }
              Some(du_node) => {
                let d = match du_node.shuf {
                  Some(s) => s
                  None => du_node
                }
                if d.wait_here && frame.running {
                  frame.du = None
                  continue
                }
                let mut dfile = dep_file_resolved(d)
                let mtime = if dfile.last_mtime == UNKNOWN_MTIME {
                  f_mtime(dfile, true)
                } else {
                  dfile.last_mtime
                }
                dfile = dep_file_resolved(d)
                if is_updating(dfile) {
                  report_circular_dep(frame.file, dfile)
                  match frame.lastd {
                    None => frame.file.deps = du_node.next
                    Some(ld) => ld.next = du_node.next
                  }
                  frame.file.deps_tail = None
                  frame.du = du_node.next
                  continue
                }
                file_set_parent(dfile, Some(frame.file))
                let saved_dontcare = dfile.dontcare
                if rebuilding_makefiles.val {
                  dfile.dontcare = frame.file.dontcare
                }
                if dfile.phony || !dfile.intermediate {
                  let odfile = dfile
                  start_updating(odfile)
                  match push_update_file(stack, odfile, frame.depth) {
                    Some(st) =>
                      u1_finish_main_dep(
                        frame,
                        du_node,
                        d,
                        odfile,
                        mtime,
                        saved_dontcare,
                        false,
                        None,
                        st,
                      )
                    None => {
                      frame.cur_du_node = Some(du_node)
                      frame.cur_d = Some(d)
                      frame.cur_odfile = Some(odfile)
                      frame.cur_mtime = mtime
                      frame.cur_saved_dontcare = saved_dontcare
                      frame.cur_is_intermediate = false
                      frame.cur_maybe_make = None
                      frame.phase = 1
                      suspended = true
                      break
                    }
                  }
                } else {
                  frame.has_intermediate = true
                  let maybe_make : Ref[Bool] = { val: frame.must_make, }
                  match
                    push_check_dep(
                      stack,
                      dfile,
                      frame.depth,
                      frame.this_mtime,
                      maybe_make,
                    ) {
                    Some(st) =>
                      u1_finish_main_dep(
                        frame,
                        du_node,
                        d,
                        dfile,
                        mtime,
                        saved_dontcare,
                        true,
                        Some(maybe_make),
                        st,
                      )
                    None => {
                      frame.cur_du_node = Some(du_node)
                      frame.cur_d = Some(d)
                      frame.cur_odfile = Some(dfile)
                      frame.cur_mtime = mtime
                      frame.cur_saved_dontcare = saved_dontcare
                      frame.cur_is_intermediate = true
                      frame.cur_maybe_make = Some(maybe_make)
                      frame.phase = 1
                      suspended = true
                      break
                    }
                  }
                }
              }
            }
          }
          if suspended {
            continue
          }
          // Finished walking all prerequisites (including also_make peers).
          if frame.has_intermediate && (frame.must_make || always_make_flag.val) {
            frame.inter_du = frame.file.deps
            frame.phase = 2
          } else {
            finish_updating(frame.file)
            finish_updating(frame.ofile)
            let st = update_file_1_post(
              frame.file,
              frame.depth_in,
              frame.this_mtime,
              frame.noexist,
              frame.must_make,
              frame.running,
              frame.dep_status,
            )
            let _ = stack.unsafe_pop()
            pending_status = Some(st)
            continue
          }
        }
        if frame.phase == 2 {
          let mut suspended = false
          while frame.inter_du is Some(du_node) {
            let d = match du_node.shuf {
              Some(s) => s
              None => du_node
            }
            if d.wait_here && frame.running {
              frame.inter_du = None
              break
            }
            let mut dfile = dep_file_resolved(d)
            if !dfile.intermediate {
              frame.inter_du = du_node.next
              continue
            }
            let mtime = file_mtime(dfile)
            dfile = dep_file_resolved(d)
            file_set_parent(dfile, Some(frame.file))
            let saved_dontcare = dfile.dontcare
            if rebuilding_makefiles.val {
              dfile.dontcare = frame.file.dontcare
            }
            dfile.considered = 0U
            match push_update_file(stack, dfile, frame.depth) {
              Some(st) =>
                u1_finish_inter_dep(
                  frame, du_node, d, dfile, mtime, saved_dontcare, st,
                )
              None => {
                frame.cur_du_node = Some(du_node)
                frame.cur_d = Some(d)
                frame.cur_odfile = Some(dfile)
                frame.cur_mtime = mtime
                frame.cur_saved_dontcare = saved_dontcare
                frame.phase = 3
                suspended = true
                break
              }
            }
          }
          if !suspended {
            finish_updating(frame.file)
            finish_updating(frame.ofile)
            let st = update_file_1_post(
              frame.file,
              frame.depth_in,
              frame.this_mtime,
              frame.noexist,
              frame.must_make,
              frame.running,
              frame.dep_status,
            )
            let _ = stack.unsafe_pop()
            pending_status = Some(st)
          }
        }
      }
    }
  }
  match pending_status {
    Some(st) => st
    None => UsSuccess
  }
}

///|
/// C: complain() in remake.c (iterative to avoid deep recursion on failing chains).
async fn complain(file_in : File) -> Unit {
  let mut file = file_in
  while true {
    let mut d = file.deps
    let mut next_failed : File? = None
    while d is Some(dep) {
      let df = dep_file_resolved(dep)
      if df.updated &&
        update_status_rank(df.update_status) > update_status_rank(UsNone) &&
        file.no_diag {
        next_failed = Some(df)
        break
      }
      d = dep.next
    }
    match next_failed {
      Some(df) => {
        file = df
        continue
      }
      None => break
    }
  }

  show_goal_error()
  match file.parent {
    Some(parent) =>
      if !keep_going_flag.val {
        fatal(
          None,
          "No rule to make target '\{file.name}', needed by '\{parent.name}'",
        )
      } else {
        error(
          None,
          "*** No rule to make target '\{file.name}', needed by '\{parent.name}'.",
        )
      }
    None =>
      if !keep_going_flag.val {
        fatal(None, "No rule to make target '\{file.name}'")
      } else {
        error(None, "*** No rule to make target '\{file.name}'.")
      }
  }
  file.no_diag = false
}

///|
priv enum UpdatePreResult {
  Done(UpdateStatus)
  Continue(File, File, UInt64, Bool) // (file, ofile, this_mtime, noexist)
}

///|
/// Non-recursive setup phase of update_file_1() (hoisted to shrink recursive async frame).
async fn update_file_1_pre(
  file_in : File,
  depth_in : UInt32,
) -> UpdatePreResult {
  let mut file = file_in
  if isdb(DB_VERBOSE) {
    dbs_print(DB_VERBOSE, depth_in, "Considering target file '\{file.name}'.\n")
  }

  if file.updated {
    if update_status_rank(file.update_status) > update_status_rank(UsNone) {
      if isdb(DB_VERBOSE) {
        dbs_print(
          DB_VERBOSE,
          depth_in,
          "Recently tried and failed to update file '\{file.name}'.\n",
        )
      }
      if file.no_diag && !file.dontcare {
        complain(file)
      }
      return Done(file.update_status)
    }
    if isdb(DB_VERBOSE) {
      dbs_print(
        DB_VERBOSE,
        depth_in,
        "File '\{file.name}' was considered already.\n",
      )
    }
    return Done(UsSuccess)
  }

  match file.command_state {
    CsNotStarted | CsDepsRunning => ()
    CsRunning => {
      if isdb(DB_VERBOSE) {
        dbs_print(DB_VERBOSE, depth_in, "Still updating file '\{file.name}'.\n")
      }
      return Done(UsSuccess)
    }
    CsFinished => {
      if isdb(DB_VERBOSE) {
        dbs_print(
          DB_VERBOSE,
          depth_in,
          "Finished updating file '\{file.name}'.\n",
        )
      }
      return Done(file.update_status)
    }
  }

  file.no_diag = file.dontcare
  start_updating(file)
  let ofile = file
  let depth = depth_in + 1U

  let mut this_mtime = if file.last_mtime == UNKNOWN_MTIME {
    f_mtime(file, true)
  } else {
    file.last_mtime
  }
  file = check_renamed(file)
  let mut noexist = this_mtime == NONEXISTENT_MTIME
  if noexist {
    if isdb(DB_BASIC) {
      if file.phony {
        dbs_print(DB_BASIC, depth, "Target '\{file.name}' is phony.\n")
      } else {
        dbs_print(DB_BASIC, depth, "File '\{file.name}' does not exist.\n")
      }
    }
  } else if is_ordinary_mtime(this_mtime) && file.low_resolution_time {
    let ns = file_timestamp_ns(this_mtime)
    if ns != 0 {
      error(
        None,
        "*** warning: .LOW_RESOLUTION_TIME file '\{file.name}' has a high resolution time stamp",
      )
    }
    this_mtime += FILE_TIMESTAMPS_PER_S - 1UL - ns.to_uint64()
  }

  // Check grouped / also_make peer targets.
  let mut ad = file.also_make
  while ad is Some(ad_dep) && !noexist {
    let mut adfile = dep_file_resolved(ad_dep)
    let fmtime = file_mtime(adfile)
    noexist = fmtime == NONEXISTENT_MTIME
    if noexist {
      adfile = check_renamed(adfile)
      if isdb(DB_BASIC) {
        if adfile.phony {
          dbs_print(
            DB_BASIC,
            depth,
            "Grouped target peer '\{adfile.name}' of file '\{file.name}' is phony.\n",
          )
        } else {
          dbs_print(
            DB_BASIC,
            depth,
            "Grouped target peer '\{adfile.name}' of file '\{file.name}' does not exist.\n",
          )
        }
      }
    } else if fmtime < this_mtime {
      this_mtime = fmtime
    }
    ad = ad_dep.next
  }

  if !file.phony && file.cmds is None && !file.tried_implicit {
    let _ = try_implicit_rule(file, depth)
    file.tried_implicit = true
  }
  if file.cmds is None && !file.is_target {
    match default_file.val {
      Some(df) =>
        match df.cmds {
          Some(dcmds) => {
            if isdb(DB_IMPLICIT) {
              dbs_print(
                DB_IMPLICIT,
                depth,
                "Using default recipe for '\{file.name}'.\n",
              )
            }
            file_set_cmds(file, Some(dcmds))
          }
          None => ()
        }
      None => ()
    }
  }

  Continue(file, ofile, this_mtime, noexist)
}

///|
/// Synchronous helper: check if any double-colon sibling of `dfile` is running.
fn is_dc_running(dfile : File) -> Bool {
  let mut f_dc : File? = Some(dc_base(dfile))
  while f_dc is Some(fcur) {
    if fcur.command_state == CsRunning || fcur.command_state == CsDepsRunning {
      return true
    }
    f_dc = fcur.prev
  }
  false
}

///|
/// Circular dependency diagnostic helper (hoisted out of update_file_1 hot loop).
async fn report_circular_dep(file : File, dfile : File) -> Unit {
  if warn_error(WtCircularDep) {
    fatal(None, "circular \{file.name} <- \{dfile.name} dependency detected")
  }
  if warn_check(WtCircularDep) {
    error(None, "circular \{file.name} <- \{dfile.name} dependency dropped")
  }
}

///|
/// Non-recursive finalization phase of update_file_1().
async fn update_file_1_post(
  file : File,
  depth : UInt32,
  this_mtime : UInt64,
  noexist : Bool,
  must_make_in : Bool,
  running : Bool,
  dep_status : UpdateStatus,
) -> UpdateStatus {
  let mut must_make = must_make_in

  if running {
    set_command_state(file, CsDepsRunning)
    if isdb(DB_VERBOSE) {
      dbs_print(
        DB_VERBOSE,
        depth,
        "The prerequisites of '\{file.name}' are being made.\n",
      )
    }
    return UsSuccess
  }

  if isdb(DB_VERBOSE) {
    dbs_print(
      DB_VERBOSE,
      depth,
      "Finished prerequisites of target file '\{file.name}'.\n",
    )
  }

  if dep_status != UsSuccess {
    file.update_status = if dep_status == UsNone {
      UsFailed
    } else {
      dep_status
    }
    notice_finished_file(file)
    if isdb(DB_VERBOSE) {
      dbs_print(DB_VERBOSE, depth, "Giving up on target file '\{file.name}'.\n")
    }
    if depth == 0U &&
      keep_going_flag.val &&
      !just_print_flag.val &&
      !question_flag.val {
      error(None, "Target '\{file.name}' not remade because of errors.")
    }
    return dep_status
  }

  if file.command_state == CsDepsRunning {
    set_command_state(file, CsNotStarted)
  }

  // Record which prerequisites are more recent than this file, for $?.
  let mut deps_changed = false
  let mut dcur = file.deps
  while dcur is Some(d) {
    let mut dfile = dep_file_resolved(d)
    let d_mtime = if dfile.last_mtime == UNKNOWN_MTIME {
      f_mtime(dfile, true)
    } else {
      dfile.last_mtime
    }
    dfile = dep_file_resolved(d)

    if !d.ignore_mtime {
      if d_mtime == NONEXISTENT_MTIME && !dfile.intermediate {
        must_make = true
      }
      deps_changed = deps_changed || d.changed
    }

    d.changed = d.changed || noexist || d_mtime > this_mtime

    if !noexist && isdb(DB_BASIC | DB_VERBOSE) {
      let dn = dep_name(d)
      if d.ignore_mtime {
        dbs_print(
          DB_VERBOSE,
          depth + 1U,
          "Prerequisite '\{dn}' is order-only for target '\{file.name}'.\n",
        )
      } else if d_mtime == NONEXISTENT_MTIME {
        if dfile.phony {
          dbs_print(
            DB_BASIC,
            depth + 1U,
            "Prerequisite '\{dn}' of target '\{file.name}' is phony.\n",
          )
        } else {
          dbs_print(
            DB_BASIC,
            depth + 1U,
            "Prerequisite '\{dn}' of target '\{file.name}' does not exist.\n",
          )
        }
      } else if d.changed {
        dbs_print(
          DB_BASIC,
          depth + 1U,
          "Prerequisite '\{dn}' is newer than target '\{file.name}'.\n",
        )
      } else {
        dbs_print(
          DB_VERBOSE,
          depth + 1U,
          "Prerequisite '\{dn}' is older than target '\{file.name}'.\n",
        )
      }
    }
    dcur = d.next
  }

  if file.double_colon is Some(_) && file.deps is None {
    must_make = true
    if isdb(DB_BASIC) {
      dbs_print(
        DB_BASIC,
        depth,
        "Target '\{file.name}' is double-colon and has no prerequisites.\n",
      )
    }
  } else if !noexist &&
    file.is_target &&
    !deps_changed &&
    file.cmds is None &&
    !always_make_flag.val {
    must_make = false
    if isdb(DB_VERBOSE) {
      dbs_print(
        DB_VERBOSE,
        depth,
        "No recipe for '\{file.name}' and no prerequisites actually changed.\n",
      )
    }
  } else if !must_make && file.cmds is Some(_) && always_make_flag.val {
    must_make = true
    if isdb(DB_VERBOSE) {
      dbs_print(
        DB_VERBOSE,
        depth,
        "Making '\{file.name}' due to always-make flag.\n",
      )
    }
  }

  if !must_make {
    if isdb(DB_VERBOSE) {
      let extra = if file.name != file.hname {
        "; using VPATH name '\{file.hname}'"
      } else {
        ""
      }
      dbs_print(
        DB_VERBOSE,
        depth,
        "No need to remake target '\{file.name}'\{extra}.\n",
      )
    }

    if !file.notintermediate && !no_intermediates.val {
      file.secondary = true
    }

    notice_finished_file(file)

    let mut f_opt : File? = Some(file)
    while f_opt is Some(f) {
      f.name = f.hname
      f.vars.name = f.name
      f_opt = f.prev
    }
    return UsSuccess
  }

  if isdb(DB_BASIC) {
    dbs_print(DB_BASIC, depth, "Must remake target '\{file.name}'.\n")
  }

  if file.name != file.hname {
    if isdb(DB_BASIC) {
      db_print(DB_BASIC, "  Ignoring VPATH name '\{file.hname}'.\n")
    }
    file.ignore_vpath = true
  }

  remake_file(file)

  if file.command_state != CsFinished {
    if isdb(DB_VERBOSE) {
      dbs_print(DB_VERBOSE, depth, "Recipe of '\{file.name}' is being run.\n")
    }
    return UsSuccess
  }

  if isdb(DB_BASIC) {
    match file.update_status {
      UsFailed =>
        dbs_print(
          DB_BASIC,
          depth,
          "Failed to remake target file '\{file.name}'.\n",
        )
      UsSuccess =>
        dbs_print(
          DB_BASIC,
          depth,
          "Successfully remade target file '\{file.name}'.\n",
        )
      UsQuestion =>
        dbs_print(
          DB_BASIC,
          depth,
          "Target file '\{file.name}' needs to be remade under -q.\n",
        )
      UsNone => ()
    }
  }

  file.updated = true
  file.update_status
}

///|
/// C: notice_finished_file() in remake.c
pub async fn notice_finished_file(file : File) -> Unit {
  let ran = file.command_state == CsRunning
  let mut touched = false

  file.command_state = CsFinished
  file.updated = true

  if touch_flag.val && file.update_status == UsSuccess {
    let mut have_nonrecursing = true
    match file.cmds {
      Some(c) =>
        if c.any_recurse {
          have_nonrecursing = false
          match c.lines_flags {
            Some(lf) =>
              for i = 0; i < c.ncommand_lines; i = i + 1 {
                if (lf[i] & COMMANDS_RECURSE) == 0 {
                  have_nonrecursing = true
                  break
                }
              }
            None => ()
          }
        }
      None => ()
    }
    if have_nonrecursing {
      if file.phony {
        file.update_status = UsSuccess
      } else if file.cmds is Some(_) {
        file.update_status = touch_file(file)
        commands_started.val += 1U
        touched = true
      }
    }
  }

  if file.mtime_before_update == UNKNOWN_MTIME {
    file.mtime_before_update = file.last_mtime
  }

  if (ran && !file.phony) || touched {
    let mut i = 0
    if (question_flag.val || just_print_flag.val || touch_flag.val) &&
      file.cmds is Some(c) {
      match c.lines_flags {
        Some(lf) => {
          i = c.ncommand_lines
          while i > 0 {
            if (lf[i - 1] & COMMANDS_RECURSE) == 0 {
              break
            }
            i -= 1
          }
        }
        None => ()
      }
    } else if file.is_target && file.cmds is None {
      i = 1
    }

    file.last_mtime = if i == 0 { UNKNOWN_MTIME } else { NEW_MTIME }
  }

  match file.double_colon {
    Some(dc) => {
      let mut max_mtime = file.last_mtime
      let mut f_opt : File? = Some(dc)
      let mut all_dc_updated = true
      while f_opt is Some(f) {
        if !f.updated {
          all_dc_updated = false
          break
        }
        if max_mtime != UNKNOWN_MTIME &&
          (f.last_mtime == UNKNOWN_MTIME || f.last_mtime > max_mtime) {
          max_mtime = f.last_mtime
        }
        f_opt = f.prev
      }
      if all_dc_updated {
        let mut f_opt2 : File? = Some(dc)
        while f_opt2 is Some(f) {
          f.last_mtime = max_mtime
          f_opt2 = f.prev
        }
      }
    }
    None => ()
  }

  if ran && file.update_status != UsNone {
    let mut d = file.also_make
    while d is Some(dep) {
      let df = dep_file_resolved(dep)
      df.command_state = CsFinished
      df.updated = true
      df.update_status = file.update_status
      if !df.phony {
        let _ = f_mtime(df, false)
        if just_print_flag.val {
          df.last_mtime = NEW_MTIME
        }
      }
      d = dep.next
    }
    if file.tried_implicit && file.also_make is Some(_) {
      check_also_make(file)
    }
  } else if file.update_status == UsNone {
    file.update_status = UsSuccess
  }
}

///|
/// C: touch_file() in remake.c
async fn touch_file(file : File) -> UpdateStatus {
  if !run_silent.val {
    message(false, "touch \{file.name}")
  }
  if just_print_flag.val {
    return UsSuccess
  }
  if ar_name_quick(file.name) && ar_name(file.name) {
    return if ar_touch(file.name) != 0 { UsFailed } else { UsSuccess }
  }
  match os_touch_file(file.name) {
    Ok(_) => UsSuccess
    Err((phase, msg)) => {
      perror_with_name("touch: \{phase}: ", file.name, msg)
      UsFailed
    }
  }
}

///|
/// C: remake_file() in remake.c
async fn remake_file(file : File) -> Unit {
  match file.cmds {
    None =>
      if file.phony {
        file.update_status = UsSuccess
      } else if file.is_target {
        file.update_status = UsSuccess
      } else {
        if !rebuilding_makefiles.val || !file.dontcare {
          complain(file)
        }
        file.update_status = UsFailed
      }
    Some(cmds) => {
      chop_commands(Some(cmds))
      if !touch_flag.val || cmds.any_recurse {
        execute_file_commands(file)
        return
      }
      file.update_status = UsSuccess
    }
  }
  notice_finished_file(file)
}

///|
/// Format a finite Double like C's `printf("%.*g", prec, v)` (1 <= prec <= 15).
pub fn format_printf_g(v_in : Double, prec_in : Int32) -> String {
  let prec = if prec_in < 1 { 1 } else if prec_in > 15 { 15 } else { prec_in }
  if v_in.is_nan() {
    return "nan"
  }
  if v_in.is_inf() {
    return if v_in < 0.0 { "-inf" } else { "inf" }
  }
  if v_in == 0.0 {
    return "0"
  }
  let neg = v_in < 0.0
  let mut m = if neg { -v_in } else { v_in }
  let mut exp : Int32 = 0
  while m >= 1.0e16 {
    m /= 1.0e16
    exp += 16
  }
  while m >= 10.0 {
    m /= 10.0
    exp += 1
  }
  while m < 1.0e-15 {
    m *= 1.0e16
    exp -= 16
  }
  while m < 1.0 {
    m *= 10.0
    exp -= 1
  }
  let mut scale = 1.0
  let mut limit : Int64 = 10L
  for _i = 1; _i < prec; _i = _i + 1 {
    scale *= 10.0
    limit *= 10L
  }
  let mut digits = (m * scale + 0.5).to_int64()
  if digits >= limit {
    digits = digits / 10L
    exp += 1
  }
  // Convert `digits` to a `prec`-character decimal string.
  let ds_raw = digits.to_string()
  let ds = if ds_raw.length() < prec {
    let pad = StringBuilder(capacity=prec)
    for _k = ds_raw.length(); _k < prec; _k = _k + 1 {
      pad.write_char('0')
    }
    pad.write_string(ds_raw)
    pad.to_string()
  } else {
    ds_raw
  }
  let mut tlen = ds.length()
  while tlen > 1 && ds[tlen - 1] == '0' {
    tlen -= 1
  }
  let trimmed = str_slice(ds, 0, tlen)
  let sb = StringBuilder()
  if neg {
    sb.write_char('-')
  }
  if exp < -4 || exp >= prec {
    // Scientific notation: d[.ddd]e[+-]dd
    sb.write_substring(trimmed, 0, 1)
    if trimmed.length() > 1 {
      sb.write_char('.')
      sb.write_substring(trimmed, 1, trimmed.length() - 1)
    }
    sb.write_char('e')
    let abs_exp = if exp < 0 {
      sb.write_char('-')
      -exp
    } else {
      sb.write_char('+')
      exp
    }
    if abs_exp < 10 {
      sb.write_char('0')
    }
    sb.write_string(abs_exp.to_string())
  } else if exp < 0 {
    // Fixed notation < 1: 0.00...digits
    sb.write_string("0.")
    for _z = 0; _z < -exp - 1; _z = _z + 1 {
      sb.write_char('0')
    }
    sb.write_string(trimmed)
  } else {
    let int_digits = exp + 1
    if trimmed.length() <= int_digits {
      sb.write_string(trimmed)
      for _z = trimmed.length(); _z < int_digits; _z = _z + 1 {
        sb.write_char('0')
      }
    } else {
      sb.write_substring(trimmed, 0, int_digits)
      sb.write_char('.')
      sb.write_substring(trimmed, int_digits, trimmed.length() - int_digits)
    }
  }
  sb.to_string()
}

///|
/// Format floating-point seconds into the future matching remake.c:1562-1565.
pub fn format_skew_seconds(from_now : Double) -> String {
  if from_now >= 100.0 && from_now < 18446744073709551615.0 {
    from_now.to_uint64().to_string()
  } else {
    format_printf_g(from_now, 2)
  }
}

///|
/// C: f_mtime() in remake.c
pub async fn f_mtime(file_in : File, search : Bool) -> UInt64 {
  let mut file = file_in
  let mut mtime : UInt64 = NONEXISTENT_MTIME

  if ar_name_quick(file.name) && ar_name(file.name) {
    let (arname, memname) = ar_parse_name(file.name)
    let memmtime = name_mtime(memname)

    let mut arfile = match lookup_file(arname) {
      Some(af) => af
      None => enter_file(arname)
    }
    mtime = f_mtime(arfile, search)
    arfile = check_renamed(arfile)
    if search && arfile.hname != arname {
      let new_name = arfile.hname + "(" + memname + ")"
      if arfile.name == arfile.hname {
        rename_file(file, new_name)
      } else {
        rehash_file(file, new_name)
      }
      file = check_renamed(file)
    }

    file.low_resolution_time = true

    if mtime == NONEXISTENT_MTIME {
      return NONEXISTENT_MTIME
    }

    let member_date = ar_member_date(file.hname)
    if member_date == -1L ||
      (
        memmtime != NONEXISTENT_MTIME &&
        file_timestamp_s(memmtime).reinterpret_as_int64() > member_date
      ) {
      mtime = NONEXISTENT_MTIME
    } else {
      mtime = file_timestamp_cons(Some(file.hname), member_date, 0)
    }
  } else {
    mtime = name_mtime(file.name)

    if mtime == NONEXISTENT_MTIME && search && !file.ignore_vpath {
      let mut found_name : String? = None
      let mut found_mtime : UInt64 = UNKNOWN_MTIME
      let vfound = if vpaths.val is Some(_) || general_vpath.val is Some(_) {
        vpath_search(file.name)
      } else {
        None
      }
      match vfound {
        Some((vname, vmtime, _, _)) => {
          found_name = Some(vname)
          found_mtime = vmtime
        }
        None =>
          if file.name.length() >= 2 &&
            file.name[0] == '-' &&
            file.name[1] == 'l' {
            match library_search(file.name) {
              Some((lname, lmtime)) => {
                found_name = Some(lname)
                found_mtime = lmtime
              }
              None => ()
            }
          }
      }

      match found_name {
        Some(name) => {
          if found_mtime != UNKNOWN_MTIME {
            file.last_mtime = found_mtime
            mtime = found_mtime
          }
          let dir_len = name.length() - file.name.length() - 1
          if dir_len >= 0 && gpath_search(name, dir_len) {
            rename_file(file, name)
            file = check_renamed(file)
            return file_mtime(file)
          }
          rehash_file(file, name)
          file = check_renamed(file)
          if mtime != OLD_MTIME && mtime != NEW_MTIME {
            mtime = name_mtime(name)
          }
        }
        None => ()
      }
    }
  }

  // Clock skew detection.
  if !clock_skew_detected.val &&
    mtime != NONEXISTENT_MTIME &&
    mtime != NEW_MTIME &&
    !file.updated {
    if adjusted_now.val < mtime {
      let (now, resolution) = file_timestamp_now()
      adjusted_now.val = now + (resolution - 1).to_uint64()
      if adjusted_now.val < mtime {
        let diff_s = file_timestamp_s(mtime).to_double() -
          file_timestamp_s(now).to_double()
        let diff_ns = (file_timestamp_ns(mtime) - file_timestamp_ns(now)).to_double() /
          1.0e9
        let from_now = diff_s + diff_ns
        let s = format_skew_seconds(from_now)
        error(
          None,
          "warning: file '\{file.name}' has modification time \{s} s in the future",
        )
        clock_skew_detected.val = true
      }
    }
  }

  // Store mtime into double-colon entries with matching updated state.
  let mut f_opt : File? = Some(dc_base(file))
  let propagate_timestamp = dc_base(file).updated
  while f_opt is Some(f) {
    if mtime != NONEXISTENT_MTIME &&
      f.command_state == CsNotStarted &&
      !f.tried_implicit &&
      f.intermediate {
      f.intermediate = false
    }
    if f.updated == propagate_timestamp {
      f.last_mtime = mtime
    }
    f_opt = f.prev
  }

  mtime
}

///|
/// C: name_mtime() in remake.c
pub async fn name_mtime(name : String) -> UInt64 {
  let mut mtime : UInt64 = match
    os_stat_mtime_result(name, follow_symlink=true) {
    Ok(Some((sec, nsec))) => file_timestamp_cons(Some(name), sec, nsec)
    Ok(None) => NONEXISTENT_MTIME
    Err(emsg) => {
      perror_with_name("stat: ", name, emsg)
      return NONEXISTENT_MTIME
    }
  }

  if check_symlink_flag.val {
    let mut cur = name
    for _hop = 0; _hop < 40; _hop = _hop + 1 {
      match os_file_kind_result(cur, follow_symlink=false) {
        Ok(Some(@afs.SymLink)) => {
          match os_stat_mtime_result(cur, follow_symlink=false) {
            Ok(Some((sec, nsec))) => {
              let ltime = file_timestamp_cons(Some(cur), sec, nsec)
              if ltime > mtime {
                mtime = ltime
              }
            }
            Ok(None) => break
            Err(emsg) => {
              perror_with_name("lstat: ", cur, emsg)
              break
            }
          }
          match os_readlink_result(cur) {
            Ok(target) =>
              if target.length() == 0 {
                break
              } else if target[0] == '/' {
                cur = target
              } else {
                let slash = str_rindex_char(cur, '/'.to_int())
                cur = if slash < 0 {
                  target
                } else {
                  str_slice(cur, 0, slash + 1) + target
                }
              }
            Err(emsg) => {
              perror_with_name("readlink: ", cur, emsg)
              break
            }
          }
        }
        Ok(_) => break
        Err(emsg) => {
          perror_with_name("lstat: ", cur, emsg)
          break
        }
      }
    }
  }

  mtime
}

///|
/// C: library_search() in remake.c
async fn library_search(lib_arg : String) -> (String, UInt64)? {
  let dirs : FixedArray[String] = ["/lib", "/usr/lib", "/usr/local/lib"]
  let libpatterns = allocated_expand_variable(".LIBPATTERNS")
  let lib = str_slice(lib_arg, 2, lib_arg.length())

  let mut best_file : String? = None
  let mut best_mtime : UInt64 = UNKNOWN_MTIME
  let mut best_vpath : Int32 = 0x7FFF_FFFF
  let mut best_path : Int32 = 0x7FFF_FFFF

  let mut pos = 0
  while find_next_token(libpatterns, pos) is Some((ts, te)) {
    pos = te
    let pat = str_slice(libpatterns, ts, te)
    let (unq, pct) = find_percent(pat)
    if pct < 0 {
      error(None, ".LIBPATTERNS element '\{pat}' is not a pattern")
      continue
    }
    let libbuf = str_slice(unq, 0, pct) +
      lib +
      str_slice(unq, pct + 1, unq.length())

    // 1. Check current directory first.
    let cur_mtime = name_mtime(libbuf)
    if cur_mtime != NONEXISTENT_MTIME {
      return Some((libbuf, cur_mtime))
    }

    // 2. Check VPATH.
    match vpath_search(libbuf) {
      Some((vf, vmtime, vpath_idx, path_idx)) =>
        if best_file is None ||
          vpath_idx < best_vpath ||
          (vpath_idx == best_vpath && path_idx < best_path) {
          best_file = Some(vf)
          best_mtime = vmtime
          best_vpath = vpath_idx
          best_path = path_idx
        }
      None => ()
    }

    // 3. Check standard library directories (higher vpath_index than VPATH).
    let base_idx = 0x7FFF_0000
    for i = 0; i < dirs.length(); i = i + 1 {
      let cand = dirs[i] + "/" + libbuf
      let cmtime = name_mtime(cand)
      if cmtime != NONEXISTENT_MTIME {
        let idx = base_idx + i
        if best_file is None || idx < best_vpath {
          best_file = Some(cand)
          best_mtime = cmtime
          best_vpath = idx
        }
      }
    }
  }

  match best_file {
    Some(f) => Some((f, best_mtime))
    None => None
  }
}
