// Command structures, automatic variables, and command chopping (port of commands.c / commands.h).

///|
/// Bits in Commands.lines_flags (commands.h).
pub const COMMANDS_RECURSE : Int32 = 1 // Recurses: + or $(MAKE).

///|
pub const COMMANDS_SILENT : Int32 = 2 // Silent: @.

///|
pub const COMMANDS_NOERROR : Int32 = 4 // No errors: -.

///|
pub const RECIPEPREFIX_DEFAULT : Int32 = 9 // '\t'

///|
/// Commands to execute for a target or pattern rule (struct commands in commands.h).
pub(all) struct Commands {
  mut fileinfo : Floc
  mut commands : String
  mut command_lines : Array[String]?
  mut lines_flags : Array[Int32]?
  mut ncommand_lines : Int32
  mut recipe_prefix : Int32
  mut any_recurse : Bool
}

///|
pub fn Commands::new(
  fileinfo : Floc,
  commands : String,
  recipe_prefix~ : Int32 = RECIPEPREFIX_DEFAULT,
) -> Commands {
  {
    fileinfo,
    commands,
    command_lines: None,
    lines_flags: None,
    ncommand_lines: 0,
    recipe_prefix,
    any_recurse: false,
  }
}

///|
/// C: handling_fatal_signal in commands.c
pub let handling_fatal_signal : Ref[Bool] = { val: false, }

///|
/// Reset commands module globals.
pub fn reset_commands_globals() -> Unit {
  handling_fatal_signal.val = false
}

///|
/// C: set_file_variables() in commands.c
/// Set FILE's automatic variables: @, %, *, <, +, ^, ?, |.
/// (Their D and F variants are defined globally via define_automatic_variables.)
pub async fn set_file_variables(file : File, stem_in : String?) -> Unit {
  // Ensure file's variable set is initialized.
  if file.vars.variables is None {
    initialize_file_variables(file.vars, false)
  }

  let (at, percent) : (String, String) = if ar_name(file.name) {
    let lp = str_index_char(file.name, 0, '('.to_int())
    let a = str_slice(file.name, 0, lp)
    let p = str_slice(file.name, lp + 1, file.name.length() - 1)
    (a, p)
  } else {
    (file.name, "")
  }

  // $* is the stem from an implicit or static pattern rule.
  let star : String = match stem_in {
    Some(s) => s
    None => {
      // Strip any suffix in .SUFFIXES from target (or archive member) name.
      let name = if ar_name(file.name) {
        let lp = str_index_char(file.name, 0, '('.to_int())
        str_slice(file.name, lp + 1, file.name.length() - 1)
      } else {
        file.name
      }
      let nlen = name.length()
      let mut found_stem : String? = None
      let sfx_file = enter_file(".SUFFIXES")
      let mut d = sfx_file.deps
      while d is Some(dep) {
        let dn = dep_name(dep)
        let slen = dn.length()
        if nlen > slen && str_slice(name, nlen - slen, nlen) == dn {
          found_stem = Some(str_slice(name, 0, nlen - slen))
          break
        }
        d = dep.next
      }
      let res = match found_stem {
        Some(st) => st
        None => ""
      }
      file.stem = Some(res)
      res
    }
  }

  // $< is the first non-order-only dependency.
  let mut less = ""
  let mut d = file.deps
  while d is Some(dep) {
    if !dep.ignore_mtime &&
      !dep.ignore_automatic_vars &&
      !dep.need_2nd_expansion {
      less = dep_name(dep)
      break
    }
    d = dep.next
  }

  // If commands came from .DEFAULT, $< is the same as $@.
  match (file.cmds, default_file.val) {
    (Some(fc), Some(df)) =>
      match df.cmds {
        Some(dc) => if physical_equal(fc, dc) { less = at }
        None => ()
      }
    _ => ()
  }

  let _ = define_variable_for_file("<", less, OAutomatic, false, file)
  let _ = define_variable_for_file("*", star, OAutomatic, false, file)
  let _ = define_variable_for_file("@", at, OAutomatic, false, file)
  let _ = define_variable_for_file("%", percent, OAutomatic, false, file)

  // Compute $+ (all non-order-only deps including duplicates).
  let plus_sb = StringBuilder()
  let mut plus_first = true
  let mut cur = file.deps
  while cur is Some(dep) {
    if !dep.ignore_mtime &&
      !dep.need_2nd_expansion &&
      !dep.ignore_automatic_vars {
      let raw = dep_name(dep)
      let c = if ar_name(raw) {
        let lp = str_index_char(raw, 0, '('.to_int())
        str_slice(raw, lp + 1, raw.length() - 1)
      } else {
        raw
      }
      if !plus_first {
        plus_sb.write_char(' ')
      }
      plus_sb.write_string(c)
      plus_first = false
    }
    cur = dep.next
  }
  let _ = define_variable_for_file(
    "+",
    plus_sb.to_string(),
    OAutomatic,
    false,
    file,
  )

  // Deduplicate deps for $^, $?, $|.
  // If a dep appears both as order-only and normal, upgrade both to normal.
  let dep_map : Map[String, Dep] = Map([])
  cur = file.deps
  while cur is Some(dep) {
    if !dep.need_2nd_expansion && !dep.ignore_automatic_vars {
      let key = dep_name(dep)
      match dep_map.get(key) {
        None => dep_map[key] = dep
        Some(hd) =>
          if dep.ignore_mtime != hd.ignore_mtime {
            dep.ignore_mtime = false
            hd.ignore_mtime = false
          }
      }
    }
    cur = dep.next
  }

  let caret_sb = StringBuilder()
  let mut caret_first = true
  let qmark_sb = StringBuilder()
  let mut qmark_first = true
  let bar_sb = StringBuilder()
  let mut bar_first = true

  cur = file.deps
  while cur is Some(dep) {
    if !dep.need_2nd_expansion && !dep.ignore_automatic_vars {
      let key = dep_name(dep)
      let is_first = match dep_map.get(key) {
        Some(hd) => physical_equal(hd, dep)
        None => false
      }
      if is_first {
        let c = if ar_name(key) {
          let lp = str_index_char(key, 0, '('.to_int())
          str_slice(key, lp + 1, key.length() - 1)
        } else {
          key
        }
        if dep.ignore_mtime {
          if !bar_first {
            bar_sb.write_char(' ')
          }
          bar_sb.write_string(c)
          bar_first = false
        } else {
          if !caret_first {
            caret_sb.write_char(' ')
          }
          caret_sb.write_string(c)
          caret_first = false
          if dep.changed || always_make_flag.val {
            if !qmark_first {
              qmark_sb.write_char(' ')
            }
            qmark_sb.write_string(c)
            qmark_first = false
          }
        }
      }
    }
    cur = dep.next
  }

  let _ = define_variable_for_file(
    "^",
    caret_sb.to_string(),
    OAutomatic,
    false,
    file,
  )
  let _ = define_variable_for_file(
    "?",
    qmark_sb.to_string(),
    OAutomatic,
    false,
    file,
  )
  let _ = define_variable_for_file(
    "|",
    bar_sb.to_string(),
    OAutomatic,
    false,
    file,
  )
}

