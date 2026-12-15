// Dynamic load directive stub matching GNU Make built without MAKE_LOAD (port of load.c).

///|
/// C: load_file() in load.c (#else / !MAKE_LOAD)
pub async fn load_file(flocp : Floc?, _file : File, noerror : Bool) -> Int32 {
  if !noerror {
    fatal(flocp, "'load' is not supported on this platform")
  }
  0
}

///|
/// C: unload_file() in load.c (#else / !MAKE_LOAD)
pub async fn unload_file(_name : String) -> Int32 {
  fatal(None, "INTERNAL: cannot unload when load is not supported")
  0
}

///|
/// C: unload_all() in load.c (#else / !MAKE_LOAD)
pub fn unload_all() -> Unit {
  ()
}
