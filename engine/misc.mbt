// Miscellaneous string, token, character map, and utility helpers (port of misc.c & stopchar_map).

///|
/// Bitmasks for stopchar_map (makeint.h).
pub const MAP_NUL : Int32 = 0x0001

///|
pub const MAP_BLANK : Int32 = 0x0002

///|
pub const MAP_NEWLINE : Int32 = 0x0004

///|
pub const MAP_COMMENT : Int32 = 0x0008

///|
pub const MAP_SEMI : Int32 = 0x0010

///|
pub const MAP_EQUALS : Int32 = 0x0020

///|
pub const MAP_COLON : Int32 = 0x0040

///|
pub const MAP_VARSEP : Int32 = 0x0080

///|
pub const MAP_PIPE : Int32 = 0x0100

///|
pub const MAP_DOT : Int32 = 0x0200

///|
pub const MAP_COMMA : Int32 = 0x0400

///|
pub const MAP_USERFUNC : Int32 = 0x2000

///|
pub const MAP_VARIABLE : Int32 = 0x4000

///|
pub const MAP_DIRSEP : Int32 = 0x8000

///|
pub const MAP_SPACE : Int32 = 0x0006 // MAP_BLANK | MAP_NEWLINE

///|
pub const MAP_PATHSEP : Int32 = 0x0040 // MAP_COLON on POSIX

///|
let stopchar_map : FixedArray[Int32] = FixedArray::make(256, 0)

///|
let stopchar_map_initialized : Ref[Bool] = { val: false, }

///|
/// C: initialize_stopchar_map() in main.c
pub fn initialize_stopchar_map() -> Unit {
  if stopchar_map_initialized.val {
    return
  }
  stopchar_map[0] = MAP_NUL
  stopchar_map['#'.to_int()] = MAP_COMMENT
  stopchar_map[';'.to_int()] = MAP_SEMI
  stopchar_map['='.to_int()] = MAP_EQUALS
  stopchar_map[':'.to_int()] = MAP_COLON
  stopchar_map['|'.to_int()] = MAP_PIPE
  stopchar_map['.'.to_int()] = MAP_DOT | MAP_USERFUNC
  stopchar_map[','.to_int()] = MAP_COMMA
  stopchar_map['('.to_int()] = MAP_VARSEP
  stopchar_map['{'.to_int()] = MAP_VARSEP
  stopchar_map['}'.to_int()] = MAP_VARSEP
  stopchar_map[')'.to_int()] = MAP_VARSEP
  stopchar_map['$'.to_int()] = MAP_VARIABLE
  stopchar_map['-'.to_int()] = MAP_USERFUNC
  stopchar_map['_'.to_int()] = MAP_USERFUNC
  stopchar_map[' '.to_int()] = MAP_BLANK
  stopchar_map['\t'.to_int()] = MAP_BLANK
  stopchar_map['/'.to_int()] = MAP_DIRSEP
  for i = 1; i < 256; i = i + 1 {
    let is_c_space = i == ' '.to_int() ||
      i == '\t'.to_int() ||
      i == '\n'.to_int() ||
      i == '\r'.to_int() ||
      i == 0x0b || // \v
      i == 0x0c // \f
    if is_c_space && (stopchar_map[i] & MAP_BLANK) == 0 {
      stopchar_map[i] = stopchar_map[i] | MAP_NEWLINE
    } else if is_alnum(i) {
      stopchar_map[i] = stopchar_map[i] | MAP_USERFUNC
    }
  }
  stopchar_map_initialized.val = true
}

///|
/// C: STOP_SET(_v, _m)
pub fn stop_set(c : Int32, mask : Int32) -> Bool {
  if !stopchar_map_initialized.val {
    initialize_stopchar_map()
  }
  if c >= 0 && c < 256 {
    (stopchar_map[c] & mask) != 0
  } else {
    false
  }
}

///|
/// C: ISBLANK(c) - space or tab only
pub fn is_blank(c : Int32) -> Bool {
  c == ' '.to_int() || c == '\t'.to_int()
}

///|
/// C: ISSPACE(c) - space, tab, \n, \r, \v, \f
pub fn is_space(c : Int32) -> Bool {
  c == ' '.to_int() ||
  c == '\t'.to_int() ||
  c == '\n'.to_int() ||
  c == '\r'.to_int() ||
  c == 0x0b ||
  c == 0x0c
}

