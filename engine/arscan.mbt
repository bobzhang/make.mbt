// Archive scanning and member touching (port of arscan.c).
// Supports standard Unix/POSIX, GNU/SysV (// / ARFILENAMES/ long name table),
// and 4.4BSD/macOS (#1/LEN embedded long names) ar archive formats.

///|
const SARMAG : Int32 = 8

///|
const AR_HDR_SIZE : Int32 = 60

///|
const AR_NAME_LEN : Int32 = 16

///|
/// C: parse_int() in arscan.c
async fn ar_parse_int(
  data : FixedArray[Byte],
  offset : Int32,
  len : Int32,
  base : Int32,
  max : UInt64,
  field_type : String,
  archive : String,
  name : String,
) -> UInt64 {
  let end = offset + len
  let maxchar = '0'.to_int() + base - 1
  let mut p = offset
  while p < end && data[p] == b' ' {
    p += 1
  }
  let mut val : UInt64 = 0UL
  let ubase = base.to_uint64()
  while p < end && data[p] != b' ' {
    let ch = data[p].to_int()
    if ch < '0'.to_int() || ch > maxchar {
      fatal(None, "invalid \{field_type} for archive \{archive} member \{name}")
    }
    let digit = (ch - '0'.to_int()).to_uint64()
    if val > (max - digit) / ubase {
      fatal(None, "invalid \{field_type} for archive \{archive} member \{name}")
    }
    val = val * ubase + digit
    p += 1
  }
  val
}

///|
/// Decode UTF-8 / surrogateescape bytes from `data[start .. start+len]`, stopping at NUL.
fn ar_buf_to_string(
  data : FixedArray[Byte],
  start : Int32,
  len : Int32,
) -> String {
  let limit = start + len
  let mut end = start
  while end < limit && data[end] != b'\x00' {
    end += 1
  }
  if end <= start {
    return ""
  }
  let bytes = Bytes::from_array(data[start:end])
  os_bytes_to_string(bytes)
}

///|
/// Decode NUL-terminated string from namemap buffer starting at `offset`.
fn ar_namemap_lookup(namemap : FixedArray[Byte], offset : Int32) -> String {
  let n = namemap.length()
  let mut end = offset
  while end < n && namemap[end] != b'\x00' {
    end += 1
  }
  if end <= offset {
    return ""
  }
  let bytes = Bytes::from_array(namemap[offset:end])
  os_bytes_to_string(bytes)
}