///|
/// C: chop_commands() in commands.c
/// Chop cmds.commands into individual command lines and compute lines_flags & any_recurse.
pub async fn chop_commands(cmds_opt : Commands?) -> Unit {
  let cmds = match cmds_opt {
    None => return
    Some(c) => if c.command_lines is Some(_) { return } else { c }
  }

  let lines : Array[String] = []
  let raw = cmds.commands
  let rlen = raw.length()

  if one_shell.val {
    if rlen > 0 && raw[rlen - 1] == '\n' {
      lines.push(str_slice(raw, 0, rlen - 1))
    } else {
      lines.push(raw)
    }
  } else {
    let mut p = 0
    while p < rlen {
      let mut search = p
      let mut end = rlen
      while true {
        let nl = str_index_char(raw, search, '\n'.to_int())
        if nl < 0 {
          end = rlen
          break
        }
        if nl > p && raw[nl - 1] == '\\' {
          let mut backslash = true
          let mut b = nl - 2
          while b >= p && raw[b] == '\\' {
            backslash = !backslash
            b -= 1
          }
          if backslash {
            search = nl + 1
            continue
          }
        }
        end = nl
        break
      }
      if lines.length() == 65535 {
        fatal(Some(cmds.fileinfo), "recipe has too many lines (limit 65535)")
      }
      lines.push(str_slice(raw, p, end))
      p = if end < rlen { end + 1 } else { rlen }
    }
  }

  let nlines = lines.length()
  let flags_arr : Array[Int32] = Array(capacity=nlines)
  let mut any_rec = false

  for i = 0; i < nlines; i = i + 1 {
    let line = lines[i]
    let llen = line.length()
    let mut flags = 0
    let mut idx = 0
    while idx < llen {
      let ch = line[idx].to_int()
      if is_blank(ch) {
        idx += 1
      } else if ch == '+'.to_int() {
        flags = flags | COMMANDS_RECURSE
        idx += 1
      } else if ch == '@'.to_int() {
        flags = flags | COMMANDS_SILENT
        idx += 1
      } else if ch == '-'.to_int() {
        flags = flags | COMMANDS_NOERROR
        idx += 1
      } else {
        break
      }
    }
    if (flags & COMMANDS_RECURSE) == 0 {
      if str_find_from(line, "$(MAKE)", idx) >= 0 ||
        str_find_from(line, "${MAKE}", idx) >= 0 {
        flags = flags | COMMANDS_RECURSE
      }
    }
    flags_arr.push(flags)
    if (flags & COMMANDS_RECURSE) != 0 {
      any_rec = true
    }
  }

  cmds.ncommand_lines = nlines
  cmds.command_lines = Some(lines)
  cmds.lines_flags = Some(flags_arr)
  cmds.any_recurse = any_rec
}

