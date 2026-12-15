// Prerequisite shuffle support (port of shuffle.c / shuffle.h).

///|
priv enum ShuffleMode {
  SmNone
  SmRandom
  SmReverse
  SmIdentity
}

///|
let shuffle_mode : Ref[ShuffleMode] = { val: SmNone, }

///|
let shuffle_seed : Ref[UInt32] = { val: 0U, }

///|
let shuffle_strval : Ref[String] = { val: "", }

///|
pub fn reset_shuffle_globals() -> Unit {
  shuffle_mode.val = SmNone
  shuffle_seed.val = 0U
  shuffle_strval.val = ""
}

///|
/// C: shuffle_get_mode() in shuffle.c
pub fn shuffle_get_mode() -> String? {
  if shuffle_strval.val.length() == 0 {
    None
  } else {
    Some(shuffle_strval.val)
  }
}

///|
/// C: shuffle_set_mode() in shuffle.c
pub async fn shuffle_set_mode(cmdarg : String) -> Unit {
  if strcasecmp_ascii(cmdarg, "reverse") == 0 {
    shuffle_mode.val = SmReverse
    shuffle_strval.val = "reverse"
  } else if strcasecmp_ascii(cmdarg, "identity") == 0 {
    shuffle_mode.val = SmIdentity
    shuffle_strval.val = "identity"
  } else if strcasecmp_ascii(cmdarg, "none") == 0 {
    shuffle_mode.val = SmNone
    shuffle_strval.val = ""
  } else {
    if strcasecmp_ascii(cmdarg, "random") == 0 {
      shuffle_seed.val = make_rand()
    } else {
      let (val, err) = make_toui(cmdarg)
      match err {
        Some(emsg) => fatal(None, "invalid shuffle mode: \{emsg}: '\{cmdarg}'")
        None => shuffle_seed.val = val
      }
    }
    shuffle_mode.val = SmRandom
    shuffle_strval.val = shuffle_seed.val.to_string()
  }
}

///|
fn[T] apply_shuffle_array(arr : Array[T]) -> Unit {
  let len = arr.length()
  match shuffle_mode.val {
    SmNone | SmIdentity => ()
    SmReverse => {
      let half = len / 2
      for i = 0; i < half; i = i + 1 {
        let j = len - 1 - i
        let t = arr[i]
        arr[i] = arr[j]
        arr[j] = t
      }
    }
    SmRandom =>
      if len > 0 {
        let ulen = len.reinterpret_as_uint()
        for i = 0; i < len; i = i + 1 {
          let j = (make_rand() % ulen).reinterpret_as_int()
          if i == j {
            continue
          }
          let t = arr[i]
          arr[i] = arr[j]
          arr[j] = t
        }
      }
  }
}

///|
/// C: shuffle_deps() in shuffle.c
fn shuffle_deps(deps : Dep?) -> Unit {
  let da : Array[Dep] = []
  let mut cur = deps
  while cur is Some(d) {
    if d.wait_here {
      return
    }
    da.push(d)
    cur = d.next
  }
  if da.length() == 0 {
    return
  }
  apply_shuffle_array(da)
  cur = deps
  let mut idx = 0
  while cur is Some(d) {
    d.shuf = Some(da[idx])
    idx += 1
    cur = d.next
  }
}

///|
/// C: shuffle_deps() for GoalDep chain
fn shuffle_goaldeps(goals : GoalDep?) -> Unit {
  let da : Array[GoalDep] = []
  let mut cur = goals
  while cur is Some(g) {
    if g.wait_here {
      return
    }
    da.push(g)
    cur = g.next
  }
  if da.length() == 0 {
    return
  }
  apply_shuffle_array(da)
  cur = goals
  let mut idx = 0
  while cur is Some(g) {
    g.shuf = Some(da[idx])
    idx += 1
    cur = g.next
  }
}

///|
/// C: shuffle_file_deps_recursive() in shuffle.c
fn shuffle_file_deps_recursive(f_opt : File?) -> Unit {
  let f = match f_opt {
    Some(file) => file
    None => return
  }
  if f.was_shuffled {
    return
  }
  f.was_shuffled = true
  shuffle_deps(f.deps)
  let mut cur = f.deps
  while cur is Some(d) {
    shuffle_file_deps_recursive(d.file)
    cur = d.next
  }
}

///|
/// C: shuffle_deps_recursive() in shuffle.c
pub fn shuffle_deps_recursive(deps : Dep?) -> Unit {
  match shuffle_mode.val {
    SmNone => return
    SmRandom => {
      if not_parallel.val {
        return
      }
      make_seed(shuffle_seed.val)
    }
    _ => if not_parallel.val { return }
  }
  shuffle_deps(deps)
  let mut cur = deps
  while cur is Some(d) {
    shuffle_file_deps_recursive(d.file)
    cur = d.next
  }
}

///|
/// C: shuffle_goaldeps_recursive() in shuffle.h / shuffle.c
pub fn shuffle_goaldeps_recursive(goals : GoalDep?) -> Unit {
  match shuffle_mode.val {
    SmNone => return
    SmRandom => {
      if not_parallel.val {
        return
      }
      make_seed(shuffle_seed.val)
    }
    _ => if not_parallel.val { return }
  }
  shuffle_goaldeps(goals)
  let mut cur = goals
  while cur is Some(g) {
    shuffle_file_deps_recursive(g.file)
    cur = g.next
  }
}
