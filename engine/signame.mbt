// Signal number to name mapping (port of signame.c).

///|
/// C: strsignal() in signame.c
pub fn strsignal_name(sig : Int32) -> String {
  match sig {
    1 => "Hangup"
    2 => "Interrupt"
    3 => "Quit"
    4 => "Illegal instruction"
    5 => "Trace/breakpoint trap"
    6 => "Aborted"
    7 => "EMT trap"
    8 => "Floating point exception"
    9 => "Killed"
    10 => "Bus error"
    11 => "Segmentation fault"
    12 => "Bad system call"
    13 => "Broken pipe"
    14 => "Alarm clock"
    15 => "Terminated"
    16 => "Urgent I/O condition"
    17 => "Stopped (signal)"
    18 => "Stopped"
    19 => "Continued"
    20 => "Child exited"
    21 => "Stopped (tty input)"
    22 => "Stopped (tty output)"
    23 => "I/O possible"
    24 => "CPU time limit exceeded"
    25 => "File size limit exceeded"
    26 => "Virtual timer expired"
    27 => "Profiling timer expired"
    28 => "Window changed"
    29 => "Information request"
    30 => "User defined signal 1"
    31 => "User defined signal 2"
    _ => "Signal \{sig}"
  }
}
