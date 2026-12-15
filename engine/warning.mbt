// Warning flags and .WARNINGS support (port of warning.c / warning.h).

///|
#derive(Eq)
pub(all) enum WarningType {
  WtCircularDep // 0: A target depends on itself
  WtInvalidRef // 1: Reference an invalid variable name
  WtInvalidVar // 2: Assign to an invalid variable name
  WtUndefinedVar // 3: Reference an undefined variable name
}

///|
const WT_MAX : Int32 = 4

///|
fn warning_type_index(wt : WarningType) -> Int32 {
  match wt {
    WtCircularDep => 0
    WtInvalidRef => 1
    WtInvalidVar => 2
    WtUndefinedVar => 3
  }
}

///|
fn index_to_warning_type(i : Int32) -> WarningType {
  match i {
    0 => WtCircularDep
    1 => WtInvalidRef
    2 => WtInvalidVar
    _ => WtUndefinedVar
  }
}

///|
#derive(Eq)
pub(all) enum WarningAction {
  WUnset
  WIgnore
  WWarn
  WError
}

///|
fn warning_action_rank(a : WarningAction) -> Int32 {
  match a {
    WUnset => 0
    WIgnore => 1
    WWarn => 2
    WError => 3
  }
}

///|
pub struct WarningData {
  mut global : WarningAction
  actions : FixedArray[WarningAction]
}

///|
fn WarningData::new() -> WarningData {
  { global: WUnset, actions: FixedArray::make(WT_MAX, WUnset), }
}

///|
fn WarningData::clear(self : WarningData) -> Unit {
  self.global = WUnset
  for i = 0; i < WT_MAX; i = i + 1 {
    self.actions[i] = WUnset
  }
}

///|
fn WarningData::copy(self : WarningData) -> WarningData {
  let d = WarningData::new()
  d.global = self.global
  for i = 0; i < WT_MAX; i = i + 1 {
    d.actions[i] = self.actions[i]
  }
  d
}

///|
let warnings : FixedArray[WarningAction] = FixedArray::make(WT_MAX, WIgnore)

///|
let warn_default : WarningData = WarningData::new()

///|
let warn_variable : WarningData = WarningData::new()

///|
let warn_flag : WarningData = WarningData::new()

///|
let w_action_names : FixedArray[String] = ["", "ignore", "warn", "error"]

///|
let w_type_names : FixedArray[String] = [
  "circular-dep", "invalid-ref", "invalid-var", "undefined-var",
]

///|
/// C: set_warnings() in warning.c
fn set_warnings() -> Unit {
  for wt = 0; wt < WT_MAX; wt = wt + 1 {
    warnings[wt] = if warn_flag.actions[wt] != WUnset {
      warn_flag.actions[wt]
    } else if warn_flag.global != WUnset {
      warn_flag.global
    } else if warn_variable.actions[wt] != WUnset {
      warn_variable.actions[wt]
    } else if warn_variable.global != WUnset {
      warn_variable.global
    } else {
      warn_default.actions[wt]
    }
  }
}

///|
/// C: warn_init() in warning.c
pub fn warn_init() -> Unit {
  warn_default.clear()
  warn_variable.clear()
  warn_flag.clear()
  warn_default.global = WWarn
  warn_default.actions[0] = WWarn // circular-dep
  warn_default.actions[1] = WWarn // invalid-ref
  warn_default.actions[2] = WWarn // invalid-var
  warn_default.actions[3] = WIgnore // undefined-var
  set_warnings()
}

///|
pub fn warn_get(wt : WarningType) -> WarningAction {
  warnings[warning_type_index(wt)]
}

///|
pub fn warn_set(wt : WarningType, act : WarningAction) -> Unit {
  warnings[warning_type_index(wt)] = act
}

///|
pub fn warn_check(wt : WarningType) -> Bool {
  warning_action_rank(warn_get(wt)) > warning_action_rank(WIgnore)
}

///|
pub fn warn_ignored(wt : WarningType) -> Bool {
  warn_get(wt) == WIgnore
}

///|
pub fn warn_warned(wt : WarningType) -> Bool {
  warn_get(wt) == WWarn
}

///|
pub fn warn_error(wt : WarningType) -> Bool {
  warn_get(wt) == WError
}

