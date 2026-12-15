// Built-in Make functions (port of function.c and guile.c stub).

///|
/// Hook for $(eval ...) wired to read.mbt in WP2.
pub let eval_buffer_hook : Ref[(async (String, Floc?) -> Unit)?] = {
  val: None,
}

///|
/// C: guile_gmake_setup() in guile.c (stubbed as GNU Make built without Guile).
pub fn guile_gmake_setup(_flocp : Floc?) -> Int32 {
  1
}

///|
/// C: subst_expand() in function.c
/// Replace occurrences of `subst` with `replace` in `text`.
/// If `by_word` is true, only replace complete whitespace-delimited words.
pub fn subst_expand(
  out : StringBuilder,
  text : String,
  subst : String,
  replace : String,
  by_word : Bool,
) -> Unit {
  let tlen = text.length()
  let slen = subst.length()
  let rlen = replace.length()
  if slen == 0 && !by_word {
    out.write_string(text)
    if rlen > 0 {
      out.write_string(replace)
    }
    return
  }
  let mut t = 0
  while true {
    let p = if by_word && slen == 0 {
      end_of_token_idx(text, next_token_idx(text, t))
    } else {
      let found = str_find_from(text, subst, t)
      if found < 0 {
        out.write_string(str_slice(text, t, tlen))
        return
      }
      found
    }
    if p > t {
      out.write_string(str_slice(text, t, p))
    }
    let after = p + slen
    let fail_word = by_word &&
      (
        (p > 0 && !is_space(text[p - 1].to_int())) ||
        (after < tlen && !is_space(text[after].to_int()))
      )
    if fail_word {
      out.write_string(subst)
    } else if rlen > 0 {
      out.write_string(replace)
    }
    t = after
    if t >= tlen {
      break
    }
  }
}

///|
/// C: patsubst_expand_pat() in function.c
/// `pattern_percent` and `replace_percent` are indices of '%' in `pattern`/`replace`, or -1 if absent.
pub fn patsubst_expand_pat(
  out : StringBuilder,
  text : String,
  pattern : String,
  replace : String,
  pattern_percent : Int32,
  replace_percent : Int32,
) -> Unit {
  if pattern_percent < 0 {
    subst_expand(out, text, pattern, replace, true)
    return
  }
  let pat_pre_len = pattern_percent
  let pat_post_start = pattern_percent + 1
  let pat_post_len = pattern.length() - pat_post_start
  let rep_has_pct = replace_percent >= 0
  let rep_pre = if rep_has_pct {
    str_slice(replace, 0, replace_percent)
  } else {
    replace
  }
  let rep_post = if rep_has_pct {
    str_slice(replace, replace_percent + 1, replace.length())
  } else {
    ""
  }
  let rep_pre_len = rep_pre.length()
  let rep_post_len = rep_post.length()
  let buf = StringBuilder()
  let mut pos = 0
  let mut doneany = false
  while find_next_token(text, pos) is Some((tok_start, tok_end)) {
    pos = tok_end
    let wlen = tok_end - tok_start
    let mut fail = wlen < pat_pre_len + pat_post_len
    if !fail && pat_pre_len > 0 {
      for i = 0; i < pat_pre_len; i = i + 1 {
        if text[tok_start + i] != pattern[i] {
          fail = true
          break
        }
      }
    }
    if !fail && pat_post_len > 0 {
      let w_sfx = tok_end - pat_post_len
      for i = 0; i < pat_post_len; i = i + 1 {
        if text[w_sfx + i] != pattern[pat_post_start + i] {
          fail = true
          break
        }
      }
    }
    if fail {
      buf.write_string(str_slice(text, tok_start, tok_end))
    } else {
      buf.write_string(rep_pre)
      if rep_has_pct {
        let stem_start = tok_start + pat_pre_len
        let stem_end = tok_end - pat_post_len
        buf.write_string(str_slice(text, stem_start, stem_end))
        buf.write_string(rep_post)
      }
    }
    if fail || rep_pre_len > 0 || (rep_has_pct && wlen + rep_post_len > 0) {
      buf.write_char(' ')
      doneany = true
    }
  }
  let s = buf.to_string()
  if doneany && s.length() > 0 {
    out.write_string(str_slice(s, 0, s.length() - 1))
  } else {
    out.write_string(s)
  }
}

///|
/// C: patsubst_expand() in function.c
pub fn patsubst_expand(
  out : StringBuilder,
  text : String,
  pattern : String,
  replace : String,
) -> Unit {
  let (pat_unq, p_pct) = find_percent(pattern)
  let (rep_unq, r_pct) = find_percent(replace)
  patsubst_expand_pat(out, text, pat_unq, rep_unq, p_pct, r_pct)
}

///|
/// C: pattern_matches() in function.c
/// `percent_idx` is the index of '%' in `pattern`, or -1 if unparsed.
pub fn pattern_matches(
  pattern : String,
  percent_idx : Int32,
  str : String,
) -> Bool {
  let (pat, pct) = if percent_idx < 0 {
    let (u, p) = find_percent(pattern)
    if p < 0 {
      return u == str
    }
    (u, p)
  } else {
    (pattern, percent_idx)
  }
  let pre_len = pct
  let sfx_start = pct + 1
  let sfx_len = pat.length() - sfx_start
  let slen = str.length()
  if slen < pre_len + sfx_len {
    return false
  }
  for i = 0; i < pre_len; i = i + 1 {
    if pat[i] != str[i] {
      return false
    }
  }
  let str_sfx = slen - sfx_len
  for i = 0; i < sfx_len; i = i + 1 {
    if pat[sfx_start + i] != str[str_sfx + i] {
      return false
    }
  }
  true
}

///|
/// C: find_next_argument() in function.c
fn find_next_argument(
  startparen : Int32,
  endparen : Int32,
  s : String,
  ptr0 : Int32,
  end : Int32,
) -> Int32 {
  let mut count = 0
  for p = ptr0; p < end; p = p + 1 {
    let ch = s[p].to_int()
    if ch == startparen {
      count += 1
    } else if ch == endparen {
      count -= 1
      if count < 0 {
        return -1
      }
    } else if ch == ','.to_int() && count == 0 {
      return p
    }
  }
  -1
}

///|
/// Builtin function metadata (struct function_table_entry in function.c).
priv struct FuncEntry {
  name : String
  min_args : Int32
  max_args : Int32 // 0 means unlimited
  expand_args : Bool
}

///|
let builtin_functions : Map[String, FuncEntry] = Map([])

///|
let builtin_functions_initialized : Ref[Bool] = { val: false, }

///|
fn register_builtin(
  name : String,
  min_args : Int32,
  max_args : Int32,
  expand_args : Bool,
) -> Unit {
  builtin_functions[name] = { name, min_args, max_args, expand_args, }
}