///|
/// C: END_OF_TOKEN(c)
pub fn end_of_token_char(c : Int32) -> Bool {
  c == 0 || is_space(c)
}

///|
/// C: ISDIRSEP(c)
pub fn is_dirsep(c : Int32) -> Bool {
  c == '/'.to_int()
}

///|
/// C: ISDIGIT(c)
pub fn is_digit(c : Int32) -> Bool {
  c >= '0'.to_int() && c <= '9'.to_int()
}

///|
pub fn is_alpha(c : Int32) -> Bool {
  (c >= 'a'.to_int() && c <= 'z'.to_int()) ||
  (c >= 'A'.to_int() && c <= 'Z'.to_int())
}

///|
pub fn is_alnum(c : Int32) -> Bool {
  is_alpha(c) || is_digit(c)
}

///|
pub fn to_lower_ascii(c : Int32) -> Int32 {
  if c >= 'A'.to_int() && c <= 'Z'.to_int() {
    c + 32
  } else {
    c
  }
}

///|
/// Safe substring slice [start, end).
pub fn str_slice(s : String, start : Int32, end : Int32) -> String {
  if start >= end || start >= s.length() {
    ""
  } else {
    let e = if end > s.length() { s.length() } else { end }
    s[start:e].to_owned()
  }
}

///|
/// Code unit at index `i` as Int, or 0 if out of bounds.
pub fn char_at_or_nul(s : String, i : Int32) -> Int32 {
  if i >= 0 && i < s.length() {
    s[i].to_int()
  } else {
    0
  }
}

///|
/// C: next_token() - index of first non-whitespace char (or s.length()).
pub fn next_token_idx(s : String, start : Int32) -> Int32 {
  let len = s.length()
  let mut i = start
  while i < len && is_space(s[i].to_int()) {
    i += 1
  }
  i
}

///|
/// C: end_of_token() - index of first whitespace or end of string.
pub fn end_of_token_idx(s : String, start : Int32) -> Int32 {
  let len = s.length()
  let mut i = start
  while i < len && !is_space(s[i].to_int()) {
    i += 1
  }
  i
}

///|
/// C: next_token() returning sliced String.
pub fn next_token(s : String) -> String {
  let i = next_token_idx(s, 0)
  str_slice(s, i, s.length())
}

///|
/// C: end_of_token() returning sliced String from first whitespace.
pub fn end_of_token(s : String) -> String {
  let i = end_of_token_idx(s, 0)
  str_slice(s, i, s.length())
}

///|
/// C: find_next_token() in misc.c
/// Returns Some((tok_start, tok_end)) for the next whitespace-delimited token at or after `pos`.
pub fn find_next_token(s : String, pos : Int32) -> (Int32, Int32)? {
  let start = next_token_idx(s, pos)
  if start >= s.length() {
    return None
  }
  let end = end_of_token_idx(s, start)
  Some((start, end))
}

///|
/// C: strip_whitespace() in function.c
/// Returns (beg, end_exclusive) after stripping leading and trailing ISSPACE chars.
pub fn strip_whitespace_bounds(s : String) -> (Int32, Int32) {
  let mut beg = 0
  let mut end = s.length()
  while beg < end && is_space(s[beg].to_int()) {
    beg += 1
  }
  while end > beg && is_space(s[end - 1].to_int()) {
    end -= 1
  }
  (beg, end)
}

///|
/// C: lindex() in misc.c
/// Search s[start..limit) for char `c`. Returns index or -1.
pub fn lindex(s : String, start : Int32, limit : Int32, c : Int32) -> Int32 {
  let lim = if limit > s.length() { s.length() } else { limit }
  for i = start; i < lim; i = i + 1 {
    if s[i].to_int() == c {
      return i
    }
  }
  -1
}

///|
/// C: strchr equivalent from start index. Returns index or -1.
pub fn str_index_char(s : String, start : Int32, c : Int32) -> Int32 {
  lindex(s, start, s.length(), c)
}

///|
/// C: strrchr equivalent. Returns last index of `c` in s[0..limit), or -1.
pub fn str_rindex_char(s : String, c : Int32) -> Int32 {
  let mut i = s.length() - 1
  while i >= 0 {
    if s[i].to_int() == c {
      return i
    }
    i -= 1
  }
  -1
}