///|
/// C: warning() macro in warning.h
pub async fn emit_warning(
  wt : WarningType,
  flocp : Floc?,
  msg : String,
) -> Unit {
  if warn_check(wt) {
    if warn_error(wt) {
      fatal(flocp, msg)
    }
    error(flocp, "warning: \{msg}")
  }
}

///|
fn decode_warn_action_str(s : String) -> WarningAction {
  if strcasecmp_ascii(s, "ignore") == 0 {
    WIgnore
  } else if strcasecmp_ascii(s, "warn") == 0 {
    WWarn
  } else if strcasecmp_ascii(s, "error") == 0 {
    WError
  } else {
    WUnset
  }
}

///|
fn decode_warn_name_str(s : String) -> WarningType? {
  for i = 0; i < WT_MAX; i = i + 1 {
    if strcasecmp_ascii(s, w_type_names[i]) == 0 {
      return Some(index_to_warning_type(i))
    }
  }
  None
}

///|
/// C: decode_warn_actions() in warning.c
pub async fn decode_warn_actions(value : String, flocp : Floc?) -> Unit {
  let len = value.length()
  let mut pos = next_token_idx(value, 0)
  let data = match flocp {
    Some(_) => {
      if pos >= len {
        warn_variable.clear()
      }
      warn_variable
    }
    None => warn_flag
  }
  while pos < len {
    let mut ep = pos
    while ep < len {
      let c = value[ep].to_int()
      if is_blank(c) || c == ','.to_int() {
        break
      }
      ep += 1
    }
    let token = str_slice(value, pos, ep)
    let action = decode_warn_action_str(token)
    if action != WUnset {
      data.global = action
    } else {
      let colon = str_index_char(token, 0, ':'.to_int())
      let wname = if colon < 0 { token } else { str_slice(token, 0, colon) }
      let aname = if colon < 0 {
        ""
      } else {
        str_slice(token, colon + 1, token.length())
      }
      let wtype = decode_warn_name_str(wname)
      let act = if colon < 0 { WWarn } else { decode_warn_action_str(aname) }
      match wtype {
        None =>
          match flocp {
            None => fatal(None, "unknown warning '\{wname}'")
            Some(_) => error(flocp, "unknown warning '\{wname}': ignored")
          }
        Some(wt) =>
          if act == WUnset {
            match flocp {
              None => fatal(None, "unknown warning action '\{aname}'")
              Some(_) =>
                error(flocp, "unknown warning action '\{aname}': ignored")
            }
          } else {
            data.actions[warning_type_index(wt)] = act
          }
      }
    }
    pos = ep
    while pos < len {
      let c = value[pos].to_int()
      if is_blank(c) || c == ','.to_int() {
        pos += 1
      } else {
        break
      }
    }
  }
  set_warnings()
}

///|
/// C: encode_warn_flag() in warning.c
pub fn encode_warn_flag() -> String {
  let mut has_specific = false
  for wt = 0; wt < WT_MAX; wt = wt + 1 {
    if warn_flag.actions[wt] != WUnset {
      has_specific = true
      break
    }
  }
  if !has_specific && warn_flag.global == WUnset {
    return ""
  }
  let sb = StringBuilder()
  sb.write_string(" --warn")
  if !has_specific && warn_flag.global == WWarn {
    return sb.to_string()
  }
  let mut sp = '='
  if warn_flag.global != WUnset {
    sb.write_char(sp)
    sp = ','
    sb.write_string(w_action_names[warning_action_rank(warn_flag.global)])
  }
  if has_specific {
    for wt = 0; wt < WT_MAX; wt = wt + 1 {
      let act = warn_flag.actions[wt]
      if act != WUnset {
        sb.write_char(sp)
        sp = ','
        sb.write_string(w_type_names[wt])
        if act != WWarn {
          sb.write_char(':')
          sb.write_string(w_action_names[warning_action_rank(act)])
        }
      }
    }
  }
  sb.to_string()
}

///|
/// C: warn_get_vardata() in warning.c
pub fn warn_get_vardata() -> WarningData {
  warn_variable.copy()
}

///|
/// C: warn_set_vardata() in warning.c
pub fn warn_set_vardata(data : WarningData) -> Unit {
  warn_variable.global = data.global
  for i = 0; i < WT_MAX; i = i + 1 {
    warn_variable.actions[i] = data.actions[i]
  }
  set_warnings()
}