///|
/// C: hash_init_function_table() in function.c
pub fn init_function_table() -> Unit {
  if builtin_functions_initialized.val {
    return
  }
  register_builtin("abspath", 0, 1, true)
  register_builtin("addprefix", 2, 2, true)
  register_builtin("addsuffix", 2, 2, true)
  register_builtin("and", 1, 0, false)
  register_builtin("basename", 0, 1, true)
  register_builtin("call", 1, 0, true)
  register_builtin("dir", 0, 1, true)
  register_builtin("error", 0, 1, true)
  register_builtin("eval", 0, 1, true)
  register_builtin("file", 1, 2, true)
  register_builtin("filter", 2, 2, true)
  register_builtin("filter-out", 2, 2, true)
  register_builtin("findstring", 2, 2, true)
  register_builtin("firstword", 0, 1, true)
  register_builtin("flavor", 0, 1, true)
  register_builtin("foreach", 3, 3, false)
  register_builtin("if", 2, 3, false)
  register_builtin("info", 0, 1, true)
  register_builtin("intcmp", 2, 5, false)
  register_builtin("join", 2, 2, true)
  register_builtin("lastword", 0, 1, true)
  register_builtin("let", 3, 3, false)
  register_builtin("notdir", 0, 1, true)
  register_builtin("or", 1, 0, false)
  register_builtin("origin", 0, 1, true)
  register_builtin("patsubst", 3, 3, true)
  register_builtin("realpath", 0, 1, true)
  register_builtin("shell", 0, 1, true)
  register_builtin("sort", 0, 1, true)
  register_builtin("strip", 0, 1, true)
  register_builtin("subst", 3, 3, true)
  register_builtin("suffix", 0, 1, true)
  register_builtin("value", 0, 1, true)
  register_builtin("warning", 0, 1, true)
  register_builtin("wildcard", 0, 1, true)
  register_builtin("word", 2, 2, true)
  register_builtin("wordlist", 3, 3, true)
  register_builtin("words", 0, 1, true)
  builtin_functions_initialized.val = true
}

///|
/// C: lookup_function() in function.c
/// Matches a function name starting at `s[start..]` followed by MAP_SPACE or end of string.
fn lookup_function(s : String, start : Int32) -> FuncEntry? {
  if !builtin_functions_initialized.val {
    init_function_table()
  }
  let len = s.length()
  let mut e = start
  while e < len && stop_set(s[e].to_int(), MAP_USERFUNC) {
    e += 1
  }
  if e == start {
    return None
  }
  if e < len && !stop_set(s[e].to_int(), MAP_SPACE) {
    return None
  }
  let name = str_slice(s, start, e)
  builtin_functions.get(name)
}

///|
/// C: abspath() in function.c (POSIX).
pub fn make_abspath(name : String) -> String? {
  if name.length() == 0 {
    return None
  }
  let components : Array[String] = []
  let seed = if name[0] == '/' {
    name
  } else {
    match starting_directory.val {
      None => return None
      Some(sd) => sd + "/" + name
    }
  }
  let slen = seed.length()
  let mut i = 0
  while i < slen {
    while i < slen && seed[i] == '/' {
      i += 1
    }
    if i >= slen {
      break
    }
    let start = i
    while i < slen && seed[i] != '/' {
      i += 1
    }
    let part = str_slice(seed, start, i)
    if part == "." {
      continue
    } else if part == ".." {
      if components.length() > 0 {
        let _ = components.pop()
      }
    } else {
      components.push(part)
    }
  }
  if components.length() == 0 {
    return Some("/")
  }
  let sb = StringBuilder()
  for c in components {
    sb.write_char('/')
    sb.write_string(c)
  }
  Some(sb.to_string())
}

///|
/// C: parse_numeric() in function.c (64-bit signed integer for word / wordlist).
async fn parse_numeric(s : String, msg : String) -> Int64 {
  let (beg, end) = strip_whitespace_bounds(s)
  if beg >= end {
    fatal(expanding_var.val.val, "\{msg}: empty value")
  }
  let mut i = beg
  let mut neg = false
  if s[i] == '-' {
    neg = true
    i += 1
  } else if s[i] == '+' {
    i += 1
  }
  if i >= end || !is_digit(s[i].to_int()) {
    fatal(expanding_var.val.val, "\{msg}: '\{s}'")
  }
  let mut acc : UInt64 = 0UL
  let max_pos : UInt64 = 9223372036854775807UL // INT64_MAX
  let max_neg : UInt64 = 9223372036854775808UL // -INT64_MIN
  let limit = if neg { max_neg } else { max_pos }
  let mut overflow = false
  let mut trailing_bad = false
  while i < end {
    let ch = s[i].to_int()
    if !is_digit(ch) {
      trailing_bad = true
      break
    }
    let d = (ch - '0'.to_int()).to_uint64()
    if !overflow {
      if acc > (limit - d) / 10UL {
        overflow = true
      } else {
        acc = acc * 10UL + d
      }
    }
    i += 1
  }
  if overflow {
    fatal(expanding_var.val.val, "\{msg}: '\{s}' out of range")
  }
  if trailing_bad {
    fatal(expanding_var.val.val, "\{msg}: '\{s}'")
  }
  if neg {
    if acc == max_neg {
      -9223372036854775808L
    } else {
      -acc.reinterpret_as_int64()
    }
  } else {
    acc.reinterpret_as_int64()
  }
}

///|
/// C: parse_textint() in function.c (arbitrary-precision decimal integer for intcmp).
/// Returns (sign: -1|0|1, significant_digits_without_leading_zeros).
async fn parse_textint(number : String, msg : String) -> (Int32, String) {
  let len = number.length()
  let mut p = next_token_idx(number, 0)
  if p >= len {
    fatal(expanding_var.val.val, "\{msg}: empty value")
  }
  let negative = number[p] == '-'
  if negative || number[p] == '+' {
    p += 1
  }
  let after_sign = p
  while p < len && number[p] == '0' {
    p += 1
  }
  let numstart = p
  while p < len && is_digit(number[p].to_int()) {
    p += 1
  }
  let after_number = p
  if after_number == after_sign || next_token_idx(number, p) < len {
    fatal(expanding_var.val.val, "\{msg}: '\{number}'")
  }
  let digits = str_slice(number, numstart, after_number)
  let sign = if digits.length() == 0 { 0 } else if negative { -1 } else { 1 }
  (sign, digits)
}

///|
/// Synchronous numeric parser returning `Some(n)` if valid Int64, or `None` on syntax/range error.
fn try_parse_numeric_sync(s : String) -> Int64? {
  let (beg, end) = strip_whitespace_bounds(s)
  if beg >= end {
    return None
  }
  let mut i = beg
  let mut neg = false
  if s[i] == '-' {
    neg = true
    i += 1
  } else if s[i] == '+' {
    i += 1
  }
  if i >= end || !is_digit(s[i].to_int()) {
    return None
  }
  let mut acc : UInt64 = 0UL
  let max_pos : UInt64 = 9223372036854775807UL
  let max_neg : UInt64 = 9223372036854775808UL
  let limit = if neg { max_neg } else { max_pos }
  while i < end {
    let ch = s[i].to_int()
    if !is_digit(ch) {
      return None
    }
    let d = (ch - '0'.to_int()).to_uint64()
    if acc > (limit - d) / 10UL {
      return None
    }
    acc = acc * 10UL + d
    i += 1
  }
  if neg {
    if acc == max_neg {
      Some(-9223372036854775808L)
    } else {
      Some(-acc.reinterpret_as_int64())
    }
  } else {
    Some(acc.reinterpret_as_int64())
  }
}

///|
/// Synchronous arbitrary-precision integer parser for intcmp.
fn try_parse_textint_sync(number : String) -> (Int32, String)? {
  let len = number.length()
  let mut p = next_token_idx(number, 0)
  if p >= len {
    return None
  }
  let negative = number[p] == '-'
  if negative || number[p] == '+' {
    p += 1
  }
  let after_sign = p
  while p < len && number[p] == '0' {
    p += 1
  }
  let numstart = p
  while p < len && is_digit(number[p].to_int()) {
    p += 1
  }
  let after_number = p
  if after_number == after_sign || next_token_idx(number, p) < len {
    return None
  }
  let digits = str_slice(number, numstart, after_number)
  let sign = if digits.length() == 0 { 0 } else if negative { -1 } else { 1 }
  Some((sign, digits))
}