///|
/// C: ar_scan() in arscan.c
/// Scan archive `archive` using positional read_at (reading only headers, not member bodies),
/// invoking `callback(mem_name, truncated, hdrpos, datapos, size, date)` for each member.
/// If `callback` returns non-zero, immediately return that value.
/// Returns -1 if archive does not exist, -2 if invalid archive format, 0 if scanned completely.
pub async fn ar_scan(
  archive : String,
  callback : (String, Bool, Int64, Int64, Int64, Int64) -> Int64,
) -> Int64 {
  let rf = match os_open_rand_file(archive) {
    Some(f) => f
    None => return -1L
  }
  defer rf.close()
  let total_len = rf.size
  if total_len < SARMAG.to_int64() {
    return -2L
  }
  let hdr : FixedArray[Byte] = FixedArray::make(AR_HDR_SIZE, b'\x00')
  if !rf.read_exact_at(hdr, SARMAG, 0L) {
    return -2L
  }
  // Check "!<arch>\n" magic header.
  if hdr[0] != b'!' ||
    hdr[1] != b'<' ||
    hdr[2] != b'a' ||
    hdr[3] != b'r' ||
    hdr[4] != b'c' ||
    hdr[5] != b'h' ||
    hdr[6] != b'>' ||
    hdr[7] != b'\n' {
    return -2L
  }

  let mut namemap : FixedArray[Byte]? = None
  let mut member_offset : Int64 = SARMAG.to_int64()

  while true {
    if member_offset == total_len {
      break
    }
    if member_offset < 0L || member_offset + AR_HDR_SIZE.to_int64() > total_len {
      return -2L
    }
    if !rf.read_exact_at(hdr, AR_HDR_SIZE, member_offset) {
      return -2L
    }
    // Check ar_fmag == "`\n" at bytes [58..60].
    if hdr[58] != b'`' || hdr[59] != b'\n' {
      return -2L
    }

    // Extract ar_name (16 bytes), trimming trailing spaces.
    let mut name_end = AR_NAME_LEN
    while name_end > 0 && hdr[name_end - 1] == b' ' {
      name_end -= 1
    }
    let mut name = ar_buf_to_string(hdr, 0, name_end)
    let is_namemap = name == "//" || name == "ARFILENAMES/"

    // Strip trailing '/' if present.
    if name.length() > 0 && name[name.length() - 1] == '/' {
      name = str_slice(name, 0, name.length() - 1)
    }

    let mut long_name = false
    let data_pos = member_offset + AR_HDR_SIZE.to_int64()

    if !is_namemap &&
      name.length() > 0 &&
      (name[0] == ' ' || name[0] == '/') &&
      namemap is Some(nm) {
      let (name_off_u, err) = make_toui(str_slice(name, 1, name.length()))
      if err is Some(_) {
        return -2L
      }
      let name_off = name_off_u.reinterpret_as_int()
      if name_off < 0 || name_off >= nm.length() {
        return -2L
      }
      name = ar_namemap_lookup(nm, name_off)
      if name.length() < 1 {
        return -2L
      }
      long_name = true
    } else if name.has_prefix("#1/") {
      let (name_len_u, err) = make_toui(str_slice(name, 3, name.length()))
      if err is Some(_) || name_len_u == 0U || name_len_u > 65536U {
        return -2L
      }
      let name_len = name_len_u.reinterpret_as_int()
      if data_pos + name_len.to_int64() > total_len {
        return -2L
      }
      let name_buf : FixedArray[Byte] = FixedArray::make(name_len, b'\x00')
      if !rf.read_exact_at(name_buf, name_len, data_pos) {
        return -2L
      }
      // BSD/macOS ar pads #1/LEN filenames with trailing NUL bytes; stop at first NUL.
      name = ar_buf_to_string(name_buf, 0, name_len)
      long_name = true
    }

    let _eltmode = ar_parse_int(
      hdr, 40, 8, 8, 0xFFFF_FFFFUL, "mode", archive, name,
    )
    let eltsize_u = ar_parse_int(
      hdr, 48, 10, 10, 0x7FFF_FFFF_FFFF_FFFFUL, "size", archive, name,
    )
    let eltdate_u = ar_parse_int(
      hdr, 16, 12, 10, 0x7FFF_FFFF_FFFF_FFFFUL, "date", archive, name,
    )
    let _eltuid = ar_parse_int(
      hdr, 28, 6, 10, 0x7FFF_FFFFUL, "uid", archive, name,
    )
    let _eltgid = ar_parse_int(
      hdr, 34, 6, 10, 0x7FFF_FFFFUL, "gid", archive, name,
    )

    let eltsize = eltsize_u.reinterpret_as_int64()
    let eltdate = eltdate_u.reinterpret_as_int64()

    let fnval = callback(
      name,
      !long_name,
      member_offset,
      data_pos,
      eltsize,
      eltdate,
    )
    if fnval != 0L {
      return fnval
    }

    if is_namemap {
      if eltsize > 0x7FFF_FFFFL || data_pos + eltsize > total_len {
        return -2L
      }
      let sz = eltsize.to_int()
      let nm : FixedArray[Byte] = FixedArray::make(sz, b'\x00')
      if !rf.read_exact_at(nm, sz, data_pos) {
        return -2L
      }
      for k = 0; k < sz; k = k + 1 {
        if nm[k] == b'\n' {
          nm[k] = b'\x00'
          if k > 0 && nm[k - 1] == b'/' {
            nm[k - 1] = b'\x00'
          }
        }
      }
      namemap = Some(nm)
    }

    if eltsize < 0L || data_pos + eltsize > total_len {
      return -2L
    }
    member_offset = data_pos + eltsize
    if (member_offset & 1L) != 0L {
      member_offset += 1L
    }
  }

  0L
}

///|
/// C: ar_name_equal() in arscan.c
/// Return true iff NAME matches MEM. If TRUNCATED is true, MEM may be truncated
/// to AR_NAME_LEN - 1 (15) characters.
pub fn ar_name_equal(name_in : String, mem : String, truncated : Bool) -> Bool {
  if name_in == mem {
    return true
  }
  let slash = str_rindex_char(name_in, '/'.to_int())
  let name = if slash >= 0 {
    str_slice(name_in, slash + 1, name_in.length())
  } else {
    name_in
  }
  if truncated {
    let max_len = AR_NAME_LEN - 1
    let nlen = name.length()
    let mlen = mem.length()
    let cmp_len = if nlen < max_len { nlen } else { max_len }
    if mlen < cmp_len {
      return false
    }
    if nlen < max_len && mlen != nlen {
      return false
    }
    for i = 0; i < cmp_len; i = i + 1 {
      if name[i] != mem[i] {
        return false
      }
    }
    if nlen >= max_len && mlen > max_len {
      // Truncated comparison only compares first max_len chars (strneq).
      return true
    }
    true
  } else {
    name == mem
  }
}

///|
/// C: ar_member_touch() in arscan.c
/// Set date of member MEMNAME in archive ARNAME to archive's current mtime.
/// Returns: (0, "") on success, (-1, "") if archive missing, (-2, "") if invalid archive,
/// (-3, emsg) on I/O error, (1, "") if member not found.
pub async fn ar_member_touch(
  arname : String,
  memname : String,
) -> (Int32, String) {
  let pos = ar_scan(arname, fn(mem, truncated, hdrpos, _, _, _) {
    if ar_name_equal(memname, mem, truncated) {
      hdrpos
    } else {
      0L
    }
  })
  if pos < 0L {
    return (pos.to_int(), "")
  }
  if pos == 0L {
    return (1, "")
  }
  match os_ar_write_date(arname, pos) {
    Ok(_) => (0, "")
    Err(emsg) => (-3, emsg)
  }
}
