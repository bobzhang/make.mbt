// Unit tests for archive support (ar.mbt / arscan.mbt).

///|
fn make_ar_hdr(name : String, date : Int64, size : Int32) -> Array[Byte] {
  let hdr : Array[Byte] = Array::make(60, b' ')
  let write_field = fn(off : Int32, width : Int32, s : String) {
    let n = if s.length() < width { s.length() } else { width }
    for i = 0; i < n; i = i + 1 {
      hdr[off + i] = s[i].to_int().to_byte()
    }
  }
  write_field(0, 16, name)
  write_field(16, 12, date.to_string())
  write_field(28, 6, "0")
  write_field(34, 6, "0")
  write_field(40, 8, "100644")
  write_field(48, 10, size.to_string())
  hdr[58] = b'`'
  hdr[59] = b'\n'
  hdr
}

///|
fn append_ar_bytes(dst : Array[Byte], src : Array[Byte]) -> Unit {
  for b in src {
    dst.push(b)
  }
}

///|
fn append_ar_str(dst : Array[Byte], s : String) -> Unit {
  for i = 0; i < s.length(); i = i + 1 {
    dst.push(s[i].to_int().to_byte())
  }
}

///|
fn build_test_archive(entries : Array[(String, Int64, Array[Byte])]) -> Bytes {
  let out : Array[Byte] = []
  append_ar_str(out, "!<arch>\n")
  for entry in entries {
    let (name, date, body) = entry
    append_ar_bytes(out, make_ar_hdr(name, date, body.length()))
    append_ar_bytes(out, body)
    if body.length() % 2 != 0 {
      out.push(b'\n')
    }
  }
  Bytes::from_array(out[:])
}

///|
async test "ar: standard SysV, GNU // long names, BSD #1/ long names, glob, and touch" {
  @engine.reset_globals()
  let tmpdir = "/tmp/mbt_make_ar_test"
  @engine.os_remove_recursive(tmpdir)
  @engine.os_create_dir(tmpdir)
  defer @engine.os_remove_recursive(tmpdir)

  // 1. GNU/SysV archive with regular + odd-sized + // long name table.
  let long_name = "very_long_member_name_12345.o"
  let namemap_str = long_name + "/\n"
  let namemap_bytes : Array[Byte] = []
  append_ar_str(namemap_bytes, namemap_str)
  let gnu_ar = build_test_archive([
    ("//", 0L, namemap_bytes),
    ("a1.o/", 1700000100L, [b'a', b'b', b'c']), // odd size 3 -> padded to 4
    ("a2.o/", 1700000200L, [b'x', b'y']),
    ("/0", 1700000300L, [b'z']),
  ])
  let gnu_path = "\{tmpdir}/libgnu.a"
  @afs.write_binary(gnu_path, gnu_ar[:], create_mode=CreateOrTruncate)

  assert_eq(@engine.ar_member_date("\{gnu_path}(a1.o)"), 1700000100L)
  assert_eq(@engine.ar_member_date("\{gnu_path}(a2.o)"), 1700000200L)
  assert_eq(@engine.ar_member_date("\{gnu_path}(\{long_name})"), 1700000300L)
  assert_eq(@engine.ar_member_date("\{gnu_path}(missing.o)"), -1L)
  assert_true(@engine.file_exists_p("\{gnu_path}(a1.o)"))
  assert_false(@engine.file_exists_p("\{gnu_path}(missing.o)"))

  // ar_glob sorted matching
  match @engine.ar_glob(gnu_path, "*.o") {
    Some(ms) => {
      assert_eq(ms.length(), 3)
      assert_eq(ms[0], "\{gnu_path}(a1.o)")
      assert_eq(ms[1], "\{gnu_path}(a2.o)")
      assert_eq(ms[2], "\{gnu_path}(\{long_name})")
    }
    None => fail("expected ar_glob matches")
  }

  // 2. BSD/macOS #1/LEN long name with NUL padding.
  let bsd_name = "1234567890123456a"
  let bsd_body : Array[Byte] = []
  append_ar_str(bsd_body, bsd_name)
  // Pad name to 20 bytes with NULs (macOS ar behavior), followed by 4 payload bytes.
  bsd_body.push(b'\x00')
  bsd_body.push(b'\x00')
  bsd_body.push(b'\x00')
  bsd_body.push(b'd')
  bsd_body.push(b'a')
  bsd_body.push(b't')
  bsd_body.push(b'a')
  let bsd_ar = build_test_archive([
    ("#1/20", 1700000400L, bsd_body),
    ("short.o", 1700000500L, [b'1', b'2']),
  ])
  let bsd_path = "\{tmpdir}/libbsd.a"
  @afs.write_binary(bsd_path, bsd_ar[:], create_mode=CreateOrTruncate)

  assert_eq(@engine.ar_member_date("\{bsd_path}(\{bsd_name})"), 1700000400L)
  assert_eq(@engine.ar_member_date("\{bsd_path}(short.o)"), 1700000500L)
  assert_true(@engine.ar_glob(bsd_path, "123456*a") is Some([_]))

  // 3. ar_touch updates member header date to archive mtime.
  let rc = @engine.ar_touch("\{gnu_path}(a1.o)")
  assert_eq(rc, 0)
  let new_date = @engine.ar_member_date("\{gnu_path}(a1.o)")
  assert_true(new_date > 1700000100L)

  // 4. UTF-8 archive member name (P1-12) and $(wildcard lib.a(*.o)) (P0-4)
  let utf8_name = "café.o"
  let utf8_bytes = @engine.os_string_to_bytes(utf8_name + "/\n")
  let utf8_namemap : Array[Byte] = []
  for k = 0; k < utf8_bytes.length(); k = k + 1 {
    utf8_namemap.push(utf8_bytes[k])
  }
  let utf8_ar = build_test_archive([
    ("//", 0L, utf8_namemap),
    ("/0", 1700000600L, [b'o', b'k']),
  ])
  let utf8_path = "\{tmpdir}/libutf8.a"
  @afs.write_binary(utf8_path, utf8_ar[:], create_mode=CreateOrTruncate)
  assert_eq(@engine.ar_member_date("\{utf8_path}(\{utf8_name})"), 1700000600L)
  assert_eq(@engine.string_glob("\{utf8_path}(*.o)"), "\{utf8_path}(café.o)")

  // 4. ar_name_equal truncation semantics.
  assert_true(@engine.ar_name_equal("dir/foo.o", "foo.o", false))
  assert_true(
    @engine.ar_name_equal("12345678901234567890", "123456789012345", true),
  )
  assert_false(
    @engine.ar_name_equal("12345678901234567890", "123456789012345", false),
  )
}