///|
/// C: fold_newlines() in function.c
/// Converts \r\n and \n to spaces; strips all trailing newlines if trim_newlines,
/// or at most one trailing newline if !trim_newlines (used by !=).
pub fn fold_newlines(input : String, trim_newlines : Bool) -> String {
  let len = input.length()
  let dst : Array[UInt16] = Array(capacity=len)
  let mut last_nonnl = -1
  let mut i = 0
  while i < len {
    if input[i] == '\r' && i + 1 < len && input[i + 1] == '\n' {
      i += 1
      continue
    }
    if input[i] == '\n' {
      dst.push(' ')
    } else {
      last_nonnl = dst.length()
      dst.push(input[i])
    }
    i += 1
  }
  let mut end_idx = last_nonnl
  if !trim_newlines && end_idx < dst.length() - 2 {
    end_idx = dst.length() - 2
  }
  let out_len = end_idx + 1
  if out_len <= 0 {
    return ""
  }
  let raw : Array[Byte] = Array(capacity=out_len * 2)
  for k = 0; k < out_len; k = k + 1 {
    let cu = dst[k].to_int()
    raw.push((cu & 0xFF).to_byte())
    raw.push(((cu >> 8) & 0xFF).to_byte())
  }
  Bytes::from_array(raw[:]).to_unchecked_string()
}

///|
/// Convert raw stdout bytes from $(shell) to a string using lossless surrogateescape,
/// truncating at the first NUL byte like C's fold_newlines().
fn bytes_to_make_string(b : Bytes) -> String {
  let blen = b.length()
  let mut nul_idx = blen
  for i = 0; i < blen; i = i + 1 {
    if b[i] == b'\x00' {
      nul_idx = i
      break
    }
  }
  os_bytes_to_string_slice(b, 0, nul_idx)
}

///|
/// C: shell_completed() in function.c
pub async fn shell_completed(exit_code : Int32, exit_sig : Int32) -> Unit {
  let code = if exit_code == 0 && exit_sig > 0 {
    128 + exit_sig
  } else {
    exit_code
  }
  let _ = define_variable(".SHELLSTATUS", "\{code}", OOverride, false)
}

///|
/// C: func_shell_base() in function.c
pub async fn func_shell_base(cmd : String, trim_newlines : Bool) -> String {
  let (argv_opt, _, _) = construct_command_argv(cmd, false, None, 0)
  let argv = match argv_opt {
    None => return "" // empty command: do nothing, don't set .SHELLSTATUS
    Some(a) => a
  }
  output_start()
  let env = target_environment(None, false)
  let (exit_code, stdout_bytes) = match run_shell_argv_collect(argv, env) {
    Ok(r) => r
    Err(_) => {
      shell_completed(127, 0)
      return ""
    }
  }
  // Note: @process.run returns negative -sig if killed by signal on Unix, or exit code >= 0.
  command_count.val += 1UL
  if exit_code < 0 {
    shell_completed(0, -exit_code)
  } else {
    shell_completed(exit_code, 0)
  }
  let raw_out = bytes_to_make_string(stdout_bytes)
  fold_newlines(raw_out, trim_newlines)
}

///|
/// C: func_file() in function.c
async fn func_file(out : StringBuilder, argv : Array[String]) -> Unit {
  let fn_arg = argv[0]
  if fn_arg.length() > 0 && fn_arg[0] == '>' {
    let mut idx = 1
    let mut is_append = false
    if idx < fn_arg.length() && fn_arg[idx] == '>' {
      is_append = true
      idx += 1
    }
    let start = next_token_idx(fn_arg, idx)
    if start >= fn_arg.length() {
      fatal(expanding_var.val.val, "file: missing filename")
    }
    let end = end_of_token_idx(fn_arg, start)
    let nm = str_slice(fn_arg, start, end)
    command_count.val += 1UL
    if argv.length() > 1 {
      let content = argv[1]
      let to_write = if content.length() == 0 ||
        content[content.length() - 1] != '\n' {
        content + "\n"
      } else {
        content
      }
      match os_file_write_text(nm, to_write, append=is_append) {
        Ok(_) => ()
        Err((phase, emsg)) =>
          fatal(reading_file.val, "\{phase}: \{nm}: \{emsg}")
      }
    } else {
      os_open_write_empty(nm, append=is_append) catch {
        err => fatal(reading_file.val, "open: \{nm}: \{os_error_message(err)}")
      }
    }
  } else if fn_arg.length() > 0 && fn_arg[0] == '<' {
    let start = next_token_idx(fn_arg, 1)
    if start >= fn_arg.length() {
      fatal(expanding_var.val.val, "file: missing filename")
    }
    if argv.length() > 1 {
      fatal(expanding_var.val.val, "file: too many arguments")
    }
    let end = end_of_token_idx(fn_arg, start)
    let nm = str_slice(fn_arg, start, end)
    let raw = match os_file_read_text(nm) {
      Ok(None) => {
        if isdb(DB_VERBOSE) {
          db_print(
            DB_VERBOSE,
            "file: Failed to open '\{nm}': No such file or directory\n",
          )
        }
        return
      }
      Ok(Some(txt)) => txt
      Err((phase, emsg)) => {
        fatal(reading_file.val, "\{phase}: \{nm}: \{emsg}")
        ""
      }
    }
    // Remove single trailing \n (or \r\n).
    let rlen = raw.length()
    if rlen > 0 && raw[rlen - 1] == '\n' {
      let trim = if rlen > 1 && raw[rlen - 2] == '\r' { 2 } else { 1 }
      out.write_string(str_slice(raw, 0, rlen - trim))
    } else {
      out.write_string(raw)
    }
  } else {
    fatal(expanding_var.val.val, "file: invalid file operation: \{fn_arg}")
  }
}

///|
/// Max args depth for nested $(call ...) (static max_args in func_call).
let call_max_args : Ref[Int32] = { val: 0, }

///|
/// C: func_call() in function.c
async fn func_call(out : StringBuilder, argv : Array[String]) -> Unit {
  let arg0 = argv[0]
  let fstart = next_token_idx(arg0, 0)
  let fend = end_of_token_idx(arg0, fstart)
  let fname = str_slice(arg0, fstart, fend)
  if fname.length() == 0 {
    return
  }
  // Builtin function?
  match lookup_function(fname, 0) {
    Some(entry) => {
      let rest : Array[String] = []
      for i = 1; i < argv.length(); i = i + 1 {
        rest.push(argv[i])
      }
      expand_builtin_function(out, rest, entry)
      return
    }
    None => ()
  }
  let v_opt = lookup_variable(fname)
  match v_opt {
    None => {
      warn_undefined(fname)
      return
    }
    Some(v) => {
      if v.value.length() == 0 {
        return
      }
      let _ = push_new_variable_scope()
      let saved_max = call_max_args.val
      defer {
        call_max_args.val = saved_max
        v.exp_count = 0
        pop_variable_scope()
      }
      // In C, argv[0] has trailing whitespace truncated at end_of_token(fname).
      let arg0_trimmed = str_slice(arg0, 0, fend)
      let mut i = 0
      while i < argv.length() {
        let val = if i == 0 { arg0_trimmed } else { argv[i] }
        let _ = define_variable("\{i}", val, OAutomatic, false)
        i += 1
      }
      while i < saved_max {
        let _ = define_variable("\{i}", "", OAutomatic, false)
        i += 1
      }
      v.exp_count = EXP_COUNT_MAX
      call_max_args.val = i
      expand_variable_output(out, fname)
    }
  }
}