///|
/// C: strstr equivalent from `start`. Returns index of `needle` in `haystack` at or after `start`, or -1.
pub fn str_find_from(
  haystack : String,
  needle : String,
  start : Int32,
) -> Int32 {
  let hlen = haystack.length()
  let nlen = needle.length()
  if nlen == 0 {
    return if start <= hlen { start } else { -1 }
  }
  if start + nlen > hlen {
    return -1
  }
  let first = needle[0]
  let limit = hlen - nlen
  for i = start; i <= limit; i = i + 1 {
    if haystack[i] == first {
      let mut ok = true
      for j = 1; j < nlen; j = j + 1 {
        if haystack[i + j] != needle[j] {
          ok = false
          break
        }
      }
      if ok {
        return i
      }
    }
  }
  -1
}

///|
/// C: skip_reference() in misc.c
/// Given `pos` pointing to the char AFTER '$', return index after the variable reference.
pub fn skip_reference(s : String, pos : Int32) -> Int32 {
  let len = s.length()
  if pos >= len {
    return len
  }
  let openparen = s[pos].to_int()
  let closeparen = if openparen == '('.to_int() {
    ')'.to_int()
  } else if openparen == '{'.to_int() {
    '}'.to_int()
  } else {
    return pos + 1
  }
  let mut count = 1
  let mut p = pos + 1
  while p < len {
    let ch = s[p].to_int()
    if ch == openparen {
      count += 1
    } else if ch == closeparen {
      count -= 1
      if count == 0 {
        return p + 1
      }
    }
    p += 1
  }
  len
}

