// Open-addressing hash table and Jenkins hash (port of hash.c / hash.h).
// Matches GNU Make's exact hash values and slot iteration order for observable tables.

///|
const JHASH_INITVAL : UInt32 = 0xdeadbeefU

///|
fn rol32(v : UInt32, n : Int32) -> UInt32 {
  (v << n) | (v >> (32 - n))
}

///|
fn jhash_mix(a0 : UInt32, b0 : UInt32, c0 : UInt32) -> (UInt32, UInt32, UInt32) {
  let mut a = a0
  let mut b = b0
  let mut c = c0
  a = a - c
  a = a ^ rol32(c, 4)
  c = c + b
  b = b - a
  b = b ^ rol32(a, 6)
  a = a + c
  c = c - b
  c = c ^ rol32(b, 8)
  b = b + a
  a = a - c
  a = a ^ rol32(c, 16)
  c = c + b
  b = b - a
  b = b ^ rol32(a, 19)
  a = a + c
  c = c - b
  c = c ^ rol32(b, 4)
  b = b + a
  (a, b, c)
}

///|
fn jhash_final(
  a0 : UInt32,
  b0 : UInt32,
  c0 : UInt32,
) -> (UInt32, UInt32, UInt32) {
  let mut a = a0
  let mut b = b0
  let mut c = c0
  c = c ^ b
  c = c - rol32(b, 14)
  a = a ^ c
  a = a - rol32(c, 11)
  b = b ^ a
  b = b - rol32(a, 25)
  c = c ^ b
  c = c - rol32(b, 16)
  a = a ^ c
  a = a - rol32(c, 4)
  b = b ^ a
  b = b - rol32(a, 14)
  c = c ^ b
  c = c - rol32(b, 24)
  (a, b, c)
}

///|
/// Little-endian 32-bit load of up to 4 bytes at `off` in `bytes`.
fn jhash_load_le32(bytes : Bytes, off : Int32, len : Int32) -> UInt32 {
  let mut val : UInt32 = 0U
  if off < len {
    val = val | bytes[off].to_uint()
  }
  if off + 1 < len {
    val = val | (bytes[off + 1].to_uint() << 8)
  }
  if off + 2 < len {
    val = val | (bytes[off + 2].to_uint() << 16)
  }
  if off + 3 < len {
    val = val | (bytes[off + 3].to_uint() << 24)
  }
  val
}

///|
/// Little-endian sum_up_to_nul() from hash.c:440-460.
fn sum_up_to_nul(
  r0 : UInt32,
  bytes : Bytes,
  off : Int32,
  len : Int32,
) -> (UInt32, Bool) {
  let val = jhash_load_le32(bytes, off, len)
  let flag = (val - 0x01010101U) & val.lnot() & 0x80808080U
  if flag == 0U {
    (r0 + val, false)
  } else if (val & 0xFFU) != 0U {
    if (val & 0xFF00U) == 0U {
      (r0 + (val & 0xFFU), true)
    } else if (val & 0xFF0000U) == 0U {
      (r0 + (val & 0xFFFFU), true)
    } else {
      (r0 + val, true)
    }
  } else {
    (r0, true)
  }
}