///|
/// C: func_foreach() in function.c
async fn func_foreach(out : StringBuilder, argv : Array[String]) -> Unit {
  let varname_raw = expand_argument(argv[0], 0, argv[0].length())
  let list = expand_argument(argv[1], 0, argv[1].length())
  let body = argv[2]
  let vstart = next_token_idx(varname_raw, 0)
  let vend = end_of_token_idx(varname_raw, vstart)
  let vname = str_slice(varname_raw, vstart, vend)
  let _ = push_new_variable_scope()
  defer pop_variable_scope()
  let v = define_variable(vname, "", OAutomatic, false)
  let mut pos = 0
  let mut first = true
  while find_next_token(list, pos) is Some((s, e)) {
    pos = e
    v.value = str_slice(list, s, e)
    let res = allocated_expand_string(body)
    if !first {
      out.write_char(' ')
    }
    out.write_string(res)
    first = false
  }
}

///|
/// C: func_let() in function.c
async fn func_let(out : StringBuilder, argv : Array[String]) -> Unit {
  let varnames = expand_argument(argv[0], 0, argv[0].length())
  let list = expand_argument(argv[1], 0, argv[1].length())
  let body = argv[2]
  let _ = push_new_variable_scope()
  defer pop_variable_scope()
  let mut vpos = 0
  let mut lpos = 0
  let mut cur_var = find_next_token(varnames, vpos)
  while cur_var is Some((vs, ve)) {
    vpos = next_token_idx(varnames, ve)
    let vname = str_slice(varnames, vs, ve)
    if vpos < varnames.length() {
      // Not the last variable: bind to next single word from list.
      match find_next_token(list, lpos) {
        Some((ls, le)) => {
          let word = str_slice(list, ls, le)
          lpos = if le < list.length() { le + 1 } else { le }
          let _ = define_variable(vname, word, OAutomatic, false)
        }
        None => {
          let _ = define_variable(vname, "", OAutomatic, false)
        }
      }
      cur_var = find_next_token(varnames, vpos)
    } else {
      // Last variable: bind to remainder of list (after skipping leading whitespace).
      let rem_start = next_token_idx(list, lpos)
      let rem = str_slice(list, rem_start, list.length())
      let _ = define_variable(vname, rem, OAutomatic, false)
      break
    }
  }
  expand_string_into(out, body)
}

///|
/// C: func_filter_filterout() in function.c
/// Uses a hash map for literal (non-'%') patterns so M literals x N words runs in O(M + N).
fn func_filter_filterout(
  out : StringBuilder,
  argv : Array[String],
  is_filter : Bool,
) -> Unit {
  let pats : Array[(String, Int32)] = []
  let mut single_lit : String? = None
  let mut lit_map : Map[String, Unit]? = None
  let mut pos = 0
  while find_next_token(argv[0], pos) is Some((s, e)) {
    let raw = str_slice(argv[0], s, e)
    let (pat, pct) = find_percent(raw)
    if pct >= 0 {
      pats.push((pat, pct))
    } else {
      match lit_map {
        Some(m) => m[pat] = ()
        None =>
          match single_lit {
            None => single_lit = Some(pat)
            Some(first_lit) => {
              let m : Map[String, Unit] = Map([])
              m[first_lit] = ()
              m[pat] = ()
              lit_map = Some(m)
              single_lit = None
            }
          }
      }
    }
    pos = e
  }
  let mut first = true
  pos = 0
  while find_next_token(argv[1], pos) is Some((s, e)) {
    let word = str_slice(argv[1], s, e)
    pos = e
    let mut matched = match lit_map {
      Some(m) => m.contains(word)
      None =>
        match single_lit {
          Some(l) => l == word
          None => false
        }
    }
    if !matched {
      for pat_entry in pats {
        let (pat, pct) = pat_entry
        if pattern_matches(pat, pct, word) {
          matched = true
          break
        }
      }
    }
    if (is_filter && matched) || (!is_filter && !matched) {
      if !first {
        out.write_char(' ')
      }
      out.write_string(word)
      first = false
    }
  }
}

///|
/// C: func_sort() in function.c
fn func_sort(out : StringBuilder, argv : Array[String]) -> Unit {
  let words : Array[String] = []
  let mut pos = 0
  while find_next_token(argv[0], pos) is Some((s, e)) {
    words.push(str_slice(argv[0], s, e))
    pos = e
  }
  if words.length() == 0 {
    return
  }
  words.sort_by(alpha_compare)
  let mut first = true
  for i = 0; i < words.length(); i = i + 1 {
    if i == 0 || words[i] != words[i - 1] {
      if !first {
        out.write_char(' ')
      }
      out.write_string(words[i])
      first = false
    }
  }
}

///|
/// C: func_intcmp() in function.c
async fn func_intcmp(out : StringBuilder, argv : Array[String]) -> Unit {
  let lhs_str = expand_argument(argv[0], 0, argv[0].length())
  let rhs_str = expand_argument(argv[1], 0, argv[1].length())
  let (lsign, ldigits) = parse_textint(
    lhs_str, "non-numeric first argument to 'intcmp' function",
  )
  let (rsign, rdigits) = parse_textint(
    rhs_str, "non-numeric second argument to 'intcmp' function",
  )
  let mut cmp = lsign - rsign
  if cmp == 0 {
    let llen = ldigits.length()
    let rlen = rdigits.length()
    cmp = if llen > rlen { 1 } else if llen < rlen { -1 } else { 0 }
    if cmp == 0 {
      cmp = alpha_compare(ldigits, rdigits)
    }
    if lsign < 0 {
      cmp = -cmp
    }
  }
  let argc = argv.length()
  // Only 2 arguments: output canonicalized number if equal, else empty.
  if argc == 2 {
    if cmp == 0 {
      if lsign < 0 {
        out.write_char('-')
      }
      if lsign == 0 {
        out.write_char('0')
      } else {
        out.write_string(ldigits)
      }
    }
    return
  }
  // Select branch index (2 = lt, 3 = eq, 4 = gt; if gt omitted, defaults to eq).
  let chosen_idx = if cmp < 0 {
    2
  } else if cmp == 0 {
    3
  } else if argc >= 5 {
    4
  } else {
    3
  }
  if chosen_idx < argc {
    let branch = argv[chosen_idx]
    let expanded = expand_argument(branch, 0, branch.length())
    out.write_string(expanded)
  }
}

///|
/// C: func_if() in function.c
async fn func_if(out : StringBuilder, argv : Array[String]) -> Unit {
  let (beg, end) = strip_whitespace_bounds(argv[0])
  let cond = if beg < end {
    let expanded = expand_argument(argv[0], beg, end)
    expanded.length() > 0
  } else {
    false
  }
  let idx = if cond { 1 } else { 2 }
  if idx < argv.length() {
    let expanded = expand_argument(argv[idx], 0, argv[idx].length())
    out.write_string(expanded)
  }
}

///|
/// C: func_or() in function.c
async fn func_or(out : StringBuilder, argv : Array[String]) -> Unit {
  for arg in argv {
    let (beg, end) = strip_whitespace_bounds(arg)
    if beg >= end {
      continue
    }
    let expanded = expand_argument(arg, beg, end)
    if expanded.length() > 0 {
      out.write_string(expanded)
      return
    }
  }
}

///|
/// C: func_and() in function.c
async fn func_and(out : StringBuilder, argv : Array[String]) -> Unit {
  let last_idx = argv.length() - 1
  for i = 0; i <= last_idx; i = i + 1 {
    let arg = argv[i]
    let (beg, end) = strip_whitespace_bounds(arg)
    if beg >= end {
      return
    }
    let expanded = expand_argument(arg, beg, end)
    if expanded.length() == 0 {
      return
    }
    if i == last_idx {
      out.write_string(expanded)
    }
  }
}