///|
/// C: delete_target() in commands.c
/// Delete FILE unless it's precious or phony, and its mtime has changed since last_mtime.
pub async fn delete_target(file : File, on_behalf_of : String?) -> Unit {
  if file.precious || file.phony {
    return
  }
  if ar_name(file.name) {
    let file_date = if file.last_mtime == NONEXISTENT_MTIME {
      -1L
    } else {
      file_timestamp_s(file.last_mtime).reinterpret_as_int64()
    }
    if ar_member_date(file.name) != file_date {
      match on_behalf_of {
        Some(who) =>
          error(
            None,
            "*** [\{who}] Archive member '\{file.name}' may be bogus; not deleted",
          )
        None =>
          error(
            None,
            "*** Archive member '\{file.name}' may be bogus; not deleted",
          )
      }
    }
    return
  }
  match os_file_kind(file.name) {
    Some(@xfs.Regular) =>
      match os_stat_mtime(file.name) {
        Some((sec, nsec)) => {
          let mtime = file_timestamp_cons(Some(file.name), sec, nsec)
          if mtime != file.last_mtime {
            match on_behalf_of {
              Some(who) =>
                error(None, "*** [\{who}] deleting file '\{file.name}'")
              None => error(None, "*** deleting file '\{file.name}'")
            }
            os_remove_file(file.name) catch {
              err =>
                if !os_is_not_found(err) {
                  perror_with_name("unlink: ", file.name, os_error_message(err))
                }
            }
          }
        }
        None => ()
      }
    _ => ()
  }
}

///|
/// C: delete_child_targets() helper in commands.c (file-based helper for WP2; Job/Child integrated in WP3).
pub async fn delete_file_targets(file : File) -> Unit {
  delete_target(file, None)
  let mut d = file.also_make
  while d is Some(dep) {
    match dep.file {
      Some(af) => delete_target(af, Some(file.name))
      None => ()
    }
    d = dep.next
  }
}

///|
/// C: execute_file_commands() in commands.c
/// Prepare automatic variables and launch recipe execution for FILE.
pub async fn execute_file_commands(file : File) -> Unit {
  let cmds = match file.cmds {
    Some(c) => c
    None => {
      set_command_state(file, CsRunning)
      file.update_status = UsSuccess
      notice_finished_file(file)
      return
    }
  }
  let raw = cmds.commands
  let rlen = raw.length()
  let mut has_cmd = false
  for i = 0; i < rlen; i = i + 1 {
    let ch = raw[i].to_int()
    if !is_space(ch) &&
      ch != '-'.to_int() &&
      ch != '@'.to_int() &&
      ch != '+'.to_int() {
      has_cmd = true
      break
    }
  }
  if !has_cmd {
    set_command_state(file, CsRunning)
    file.update_status = UsSuccess
    notice_finished_file(file)
    return
  }

  initialize_file_variables(file.vars, false)
  set_file_variables(file, file.stem)
  new_job(file)
}

///|
/// C: fatal_error_signal() in commands.c
pub async fn fatal_error_signal(sig : Int32) -> Unit {
  handling_fatal_signal.val = true
  remove_intermediates(sig)
  die(MAKE_FAILURE)
}

///|
/// Format commands block matching print_commands() in commands.c.
pub fn format_commands(cmds : Commands) -> String {
  let sb = StringBuilder()
  sb.write_string("#  recipe to execute")
  match cmds.fileinfo.filenm {
    None => sb.write_string(" (built-in):\n")
    Some(nm) =>
      sb.write_string(" (from '\{nm}', line \{cmds.fileinfo.lineno}):\n")
  }
  let s = cmds.commands
  let len = s.length()
  let mut pos = 0
  let pfx_char = cmd_prefix.val.unsafe_to_char()
  while pos < len {
    let mut end = pos
    let mut bs = false
    while end < len {
      let ch = s[end]
      if ch == '\n' && !bs {
        break
      }
      bs = if ch == '\\' { !bs } else { false }
      end += 1
    }
    sb.write_char(pfx_char)
    sb.write_string(str_slice(s, pos, end))
    sb.write_char('\n')
    pos = if end < len && s[end] == '\n' { end + 1 } else { end }
  }
  sb.to_string()
}

///|
/// C: print_commands() in commands.c
pub async fn print_commands(cmds : Commands) -> Unit {
  outputs(false, format_commands(cmds))
}