///|
/// C: jhash_string() in hash.c (little-endian).
/// Fast path hashes ASCII strings directly from UTF-16 code units without allocating Bytes.
pub fn jhash_string(s : String) -> UInt32 {
  let slen = s.length()
  let mut ascii = true
  for i = 0; i < slen; i = i + 1 {
    if s[i].to_int() >= 0x80 || s[i].to_int() == 0 {
      ascii = false
      break
    }
  }
  if ascii {
    let mut a = JHASH_INITVAL
    let mut b = JHASH_INITVAL
    let mut c = JHASH_INITVAL
    let mut k = 0
    while true {
      let rem1 = slen - k
      if rem1 >= 4 {
        let v = s[k].to_uint() |
          (s[k + 1].to_uint() << 8) |
          (s[k + 2].to_uint() << 16) |
          (s[k + 3].to_uint() << 24)
        a = a + v
        k += 4
      } else {
        let mut v = 0U
        if rem1 >= 1 {
          v = v | s[k].to_uint()
        }
        if rem1 >= 2 {
          v = v | (s[k + 1].to_uint() << 8)
        }
        if rem1 >= 3 {
          v = v | (s[k + 2].to_uint() << 16)
        }
        a = a + v
        break
      }
      let rem2 = slen - k
      if rem2 >= 4 {
        let v = s[k].to_uint() |
          (s[k + 1].to_uint() << 8) |
          (s[k + 2].to_uint() << 16) |
          (s[k + 3].to_uint() << 24)
        b = b + v
        k += 4
      } else {
        let mut v = 0U
        if rem2 >= 1 {
          v = v | s[k].to_uint()
        }
        if rem2 >= 2 {
          v = v | (s[k + 1].to_uint() << 8)
        }
        if rem2 >= 3 {
          v = v | (s[k + 2].to_uint() << 16)
        }
        b = b + v
        break
      }
      let rem3 = slen - k
      if rem3 >= 4 {
        let v = s[k].to_uint() |
          (s[k + 1].to_uint() << 8) |
          (s[k + 2].to_uint() << 16) |
          (s[k + 3].to_uint() << 24)
        c = c + v
        k += 4
      } else {
        let mut v = 0U
        if rem3 >= 1 {
          v = v | s[k].to_uint()
        }
        if rem3 >= 2 {
          v = v | (s[k + 1].to_uint() << 8)
        }
        if rem3 >= 3 {
          v = v | (s[k + 2].to_uint() << 16)
        }
        c = c + v
        break
      }
      let (am, bm, cm) = jhash_mix(a, b, c)
      a = am
      b = bm
      c = cm
    }
    let (_, _, cf) = jhash_final(a, b, c)
    return cf + k.reinterpret_as_uint()
  }
  let bytes = os_string_to_bytes(s)
  let len = bytes.length()
  let mut a = JHASH_INITVAL
  let mut b = JHASH_INITVAL
  let mut c = JHASH_INITVAL
  let mut k = 0
  while true {
    let (a1, nul1) = sum_up_to_nul(a, bytes, k, len)
    a = a1
    if nul1 {
      break
    }
    k += 4
    let (b1, nul2) = sum_up_to_nul(b, bytes, k, len)
    b = b1
    if nul2 {
      break
    }
    k += 4
    let (c1, nul3) = sum_up_to_nul(c, bytes, k, len)
    c = c1
    if nul3 {
      break
    }
    k += 4
    let (am, bm, cm) = jhash_mix(a, b, c)
    a = am
    b = bm
    c = cm
  }
  let (_, _, cf) = jhash_final(a, b, c)
  cf + k.reinterpret_as_uint()
}

///|
/// C: round_up_2() in hash.c
fn round_up_2(n0 : Int32) -> Int32 {
  let mut n = n0.reinterpret_as_uint()
  n = n | (n >> 1)
  n = n | (n >> 2)
  n = n | (n >> 4)
  n = n | (n >> 8)
  n = n | (n >> 16)
  (n + 1U).reinterpret_as_int()
}

///|
priv enum HashSlot[V] {
  Empty
  Deleted
  Occupied(String, V)
}

///|
/// C: struct hash_table in hash.h (specialized for STRING_HASH_1 / STRING_HASH_2 / STRING_COMPARE).
pub struct StringHashTable[V] {
  priv mut vec : Array[HashSlot[V]]
  priv mut size : Int32
  priv mut capacity : Int32
  priv mut fill : Int32
  priv mut empty_slots : Int32
  priv mut rehashes : Int32
  priv mut collisions : Int64
  priv mut lookups : Int64
  priv init_size : Int32
}

///|
/// C: hash_init() in hash.c
pub fn[V] StringHashTable::new(initial_size : Int32) -> StringHashTable[V] {
  let sz = round_up_2(initial_size)
  {
    vec: Array::make(sz, Empty),
    size: sz,
    capacity: sz - sz / 16,
    fill: 0,
    empty_slots: sz,
    rehashes: 0,
    collisions: 0L,
    lookups: 0L,
    init_size: initial_size,
  }
}

///|
/// C: hash_find_slot() in hash.c
fn[V] StringHashTable::find_slot(
  self : StringHashTable[V],
  key : String,
) -> Int32 {
  let mut deleted_slot : Int32 = -1
  let mut hash_2 : UInt32 = 0U
  let mut hash_1 : UInt32 = jhash_string(key)
  let mask = (self.size - 1).reinterpret_as_uint()
  self.lookups += 1L
  while true {
    hash_1 = hash_1 & mask
    let idx = hash_1.reinterpret_as_int()
    match self.vec[idx] {
      Empty => return if deleted_slot >= 0 { deleted_slot } else { idx }
      Deleted => if deleted_slot < 0 { deleted_slot = idx }
      Occupied(k, _) => {
        if k == key {
          return idx
        }
        self.collisions += 1L
      }
    }
    if hash_2 == 0U {
      // STRING_HASH_2 is 0, so (0 | 1) == 1.
      hash_2 = 1U
    }
    hash_1 = hash_1 + hash_2
  }
  0
}