///|
/// C: func_notdir_suffix() in function.c
fn func_notdir_suffix(
  out : StringBuilder,
  argv : Array[String],
  is_suffix : Bool,
) -> Unit {
  let is_notdir = !is_suffix
  let stop = MAP_DIRSEP | (if is_suffix { MAP_DOT } else { 0 })
  let s = argv[0]
  let mut pos = 0
  let mut doneany = false
  let buf = StringBuilder()
  while find_next_token(s, pos) is Some((tok_start, tok_end)) {
    pos = tok_end
    let mut p = tok_end - 1
    while p >= tok_start && !stop_set(s[p].to_int(), stop) {
      p -= 1
    }
    if p >= tok_start {
      if is_notdir {
        p += 1
      } else if s[p] != '.' {
        continue
      }
      buf.write_string(str_slice(s, p, tok_end))
    } else if is_notdir {
      buf.write_string(str_slice(s, tok_start, tok_end))
    }
    if is_notdir || p >= tok_start {
      buf.write_char(' ')
      doneany = true
    }
  }
  let res = buf.to_string()
  if doneany && res.length() > 0 {
    out.write_string(str_slice(res, 0, res.length() - 1))
  } else {
    out.write_string(res)
  }
}

///|
/// C: func_basename_dir() in function.c
fn func_basename_dir(
  out : StringBuilder,
  argv : Array[String],
  is_basename : Bool,
) -> Unit {
  let is_dir = !is_basename
  let stop = MAP_DIRSEP | (if is_basename { MAP_DOT } else { 0 }) | MAP_NUL
  let s = argv[0]
  let mut pos = 0
  let mut first = true
  while find_next_token(s, pos) is Some((tok_start, tok_end)) {
    pos = tok_end
    if !first {
      out.write_char(' ')
    }
    first = false
    let mut p = tok_end - 1
    while p >= tok_start && !stop_set(s[p].to_int(), stop) {
      p -= 1
    }
    if p >= tok_start && is_dir {
      out.write_string(str_slice(s, tok_start, p + 1))
    } else if p >= tok_start && s[p] == '.' {
      out.write_string(str_slice(s, tok_start, p))
    } else if is_dir {
      out.write_string("./")
    } else {
      out.write_string(str_slice(s, tok_start, tok_end))
    }
  }
}

///|
/// Synchronous evaluation of all non-recursive pure built-in functions.
/// Returns `Ok(true)` if handled, `Ok(false)` if not a simple pure builtin,
/// or `Err(())` if an error/warning requires falling back to async.
fn try_eval_simple_builtin_sync(
  out : StringBuilder,
  argv : Array[String],
  name : String,
) -> Result[Bool, Unit] {
  match name {
    "subst" => {
      subst_expand(out, argv[2], argv[0], argv[1], false)
      Ok(true)
    }
    "patsubst" => {
      patsubst_expand(out, argv[2], argv[0], argv[1])
      Ok(true)
    }
    "strip" => {
      let s = argv[0]
      let mut pos = 0
      let mut first = true
      while find_next_token(s, pos) is Some((st, en)) {
        if !first {
          out.write_char(' ')
        }
        out.write_substring(s, st, en - st)
        first = false
        pos = en
      }
      Ok(true)
    }
    "findstring" => {
      if str_find_from(argv[1], argv[0], 0) >= 0 {
        out.write_string(argv[0])
      }
      Ok(true)
    }
    "filter" => {
      func_filter_filterout(out, argv, true)
      Ok(true)
    }
    "filter-out" => {
      func_filter_filterout(out, argv, false)
      Ok(true)
    }
    "sort" => {
      func_sort(out, argv)
      Ok(true)
    }
    "word" => {
      let mut i = match try_parse_numeric_sync(argv[0]) {
        Some(n) if n >= 1L => n
        _ => return Err(())
      }
      let s = argv[1]
      let mut pos = 0
      while find_next_token(s, pos) is Some((st, en)) {
        pos = en
        i -= 1L
        if i == 0L {
          out.write_substring(s, st, en - st)
          break
        }
      }
      Ok(true)
    }
    "wordlist" => {
      let mut start = match try_parse_numeric_sync(argv[0]) {
        Some(n) if n >= 1L => n
        _ => return Err(())
      }
      let stop = match try_parse_numeric_sync(argv[1]) {
        Some(n) if n >= 0L => n
        _ => return Err(())
      }
      let mut count = stop - start + 1L
      if count > 0L {
        let s = argv[2]
        let mut pos = 0
        let mut first_start = -1
        let mut last_end = -1
        while find_next_token(s, pos) is Some((st, en)) {
          pos = en
          start -= 1L
          if start == 0L {
            first_start = st
            last_end = en
            break
          }
        }
        if first_start >= 0 {
          count -= 1L
          while count > 0L {
            match find_next_token(s, pos) {
              Some((_, en)) => {
                pos = en
                last_end = en
                count -= 1L
              }
              None => break
            }
          }
          out.write_substring(s, first_start, last_end - first_start)
        }
      }
      Ok(true)
    }
    "words" => {
      let s = argv[0]
      let mut pos = 0
      let mut n = 0U
      while find_next_token(s, pos) is Some((_, en)) {
        pos = en
        n += 1U
      }
      out.write_string("\{n}")
      Ok(true)
    }
    "firstword" => {
      match find_next_token(argv[0], 0) {
        Some((st, en)) => out.write_substring(argv[0], st, en - st)
        None => ()
      }
      Ok(true)
    }
    "lastword" => {
      let s = argv[0]
      let mut pos = 0
      let mut last_s = -1
      let mut last_e = -1
      while find_next_token(s, pos) is Some((st, en)) {
        last_s = st
        last_e = en
        pos = en
      }
      if last_s >= 0 {
        out.write_substring(s, last_s, last_e - last_s)
      }
      Ok(true)
    }
    "dir" => {
      func_basename_dir(out, argv, false)
      Ok(true)
    }
    "basename" => {
      func_basename_dir(out, argv, true)
      Ok(true)
    }
    "notdir" => {
      func_notdir_suffix(out, argv, false)
      Ok(true)
    }
    "suffix" => {
      func_notdir_suffix(out, argv, true)
      Ok(true)
    }
    "addprefix" => {
      let pfx = argv[0]
      let s = argv[1]
      let mut pos = 0
      let mut first = true
      while find_next_token(s, pos) is Some((st, en)) {
        if !first {
          out.write_char(' ')
        }
        out.write_string(pfx)
        out.write_substring(s, st, en - st)
        first = false
        pos = en
      }
      Ok(true)
    }
    "addsuffix" => {
      let sfx = argv[0]
      let s = argv[1]
      let mut pos = 0
      let mut first = true
      while find_next_token(s, pos) is Some((st, en)) {
        if !first {
          out.write_char(' ')
        }
        out.write_substring(s, st, en - st)
        out.write_string(sfx)
        first = false
        pos = en
      }
      Ok(true)
    }
    "join" => {
      let l1 = argv[0]
      let l2 = argv[1]
      let mut p1 = 0
      let mut p2 = 0
      let mut first = true
      while true {
        let t1 = find_next_token(l1, p1)
        let t2 = find_next_token(l2, p2)
        if t1 is None && t2 is None {
          break
        }
        if !first {
          out.write_char(' ')
        }
        first = false
        match t1 {
          Some((s, e)) => {
            out.write_substring(l1, s, e - s)
            p1 = e
          }
          None => ()
        }
        match t2 {
          Some((s, e)) => {
            out.write_substring(l2, s, e - s)
            p2 = e
          }
          None => ()
        }
      }
      Ok(true)
    }
    "abspath" => {
      let s = argv[0]
      let mut pos = 0
      let mut first = true
      while find_next_token(s, pos) is Some((st, en)) {
        pos = en
        let tok = str_slice(s, st, en)
        match make_abspath(tok) {
          Some(ap) => {
            if !first {
              out.write_char(' ')
            }
            out.write_string(ap)
            first = false
          }
          None => ()
        }
      }
      Ok(true)
    }
    "value" => {
      match lookup_variable_sync(argv[0]) {
        Ok(Some(v)) => out.write_string(v.value)
        Ok(None) => ()
        Err(_) => return Err(())
      }
      Ok(true)
    }
    "origin" => {
      match lookup_variable_sync(argv[0]) {
        Ok(None) => out.write_string("undefined")
        Ok(Some(v)) =>
          match v.origin {
            ODefault => out.write_string("default")
            OEnv => out.write_string("environment")
            OFile => out.write_string("file")
            OEnvOverride => out.write_string("environment override")
            OCommand => out.write_string("command line")
            OOverride => out.write_string("override")
            OAutomatic => out.write_string("automatic")
            OInvalid => abort("func_origin: invalid origin")
          }
        Err(_) => return Err(())
      }
      Ok(true)
    }
    "flavor" => {
      match lookup_variable_sync(argv[0]) {
        Ok(None) => out.write_string("undefined")
        Ok(Some(v)) =>
          if v.recursive {
            out.write_string("recursive")
          } else {
            out.write_string("simple")
          }
        Err(_) => return Err(())
      }
      Ok(true)
    }
    _ => Ok(false)
  }
}