///|
/// C: collapse_continuations() in misc.c
/// Discard backslash-newline combinations. Backslash-backslash-newline becomes backslash-newline.
pub fn collapse_continuations(line : String) -> String {
  let first_nl = str_index_char(line, 0, '\n'.to_int())
  if first_nl < 0 {
    return line
  }
  let len = line.length()
  let out : Array[UInt16] = Array(capacity=len)
  let mut inp = 0
  let mut q = first_nl
  while q >= 0 {
    // Count consecutive backslashes immediately before '\n' at index q.
    let mut bcount = 0
    let mut bp = q - 1
    while bp >= 0 && line[bp] == '\\' {
      bcount += 1
      bp -= 1
    }
    // Wait: backslashes before `inp` could only exist if we somehow moved past them,
    // which cannot happen because `inp` always starts right after '\n' (or after leading blanks).
    // Still, keep half of the backslashes: bcount / 2.
    // Note: in C, `out_line_length = (p - in) + i - i/2` where i = -bcount.
    // Since i is negative: i - i/2 = -(bcount - bcount/2).
    // Wait: what if `q - bcount < inp`? Not possible because line[inp-1] was '\n' or blank, not '\\'.
    let non_bs_end = q - bcount
    for k = inp; k < non_bs_end; k = k + 1 {
      out.push(line[k])
    }
    let keep_bs = bcount / 2
    for _k = 0; _k < keep_bs; _k = _k + 1 {
      out.push('\\')
    }
    // Advance inp past '\n'.
    inp = q + 1
    if (bcount & 1) != 0 {
      // Odd number of backslashes: backslash-newline continuation!
      // Skip leading ISBLANK on next line.
      while inp < len && is_blank(line[inp].to_int()) {
        inp += 1
      }
      // Special case: odd number of '$' immediately preceding the continuation -> replace "$\" with empty string.
      let mut dcount = 0
      let mut dp = out.length() - 1
      while dp >= 0 && out[dp] == '$' {
        dcount += 1
        dp -= 1
      }
      let dollar = (dcount & 1) != 0
      if dollar {
        let _ = out.pop()
      }
      if !posix_pedantic.val {
        while out.length() > 0 && is_blank(out[out.length() - 1].to_int()) {
          let _ = out.pop()
        }
      }
      if !dollar {
        out.push(' ')
      }
    } else {
      // Even number of backslashes: newline is not quoted, emit it.
      out.push('\n')
    }
    q = str_index_char(line, inp, '\n'.to_int())
  }
  for k = inp; k < len; k = k + 1 {
    out.push(line[k])
  }
  let sb = StringBuilder(capacity=out.length())
  for ch in out {
    sb.write_char(ch.to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
/// C: find_char_unquote() in read.c
/// Search `s` for an unquoted `stop` char, compressing escaping backslashes up to it.
/// Returns (modified_string, index_of_stop_or_neg1).
pub fn find_char_unquote(s : String, stop : Int32) -> (String, Int32) {
  let first = str_index_char(s, 0, stop)
  if first < 0 {
    return (s, -1)
  }
  if first == 0 || s[first - 1] != '\\' {
    return (s, first)
  }
  let len = s.length()
  let sb = StringBuilder(capacity=len)
  let mut seg_start = 0
  let mut p = first
  let mut out_len = 0
  while p >= 0 {
    // Count backslashes immediately preceding s[p] (down to seg_start).
    let mut bs = 0
    let mut bp = p - 1
    while bp >= seg_start && s[bp] == '\\' {
      bs += 1
      bp -= 1
    }
    let pre_end = p - bs
    if pre_end > seg_start {
      let chunk = str_slice(s, seg_start, pre_end)
      sb.write_string(chunk)
      out_len += pre_end - seg_start
    }
    let half = bs / 2
    for _k = 0; _k < half; _k = _k + 1 {
      sb.write_char('\\')
      out_len += 1
    }
    if (bs & 1) == 0 {
      // Even number of backslashes: stop char is UNQUOTED!
      let stop_idx = out_len
      sb.write_string(str_slice(s, p, len))
      return (sb.to_string(), stop_idx)
    } else {
      // Odd number of backslashes: stop char was QUOTED; keep it and continue.
      sb.write_char(stop.unsafe_to_char())
      out_len += 1
      seg_start = p + 1
      p = str_index_char(s, seg_start, stop)
    }
  }
  if seg_start < len {
    sb.write_string(str_slice(s, seg_start, len))
  }
  (sb.to_string(), -1)
}

///|
/// C: find_percent() in read.c
/// Returns (unquoted_pattern, index_of_percent_or_neg1).
pub fn find_percent(pattern : String) -> (String, Int32) {
  find_char_unquote(pattern, '%'.to_int())
}

///|
/// Zero-allocation check: does `haystack` match `needle` starting at `offset`?
pub fn str_eq_at(haystack : String, offset : Int32, needle : String) -> Bool {
  let nlen = needle.length()
  if offset < 0 || offset + nlen > haystack.length() {
    return false
  }
  for i = 0; i < nlen; i = i + 1 {
    if haystack[offset + i] != needle[i] {
      return false
    }
  }
  true
}

///|
/// Zero-allocation check: does `haystack[offset .. offset + plen]` match `pattern[0 .. plen]`?
pub fn str_eq_prefix_at(
  haystack : String,
  offset : Int32,
  pattern : String,
  plen : Int32,
) -> Bool {
  if offset < 0 || offset + plen > haystack.length() || plen > pattern.length() {
    return false
  }
  for i = 0; i < plen; i = i + 1 {
    if haystack[offset + i] != pattern[i] {
      return false
    }
  }
  true
}

///|
/// C: find_map_unquote() in read.c
/// Scans `s` starting from `start` until an unquoted char matching `stopmap` (or end of string).
/// Unquotes escaped stopmap chars encountered before the match.
/// Returns (unquoted_token_before_stop, next_pos_in_s_at_stop_or_len).
/// Defers StringBuilder allocation until a backslash escape is actually encountered.
pub fn find_map_unquote_token(
  s : String,
  start : Int32,
  stopmap : Int32,
) -> (String, Int32) {
  let len = s.length()
  let smap = stopmap | MAP_NUL
  let mut sb : StringBuilder? = None
  let mut seg_start = start
  let mut p = start
  while p < len {
    let ch = s[p].to_int()
    if !stop_set(ch, smap) {
      p += 1
      continue
    }
    if ch == '$'.to_int() && (stopmap & MAP_VARIABLE) != 0 {
      p = skip_reference(s, p + 1)
      continue
    }
    // Fast check: any preceding backslash?
    if p > seg_start && s[p - 1] == '\\' {
      let mut bs = 1
      let mut bp = p - 2
      while bp >= seg_start && s[bp] == '\\' {
        bs += 1
        bp -= 1
      }
      let b = match sb {
        Some(existing) => existing
        None => {
          let created = StringBuilder(capacity=p - start + 8)
          sb = Some(created)
          created
        }
      }
      let pre_end = p - bs
      if pre_end > seg_start {
        b.write_substring(s, seg_start, pre_end - seg_start)
      }
      let half = bs / 2
      for _k = 0; _k < half; _k = _k + 1 {
        b.write_char('\\')
      }
      if (bs & 1) == 0 {
        return (b.to_string(), p)
      } else {
        b.write_substring(s, p, 1)
        seg_start = p + 1
        p += 1
      }
    } else {
      match sb {
        None => return (str_slice(s, seg_start, p), p)
        Some(b) => {
          if p > seg_start {
            b.write_substring(s, seg_start, p - seg_start)
          }
          return (b.to_string(), p)
        }
      }
    }
  }
  match sb {
    None => (str_slice(s, seg_start, len), len)
    Some(b) => {
      if len > seg_start {
        b.write_substring(s, seg_start, len - seg_start)
      }
      (b.to_string(), len)
    }
  }
}

///|
/// C: alpha_compare() in misc.c (matches strcmp lexicographical order).
pub fn alpha_compare(s1 : String, s2 : String) -> Int32 {
  let l1 = s1.length()
  let l2 = s2.length()
  let min_len = if l1 < l2 { l1 } else { l2 }
  for i = 0; i < min_len; i = i + 1 {
    let c1 = s1[i].to_int()
    let c2 = s2[i].to_int()
    if c1 != c2 {
      return c1 - c2
    }
  }
  l1 - l2
}

///|
/// ASCII case-insensitive comparison (strncasecmp / strcasecmp).
pub fn strcasecmp_ascii(s1 : String, s2 : String) -> Int32 {
  let l1 = s1.length()
  let l2 = s2.length()
  let min_len = if l1 < l2 { l1 } else { l2 }
  for i = 0; i < min_len; i = i + 1 {
    let c1 = to_lower_ascii(s1[i].to_int())
    let c2 = to_lower_ascii(s2[i].to_int())
    if c1 != c2 {
      return c1 - c2
    }
  }
  l1 - l2
}

///|
/// C: make_seed / make_rand in misc.c (xorshift32).
let mk_rand_state : Ref[UInt32] = { val: 0U, }

///|
let mk_rand_salt : Ref[UInt32] = { val: 0x9E37_79B9U, }

///|
pub fn make_seed(seed : UInt32) -> Unit {
  mk_rand_state.val = seed
}

///|
pub fn make_rand() -> UInt32 {
  if mk_rand_state.val == 0U {
    let now = @env.now()
    let lo = (now & 0xFFFF_FFFFUL).to_uint()
    let hi = ((now >> 32) & 0xFFFF_FFFFUL).to_uint()
    mk_rand_salt.val = mk_rand_salt.val + 0x9E37_79B9U
    let mut seed = lo ^ (hi * 0x85EB_CA6BU) ^ mk_rand_salt.val
    // SplitMix32 avalanche so adjacent timestamps produce well-separated seeds.
    seed = (seed ^ (seed >> 16)) * 0x85EB_CA6BU
    seed = (seed ^ (seed >> 13)) * 0xC2B2_AE35U
    seed = seed ^ (seed >> 16)
    mk_rand_state.val = if seed == 0U { 1U } else { seed }
  }
  let mut s = mk_rand_state.val
  s = s ^ (s << 13)
  s = s ^ (s >> 17)
  s = s ^ (s << 5)
  mk_rand_state.val = s
  s
}

///|
/// C: make_toui() in misc.c
pub fn make_toui(s : String) -> (UInt32, String?) {
  if s.length() == 0 {
    return (0U, Some("Missing value"))
  }
  let mut i = next_token_idx(s, 0)
  if i >= s.length() {
    return (0U, Some("Invalid value"))
  }
  if s[i] == '+' {
    i += 1
  }
  if i >= s.length() || !is_digit(s[i].to_int()) {
    return (0U, Some("Invalid value"))
  }
  let mut val : UInt64 = 0UL
  while i < s.length() && is_digit(s[i].to_int()) {
    val = val * 10UL + (s[i].to_int() - '0'.to_int()).to_uint64()
    i += 1
  }
  if i != s.length() {
    return (val.to_uint(), Some("Invalid value"))
  }
  (val.to_uint(), None)
}

///|
/// Reset misc state (for unit tests).
pub fn reset_misc_globals() -> Unit {
  initialize_stopchar_map()
  mk_rand_state.val = 0U
}