///|
/// C: hash_rehash() in hash.c
fn[V] StringHashTable::rehash(self : StringHashTable[V]) -> Unit {
  let old_size = self.size
  let old_vec = self.vec
  if self.fill >= self.capacity {
    self.size = self.size * 2
    self.capacity = self.size - (self.size >> 4)
  }
  self.rehashes += 1
  self.vec = Array::make(self.size, Empty)
  for i = 0; i < old_size; i = i + 1 {
    match old_vec[i] {
      Occupied(k, v) => {
        let slot = self.find_slot(k)
        self.vec[slot] = Occupied(k, v)
      }
      _ => ()
    }
  }
  self.empty_slots = self.size - self.fill
}

///|
/// C: hash_find_item() in hash.c
pub fn[V] StringHashTable::get(self : StringHashTable[V], key : String) -> V? {
  let idx = self.find_slot(key)
  match self.vec[idx] {
    Occupied(_, v) => Some(v)
    _ => None
  }
}

///|
/// C: hash_insert() in hash.c
pub fn[V] StringHashTable::set(
  self : StringHashTable[V],
  key : String,
  val : V,
) -> Unit {
  let idx = self.find_slot(key)
  match self.vec[idx] {
    Empty => {
      self.fill += 1
      self.empty_slots -= 1
    }
    Deleted => self.fill += 1
    Occupied(_, _) => ()
  }
  self.vec[idx] = Occupied(key, val)
  if self.empty_slots < self.size - self.capacity {
    self.rehash()
  }
}

///|
/// C: hash_delete() in hash.c
pub fn[V] StringHashTable::remove(
  self : StringHashTable[V],
  key : String,
) -> Unit {
  let idx = self.find_slot(key)
  match self.vec[idx] {
    Occupied(_, _) => {
      self.vec[idx] = Deleted
      self.fill -= 1
    }
    _ => ()
  }
}

///|
/// Reset table back to initial size and empty state.
pub fn[V] StringHashTable::clear(self : StringHashTable[V]) -> Unit {
  let sz = round_up_2(self.init_size)
  self.vec = Array::make(sz, Empty)
  self.size = sz
  self.capacity = sz - sz / 16
  self.fill = 0
  self.empty_slots = sz
  self.rehashes = 0
  self.collisions = 0L
  self.lookups = 0L
}

///|
fn round_pct_int(num : Int64, den : Int64) -> Int64 {
  if den <= 0L {
    return 0L
  }
  let pct = 100.0 * num.to_double() / den.to_double()
  (pct + 0.5).to_int64()
}

///|
/// Format hash table stats matching C: hash_print_stats() in hash.c.
pub fn format_hash_stats(
  fill : Int32,
  size : Int32,
  rehashes : Int32,
  collisions : Int64,
  lookups : Int64,
) -> String {
  let load_pct = round_pct_int(fill.to_int64(), size.to_int64())
  let coll_pct = if lookups > 0L {
    round_pct_int(collisions, lookups)
  } else {
    0L
  }
  "Load=\{fill}/\{size}=\{load_pct}%, Rehash=\{rehashes}, Collisions=\{collisions}/\{lookups}=\{coll_pct}%"
}

///|
/// C: hash_print_stats() in hash.c
pub fn[V] StringHashTable::format_stats(self : StringHashTable[V]) -> String {
  format_hash_stats(
    self.fill,
    self.size,
    self.rehashes,
    self.collisions,
    self.lookups,
  )
}

///|
pub fn[V] StringHashTable::length(self : StringHashTable[V]) -> Int32 {
  self.fill
}

///|
/// Collect all values in exact GNU hash_map() slot iteration order.
pub fn[V] StringHashTable::values_in_hash_order(
  self : StringHashTable[V],
) -> Array[V] {
  let out : Array[V] = Array(capacity=self.fill)
  for i = 0; i < self.size; i = i + 1 {
    match self.vec[i] {
      Occupied(_, v) => out.push(v)
      _ => ()
    }
  }
  out
}