///|
/// Synchronous fast paths for control-flow / recursive pure builtins:
/// `if`, `or`, `and`, `call`, `foreach`, `let`, `intcmp`.
fn func_if_sync(out : StringBuilder, argv : Array[String]) -> Bool {
  let (beg, end) = strip_whitespace_bounds(argv[0])
  let cond = if beg < end {
    match try_expand_argument_sync(argv[0], beg, end) {
      Some(expanded) => expanded.length() > 0
      None => return false
    }
  } else {
    false
  }
  let idx = if cond { 1 } else { 2 }
  if idx < argv.length() {
    let branch = argv[idx]
    if str_index_char(branch, 0, '$'.to_int()) < 0 {
      out.write_string(branch)
      return true
    }
    return try_expand_string_sync(out, branch)
  }
  true
}

///|
fn func_or_sync(out : StringBuilder, argv : Array[String]) -> Bool {
  for arg in argv {
    let (beg, end) = strip_whitespace_bounds(arg)
    if beg >= end {
      continue
    }
    match try_expand_argument_sync(arg, beg, end) {
      None => return false
      Some(expanded) =>
        if expanded.length() > 0 {
          out.write_string(expanded)
          return true
        }
    }
  }
  true
}

///|
fn func_and_sync(out : StringBuilder, argv : Array[String]) -> Bool {
  let last_idx = argv.length() - 1
  for i = 0; i <= last_idx; i = i + 1 {
    let arg = argv[i]
    let (beg, end) = strip_whitespace_bounds(arg)
    if beg >= end {
      return true
    }
    match try_expand_argument_sync(arg, beg, end) {
      None => return false
      Some(expanded) => {
        if expanded.length() == 0 {
          return true
        }
        if i == last_idx {
          out.write_string(expanded)
        }
      }
    }
  }
  true
}

///|
fn is_special_local_var(name : String) -> Bool {
  name == MAKEFLAGS_NAME ||
  name == ".VARIABLES" ||
  name == RECIPEPREFIX_NAME ||
  name == WARNINGS_NAME
}

///|
fn func_call_sync(out : StringBuilder, argv : Array[String]) -> Bool {
  let arg0 = argv[0]
  let fstart = next_token_idx(arg0, 0)
  let fend = end_of_token_idx(arg0, fstart)
  let fname = str_slice(arg0, fstart, fend)
  if fname.length() == 0 {
    return true
  }
  match lookup_function(fname, 0) {
    Some(entry) => {
      let rest : Array[String] = []
      for i = 1; i < argv.length(); i = i + 1 {
        rest.push(argv[i])
      }
      return try_expand_builtin_sync(out, rest, entry)
    }
    None => ()
  }
  let v_opt = match lookup_variable_sync(fname) {
    Ok(v) => v
    Err(_) => return false
  }
  match v_opt {
    None => !warn_check(WtUndefinedVar)
    Some(v) => {
      if v.value.length() == 0 {
        return true
      }
      let _ = push_new_variable_scope()
      let saved_max = call_max_args.val
      let saved_exp_count = v.exp_count
      let arg0_trimmed = str_slice(arg0, 0, fend)
      let mut i = 0
      while i < argv.length() {
        let val = if i == 0 { arg0_trimmed } else { argv[i] }
        let _ = define_local_auto_variable_sync("\{i}", val)
        i += 1
      }
      while i < saved_max {
        let _ = define_local_auto_variable_sync("\{i}", "")
        i += 1
      }
      v.exp_count = EXP_COUNT_MAX
      call_max_args.val = i
      let ok = try_expand_variable_output_sync(out, fname)
      call_max_args.val = saved_max
      if ok {
        // Match C function.c:2689: reset exp_count to 0 after successful expansion.
        v.exp_count = 0
      } else {
        // Roll back state before falling back to async expansion.
        v.exp_count = saved_exp_count
      }
      pop_variable_scope()
      ok
    }
  }
}

///|
fn func_foreach_sync(out : StringBuilder, argv : Array[String]) -> Bool {
  let varname_raw = match
    try_expand_argument_sync(argv[0], 0, argv[0].length()) {
    Some(s) => s
    None => return false
  }
  let list = match try_expand_argument_sync(argv[1], 0, argv[1].length()) {
    Some(s) => s
    None => return false
  }
  let body = argv[2]
  let vstart = next_token_idx(varname_raw, 0)
  let vend = end_of_token_idx(varname_raw, vstart)
  let vname = str_slice(varname_raw, vstart, vend)
  if is_special_local_var(vname) ||
    (warn_check(WtInvalidVar) && string_has_space(vname)) {
    return false
  }
  let _ = push_new_variable_scope()
  let v = define_local_auto_variable_sync(vname, "")
  let mut pos = 0
  let mut first = true
  let mut ok = true
  while find_next_token(list, pos) is Some((s, e)) {
    pos = e
    v.value = str_slice(list, s, e)
    let sb = StringBuilder()
    if !try_expand_string_sync(sb, body) {
      ok = false
      break
    }
    if !first {
      out.write_char(' ')
    }
    out.write_string(sb.to_string())
    first = false
  }
  pop_variable_scope()
  ok
}

///|
fn func_let_sync(out : StringBuilder, argv : Array[String]) -> Bool {
  let varnames = match try_expand_argument_sync(argv[0], 0, argv[0].length()) {
    Some(s) => s
    None => return false
  }
  let list = match try_expand_argument_sync(argv[1], 0, argv[1].length()) {
    Some(s) => s
    None => return false
  }
  let body = argv[2]
  let _ = push_new_variable_scope()
  let mut vpos = 0
  let mut lpos = 0
  let mut cur_var = find_next_token(varnames, vpos)
  while cur_var is Some((vs, ve)) {
    vpos = next_token_idx(varnames, ve)
    let vname = str_slice(varnames, vs, ve)
    if is_special_local_var(vname) ||
      (warn_check(WtInvalidVar) && string_has_space(vname)) {
      pop_variable_scope()
      return false
    }
    if vpos < varnames.length() {
      match find_next_token(list, lpos) {
        Some((ls, le)) => {
          let word = str_slice(list, ls, le)
          lpos = if le < list.length() { le + 1 } else { le }
          let _ = define_local_auto_variable_sync(vname, word)
        }
        None => {
          let _ = define_local_auto_variable_sync(vname, "")
        }
      }
      cur_var = find_next_token(varnames, vpos)
    } else {
      let rem_start = next_token_idx(list, lpos)
      let rem = str_slice(list, rem_start, list.length())
      let _ = define_local_auto_variable_sync(vname, rem)
      break
    }
  }
  let ok = try_expand_string_sync(out, body)
  pop_variable_scope()
  ok
}

///|
fn func_intcmp_sync(out : StringBuilder, argv : Array[String]) -> Bool {
  let lhs_str = match try_expand_argument_sync(argv[0], 0, argv[0].length()) {
    Some(s) => s
    None => return false
  }
  let rhs_str = match try_expand_argument_sync(argv[1], 0, argv[1].length()) {
    Some(s) => s
    None => return false
  }
  let (lsign, ldigits) = match try_parse_textint_sync(lhs_str) {
    Some(p) => p
    None => return false
  }
  let (rsign, rdigits) = match try_parse_textint_sync(rhs_str) {
    Some(p) => p
    None => return false
  }
  let mut cmp = lsign - rsign
  if cmp == 0 {
    let llen = ldigits.length()
    let rlen = rdigits.length()
    cmp = if llen > rlen { 1 } else if llen < rlen { -1 } else { 0 }
    if cmp == 0 {
      cmp = alpha_compare(ldigits, rdigits)
    }
    if lsign < 0 {
      cmp = -cmp
    }
  }
  let argc = argv.length()
  if argc == 2 {
    if cmp == 0 {
      if lsign < 0 {
        out.write_char('-')
      }
      if lsign == 0 {
        out.write_char('0')
      } else {
        out.write_string(ldigits)
      }
    }
    return true
  }
  let chosen_idx = if cmp < 0 {
    2
  } else if cmp == 0 {
    3
  } else if argc >= 5 {
    4
  } else {
    3
  }
  if chosen_idx < argc {
    return try_expand_string_sync(out, argv[chosen_idx])
  }
  true
}

///|
fn try_expand_builtin_sync(
  out : StringBuilder,
  argv : Array[String],
  entry : FuncEntry,
) -> Bool {
  let argc = argv.length()
  if argc < entry.min_args {
    return false
  }
  if argc == 0 {
    return true
  }
  match try_eval_simple_builtin_sync(out, argv, entry.name) {
    Ok(true) => true
    Err(_) => false
    Ok(false) =>
      match entry.name {
        "if" => func_if_sync(out, argv)
        "or" => func_or_sync(out, argv)
        "and" => func_and_sync(out, argv)
        "call" => func_call_sync(out, argv)
        "foreach" => func_foreach_sync(out, argv)
        "let" => func_let_sync(out, argv)
        "intcmp" => func_intcmp_sync(out, argv)
        _ => false
      }
  }
}

///|
/// Tail-call-aware synchronous fast path for `handle_function`.
/// When the function call is at the very end of `s` (`end + 1 == s.length()`),
/// `if` and user-defined `call` return `TailStr`/`TailVar` (pushing any scope cleanup
/// onto `cleanups`) so `try_expand_string_sync` loops in O(1) call stack.
fn try_handle_function_sync_tail(
  out : StringBuilder,
  s : String,
  open_idx : Int32,
  cleanups : Array[SyncCleanup],
) -> SyncFuncResult {
  let openparen = s[open_idx].to_int()
  let closeparen = if openparen == '('.to_int() {
    ')'.to_int()
  } else {
    '}'.to_int()
  }
  let name_start = open_idx + 1
  let entry = match lookup_function(s, name_start) {
    Some(e) => e
    None => return NotFunc
  }
  match entry.name {
    "wildcard"
    | "realpath"
    | "eval"
    | "shell"
    | "error"
    | "warning"
    | "info"
    | "file" => return NeedAsync
    _ => ()
  }
  let len = s.length()
  let beg = next_token_idx(s, name_start + entry.name.length())
  let mut count = 0
  let mut end = beg
  while end < len {
    let ch = s[end].to_int()
    if ch == openparen {
      count += 1
    } else if ch == closeparen {
      count -= 1
      if count < 0 {
        break
      }
    }
    end += 1
  }
  if count >= 0 {
    return NeedAsync
  }
  let argv : Array[String] = []
  let mut p = beg
  let mut nargs = 0
  while p <= end {
    nargs += 1
    let next_comma = if entry.max_args > 0 && nargs == entry.max_args {
      -1
    } else {
      find_next_argument(openparen, closeparen, s, p, end)
    }
    let next = if next_comma < 0 { end } else { next_comma }
    if entry.expand_args {
      match try_expand_argument_sync(s, p, next) {
        Some(a) => argv.push(a)
        None => return NeedAsync
      }
    } else {
      argv.push(str_slice(s, p, next))
    }
    p = next + 1
  }
  let is_tail = end + 1 == len
  if is_tail && argv.length() >= entry.min_args && argv.length() > 0 {
    if entry.name == "if" {
      let (cbeg, cend) = strip_whitespace_bounds(argv[0])
      let cond_nonempty = if cbeg >= cend {
        false
      } else {
        match try_expand_argument_sync(argv[0], cbeg, cend) {
          Some(c) => c.length() > 0
          None => return NeedAsync
        }
      }
      let idx = if cond_nonempty { 1 } else { 2 }
      if idx < argv.length() {
        let branch = argv[idx]
        if str_index_char(branch, 0, '$'.to_int()) < 0 {
          out.write_string(branch)
          return Done(end)
        }
        return TailStr(branch)
      }
      return Done(end)
    }
    if entry.name == "call" {
      let arg0 = argv[0]
      let fstart = next_token_idx(arg0, 0)
      let fend = end_of_token_idx(arg0, fstart)
      let fname = str_slice(arg0, fstart, fend)
      if fname.length() == 0 {
        return Done(end)
      }
      match lookup_function(fname, 0) {
        Some(builtin_entry) => {
          let rest : Array[String] = []
          for i = 1; i < argv.length(); i = i + 1 {
            rest.push(argv[i])
          }
          return if try_expand_builtin_sync(out, rest, builtin_entry) {
            Done(end)
          } else {
            NeedAsync
          }
        }
        None => ()
      }
      let v_opt = match lookup_variable_sync(fname) {
        Ok(v) => v
        Err(_) => return NeedAsync
      }
      match v_opt {
        None =>
          return if warn_check(WtUndefinedVar) { NeedAsync } else { Done(end) }
        Some(v) => {
          if v.value.length() == 0 {
            return Done(end)
          }
          let _ = push_new_variable_scope()
          let saved_max = call_max_args.val
          let saved_exp_count = v.exp_count
          let arg0_trimmed = str_slice(arg0, 0, fend)
          let mut i = 0
          while i < argv.length() {
            let val = if i == 0 { arg0_trimmed } else { argv[i] }
            let _ = define_local_auto_variable_sync("\{i}", val)
            i += 1
          }
          while i < saved_max {
            let _ = define_local_auto_variable_sync("\{i}", "")
            i += 1
          }
          v.exp_count = EXP_COUNT_MAX
          call_max_args.val = i
          cleanups.push(CleanupCall(v, saved_exp_count, saved_max))
          return TailVar(v)
        }
      }
    }
  }
  if try_expand_builtin_sync(out, argv, entry) {
    Done(end)
  } else {
    NeedAsync
  }
}

///|
/// Synchronous fast path for `handle_function`.
/// Returns `>= 0` (close paren index) if handled synchronously,
/// `-1` if not a built-in function name, or `-2` if async fallback is required.
pub fn try_handle_function_sync(
  out : StringBuilder,
  s : String,
  open_idx : Int32,
) -> Int32 {
  let cleanups : Array[SyncCleanup] = []
  match try_handle_function_sync_tail(out, s, open_idx, cleanups) {
    NotFunc => -1
    NeedAsync => {
      unwind_sync_cleanups(cleanups, false)
      -2
    }
    Done(end) => {
      unwind_sync_cleanups(cleanups, true)
      end
    }
    TailStr(next_s) => {
      let ok = try_expand_string_sync(out, next_s)
      unwind_sync_cleanups(cleanups, ok)
      if ok {
        s.length() - 1
      } else {
        -2
      }
    }
    TailVar(v) => {
      let ok = if !v.recursive {
        out.write_string(v.value)
        true
      } else {
        match try_recursively_expand_sync(v) {
          Some(val) => {
            out.write_string(val)
            true
          }
          None => false
        }
      }
      unwind_sync_cleanups(cleanups, ok)
      if ok {
        s.length() - 1
      } else {
        -2
      }
    }
  }
}

///|
async fn func_word_async(out : StringBuilder, argv : Array[String]) -> Unit {
  let mut i = parse_numeric(
    argv[0],
    "invalid first argument to 'word' function",
  )
  if i < 1L {
    fatal(
      expanding_var.val.val,
      "first argument to 'word' function must be greater than 0",
    )
  }
  let s = argv[1]
  let mut pos = 0
  while find_next_token(s, pos) is Some((st, en)) {
    pos = en
    i -= 1L
    if i == 0L {
      out.write_substring(s, st, en - st)
      break
    }
  }
}

///|
async fn func_wordlist_async(out : StringBuilder, argv : Array[String]) -> Unit {
  let badfirst = "invalid first argument to 'wordlist' function"
  let badsecond = "invalid second argument to 'wordlist' function"
  let mut start = parse_numeric(argv[0], badfirst)
  if start < 1L {
    fatal(expanding_var.val.val, "\{badfirst}: '\{start}'")
  }
  let stop = parse_numeric(argv[1], badsecond)
  if stop < 0L {
    fatal(expanding_var.val.val, "\{badsecond}: '\{stop}'")
  }
  let mut count = stop - start + 1L
  if count > 0L {
    let s = argv[2]
    let mut pos = 0
    let mut first_start = -1
    let mut last_end = -1
    while find_next_token(s, pos) is Some((st, en)) {
      pos = en
      start -= 1L
      if start == 0L {
        first_start = st
        last_end = en
        break
      }
    }
    if first_start >= 0 {
      count -= 1L
      while count > 0L {
        match find_next_token(s, pos) {
          Some((_, en)) => {
            pos = en
            last_end = en
            count -= 1L
          }
          None => break
        }
      }
      out.write_substring(s, first_start, last_end - first_start)
    }
  }
}

///|
async fn func_realpath_async(out : StringBuilder, argv : Array[String]) -> Unit {
  let s = argv[0]
  let mut pos = 0
  let mut first = true
  while find_next_token(s, pos) is Some((st, en)) {
    pos = en
    let tok = str_slice(s, st, en)
    match os_realpath(tok) {
      Some(rp) => {
        if !first {
          out.write_char(' ')
        }
        out.write_string(rp)
        first = false
      }
      None => ()
    }
  }
}

///|
/// C: expand_builtin_function() in function.c
/// Delegates pure non-recursive builtins to `try_eval_simple_builtin_sync` so the
/// async frame stays minimal.
async fn expand_builtin_function(
  out : StringBuilder,
  argv : Array[String],
  entry : FuncEntry,
) -> Unit {
  let argc = argv.length()
  if argc < entry.min_args {
    fatal(
      expanding_var.val.val,
      "insufficient number of arguments (\{argc}) to function '\{entry.name}'",
    )
  }
  if argc == 0 {
    return
  }
  match try_eval_simple_builtin_sync(out, argv, entry.name) {
    Ok(true) => return
    _ => ()
  }
  match entry.name {
    "word" => func_word_async(out, argv)
    "wordlist" => func_wordlist_async(out, argv)
    "wildcard" => out.write_string(string_glob(argv[0]))
    "realpath" => func_realpath_async(out, argv)
    "if" => func_if(out, argv)
    "or" => func_or(out, argv)
    "and" => func_and(out, argv)
    "foreach" => func_foreach(out, argv)
    "let" => func_let(out, argv)
    "call" => func_call(out, argv)
    "value" =>
      match lookup_variable(argv[0]) {
        Some(v) => out.write_string(v.value)
        None => ()
      }
    "eval" =>
      match eval_buffer_hook.val {
        Some(f) => f(argv[0], None)
        None => ()
      }
    "origin" =>
      match lookup_variable(argv[0]) {
        None => out.write_string("undefined")
        Some(v) =>
          match v.origin {
            ODefault => out.write_string("default")
            OEnv => out.write_string("environment")
            OFile => out.write_string("file")
            OEnvOverride => out.write_string("environment override")
            OCommand => out.write_string("command line")
            OOverride => out.write_string("override")
            OAutomatic => out.write_string("automatic")
            OInvalid => abort("func_origin: invalid origin")
          }
      }
    "flavor" =>
      match lookup_variable(argv[0]) {
        None => out.write_string("undefined")
        Some(v) =>
          if v.recursive {
            out.write_string("recursive")
          } else {
            out.write_string("simple")
          }
      }
    "shell" => out.write_string(func_shell_base(argv[0], true))
    "error" => fatal(reading_file.val, argv[0])
    "warning" => error(reading_file.val, argv[0])
    "info" => outputs(false, argv[0] + "\n")
    "file" => func_file(out, argv)
    "intcmp" => func_intcmp(out, argv)
    _ =>
      fatal(expanding_var.val.val, "INTERNAL: unknown function '\{entry.name}'")
  }
}

///|
/// C: handle_function() in function.c
/// `open_idx` points to the '(' or '{' in `s`.
/// If a built-in function invocation is matched, expands it into `out` and returns
/// `Some(close_paren_idx)`; otherwise returns `None`.
pub async fn handle_function(
  out : StringBuilder,
  s : String,
  open_idx : Int32,
) -> Int32? {
  let openparen = s[open_idx].to_int()
  let closeparen = if openparen == '('.to_int() {
    ')'.to_int()
  } else {
    '}'.to_int()
  }
  let name_start = open_idx + 1
  let entry = match lookup_function(s, name_start) {
    Some(e) => e
    None => return None
  }
  let len = s.length()
  let beg = next_token_idx(s, name_start + entry.name.length())
  let mut count = 0
  let mut end = beg
  while end < len {
    let ch = s[end].to_int()
    if ch == openparen {
      count += 1
    } else if ch == closeparen {
      count -= 1
      if count < 0 {
        break
      }
    }
    end += 1
  }
  if count >= 0 {
    let cp_char = closeparen.unsafe_to_char()
    fatal(
      expanding_var.val.val,
      "unterminated call to function '\{entry.name}': missing '\{cp_char}'",
    )
  }
  let argv : Array[String] = []
  let mut p = beg
  let mut nargs = 0
  while p <= end {
    nargs += 1
    let next_comma = if entry.max_args > 0 && nargs == entry.max_args {
      -1
    } else {
      find_next_argument(openparen, closeparen, s, p, end)
    }
    let next = if next_comma < 0 { end } else { next_comma }
    if entry.expand_args {
      argv.push(expand_argument(s, p, next))
    } else {
      argv.push(str_slice(s, p, next))
    }
    p = next + 1
  }
  expand_builtin_function(out, argv, entry)
  Some(end)
}

///|
/// Reset function module state (called by reset_globals).
pub fn reset_function_globals() -> Unit {
  init_function_table()
  call_max_args.val = 0
  eval_buffer_hook.val = None
}
